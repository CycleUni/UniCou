package com.cycleuni.unicou

import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
}
