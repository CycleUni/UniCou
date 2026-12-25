package com.cycleuni.unicou

import android.app.LocaleManager
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.os.LocaleList
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {
    private var examProtection: ExamProtection? = null
    private var playUpdates: PlayUpdates? = null
    private var passkeySignIn: PasskeySignIn? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        nameChineseScript()
    }

    /**
     * Android 13+: an App language kept as `zh-TW`, without its script, is not recognised by the system's language list: it shows
     * as an extra "中文（台灣）" with nothing ticked. Kept as `zh-Hant-TW` it is the list's own "繁體中文（台灣）".
     */
    private fun nameChineseScript() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val manager = getSystemService(LocaleManager::class.java) ?: return
        val kept = manager.applicationLocales
        val named = Array(kept.size()) { i ->
            val locale = kept[i]
            if (locale.language == "zh" && locale.script.isEmpty() && locale.country == "TW") {
                Locale.Builder().setLocale(locale).setScript("Hant").build()
            } else {
                locale
            }
        }
        val fixed = LocaleList(*named)
        if (fixed != kept) manager.applicationLocales = fixed
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Exam papers: FLAG_SECURE and split screen / screenshot / recording reports (SDD §22.68).
        examProtection = ExamProtection(this, flutterEngine.dartExecutor.binaryMessenger)
        // Google Play in-app updates (SDD §22.79).
        playUpdates = PlayUpdates(this, flutterEngine.dartExecutor.binaryMessenger)
        passkeySignIn = PasskeySignIn(this, flutterEngine.dartExecutor.binaryMessenger)
        // The projector pages keep the screen on while they are open (lib/shared/projector).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.cycleuni.unicou/projector")
            .setMethodCallHandler { call, result ->
                if (call.method == "keepAwake") {
                    if (call.arguments == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        // Lock-screen "question open" pilot (lib/core/lock_screen/lock_screen_platform.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.cycleuni.unicou/question_live")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "supported" -> result.success(QuestionLiveUpdate.supported)
                    "show" -> result.success(QuestionLiveUpdate.show(this, call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()))
                    "end" -> {
                        (call.argument<String>("activity_id"))?.let { QuestionLiveUpdate.end(this, it) }
                        result.success(null)
                    }
                    "endAllExcept" -> {
                        QuestionLiveUpdate.endAllExcept(this, call.argument<List<String>>("keep") ?: emptyList())
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // API 26+; on Android 7.x only the state when protection turns on is reported.
    override fun onMultiWindowModeChanged(isInMultiWindowMode: Boolean, newConfig: Configuration) {
        super.onMultiWindowModeChanged(isInMultiWindowMode, newConfig)
        examProtection?.onMultiWindowModeChanged(isInMultiWindowMode)
    }

    override fun onDestroy() {
        examProtection?.dispose()
        examProtection = null
        playUpdates?.dispose()
        playUpdates = null
        passkeySignIn?.cancel()
        passkeySignIn = null
        super.onDestroy()
    }
}
