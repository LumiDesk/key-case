package top.talyra42.keycase

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * WebDAV 连接凭据（URL、账号、应用密码）的 Keystore 密文存储。
 *
 * 与生物识别用的 vault key 别名分开：改主密码/恢复备份不会误删连接配置。
 * 加密密钥不可导出；应用私有目录只保存随机 IV 与 GCM 密文。是否在运行时使用
 * 这些凭据仍由 Dart 侧按“已解锁且用户开启自动上传”控制。
 */
object WebDavCredentialStore {
    private const val KEY_ALIAS = "keycase.webdav.credentials.v1"
    private const val PREFS = "keycase.webdav.secure"
    private const val KEY_CIPHERTEXT = "credentials_ciphertext"
    private const val KEY_IV = "credentials_iv"
    private const val AAD = "keycase.webdav.credentials.v1"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val TAG_BITS = 128

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun getOrCreateKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = keyStore.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry
        if (existing != null) return existing.secretKey

        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            "AndroidKeyStore",
        )
        generator.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    fun store(context: Context, payload: String): Boolean {
        return try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
            cipher.updateAAD(AAD.toByteArray(Charsets.UTF_8))
            val ciphertext = cipher.doFinal(payload.toByteArray(Charsets.UTF_8))
            prefs(context).edit()
                .putString(KEY_CIPHERTEXT, Base64.encodeToString(ciphertext, Base64.NO_WRAP))
                .putString(KEY_IV, Base64.encodeToString(cipher.iv, Base64.NO_WRAP))
                .commit()
        } catch (_: Exception) {
            false
        }
    }

    fun read(context: Context): String? {
        return try {
            val prefs = prefs(context)
            val ciphertext = prefs.getString(KEY_CIPHERTEXT, null) ?: return null
            val iv = prefs.getString(KEY_IV, null) ?: return null
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(
                Cipher.DECRYPT_MODE,
                getOrCreateKey(),
                GCMParameterSpec(TAG_BITS, Base64.decode(iv, Base64.NO_WRAP)),
            )
            cipher.updateAAD(AAD.toByteArray(Charsets.UTF_8))
            val plaintext = cipher.doFinal(Base64.decode(ciphertext, Base64.NO_WRAP))
            String(plaintext, Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    fun clear(context: Context): Boolean {
        var storedCleared = false
        try {
            storedCleared = prefs(context).edit()
                .remove(KEY_CIPHERTEXT)
                .remove(KEY_IV)
                .commit()
        } catch (_: Exception) {
            storedCleared = false
        }
        try {
            KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                .deleteEntry(KEY_ALIAS)
        } catch (_: Exception) {
            // 别名可能不存在；只要没有可解密的密文/密钥，结果即已清除。
        }
        return storedCleared
    }
}
