package top.syncwe.xingchen

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class AppUpdateFilesTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun rejectsTraversalSiblingSymlinksAndNonApkInstallInputs() {
        val cache = temp.root
        val files = AppUpdateFiles(cache)
        val root = files.cacheDir()
        val outside = File(cache, "outside.apk").apply { writeText("outside") }
        val sibling = File(cache, "updates-other").apply { mkdir() }
        val siblingApk = File(sibling, "app.apk").apply { writeText("outside") }
        val valid = File(root, "app.apk").apply { writeText("inside") }
        val part = File(root, "app.part").apply { writeText("inside") }
        val dir = File(root, "folder.apk").apply { mkdir() }
        val link = Files.createSymbolicLink(File(root, "link.apk").toPath(), outside.toPath())
        val internalLink = Files.createSymbolicLink(File(root, "alias.apk").toPath(), valid.toPath())
        assertEquals(valid, files.requireFile(valid.path, setOf("apk")))
        for (path in listOf(outside.path, siblingApk.path, "${root.path}/../outside.apk",
            "${root.path}/./app.apk", part.path, dir.path, link.toString(), internalLink.toString())) {
            assertThrows("Accepted $path", IllegalArgumentException::class.java) {
                files.requireFile(path, setOf("apk"))
            }
        }
    }

    @Test fun rejectsAnUpdateDirectoryThatIsASymlink() {
        val cache = temp.newFolder()
        val outside = temp.newFolder()
        Files.createSymbolicLink(File(cache, "updates").toPath(), outside.toPath())
        assertThrows(IllegalStateException::class.java) { AppUpdateFiles(cache).cacheDir() }
    }

    @Test fun hashesFilesAcrossMultipleBufferReads() {
        val files = AppUpdateFiles(temp.root)
        val part = File(files.cacheDir(), "test.part")
        part.outputStream().use { output ->
            val thousand = ByteArray(1000) { 'a'.code.toByte() }
            repeat(1000) { output.write(thousand) }
        }
        assertEquals(
            "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0",
            files.sha256(part.path),
        )
    }

    @Test fun cancellationDuringVerificationPreventsLaunchAndAllowsNextInstall() {
        val requests = AppInstallRequests()
        val request = requests.begin()
        val worker = Executors.newSingleThreadExecutor()
        val verifying = CountDownLatch(1)
        val finish = CountDownLatch(1)
        val prepared = worker.submit<Long> {
            verifying.countDown()
            check(finish.await(5, TimeUnit.SECONDS))
            request
        }
        try {
            assertTrue(verifying.await(5, TimeUnit.SECONDS))
            requests.cancel()
            finish.countDown()
            var launches = 0
            assertFalse(requests.complete(prepared.get(5, TimeUnit.SECONDS)) { launches++ })
            assertEquals(0, launches)
            val next = requests.begin()
            assertTrue(requests.complete(next) { launches++ })
            assertFalse(requests.complete(next) { launches++ })
            assertEquals(1, launches)
        } finally {
            worker.shutdownNow()
        }
    }

    @Test fun cleanupKeepsRecentAndSelectedFilesAndIgnoresOtherFiles() {
        val files = AppUpdateFiles(temp.root)
        val root = files.cacheDir()
        val now = System.currentTimeMillis()
        val old = now - 8 * 24 * 60 * 60 * 1000L
        fun file(name: String, time: Long) = File(root, name).apply {
            writeText(name)
            assertTrue(setLastModified(time))
        }
        val apk = file("old.apk", old)
        val part = file("old.part", old)
        val keep = file("keep.apk", old)
        val fresh = file("recent.apk", now)
        val freshPart = file("recent.part", now)
        val other = file("unrelated.txt", old)
        val link = Files.createSymbolicLink(File(root, "link.apk").toPath(), other.toPath())
        files.cleanup(keep.name, now)
        assertFalse(apk.exists())
        assertFalse(part.exists())
        for (entry in listOf(keep, fresh, freshPart, other, link.toFile())) assertTrue(entry.exists())
    }
}
