package com.jetlagmanager.jetlag_manager

import android.content.Context
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * `jetlag_manager/clock` — native monotonic readings for the NFR-05
 * clock-skew guard.
 *
 * `getMonotonic` returns `{uptimeMs, bootSessionId}` where uptimeMs is
 * [SystemClock.elapsedRealtime] (includes deep-sleep time, resets at
 * reboot) and bootSessionId identifies the current boot: the
 * `Settings.Global.BOOT_COUNT` counter on API 28+ (stable within a boot,
 * increments per boot), falling back to a per-process token derived from
 * elapsedRealtime/nanoTime on older releases. The fallback token changes
 * on every process start, so a pre-API-28 processrestart reads as a reset
 * (conservative: tamper detection pauses, no false alarms).
 */
class ClockChannel(context: Context, binaryMessenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
  private val appContext = context.applicationContext

  private val channel = MethodChannel(binaryMessenger, CHANNEL_NAME)
      .also { it.setMethodCallHandler(this) }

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
      val bootCount = Settings.Global.getInt(
          appContext.contentResolver, Settings.Global.BOOT_COUNT, 0)
      if (bootCount > 0) {
        return "boot-$bootCount"
      }
    }
    return processToken
  }

  companion object {
    const val CHANNEL_NAME = "jetlag_manager/clock"

    @Volatile private var processTokenInstance: String? = null

    /** Stable for this process's lifetime; changes across process starts. */
    private val processToken: String
      get() = processTokenInstance ?: synchronized(this) {
        processTokenInstance
            ?: "session-${SystemClock.elapsedRealtime()}-${System.nanoTime()}"
                .also { processTokenInstance = it }
      }
  }
}
