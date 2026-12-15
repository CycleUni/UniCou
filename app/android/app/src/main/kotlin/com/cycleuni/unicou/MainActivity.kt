package com.cycleuni.unicou

import android.content.res.Configuration
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var examProtection: ExamProtection? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Exam papers: FLAG_SECURE and split screen / screenshot / recording reports (SDD §22.60).
        examProtection = ExamProtection(this, flutterEngine.dartExecutor.binaryMessenger)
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
    }

    // API 26+; on Android 7.x only the state when protection turns on is reported.
    override fun onMultiWindowModeChanged(isInMultiWindowMode: Boolean, newConfig: Configuration) {
        super.onMultiWindowModeChanged(isInMultiWindowMode, newConfig)
        examProtection?.onMultiWindowModeChanged(isInMultiWindowMode)
    }

    override fun onDestroy() {
        examProtection?.dispose()
        examProtection = null
        super.onDestroy()
    }
}
