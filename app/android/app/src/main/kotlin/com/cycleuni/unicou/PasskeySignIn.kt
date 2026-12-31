package com.cycleuni.unicou

import android.app.Activity
import android.os.Build
import android.os.CancellationSignal
import android.util.Log
import androidx.credentials.CreateCredentialResponse
import androidx.credentials.CreatePublicKeyCredentialRequest
import androidx.credentials.CreatePublicKeyCredentialResponse
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PublicKeyCredential
import androidx.credentials.exceptions.CreateCredentialCancellationException
import androidx.credentials.exceptions.CreateCredentialException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.NoCredentialException
import androidx.credentials.exceptions.domerrors.InvalidStateError
import androidx.credentials.exceptions.publickeycredential.CreatePublicKeyCredentialDomException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * CycleUni passkeys. `get` / `cancel`: the offer on the sign-in page (lib/shared/auth/passkey_offer.dart), the system's
 * sheet only when this device has one for cycleuni.com, silent otherwise. `create` / `use`: adding one and confirming
 * one's identity (lib/shared/auth/passkeys_native.dart), where a failure is an error: "cancelled", "exists" or
 * "unavailable". The site must list this app and the certificate it is signed with in its assetlinks.json (UniAuth,
 * web/site-affiliations.json), or nothing works here.
 */
class PasskeySignIn(private val activity: Activity, messenger: BinaryMessenger) {
    private var pending: CancellationSignal? = null

    init {
        MethodChannel(messenger, "com.cycleuni.unicou/passkeys").setMethodCallHandler { call, result ->
            when (call.method) {
                "get" -> get(call.arguments as? String, result)
                "available" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
                "create" -> create(call.arguments as? String, result)
                "use" -> use(call.arguments as? String, result)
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

    private fun create(options: String?, result: MethodChannel.Result) {
        if (options == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            result.error("unavailable", null, null)
            return
        }
        try {
            CredentialManager.create(activity).createCredentialAsync(
                activity,
                CreatePublicKeyCredentialRequest(options),
                null,
                activity.mainExecutor,
                object : CredentialManagerCallback<CreateCredentialResponse, CreateCredentialException> {
                    override fun onResult(response: CreateCredentialResponse) {
                        val json = (response as? CreatePublicKeyCredentialResponse)?.registrationResponseJson
                        if (json == null) result.error("unavailable", null, null) else result.success(json)
                    }

                    override fun onError(e: CreateCredentialException) {
                        val exists = (e as? CreatePublicKeyCredentialDomException)?.domError is InvalidStateError
                        if (e !is CreateCredentialCancellationException) Log.w("UniCouPasskeys", "passkey not made: ${e.type}")
                        result.error(
                            when {
                                e is CreateCredentialCancellationException -> "cancelled"
                                exists -> "exists"
                                else -> "unavailable"
                            },
                            null,
                            null,
                        )
                    }
                },
            )
        } catch (e: IllegalArgumentException) {
            Log.w("UniCouPasskeys", "passkey options refused", e)
            result.error("unavailable", null, null)
        }
    }

    private fun use(options: String?, result: MethodChannel.Result) {
        cancel()
        if (options == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            result.error("unavailable", null, null)
            return
        }
        try {
            CredentialManager.create(activity).getCredentialAsync(
                activity,
                GetCredentialRequest(listOf(GetPublicKeyCredentialOption(options))),
                null,
                activity.mainExecutor,
                object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                    override fun onResult(response: GetCredentialResponse) {
                        val json = (response.credential as? PublicKeyCredential)?.authenticationResponseJson
                        if (json == null) result.error("unavailable", null, null) else result.success(json)
                    }

                    override fun onError(e: GetCredentialException) {
                        val cancelled = e is GetCredentialCancellationException
                        if (!cancelled) Log.w("UniCouPasskeys", "passkey not used: ${e.type}")
                        result.error(if (cancelled) "cancelled" else "unavailable", null, null)
                    }
                },
            )
        } catch (e: IllegalArgumentException) {
            Log.w("UniCouPasskeys", "passkey options refused", e)
            result.error("unavailable", null, null)
        }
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
