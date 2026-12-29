package com.example.reelshelf

// Diagnostics for the crash log screen (lib/services/crash_log.dart).
//
// Two small jobs over one MethodChannel called "reelshelf/diag":
//   "device"      -> a readable phone description, for example "Xiaomi Redmi 12 (Android 13)".
//   "exitReasons" -> why the app's recent processes ended. Android itself keeps this list, so it also
//                    catches crashes that kill the app instantly (native crashes cannot be caught by Dart or Kotlin).

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

object DiagBridge {
    private const val CHANNEL = "reelshelf/diag"

    /** Connects the channel. Called from MainActivity when the Flutter engine is ready. */
    fun register(messenger: BinaryMessenger, context: Context) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "device" -> result.success("${Build.MANUFACTURER} ${Build.MODEL} (Android ${Build.VERSION.RELEASE})")
                    "exitReasons" -> result.success(exitReasons(context))
                    else -> result.notImplemented()
                }
            } catch (e: Throwable) {
                // Diagnostics must never crash the app they are diagnosing.
                result.error("diag", e.message ?: e.toString(), null)
            }
        }
    }

    // The recent process endings that were crashes or freezes (not normal swipes away or low memory).
    private fun exitReasons(context: Context): List<Map<String, Any>> {
        val out = ArrayList<Map<String, Any>>()
        // The exit history exists from Android 11 (API 30).
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return out
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        for (info in am.getHistoricalProcessExitReasons(null, 0, 8)) {
            val kind = when (info.reason) {
                ApplicationExitInfo_CRASH -> "Java crash"
                ApplicationExitInfo_CRASH_NATIVE -> "Native crash"
                ApplicationExitInfo_ANR -> "App not responding"
                else -> continue
            }
            out.add(
                mapOf(
                    "timestamp" to info.timestamp,
                    "kind" to kind,
                    "description" to (info.description ?: ""),
                    "status" to info.status,
                    "trace" to traceText(info),
                )
            )
        }
        return out
    }

    // Android's reason codes, copied here so this file also compiles against older SDK headers.
    private const val ApplicationExitInfo_CRASH = 4
    private const val ApplicationExitInfo_CRASH_NATIVE = 5
    private const val ApplicationExitInfo_ANR = 6

    // A native crash comes with a "tombstone". On newer Android it is a binary format, so the readable parts
    // (library names, function names, file paths) are pulled out as plain text lines. Capped to stay small.
    @androidx.annotation.RequiresApi(Build.VERSION_CODES.R)
    private fun traceText(info: android.app.ApplicationExitInfo): String {
        return try {
            val bytes = info.traceInputStream?.use { it.readBytes() } ?: return ""
            val sb = StringBuilder()
            val run = StringBuilder()
            for (b in bytes) {
                val c = b.toInt() and 0xFF
                if (c in 0x20..0x7E) {
                    run.append(c.toChar())
                } else {
                    if (run.length >= 6) sb.append(run).append('\n')
                    run.setLength(0)
                }
                if (sb.length > 6000) break
            }
            if (run.length >= 6) sb.append(run)
            sb.toString().take(6000)
        } catch (_: Throwable) {
            ""
        }
    }
}
