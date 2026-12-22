package com.jetlagmanager.jetlag_platform_plugin

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import java.util.concurrent.atomic.AtomicBoolean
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
 * - ticket_ocr: camera capture to a scoped temp cache file + on-device
 *   ML Kit text recognition (photo deleted unconditionally after OCR).
 */
class JetlagPlatformPlugin : FlutterPlugin, ActivityAware {
    private var ticketOcrHandler: TicketOcrHandler? = null
    private var activityBinding: ActivityPluginBinding? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val context = binding.applicationContext
        val messenger = binding.binaryMessenger
        ClockHandler(context, messenger)
        DbKeyHandler(context, messenger)
        NotificationSettingsHandler(context, messenger)
        ticketOcrHandler = TicketOcrHandler(context, messenger)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detachActivity()
        ticketOcrHandler?.dispose()
        ticketOcrHandler = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        attachActivity(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        attachActivity(binding)
    }

    override fun onDetachedFromActivity() {
        detachActivity()
    }

    private fun attachActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        ticketOcrHandler?.onActivityAttached(binding)
    }

    private fun detachActivity() {
        val binding = activityBinding
        ticketOcrHandler?.onActivityDetached(binding)
        activityBinding = null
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

/**
 * `jetlag_manager/ticket_ocr`: `captureAndScanText` → launches the system
 * camera into a single temp JPEG under `cacheDir/ocr_tmp/` exposed only via
 * this app's FileProvider, runs on-device ML Kit text recognition, deletes
 * the temp file unconditionally, and returns
 * `{status: ok, text, lines}` / `{status: cancelled}` / `{status: denied}` /
 * `{status: unavailable, reason}`. Photos are never added to the gallery or
 * persisted beyond the temp cache file.
 */
private class TicketOcrHandler(
    context: Context,
    binaryMessenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler,
    PluginRegistry.ActivityResultListener,
    PluginRegistry.RequestPermissionsResultListener {

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(binaryMessenger, CHANNEL_NAME)
    private var activity: Activity? = null
    private var pendingResult: MethodChannel.Result? = null
    private var pendingCaptureFile: File? = null
    private var active = false

    init {
        channel.setMethodCallHandler(this)
    }

    fun onActivityAttached(binding: ActivityPluginBinding) {
        activity = binding.activity
        binding.addActivityResultListener(this)
        binding.addRequestPermissionsResultListener(this)
    }

    fun onActivityDetached(binding: ActivityPluginBinding?) {
        binding?.removeActivityResultListener(this)
        binding?.removeRequestPermissionsResultListener(this)
        activity = null
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pendingCaptureFile?.delete()
        pendingCaptureFile = null
        deleteStaleTempFiles()
        active = false
        activity = null
        val result = pendingResult
        pendingResult = null
        result?.success(unavailablePayload("Plugin detached"))
    }

    private fun deleteStaleTempFiles() {
        try {
            File(appContext.cacheDir, "ocr_tmp").listFiles()?.forEach { it.delete() }
        } catch (_: Exception) {
            // Best-effort privacy cleanup only; nothing depends on its result.
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            METHOD_CAPTURE -> captureAndScanText(result)
            else -> result.notImplemented()
        }
    }

    private fun captureAndScanText(result: MethodChannel.Result) {
        if (active) {
            result.error("OCR_BUSY", "A ticket scan is already in progress", null)
            return
        }
        active = true
        pendingResult = result

        val currentActivity = activity
        if (currentActivity == null) {
            finishUnavailable("No activity available to launch the camera")
            return
        }
        if (!appContext.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
            finishUnavailable("This device has no camera")
            return
        }
        if (ContextCompat.checkSelfPermission(appContext, Manifest.permission.CAMERA) !=
            PackageManager.PERMISSION_GRANTED) {
            currentActivity.requestPermissions(
                arrayOf(Manifest.permission.CAMERA), REQUEST_CAMERA_PERMISSION)
            return
        }
        launchCameraCapture()
    }

    private fun launchCameraCapture() {
        val currentActivity = activity
        if (currentActivity == null) {
            finishUnavailable("No activity available to launch the camera")
            return
        }
        try {
            val tempDir = File(appContext.cacheDir, "ocr_tmp")
            if (!tempDir.exists() && !tempDir.mkdirs()) {
                finishUnavailable("Could not create temporary photo directory")
                return
            }
            // Clear any leftovers from interrupted earlier scans.
            deleteStaleTempFiles()
            val tempFile = File(tempDir, "ticket_${System.currentTimeMillis()}.jpg")
            val uri = FileProvider.getUriForFile(
                appContext, "${appContext.packageName}.ocr_file_provider", tempFile)
            val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                putExtra(MediaStore.EXTRA_OUTPUT, uri)
                clipData = ClipData.newRawUri("ticket_ocr", uri)
                addFlags(
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                        Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            if (intent.resolveActivity(appContext.packageManager) == null) {
                finishUnavailable("No camera app available")
                return
            }
            pendingCaptureFile = tempFile
            currentActivity.startActivityForResult(intent, REQUEST_CAPTURE_IMAGE)
        } catch (e: Exception) {
            pendingCaptureFile?.delete()
            pendingCaptureFile = null
            finishUnavailable("Could not launch camera: ${e.message ?: "unknown error"}")
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CAPTURE_IMAGE) {
            return false
        }
        val tempFile = pendingCaptureFile
        pendingCaptureFile = null
        if (pendingResult == null) {
            tempFile?.delete()
            return true
        }
        if (resultCode != Activity.RESULT_OK) {
            tempFile?.delete()
            finish(mapOf("status" to "cancelled"))
            return true
        }
        if (tempFile == null || !tempFile.exists() || tempFile.length() == 0L) {
            tempFile?.delete()
            finishUnavailable("No photo was captured")
            return true
        }
        runTextRecognition(tempFile)
        return true
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CAMERA_PERMISSION) {
            return false
        }
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (granted) {
            launchCameraCapture()
        } else {
            finish(mapOf("status" to "denied"))
        }
        return true
    }

    private fun runTextRecognition(file: File) {
        var recognizer: TextRecognizer? = null
        val cleanedUp = AtomicBoolean(false)
        // Idempotent cleanup: deletes the temp JPEG and closes the recognizer
        // at most once, whether the synchronous setup path or the async
        // completion callback wins the race.
        fun cleanup() {
            if (cleanedUp.compareAndSet(false, true)) {
                // Privacy: the captured photo never outlives OCR processing.
                runCatching { file.delete() }
                runCatching { recognizer?.close() }
            }
        }

        try {
            val createdRecognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            recognizer = createdRecognizer
            val uri = FileProvider.getUriForFile(
                appContext, "${appContext.packageName}.ocr_file_provider", file)
            val inputImage = InputImage.fromFilePath(appContext, uri)
            createdRecognizer.process(inputImage)
                .addOnCompleteListener { task ->
                    var payload: Map<String, Any?> = unavailablePayload("Text recognition failed")
                    try {
                        if (task.isSuccessful) {
                            val visionText = task.result
                            val lines = mutableListOf<String>()
                            visionText.textBlocks.forEach { block ->
                                block.lines.forEach { line -> lines.add(line.text) }
                            }
                            payload = mapOf(
                                "status" to "ok",
                                "text" to visionText.text,
                                "lines" to lines,
                            )
                        } else {
                            val message = task.exception?.message ?: "unknown error"
                            payload = unavailablePayload("Text recognition failed: $message")
                        }
                    } catch (e: Exception) {
                        payload = unavailablePayload(
                            "Text recognition failed: ${e.message ?: "unknown error"}")
                    } finally {
                        cleanup()
                        finishOnMain(payload)
                    }
                }
        } catch (e: Exception) {
            // Synchronous failure during ML Kit setup or task registration:
            // still delete the photo, close the recognizer, clear busy state
            // and complete the pending result.
            cleanup()
            finishOnMain(
                unavailablePayload("Text recognition failed: ${e.message ?: "unknown error"}"))
        }
    }

    private fun finishOnMain(payload: Map<String, Any?>) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            finish(payload)
        } else {
            mainHandler.post { finish(payload) }
        }
    }

    private fun finishUnavailable(reason: String) {
        finish(unavailablePayload(reason))
    }

    private fun finish(payload: Map<String, Any?>) {
        val result = pendingResult
        pendingResult = null
        pendingCaptureFile?.delete()
        pendingCaptureFile = null
        active = false
        result?.success(payload)
    }

    private fun unavailablePayload(reason: String): Map<String, Any?> =
        mapOf("status" to "unavailable", "reason" to reason)

    companion object {
        const val CHANNEL_NAME = "jetlag_manager/ticket_ocr"
        private const val METHOD_CAPTURE = "captureAndScanText"
        private const val REQUEST_CAPTURE_IMAGE = 7301
        private const val REQUEST_CAMERA_PERMISSION = 7302
    }
}
