package top.syncwe.xingchen

import java.io.File
import java.security.KeyStore
import javax.crypto.spec.SecretKeySpec
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SessionVaultTest {
    @get:Rule val temp = TemporaryFolder()

    private fun keyStore(alias: String): KeyStore =
        KeyStore.getInstance("JCEKS").apply {
            load(null)
            setEntry(
                alias,
                KeyStore.SecretKeyEntry(SecretKeySpec(ByteArray(16) { 7 }, "AES")),
                KeyStore.PasswordProtection("test".toCharArray()),
            )
        }

    @Test fun clearAndVerifyDeletesCiphertextAndAlias() {
        val file = temp.newFile("bili.v1").apply { writeText("ciphertext") }
        val store = keyStore("xingchen.bili.v1")

        clearAndVerify(file, store, "xingchen.bili.v1")

        assertTrue(!file.exists())
        assertTrue(!store.containsAlias("xingchen.bili.v1"))
    }

    @Test fun clearAndVerifyFailsWhenCiphertextRemains() {
        val file = temp.newFolder("bili.v1").apply {
            File(this, "ciphertext").writeText("still here")
        }
        val store = keyStore("xingchen.bili.v1")

        assertThrows(IllegalStateException::class.java) {
            clearAndVerify(file, store, "xingchen.bili.v1")
        }
        assertTrue(!store.containsAlias("xingchen.bili.v1"))
    }
}
