package com.jetlagmanager.jetlag_manager

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * `jetlag_manager/db_key` — NFR-06 database key custody on Android.
 *
 * `getDatabaseKey` returns the per-install random SQLCipher passphrase
 * (32 random bytes, hex-encoded) that Dart applies via `PRAGMA key` at DB
 * open. The passphrase itself is never stored in the clear: it is
 * AES-GCM-encrypted under an AndroidKeyStore key (alias
 * `jetlag_manager_db_key`) and only the wrapped blob (IV || ciphertext,
 * Base64) rests in SharedPreferences. Each call unwraps in memory, so key
 * material exists in the app process only while the DB opens.
 */
class DbKeyChannel(context: Context, binaryMessenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
  private val appContext = context.applicationContext

  private val channel = MethodChannel(binaryMessenger, CHANNEL_NAME)
      .also { it.setMethodCallHandler(this) }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "getDatabaseKey" -> {
        try {
          result.success(getOrCreateDatabaseKeyHex())
        } catch (e: Exception) {
          result.error("DB_KEY_ERROR", e.message, null)
        }
      }
      else -> result.notImplemented()
    }
  }

  private fun getOrCreateDatabaseKeyHex(): String {
    val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    val wrapped = prefs.getString(KEY_WRAPPED, null)
    if (wrapped != null) {
      return decrypt(Base64.decode(wrapped, Base64.DEFAULT)).toHex()
    }
    val keyBytes = ByteArray(KEY_BYTES).also { SecureRandom().nextBytes(it) }
    val encrypted = encrypt(keyBytes)
    prefs.edit()
        .putString(KEY_WRAPPED, Base64.encodeToString(encrypted, Base64.DEFAULT))
        .apply()
    return keyBytes.toHex()
  }

  private fun encrypt(plaintext: ByteArray): ByteArray {
    val cipher = Cipher.getInstance(TRANSFORMATION)
    cipher.init(Cipher.ENCRYPT_MODE, keystoreKey())
    // GCM generates a random IV per encryption; prepend it to the blob.
    return cipher.iv + cipher.doFinal(plaintext)
  }

  private fun decrypt(blob: ByteArray): ByteArray {
    val cipher = Cipher.getInstance(TRANSFORMATION)
    cipher.init(Cipher.DECRYPT_MODE, keystoreKey(), GCMParameterSpec(128, blob, 0, IV_BYTES))
    return cipher.doFinal(blob, IV_BYTES, blob.size - IV_BYTES)
  }

  private fun keystoreKey(): SecretKey {
    val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
    val spec = KeyGenParameterSpec.Builder(
        KEY_ALIAS,
        KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
        .setKeySize(256)
        .setRandomizedEncryptionRequired(true)
        .build()
    return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        .apply { init(spec) }
        .generateKey()
  }

  private fun ByteArray.toHex(): String =
      joinToString("") { "%02x".format(it) }

  companion object {
    const val CHANNEL_NAME = "jetlag_manager/db_key"
    private const val PREFS_NAME = "jetlag_db_key"
    private const val KEY_WRAPPED = "wrapped_database_key"
    private const val KEY_ALIAS = "jetlag_manager_db_key"
    private const val KEY_BYTES = 32
    private const val IV_BYTES = 12
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
  }
}
