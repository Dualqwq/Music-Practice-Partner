package cn.xianyin.xianyin

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal object CredentialCipher {
    private const val storeName = "AndroidKeyStore"
    private const val alias = "cn.xianyin.cloud-credentials.v1"
    private const val nonceSize = 12
    private const val tagBits = 128

    @Synchronized
    private fun wrappingKey(create: Boolean): SecretKey {
        val store = KeyStore.getInstance(storeName).apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create)
        val spec = KeyGenParameterSpec.Builder(alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(256)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, storeName).run {
            init(spec)
            generateKey()
        }
    }

    private fun crypt(provider: String, input: ByteArray, encrypt: Boolean): ByteArray {
        require(provider == "deepseek" || provider == "gemini")
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val purpose = "cn.xianyin.cloud.v1/$provider".toByteArray(Charsets.UTF_8)
        if (encrypt) {
            cipher.init(Cipher.ENCRYPT_MODE, wrappingKey(true))
            cipher.updateAAD(purpose)
            val nonce = cipher.iv
            check(nonce.size == nonceSize)
            return byteArrayOf(1) + nonce + cipher.doFinal(input)
        }
        require(input.size >= 1 + nonceSize + tagBits / 8 && input[0] == 1.toByte())
        cipher.init(Cipher.DECRYPT_MODE, wrappingKey(false),
            GCMParameterSpec(tagBits, input, 1, nonceSize))
        cipher.updateAAD(purpose)
        val offset = 1 + nonceSize
        return cipher.doFinal(input, offset, input.size - offset)
    }

    fun register(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "cn.xianyin/credentials", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            when (call.method) {
                "directory" -> result.success(File(context.noBackupFilesDir, "cloud-credentials").path)
                "seal", "open" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val encrypt = call.method == "seal"
                    try {
                        val output = crypt(requireNotNull(call.argument<String>("provider")),
                            requireNotNull(bytes), encrypt)
                        try { result.success(output) }
                        finally { if (!encrypt) output.fill(0) }
                    } catch (_: Exception) {
                        result.error("credential_store", "系统无法加密或解密此服务的密钥", null)
                    } finally {
                        if (encrypt) bytes?.fill(0)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
