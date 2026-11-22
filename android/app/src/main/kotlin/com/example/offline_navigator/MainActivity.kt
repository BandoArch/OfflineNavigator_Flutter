package com.example.offline_navigator

import android.os.StatFs
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "offline_navigator/storage")
            .setMethodCallHandler { call, result ->
                if (call.method == "freeBytes") {
                    try {
                        result.success(StatFs(filesDir.absolutePath).availableBytes)
                    } catch (_: Exception) {
                        result.success(null) // advisory: actual writes can still fail
                    }
                } else {
                    result.notImplemented()
                }
            }
    }
}
