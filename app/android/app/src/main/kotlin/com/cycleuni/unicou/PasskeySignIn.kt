package com.cycleuni.unicou

import android.app.Activity
import android.os.Build
import android.os.CancellationSignal
import android.util.Log
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PublicKeyCredential
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.NoCredentialException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Sign in with a CycleUni passkey (lib/shared/auth/passkey_offer.dart): the system's sheet, shown only when this device
 * has one for cycleuni.com. The site must list this app and the certificate it is signed with in its assetlinks.json
 * (UniAuth, web/site-affiliations.json), or nothing is offered.
 */
class PasskeySignIn(private val activity: Activity, messenger: BinaryMessenger) {
    private var pending: CancellationSignal? = null

    init {
        MethodChannel(messenger, "com.cycleuni.unicou/passkeys").setMethodCallHandler { call, result ->
            when (call.method) {
                "get" -> get(call.arguments as? String, result)
                "cancel" -> {
                    cancel()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun cancel() {
        pending?.cancel()
        pending = null
    }

    private fun get(options: String?, result: MethodChannel.Result) {
        cancel()
        if (options == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            result.success(null)
            return
        }
        val signal = CancellationSignal()
        pending = signal
        // A cancelled request may or may not call back: answer once either way.
        var answered = false
        fun answer(json: String?) {
            if (answered) return
            answered = true
            if (pending === signal) pending = null
            result.success(json)
        }
        signal.setOnCancelListener { activity.runOnUiThread { answer(null) } }
        try {
            CredentialManager.create(activity).getCredentialAsync(
                activity,
                GetCredentialRequest(
                    listOf(GetPublicKeyCredentialOption(options)),
                    preferImmediatelyAvailableCredentials = true,
                ),
                signal,
                activity.mainExecutor,
                object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                    override fun onResult(result: GetCredentialResponse) =
                        answer((result.credential as? PublicKeyCredential)?.authenticationResponseJson)

                    override fun onError(e: GetCredentialException) {
                        if (e !is GetCredentialCancellationException && e !is NoCredentialException) {
                            Log.w("UniCouPasskeys", "passkeys not offered: ${e.type}")
                        }
                        answer(null)
                    }
                },
            )
        } catch (e: IllegalArgumentException) {
            Log.w("UniCouPasskeys", "passkey options refused", e)
            answer(null)
        }
    }
}
