package top.syncwe.sw_app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Only the app can use this non-exportable key. Bind each ciphertext to its profile and provider. */
class LocalAccountVault(context: Context) : MethodChannel.MethodCallHandler {
    private val storage = context.getSharedPreferences("xc_accounts_v1", Context.MODE_PRIVATE)
    private val alias = "xc_local_accounts_v1"

    private fun secret(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(spec) }.generateKey()
    }

    @Synchronized
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            val scope = requireNotNull(call.argument<String>("scope"))
            require(scope.isNotBlank() && scope.length <= 4096)
            val aad = MessageDigest.getInstance("SHA-256").digest(scope.toByteArray())
            val id = Base64.encodeToString(aad, Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            when (call.method) {
                "read" -> {
                    val value = storage.getString(id, null)
                    if (value == null) { result.success(""); return }
                    val raw = Base64.decode(value, Base64.NO_WRAP)
                    require(raw.size >= 28)
                    cipher.init(Cipher.DECRYPT_MODE, secret(), GCMParameterSpec(128, raw, 0, 12))
                    cipher.updateAAD(aad)
                    result.success(String(cipher.doFinal(raw, 12, raw.size - 12), Charsets.UTF_8))
                }
                "write" -> {
                    val value = requireNotNull(call.argument<String>("value"))
                    require(value.length <= 16384)
                    val edit = storage.edit()
                    if (value.isEmpty()) edit.remove(id) else {
                        cipher.init(Cipher.ENCRYPT_MODE, secret())
                        require(cipher.iv.size == 12)
                        cipher.updateAAD(aad)
                        edit.putString(id, Base64.encodeToString(cipher.iv + cipher.doFinal(value.toByteArray()), Base64.NO_WRAP))
                    }
                    check(edit.commit())
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) { result.error("VAULT_UNAVAILABLE", "Local account unavailable", null) }
    }
}
