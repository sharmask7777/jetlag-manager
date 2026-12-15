package com.jetlagmanager.jetlag_platform_plugin

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.engine.plugins.FlutterPlugin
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
 * Registers the jetlag_manager channels on EVERY Flutter engine this
 * plugin attaches to — the main engine and workmanager background engines
 * alike (registration flows through GeneratedPluginRegistrant, which is
 * what makes the 12 h DB top-up able to open the encrypted DB at all).
 *
 * - clock: monotonic uptime + boot-session token for the NFR-05 guard.
 * - db_key: AndroidKeyStore-wrapped SQLCipher passphrase custody (NFR-06).
 * - notification_settings: opens this app's system notification settings
 *   (permission-denied banner remediation).
 */
class JetlagPlatformPlugin : FlutterPlugin {
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        ClockHandler(binding.applicationContext, binding.binaryMessenger)
        DbKeyHandler(binding.applicationContext, binding.binaryMessenger)
        NotificationSettingsHandler(binding.applicationContext, binding.binaryMessenger)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // MethodChannel handlers are released with the engine; nothing to do.
    }
}

/**
 * `jetlag_manager/clock`: `getMonotonic` → `{uptimeMs, bootSessionId}`.
 * uptimeMs is [SystemClock.elapsedRealtime] (includes deep sleep, resets
 * at reboot); bootSessionId is the `boot_count` global (API 28+, stable
 * within a boot, increments per boot) with a per-process token fallback.
 */
private class ClockHandler(context: Context, binaryMessenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
    private val appContext = context.applicationContext

    init {
        MethodChannel(binaryMessenger, CHANNEL_NAME).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getMonotonic" -> {
                result.success(
                    mapOf(
                        "uptimeMs" to SystemClock.elapsedRealtime(),
                        "bootSessionId" to bootSessionId(),
                    ))
            }
            else -> result.notImplemented()
        }
    }

    private fun bootSessionId(): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            // Literal key avoids NewApi lint against minSdk < 28.
            val bootCount = Settings.Global.getInt(
                appContext.contentResolver, "boot_count", 0)
            if (bootCount > 0) {
                return "boot-$bootCount"
            }
        }
        return processToken
    }

    companion object {
        const val CHANNEL_NAME = "jetlag_manager/clock"

        @Volatile private var processTokenInstance: String? = null

        /** Stable for this process's lifetime; changes across restarts. */
        private val processToken: String
            get() = processTokenInstance ?: synchronized(this) {
                processTokenInstance
                    ?: "session-${SystemClock.elapsedRealtime()}-${System.nanoTime()}"
                        .also { processTokenInstance = it }
            }
    }
}

/**
 * `jetlag_manager/db_key`: `getDatabaseKey` → hex SQLCipher passphrase.
 * The passphrase is generated once (32 random bytes), AES-GCM-wrapped
 * under an AndroidKeyStore key, and only the wrapped blob rests in
 * SharedPreferences. The wrap is persisted with `commit()` (synchronous):
 * with `apply()` a process death before the async write lands would lose
 * the wrapped key forever and brick the encrypted DB.
 */
private class DbKeyHandler(context: Context, binaryMessenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
    private val appContext = context.applicationContext

    init {
        MethodChannel(binaryMessenger, CHANNEL_NAME).setMethodCallHandler(this)
    }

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
        val persisted = prefs.edit()
            .putString(KEY_WRAPPED, Base64.encodeToString(encrypted, Base64.DEFAULT))
            .commit()
        check(persisted) { "failed to persist wrapped DB key" }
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

/**
 * `jetlag_manager/notification_settings`: `openNotificationSettings` →
 * starts `Settings.ACTION_APP_NOTIFICATION_SETTINGS` for this app's
 * package. Started from the application context (the plugin is not
 * activity-aware), hence FLAG_ACTIVITY_NEW_TASK; on Android 13+ the
 * system sheet already offers the same destination, but the intent
 * keeps older releases on the same remediation path.
 */
private class NotificationSettingsHandler(context: Context, binaryMessenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
    private val appContext = context.applicationContext

    init {
        MethodChannel(binaryMessenger, CHANNEL_NAME).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "openNotificationSettings" -> {
                try {
                    val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, appContext.packageName)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    appContext.startActivity(intent)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("OPEN_NOTIFICATION_SETTINGS_ERROR", e.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        const val CHANNEL_NAME = "jetlag_manager/notification_settings"
    }
}
