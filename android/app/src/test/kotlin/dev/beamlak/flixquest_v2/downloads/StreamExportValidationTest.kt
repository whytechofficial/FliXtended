package dev.beamlak.flixquest_v2.downloads

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/**
 * Beta93 item 2: a cached export is only trusted when it still parses as a
 * complete MP4 — a killed export leaves a partial file that must be
 * re-exported, never handed back as a success.
 */
class StreamExportValidationTest {
    @get:Rule
    val folder = TemporaryFolder()

    /** One top-level box: 4-byte size, 4-byte type, then [payloadSize] bytes. */
    private fun box(type: String, payloadSize: Int, declaredSize: Int? = null): ByteArray {
        val size = declaredSize ?: (8 + payloadSize)
        val out = ByteArray(8 + payloadSize)
        out[0] = (size ushr 24).toByte()
        out[1] = (size ushr 16).toByte()
        out[2] = (size ushr 8).toByte()
        out[3] = size.toByte()
        type.toByteArray(Charsets.US_ASCII).copyInto(out, 4)
        return out
    }

    private fun file(vararg boxes: ByteArray): File =
        folder.newFile().apply {
            outputStream().use { out -> boxes.forEach(out::write) }
        }

    @Test fun completeFileWithMoovLastIsTrusted() {
        val mp4 = file(box("ftyp", 16), box("mdat", 100), box("moov", 8))
        assertTrue(isCompleteMp4File(mp4))
    }

    @Test fun completeFileWithMoovFirstIsTrusted() {
        val mp4 = file(box("ftyp", 16), box("moov", 8), box("mdat", 100))
        assertTrue(isCompleteMp4File(mp4))
    }

    @Test fun truncatedFileWithoutMoovIsRejected() {
        val mp4 = file(box("ftyp", 16), box("mdat", 100))
        assertFalse(isCompleteMp4File(mp4))
    }

    @Test fun moovDeclaredPastEndOfFileIsRejected() {
        val mp4 = file(box("ftyp", 16), box("mdat", 100), box("moov", 8, declaredSize = 1000))
        assertFalse(isCompleteMp4File(mp4))
    }

    @Test fun emptyAndNonMp4FilesAreRejected() {
        assertFalse(isCompleteMp4File(folder.newFile()))
        assertFalse(isCompleteMp4File(file(box("free", 8))))
        assertFalse(isCompleteMp4File(File(folder.root, "missing.mp4")))
    }

    @Test fun largeSizeMoovIsWalked() {
        // A moov box using the 64-bit largesize form: size field 1, then
        // the real 24-byte size, then 8 payload bytes.
        val header = ByteArray(16)
        header[3] = 1
        "moov".toByteArray(Charsets.US_ASCII).copyInto(header, 4)
        val largeSize = 24L
        for (i in 0 until 8) header[8 + i] = (largeSize ushr (56 - 8 * i)).toByte()
        val mp4 = file(box("ftyp", 16), header, ByteArray(8))
        assertTrue(isCompleteMp4File(mp4))
    }

    @Test fun truncatedLargeSizeMoovIsRejected() {
        val header = ByteArray(16)
        header[3] = 1
        "moov".toByteArray(Charsets.US_ASCII).copyInto(header, 4)
        val largeSize = 1000L
        for (i in 0 until 8) header[8 + i] = (largeSize ushr (56 - 8 * i)).toByte()
        val mp4 = file(box("ftyp", 16), header, ByteArray(8))
        assertFalse(isCompleteMp4File(mp4))
    }
}
