package com.cycleuni.unicou

import android.app.Activity
import com.google.android.play.core.appupdate.AppUpdateInfo
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.InstallStateUpdatedListener
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.InstallStatus
import com.google.android.play.core.install.model.UpdateAvailability
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Google Play in-app updates (lib/core/update/play_updates.dart, SDD §22.79). When to ask is decided in Dart; this only
 * talks to Play. An app that Play did not install answers every call with an error, which Dart reads as "no update".
 */
class PlayUpdates(private val activity: Activity, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "com.cycleuni.unicou/app_update").also { it.setMethodCallHandler(this) }
    private val manager = AppUpdateManagerFactory.create(activity.applicationContext)
    private val listener = InstallStateUpdatedListener { state ->
        if (state.installStatus() == InstallStatus.DOWNLOADED) channel.invokeMethod("downloaded", null)
    }

    init {
        manager.registerListener(listener)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "check" -> withInfo(result) { result.success(describe(it)) }
            "startFlexible" -> start(AppUpdateType.FLEXIBLE, result)
            "startImmediate" -> start(AppUpdateType.IMMEDIATE, result)
            "complete" -> manager.completeUpdate()
                .addOnSuccessListener { result.success(null) }
                .addOnFailureListener { result.error("update", it.message, null) }
            else -> result.notImplemented()
        }
    }

    private fun describe(info: AppUpdateInfo) = mapOf(
        "available" to (info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE),
        // An immediate update that was started and left: Play asks for it to be started again.
        "in_progress" to (info.updateAvailability() == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS),
        "downloaded" to (info.installStatus() == InstallStatus.DOWNLOADED),
        "version_code" to info.availableVersionCode(),
        "flexible" to info.isUpdateTypeAllowed(AppUpdateType.FLEXIBLE),
        "immediate" to info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE),
    )

    /** An AppUpdateInfo starts one flow only, so each start reads a fresh one. True when the user accepted. */
    private fun start(type: Int, result: MethodChannel.Result) = withInfo(result) { info ->
        if (!info.isUpdateTypeAllowed(type)) {
            result.success(false)
            return@withInfo
        }
        manager.startUpdateFlow(info, activity, AppUpdateOptions.defaultOptions(type))
            .addOnSuccessListener { code -> result.success(code == Activity.RESULT_OK) }
            .addOnFailureListener { result.error("update", it.message, null) }
    }

    private fun withInfo(result: MethodChannel.Result, use: (AppUpdateInfo) -> Unit) {
        manager.appUpdateInfo
            .addOnSuccessListener { use(it) }
            .addOnFailureListener { result.error("update", it.message, null) }
    }

    fun dispose() {
        manager.unregisterListener(listener)
        channel.setMethodCallHandler(null)
    }
}
