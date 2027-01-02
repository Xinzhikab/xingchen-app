package top.syncwe.xingchen

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

// Run storage operations on a serial background queue, in channel order.
internal object SessionVault {
    private const val sessionAlias = "xingchen.session.v1"
    private const val provider = "AndroidKeyStore"
    private const val algorithm = "AES/GCM/NoPadding"

    fun register(context: Context, messenger: BinaryMessenger) {
        registerStore(context, messenger, "session", sessionAlias)
        registerStore(context, messenger, "bili", "xingchen.bili.v1")
        registerStore(context, messenger, "douyin", "xingchen.douyin.v1")
    }

    private fun registerStore(context: Context, messenger: BinaryMessenger, name: String, alias: String) {
        val file = AtomicFile(File(context.noBackupFilesDir, "$name.v1"))
        MethodChannel(messenger, "xingchen/$name", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "read" -> result.success(if (file.baseFile.exists()) read(file, alias) else null)
                    "write" -> {
                        write(file, alias, call.arguments as String)
                        result.success(null)
                    }
                    "clear" -> {
                        clearAndVerify(file.baseFile, store(), alias)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("SESSION_STORAGE", "Session storage unavailable", null)
            }
        }
    }

    private fun store() = KeyStore.getInstance(provider).apply { load(null) }

    private fun read(file: AtomicFile, alias: String): String {
        val bytes = file.readFully()
        val key = store().getKey(alias, null) as SecretKey
        val cipher = Cipher.getInstance(algorithm)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, 12))
        return String(cipher.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8)
    }

    private fun write(file: AtomicFile, alias: String, data: String) {
        val key = store().getKey(alias, null) as? SecretKey ?: run {
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, provider)
            generator.init(KeyGenParameterSpec.Builder(alias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setKeySize(256).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generator.generateKey()
        }
        val cipher = Cipher.getInstance(algorithm)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        require(cipher.iv.size == 12)
        val encrypted = cipher.doFinal(data.toByteArray(Charsets.UTF_8))
        val stream = file.startWrite()
        try {
            stream.write(cipher.iv)
            stream.write(encrypted)
            file.finishWrite(stream)
        } catch (e: Exception) {
            file.failWrite(stream)
            throw e
        }
    }
}

/** Delete both halves of a vault entry and fail closed if either one remains. */
internal fun clearAndVerify(file: File, keyStore: KeyStore, alias: String) {
    file.delete()
    keyStore.deleteEntry(alias)
    check(!file.exists()) { "Session vault file was not deleted" }
    check(!keyStore.containsAlias(alias)) { "Session vault key was not deleted" }
}
