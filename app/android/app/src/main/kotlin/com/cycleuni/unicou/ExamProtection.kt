package com.cycleuni.unicou

import android.app.Activity
import android.os.Build
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.function.Consumer

/**
 * SDD §22.68: native protections while an exam paper can be answered (lib/features/exam/exam_native_protection.dart).
 * FLAG_SECURE keeps the paper out of screenshots, recordings, casting and the Recents thumbnail; split screen,
 * screenshots (Android 14+) and screen recording (Android 15+) are reported to Dart as "multi_window",
 * "screenshot" and "recording". Record only: nothing here blocks the student beyond FLAG_SECURE.
 */
class ExamProtection(private val activity: Activity, messenger: BinaryMessenger) {
    private var active = false
    private var sink: EventChannel.EventSink? = null

    private val screenCapture: Any? =
        if (Build.VERSION.SDK_INT >= 34) Activity.ScreenCaptureCallback { emit("screenshot") } else null

    private val screenRecording: Consumer<Int>? =
        if (Build.VERSION.SDK_INT >= 35) {
            Consumer { state -> if (state == WindowManager.SCREEN_RECORDING_STATE_VISIBLE) emit("recording") }
        } else {
            null
        }

    init {
        MethodChannel(messenger, "com.cycleuni.unicou/exam_protection").setMethodCallHandler { call, result ->
            if (call.method == "setActive") {
                result.success(setActive(call.arguments == true))
            } else {
                result.notImplemented()
            }
        }
        EventChannel(messenger, "com.cycleuni.unicou/exam_protection/events").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    sink = events
                }

                override fun onCancel(arguments: Any?) {
                    sink = null
                }
            },
        )
    }

    /** Called on the UI thread (method calls arrive there). Returns the state it starts in when turned on. */
    private fun setActive(on: Boolean): Map<String, Boolean>? {
        if (on == active) return null
        active = on
        if (on) {
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            return state(register())
        }
        activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        unregister()
        return null
    }

    private fun state(recording: Boolean) = mapOf(
        "multi_window" to activity.isInMultiWindowMode,
        "recording" to recording,
    )

    /** Registers the capture callbacks; true when a recording already shows this app. */
    private fun register(): Boolean {
        if (Build.VERSION.SDK_INT >= 34) {
            activity.registerScreenCaptureCallback(activity.mainExecutor, screenCapture as Activity.ScreenCaptureCallback)
        }
        if (Build.VERSION.SDK_INT >= 35) {
            val initial = activity.windowManager.addScreenRecordingCallback(activity.mainExecutor, screenRecording!!)
            return initial == WindowManager.SCREEN_RECORDING_STATE_VISIBLE
        }
        return false
    }

    private fun unregister() {
        if (Build.VERSION.SDK_INT >= 34) {
            activity.unregisterScreenCaptureCallback(screenCapture as Activity.ScreenCaptureCallback)
        }
        if (Build.VERSION.SDK_INT >= 35) activity.windowManager.removeScreenRecordingCallback(screenRecording!!)
    }

    /** From MainActivity.onMultiWindowModeChanged: entering split screen / freeform while active. */
    fun onMultiWindowModeChanged(inMultiWindow: Boolean) {
        if (inMultiWindow) emit("multi_window")
    }

    /** The activity is gone (configuration changes are handled by the activity, so this is the end). */
    fun dispose() {
        if (active) unregister()
        active = false
        sink = null
    }

    private fun emit(kind: String) {
        if (active) sink?.success(kind)
    }
}
