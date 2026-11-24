package dev.beamlak.flixquest_v2.downloads

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.text.format.Formatter
import android.util.Log
import androidx.media3.common.Format
import androidx.media3.common.util.Clock
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSourceBitmapLoader
import androidx.media3.datasource.DataSourceInputStream
import androidx.media3.datasource.DataSpec
import androidx.media3.exoplayer.offline.Download
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.transformer.AssetLoader
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultAssetLoaderFactory
import androidx.media3.transformer.DefaultDecoderFactory
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.InAppMp4Muxer
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import java.io.File
import java.io.RandomAccessFile
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

@UnstableApi
class StreamDownloadExporter(
    context: Context,
    private val store: StreamDownloadStore,
) {
    private val appContext = context.applicationContext
    // Exported files are user-visible artifacts and must survive app restarts
    // and Android cache cleanup. The download cache itself remains private,
    // while this directory keeps completed conversion work reusable.
    private val exportDirectory = File(appContext.filesDir, "offline_exports")
    private var activeExportId: String? = null
    private var activeTransformer: Transformer? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val callbacks = mutableListOf<(Result<File>) -> Unit>()
    private val copyExecutor = Executors.newSingleThreadExecutor()
    private val copyCancelled = AtomicBoolean(false)

    /** Copy progress (0..1) while the progressive fast path runs, null otherwise. */
    @Volatile
    private var copyProgress: Float? = null

    /** Reports the active export's progress to the export foreground service. */
    private val progressReporter = object : Runnable {
        override fun run() {
            if (activeExportId == null) return
            // ProgressHolder.progress is a 0..100 int; the service takes 0..1.
            val progress = copyProgress ?: activeTransformer?.let { transformer ->
                val holder = ProgressHolder()
                if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) {
                    (holder.progress / 100f).takeIf { it in 0f..1f }
                } else {
                    null
                }
            }
            if (progress != null) StreamExportService.progress = progress
            mainHandler.postDelayed(this, 500L)
        }
    }

    fun export(downloadId: String, callback: (Result<File>) -> Unit) {
        val download = store.getDownload(downloadId)
        if (download == null || download.state != Download.STATE_COMPLETED) {
            callback(Result.failure(IllegalStateException("The download must finish before it can be exported.")))
            return
        }

        val output = outputFile(download)
        // Beta93 item 2: a cached export is only trusted if it still parses
        // as a complete MP4. An export killed mid-write (app backgrounded,
        // process died) used to leave a partial file behind that was
        // returned as a success on the next attempt because it merely
        // existed and was non-empty. A truncated remux has no `moov` box —
        // it is written last — so validate and re-export instead of handing
        // back a broken file.
        if (output.isFile && isCompleteMp4File(output)) {
            callback(Result.success(output))
            return
        }
        if (output.isFile) output.delete()
        if (activeExportId == downloadId) {
            callbacks.add(callback)
            return
        }
        if (activeExportId != null) {
            callback(Result.failure(IllegalStateException("Another video is already being prepared.")))
            return
        }
        if (!exportDirectory.exists() && !exportDirectory.mkdirs()) {
            callback(Result.failure(IllegalStateException("Could not create the video export directory.")))
            return
        }

        if (!hasSpaceFor(download)) {
            callback(Result.failure(notEnoughStorage(download, cause = null)))
            return
        }

        activeExportId = downloadId
        callbacks.add(callback)
        copyCancelled.set(false)
        copyProgress = null
        // Beta93 item 2: keep the process alive while the export runs. The
        // export used to run in the plain process and died with the app when
        // it was backgrounded or the phone locked, leaving a partial file.
        val title = StreamDownloadStore.requestMetadata(download.request)
            .optString("title", "video").takeIf { it.isNotBlank() } ?: "video"
        StreamExportService.start(appContext, title)
        mainHandler.post(progressReporter)
        // Beta93 item 2: progressive downloads are already a single MP4 in
        // the cache — remuxing them through Transformer is pure overhead.
        // Copy the cached bytes straight to the output and only fall back to
        // the remux when the copy or its validation fails.
        if (startProgressiveCopy(download, output)) return
        startTransformer(download, output, inAppMuxer = false)
    }

    /**
     * Starts the progressive fast path on the copy thread. Returns false
     * when the download is not a progressive single file (or the cache key
     * is custom), so the caller falls through to the Transformer remux.
     * A started copy finishes the export itself — success, or a fallback to
     * the remux when the copy or its validation fails.
     */
    private fun startProgressiveCopy(download: Download, output: File): Boolean {
        val metadata = StreamDownloadStore.requestMetadata(download.request)
        if (metadata.optString("format").lowercase() != "progressive") return false
        if (download.request.customCacheKey != null) return false
        val length = download.bytesDownloaded
        if (length <= 0) return false
        val uri = download.request.uri
        val tmp = tmpFile(output)
        copyExecutor.execute {
            try {
                val copied = copyCachedProgressive(uri, length, tmp)
                if (copyCancelled.get()) {
                    tmp.delete()
                    finish(
                        Result.failure(
                            CancellationException("Video export was cancelled."),
                        ),
                    )
                    return@execute
                }
                if (!copied || !tmp.renameTo(output)) {
                    // The cache could not serve the bytes, or they failed
                    // validation: fall back to the remux rather than failing.
                    tmp.delete()
                    mainHandler.post {
                        if (activeExportId == download.request.id) {
                            startTransformer(download, output, inAppMuxer = false)
                        }
                    }
                    return@execute
                }
                finish(Result.success(output))
            } catch (error: Exception) {
                tmp.delete()
                mainHandler.post {
                    if (activeExportId == download.request.id) {
                        startTransformer(download, output, inAppMuxer = false)
                    }
                }
            }
        }
        return true
    }

    /**
     * Streams a progressive download straight out of the read-only cache
     * into [tmp], validating as it goes: the first box must be `ftyp` and a
     * `moov` box must appear somewhere (a truncated file has no complete
     * `moov`). Returns false when the cache cannot serve the bytes or the
     * validation fails, so the caller can fall back to the Transformer remux.
     */
    private fun copyCachedProgressive(uri: Uri, length: Long, tmp: File): Boolean {
        var seenFtyp = false
        var seenMoov = false
        var copied = 0L
        // Rolling 4-byte window so a `moov` straddling a chunk boundary is seen.
        val window = ByteArray(4)
        var windowLength = 0
        // The `ftyp` header is the first 8 stream bytes, which may arrive
        // split across reads.
        val header = ByteArray(8)
        var headerLength = 0
        var headerChecked = false
        val dataSource = store.readOnlyCacheFactory().createDataSource()
        DataSourceInputStream(dataSource, DataSpec(uri, 0, length)).use { input ->
            tmp.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read == -1) break
                    if (copyCancelled.get()) return false
                    if (!headerChecked) {
                        var i = 0
                        while (headerLength < 8 && i < read) {
                            header[headerLength++] = buffer[i++]
                        }
                        if (headerLength == 8) {
                            seenFtyp = header[4] == 'f'.code.toByte() &&
                                header[5] == 't'.code.toByte() &&
                                header[6] == 'y'.code.toByte() &&
                                header[7] == 'p'.code.toByte()
                            headerChecked = true
                            if (!seenFtyp) return false
                        }
                    }
                    if (!seenMoov) {
                        for (i in 0 until read) {
                            window[windowLength] = buffer[i]
                            windowLength++
                            if (windowLength == 4) {
                                if (window[0] == 'm'.code.toByte() &&
                                    window[1] == 'o'.code.toByte() &&
                                    window[2] == 'o'.code.toByte() &&
                                    window[3] == 'v'.code.toByte()
                                ) {
                                    seenMoov = true
                                }
                                window[0] = window[1]
                                window[1] = window[2]
                                window[2] = window[3]
                                windowLength = 3
                            }
                        }
                    }
                    output.write(buffer, 0, read)
                    copied += read
                    copyProgress = (copied.toFloat() / length).coerceIn(0f, 1f)
                }
            }
        }
        return copied == length && seenFtyp && seenMoov
    }

    /** Transformer output goes to a temp file and is renamed on completion. */
    private fun tmpFile(output: File): File =
        File(output.parentFile, "${output.name}.tmp")

    /**
     * Remuxes [download] into [output]. Android's MediaMuxer rejects some
     * HLS/DASH sample streams (it fails while writing or finalising the file),
     * so a muxing failure is retried once with Media3's own MP4 muxer.
     */
    private fun startTransformer(download: Download, output: File, inAppMuxer: Boolean) {
        val downloadId = download.request.id
        // Beta93 item 2: write to a temp file and rename only on completion,
        // so a killed export never leaves a partial file at the output path.
        val tmp = tmpFile(output)
        tmp.delete()
        val mediaSourceFactory = DefaultMediaSourceFactory(store.readOnlyCacheFactory())
        val assetLoaderFactory = DefaultAssetLoaderFactory(
            appContext,
            DefaultDecoderFactory.Builder(appContext).build(),
            Clock.DEFAULT,
            mediaSourceFactory,
            DataSourceBitmapLoader(appContext),
        )
        val listener = object : Transformer.Listener {
            override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                if (tmp.renameTo(output)) {
                    finish(Result.success(output))
                } else {
                    tmp.delete()
                    finish(
                        Result.failure(
                            StreamDownloadExportException(
                                code = "EXPORT_FAILED",
                                message = "Could not prepare this video. " +
                                    "You can still watch it in FlixQuest.",
                                cause = null,
                            ),
                        ),
                    )
                }
            }

            override fun onError(
                composition: Composition,
                exportResult: ExportResult,
                exportException: ExportException,
            ) {
                tmp.delete()
                Log.e(
                    TAG,
                    "Export of $downloadId failed with the " +
                        "${if (inAppMuxer) "in-app" else "framework"} muxer " +
                        "(${exportException.errorCodeName})",
                    exportException,
                )
                if (!inAppMuxer && exportException.isMuxingError() && hasSpaceFor(download)) {
                    // Start the retry outside the failed Transformer's callback.
                    mainHandler.post {
                        if (activeExportId == downloadId) {
                            startTransformer(download, output, inAppMuxer = true)
                        }
                    }
                    return
                }
                finish(Result.failure(describeFailure(download, exportException)))
            }
        }
        try {
            activeTransformer = Transformer.Builder(appContext)
                .setAssetLoaderFactory(
                    SquarePixelAspectAssetLoaderFactory(assetLoaderFactory),
                )
                .apply { if (inAppMuxer) setMuxerFactory(InAppMp4Muxer.Factory()) }
                .addListener(listener)
                .build()
                .also { it.start(download.request.toMediaItem(), tmp.absolutePath) }
        } catch (error: Exception) {
            tmp.delete()
            finish(Result.failure(describeFailure(download, error)))
        }
    }

    fun deleteExport(downloadId: String) {
        if (activeExportId == downloadId) {
            // Stop an in-flight progressive copy too: without this it would
            // recreate the output file after the download was removed.
            copyCancelled.set(true)
            activeTransformer?.cancel()
            finish(Result.failure(CancellationException("Video export was cancelled.")))
        }
        val suffix = "-${Integer.toHexString(downloadId.hashCode())}.mp4"
        exportDirectory.listFiles()
            ?.filter { it.name.contains(suffix) }
            ?.forEach(File::delete)
    }

    /** Returns the remuxer's real progress when the current export exposes it. */
    fun progress(downloadId: String): Map<String, Any?> {
        if (activeExportId != downloadId) {
            return mapOf("state" to "idle", "progress" to null)
        }
        val copy = copyProgress
        if (copy != null) {
            // The channel reports progress 0..100, like the Transformer path.
            return mapOf("state" to "available", "progress" to (copy * 100).toInt())
        }
        val transformer = activeTransformer
            ?: return mapOf("state" to "starting", "progress" to null)
        val holder = ProgressHolder()
        return when (transformer.getProgress(holder)) {
            Transformer.PROGRESS_STATE_AVAILABLE -> mapOf(
                "state" to "available",
                "progress" to holder.progress,
            )
            Transformer.PROGRESS_STATE_WAITING_FOR_AVAILABILITY ->
                mapOf("state" to "starting", "progress" to null)
            Transformer.PROGRESS_STATE_UNAVAILABLE ->
                mapOf("state" to "unavailable", "progress" to null)
            else -> mapOf("state" to "starting", "progress" to null)
        }
    }

    private fun finish(result: Result<File>) {
        val completedCallbacks = callbacks.toList()
        callbacks.clear()
        activeTransformer = null
        activeExportId = null
        copyProgress = null
        mainHandler.removeCallbacks(progressReporter)
        StreamExportService.stop(appContext)
        completedCallbacks.forEach { it(result) }
    }

    /** The remuxed MP4 is about the size of the cached segments, plus headroom. */
    private fun requiredBytes(download: Download): Long =
        download.bytesDownloaded + EXPORT_HEADROOM_BYTES

    private fun hasSpaceFor(download: Download): Boolean =
        exportDirectory.usableSpace >= requiredBytes(download)

    private fun notEnoughStorage(download: Download, cause: Throwable?): Exception {
        val shortfall = (requiredBytes(download) - exportDirectory.usableSpace)
            .coerceAtLeast(EXPORT_HEADROOM_BYTES)
        return StreamDownloadExportException(
            code = "EXPORT_NO_SPACE",
            message = "There isn't enough free storage to prepare this video. " +
                "Free up about ${Formatter.formatShortFileSize(appContext, shortfall)} " +
                "and try again.",
            cause = cause,
        )
    }

    private fun describeFailure(download: Download, error: Throwable): Exception {
        val outOfSpace = error.causes().any {
            val message = it.message.orEmpty()
            message.contains("ENOSPC") || message.contains("No space left", ignoreCase = true)
        }
        if (outOfSpace) return notEnoughStorage(download, error)
        if (error is ExportException && error.isMuxingError()) {
            return StreamDownloadExportException(
                code = "EXPORT_UNSUPPORTED",
                message = "This video can't be converted for other players. " +
                    "You can still watch it in FlixQuest.",
                cause = error,
            )
        }
        return StreamDownloadExportException(
            code = "EXPORT_FAILED",
            message = "Could not prepare this video. You can still watch it in FlixQuest.",
            cause = error,
        )
    }

    private fun ExportException.isMuxingError(): Boolean =
        errorCode == ExportException.ERROR_CODE_MUXING_FAILED ||
            errorCode == ExportException.ERROR_CODE_MUXING_TIMEOUT

    private fun outputFile(download: Download): File {
        val metadata = StreamDownloadStore.requestMetadata(download.request)
        val title = metadata.optString("title", "FlixQuest video")
            .replace(Regex("[^a-zA-Z0-9._ -]"), "_")
            .trim(' ', '.')
            .take(80)
            .ifBlank { "FlixQuest video" }
        val suffix = Integer.toHexString(download.request.id.hashCode())
        return File(exportDirectory, "$title-$suffix.mp4")
    }

    private companion object {
        const val TAG = "StreamDownloadExporter"
        const val EXPORT_HEADROOM_BYTES = 64L * 1024 * 1024
    }
}

/**
 * A remux is only complete once the `moov` box is written — it goes last —
 * so a killed export leaves a file that starts with `ftyp` but has no
 * `moov`, or a `moov` whose declared size runs past the end of the file.
 * Walk the top-level box headers only; the media data itself is never read.
 */
internal fun isCompleteMp4File(file: File): Boolean {
    if (!file.isFile || file.length() < 8) return false
    try {
        RandomAccessFile(file, "r").use { raf ->
            val length = raf.length()
            var offset = 0L
            var first = true
            while (offset + 8 <= length) {
                raf.seek(offset)
                val header = ByteArray(8)
                if (raf.read(header) != 8) return false
                val size32 = ((header[0].toLong() and 0xFF) shl 24) or
                    ((header[1].toLong() and 0xFF) shl 16) or
                    ((header[2].toLong() and 0xFF) shl 8) or
                    (header[3].toLong() and 0xFF)
                val type = String(header, 4, 4, Charsets.US_ASCII)
                if (first) {
                    if (type != "ftyp") return false
                    first = false
                }
                // The box's full size: a 32-bit size of 1 means a 64-bit
                // size follows; 0 means the box runs to the end of the file.
                val size = when {
                    size32 == 1L -> {
                        if (offset + 16 > length) return false
                        raf.seek(offset + 8)
                        val large = ByteArray(8)
                        if (raf.read(large) != 8) return false
                        var value = 0L
                        for (byte in large) {
                            value = (value shl 8) or (byte.toLong() and 0xFF)
                        }
                        value
                    }
                    size32 == 0L -> length - offset
                    else -> size32
                }
                if (type == "moov") return offset + size <= length
                if (size < 8) return false
                offset += size
            }
            return false
        }
    } catch (_: Exception) {
        return false
    }
}

/** An export failure carrying the method-channel error code Dart receives. */
class StreamDownloadExportException(
    val code: String,
    message: String,
    cause: Throwable?,
) : Exception(message, cause)

/** This throwable and its causes, outermost first. */
internal fun Throwable.causes(): Sequence<Throwable> =
    generateSequence(this) { it.cause?.takeIf { cause -> cause !== it } }.take(8)

/**
 * Some HLS/DASH manifests report a negligible non-square pixel ratio (for
 * example 1.001565). Transformer then needlessly decodes and re-encodes an
 * otherwise MP4-compatible stream. Normalizing that metadata keeps exports on
 * the encoded remux path and avoids a codec surface altogether.
 */
@UnstableApi
private class SquarePixelAspectAssetLoaderFactory(
    private val delegate: AssetLoader.Factory,
) : AssetLoader.Factory {
    override fun createAssetLoader(
        editedMediaItem: androidx.media3.transformer.EditedMediaItem,
        looper: Looper,
        listener: AssetLoader.Listener,
        compositionSettings: AssetLoader.CompositionSettings,
    ): AssetLoader {
        return delegate.createAssetLoader(
            editedMediaItem,
            looper,
            object : AssetLoader.Listener {
                override fun onDurationUs(durationUs: Long) = listener.onDurationUs(durationUs)

                override fun onTrackCount(trackCount: Int) = listener.onTrackCount(trackCount)

                override fun onTrackAdded(
                    inputFormat: Format,
                    supportedOutputTypes: Int,
                ): Boolean = listener.onTrackAdded(
                    normalizePixelAspect(inputFormat),
                    supportedOutputTypes,
                )

                override fun onOutputFormat(
                    format: Format,
                ): androidx.media3.transformer.SampleConsumer? =
                    listener.onOutputFormat(normalizePixelAspect(format))

                override fun onError(exportException: ExportException) =
                    listener.onError(exportException)
            },
            compositionSettings,
        )
    }

    private fun normalizePixelAspect(format: Format): Format {
        val ratio = format.pixelWidthHeightRatio
        return if (ratio.isFinite() && kotlin.math.abs(ratio - 1f) < 0.01f) {
            format.buildUpon().setPixelWidthHeightRatio(1f).build()
        } else {
            format
        }
    }
}
