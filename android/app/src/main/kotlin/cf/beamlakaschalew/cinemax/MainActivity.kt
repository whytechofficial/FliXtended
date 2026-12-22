package dev.beamlak.flixquest_v2

import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.MediaCodecList
import android.media.MediaFormat
import android.net.Uri
import android.os.Bundle
import android.webkit.WebView
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import dev.beamlak.flixquest_v2.downloads.StreamDownloadsBridge
import dev.beamlak.flixquest_v2.downloads.StreamOfflinePlayerFactory
import dev.beamlak.flixquest_v2.links.MediaLinkBridge
import dev.beamlak.flixquest_v2.ads.PlaybackAdInputBridge
import dev.beamlak.flixquest_v2.ads.PlaybackAdBrowserBridge
import dev.beamlak.flixquest_v2.playback.StreamingDndBridge

class MainActivity: FlutterActivity() {
    private var downloadsBridge: StreamDownloadsBridge? = null
    private var linkBridge: MediaLinkBridge? = null
    private var playbackAdInputBridge: PlaybackAdInputBridge? = null
    private var playbackAdBrowserBridge: PlaybackAdBrowserBridge? = null
    private var streamingDndBridge: StreamingDndBridge? = null

    // Starting an activity of our own (a file picker, an external player, a full-screen ad) also
    // reports the user as leaving, which would send a playing video into picture in picture.
    private var launchingOwnActivity = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        streamingDndBridge = StreamingDndBridge(this, flutterEngine.dartExecutor.binaryMessenger)

        playbackAdBrowserBridge = PlaybackAdBrowserBridge(
            this, flutterEngine.dartExecutor.binaryMessenger,
        )

        // Ads are disabled in this build: no WebView plugin, so no ad WebView to find.
        playbackAdInputBridge = PlaybackAdInputBridge(
            flutterEngine.dartExecutor.binaryMessenger,
        ) { _ -> null }

        val bridge = StreamDownloadsBridge(
            this,
            flutterEngine.dartExecutor.binaryMessenger,
        )
        downloadsBridge = bridge
        flutterEngine
            .platformViewsController
            .registry
            .registerViewFactory(
                "dev.beamlak.flixquest/offline_player",
                StreamOfflinePlayerFactory(bridge.store),
            )

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEVICE_PRESENTATION_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isTelevision" -> result.success(isTelevision())
                // Full-screen ads run in their own activity, above anything
                // Flutter can draw; a toast still shows on top of them.
                "showHint" -> {
                    val text = call.arguments as? String
                    if (text.isNullOrBlank()) {
                        result.success(false)
                    } else {
                        Toast.makeText(applicationContext, text, Toast.LENGTH_LONG).show()
                        result.success(true)
                    }
                }
                "openExternalStream" -> openExternalStream(call.arguments, result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DECODER_CAPABILITIES_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getVideoDecoderCapabilities" -> result.success(queryVideoDecoderCapabilities())
                else -> result.notImplemented()
            }
        }

        // The intent the activity started on is where a tapped or shared address arrives, and it is
        // already in hand by the time the engine is configured — well before Dart can ask for it.
        linkBridge = MediaLinkBridge(flutterEngine.dartExecutor.binaryMessenger).also {
            it.onIntent(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        linkBridge?.onIntent(intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        streamingDndBridge?.dispose()
        streamingDndBridge = null
        playbackAdBrowserBridge?.dispose()
        playbackAdBrowserBridge = null
        playbackAdInputBridge?.dispose()
        playbackAdInputBridge = null
        linkBridge?.dispose()
        linkBridge = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun startActivityForResult(intent: Intent, requestCode: Int, options: Bundle?) {
        launchingOwnActivity = true
        try {
            super.startActivityForResult(intent, requestCode, options)
        } catch (e: RuntimeException) {
            launchingOwnActivity = false
            throw e
        }
    }

    // Only a real departure, such as the home button, reaches the plugins listening for it.
    override fun onUserLeaveHint() {
        if (launchingOwnActivity) {
            launchingOwnActivity = false
            return
        }
        super.onUserLeaveHint()
    }

    override fun onResume() {
        super.onResume()
        launchingOwnActivity = false
        streamingDndBridge?.setForeground(true)
    }

    override fun onPause() {
        streamingDndBridge?.setForeground(false)
        super.onPause()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (downloadsBridge?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun openExternalStream(arguments: Any?, result: MethodChannel.Result) {
        val args = arguments as? Map<*, *>
        val url = (args?.get("url") as? String)?.trim().orEmpty()
        if (url.isEmpty()) {
            result.error("INVALID_URL", "A stream URL is required.", null)
            return
        }
        val requestedMime = (args?.get("mimeType") as? String)?.trim()
            ?.takeIf { it.isNotEmpty() } ?: "video/*"
        val title = (args?.get("title") as? String)?.trim()
        val rawHeaders = args?.get("headers") as? Map<*, *>

        val uri = Uri.parse(url)
        fun buildIntent(mimeType: String): Intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mimeType)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (!title.isNullOrEmpty()) {
                putExtra("title", title)
            }
            if (rawHeaders != null && rawHeaders.isNotEmpty()) {
                val pairs = mutableListOf<String>()
                rawHeaders.forEach { (key, value) ->
                    val k = key?.toString()?.trim().orEmpty()
                    val v = value?.toString()?.trim().orEmpty()
                    if (k.isNotEmpty() && v.isNotEmpty()) {
                        pairs.add(k)
                        pairs.add(v)
                    }
                }
                if (pairs.isNotEmpty()) {
                    putExtra("headers", pairs.toTypedArray())
                }
            }
        }

        var targetIntent = buildIntent(requestedMime)
        var handlers = packageManager.queryIntentActivities(
            targetIntent,
            PackageManager.MATCH_DEFAULT_ONLY,
        )
        if (handlers.isEmpty() && requestedMime != "video/*") {
            targetIntent = buildIntent("video/*")
            handlers = packageManager.queryIntentActivities(
                targetIntent,
                PackageManager.MATCH_DEFAULT_ONLY,
            )
        }
        if (handlers.isEmpty()) {
            result.error(
                "NO_EXTERNAL_PLAYER",
                "No video player found for this stream",
                null,
            )
            return
        }

        val chooser = Intent.createChooser(targetIntent, "Open video with").apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        launchingOwnActivity = true
        try {
            startActivity(chooser)
            result.success(true)
        } catch (error: Exception) {
            launchingOwnActivity = false
            result.error(
                "OPEN_FAILED",
                error.message ?: "Unable to open external video player.",
                null,
            )
        }
    }

    private fun isTelevision(): Boolean {
        val uiModeManager = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        return uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            (uiModeManager == null &&
                packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK))
    }

    private fun queryVideoDecoderCapabilities(): Map<String, Any> {
        var maxAvcHeight = 0
        var maxVp9Height = 0
        var supportsAv1 = false
        try {
            val codecList = MediaCodecList(MediaCodecList.REGULAR_CODECS)
            val testHeights = listOf(
                2160 to 3840,
                1440 to 2560,
                1080 to 1920,
                720 to 1280,
                480 to 854,
                360 to 640,
            )
            for (info in codecList.codecInfos) {
                if (info.isEncoder) continue
                for (type in info.supportedTypes) {
                    val lower = type.lowercase()
                    val caps = try {
                        info.getCapabilitiesForType(type)?.videoCapabilities
                    } catch (_: Exception) {
                        null
                    } ?: continue
                    when (lower) {
                        MediaFormat.MIMETYPE_VIDEO_AVC -> {
                            for ((h, w) in testHeights) {
                                if (h > maxAvcHeight && caps.isSizeSupported(w, h)) {
                                    maxAvcHeight = h
                                    break
                                }
                            }
                        }
                        MediaFormat.MIMETYPE_VIDEO_VP9 -> {
                            for ((h, w) in testHeights) {
                                if (h > maxVp9Height && caps.isSizeSupported(w, h)) {
                                    maxVp9Height = h
                                    break
                                }
                            }
                        }
                        "video/av01" -> {
                            if (!supportsAv1 && caps.isSizeSupported(1920, 1080)) {
                                supportsAv1 = true
                            }
                        }
                    }
                }
            }
        } catch (_: Exception) {
            // Fall back to conservative defaults on unexpected codec errors.
        }
        return mapOf(
            "maxAvcHeight" to (if (maxAvcHeight > 0) maxAvcHeight else 1080),
            "maxVp9Height" to maxVp9Height,
            "supportsAv1" to supportsAv1,
        )
    }

    private companion object {
        const val DEVICE_PRESENTATION_CHANNEL =
            "dev.beamlak.flixquest/device_presentation"
        const val DECODER_CAPABILITIES_CHANNEL =
            "dev.beamlak.flixquest/decoder_capabilities"
    }
}
