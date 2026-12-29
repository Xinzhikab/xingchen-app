package top.syncwe.xingchen

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.concurrent.CancellationException
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class MediaAlbumTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun onlyGeneratedJpegsDirectlyInThePrivateAlbumAreAllowed() {
        val filesDir = temp.newFolder("files")
        val files = MediaAlbumFiles(filesDir)
        val target = files.newFrame()
        assertTrue(target.createNewFile())
        assertEquals(target, files.frame(target.path))
        assertNotEquals(target, files.newFrame())
        assertNull(files.frame(File(filesDir, target.name).path))
        assertNull(files.frame(File(filesDir, "watch_album_other/${target.name}").path))
        assertNull(files.frame(File(target.parentFile, "nested/../${target.name}").path))
        assertNull(files.frame(File(target.parentFile, "arbitrary.jpg").path))
        assertNull(files.frame(File(target.parentFile, target.name.replace(".jpg", ".png")).path))
        assertNull(files.frame(target.name))
    }

    @Test fun symlinkInsideTheAlbumCannotPointAtAnotherFile() {
        val filesDir = temp.newFolder("files")
        val files = MediaAlbumFiles(filesDir)
        val target = files.newFrame()
        val outside = temp.newFile("private.jpg")
        Files.createSymbolicLink(target.toPath(), outside.toPath())
        assertNull(files.frame(target.path))
    }

    @Test fun symlinkCannotReplaceTheAlbumDirectory() {
        val filesDir = temp.newFolder("files")
        val outside = temp.newFolder("outside")
        Files.createSymbolicLink(File(filesDir, "watch_album").toPath(), outside.toPath())
        assertThrows(IllegalArgumentException::class.java) { MediaAlbumFiles(filesDir).newFrame() }
    }

    @Test fun exportNamesContainNoPathSeparatorsOrHiddenExtensions() {
        val files = MediaAlbumFiles(temp.root)
        assertTrue(files.validDisplayName("Xingchen-1735993350000.jpg"))
        assertTrue(files.validDisplayName("Frame 002.jpg"))
        for (name in listOf("../frame.jpg", "/frame.jpg", "a\\frame.jpg", ".frame.jpg",
            "frame.png", "frame.jpg.exe", "x\n.jpg", "${"x".repeat(65)}.jpg", "")) {
            assertFalse(name, files.validDisplayName(name))
        }
    }

    @Test fun captureRejectsMissingSurfaceFirstFrameAndExpiredSessions() {
        assertEquals("CAPTURE_UNSUPPORTED", frameCaptureError(23, true, true, true, 1080, 720, false))
        assertEquals("CAPTURE_STALE", frameCaptureError(36, false, true, true, 1080, 720, false))
        assertEquals("CAPTURE_NOT_READY", frameCaptureError(24, true, false, true, 1080, 720, false))
        assertEquals("CAPTURE_NOT_READY", frameCaptureError(24, true, true, false, 1080, 720, false))
        assertEquals("CAPTURE_NOT_READY", frameCaptureError(24, true, true, true, 0, 720, false))
        assertEquals("CAPTURE_BUSY", frameCaptureError(36, true, true, true, 1080, 720, true))
        assertNull(frameCaptureError(24, true, true, true, 1080, 720, false))
        assertNull(frameCaptureError(36, true, true, true, 3840, 2160, false))
    }

    @Test fun bitmapAllocationAndPixelCopyFailuresAreHandledAndRecycleOnce() {
        var recycled = 0
        var writes = 0
        val errors = mutableListOf<String>()
        fun capture(
            allocate: () -> Any = { Any() },
            request: (Any, (Boolean) -> Unit) -> Unit,
            active: Boolean = true,
            encode: (Any) -> Unit = { writes++ }
        ) = requestAlbumFrame(allocate, { recycled++ }, request, { active }, encode, { errors.add(it) })

        capture(allocate = { throw OutOfMemoryError() }, request = { _, _ -> fail() })
        capture(allocate = { throw IllegalArgumentException() }, request = { _, _ -> fail() })
        assertEquals(0, recycled)
        capture(request = { _, _ -> throw OutOfMemoryError() })
        capture(request = { _, _ -> throw IllegalStateException() })
        capture(request = { _, callback -> callback(false) })
        capture(request = { _, callback -> callback(true) }, active = false)
        capture(request = { _, callback -> callback(true) }, encode = { throw OutOfMemoryError() })
        assertEquals(5, recycled)
        assertEquals(0, writes)
        assertEquals(listOf("CAPTURE_MEMORY", "CAPTURE_NOT_READY", "CAPTURE_MEMORY",
            "CAPTURE_NOT_READY", "CAPTURE_PIXEL_COPY", "CAPTURE_STALE", "CAPTURE_MEMORY"), errors)
        capture(request = { _, callback -> callback(true) })
        assertEquals(1, writes)
        assertEquals(5, recycled) // Ownership transferred to the encoder.
    }

    @Test fun failedAndCancelledJpegWritesDeletePartAndFinalFiles() {
        val files = MediaAlbumFiles(temp.root)
        val directory = File(temp.root, "watch_album")
        assertEquals("ALBUM_MEMORY", albumFailure {
            files.writeFrame({ true }) {
                it.write(1)
                throw OutOfMemoryError()
            }
        })
        assertTrue(directory.listFiles()!!.isEmpty())
        assertEquals("ALBUM_IO", albumFailure {
            files.writeFrame({ true }) { it.write(1); false }
        })
        assertTrue(directory.listFiles()!!.isEmpty())
        assertEquals("ALBUM_IO", albumFailure {
            files.writeFrame({ true }) { it.write(1); throw IOException() }
        })
        assertTrue(directory.listFiles()!!.isEmpty())
        var checks = 0
        assertEquals("ALBUM_CANCELLED", albumFailure {
            files.writeFrame({ ++checks < 3 }) { it.write(1); true }
        })
        assertTrue(directory.listFiles()!!.isEmpty())
        val saved = files.writeFrame({ true }) { it.write(3); true }
        assertArrayEquals(byteArrayOf(3), saved.readBytes())
        removePrivateFrame(saved)
        removePrivateFrame(saved)
        assertTrue(directory.listFiles()!!.isEmpty())
    }

    @Test fun restartRemovesOnlyInterruptedPrivateWrites() {
        val files = MediaAlbumFiles(temp.root)
        val ready = files.writeFrame({ true }) { it.write(1); true }
        val abandoned = File(ready.parentFile, "${files.newFrame().name}.part")
        val unrelated = File(ready.parentFile, "keep.part")
        abandoned.writeBytes(byteArrayOf(1))
        unrelated.writeBytes(byteArrayOf(2))
        files.clearInterruptedWrites()
        assertFalse(abandoned.exists())
        assertTrue(ready.isFile)
        assertTrue(unrelated.isFile)
    }

    @Test fun finishReplyKeepsPublishedUriAvailableForCancellation() {
        val uri = "content://fixture/1"
        val export = MediaAlbumBridge.Export<String>().apply {
            this.uri = uri
            published = true
        }
        val exports = mutableMapOf("1" to export)

        assertEquals(uri, export.requirePublishedUri())
        // Dart has not received finishExport yet. Cancel by the same export ID.
        val cancelling = exports.getValue("1")
        cancelling.cancelled.set(true)
        val deleted = mutableListOf<String>()
        cancelling.rollback { deleted.add(it) }
        assertEquals(listOf(uri), deleted)
        assertNull(cancelling.uri)
        assertThrows(CancellationException::class.java) { cancelling.requirePublishedUri() }
    }

    @Test fun mediaStoreRollsBackFailedCopyPublishAndMidStageCancellation() {
        for (failure in listOf(IOException(), OutOfMemoryError(), CancellationException())) {
            var exists = false
            var pending = false
            assertNotNull(albumFailure {
                runAlbumStage({ true }, { exists = false; pending = false }) {
                    exists = true
                    pending = true
                    throw failure
                }
            })
            assertFalse(exists)
            assertFalse(pending)
        }
        var active = true
        var exists = true
        var published = false
        assertEquals("ALBUM_CANCELLED", albumFailure {
            runAlbumStage({ active }, { exists = false; published = false }) {
                published = true // The provider returned while cancellation was in flight.
                active = false
            }
        })
        assertFalse(exists)
        assertFalse(published)
    }

    @Test fun cancellationStopsCopyAndCleanupRetriesProviderFailures() {
        var active = true
        val out = object : ByteArrayOutputStream() {
            override fun write(bytes: ByteArray, offset: Int, count: Int) {
                super.write(bytes, offset, count)
                active = false
            }
        }
        assertThrows(CancellationException::class.java) {
            copyAlbumImage(ByteArrayInputStream(ByteArray(128 * 1024)), out) { active }
        }
        assertEquals(64 * 1024, out.size())
        var attempts = 0
        assertTrue(cleanPendingAlbumExport(delete = {
            when (++attempts) {
                1 -> throw IOException()
                2 -> 0
                else -> 1
            }
        }, stillExists = { true }))
        assertEquals(3, attempts)
        assertTrue(cleanPendingAlbumExport(delete = { 0 }, stillExists = { false }))
        assertFalse(cleanPendingAlbumExport(delete = { 0 }, stillExists = { true }))
        assertEquals("ALBUM_CLEANUP", albumFailure { throw AlbumCleanupException() })
    }
}
