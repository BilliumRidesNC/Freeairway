package com.billium.freeairway

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "freeairway/storage")
            .setMethodCallHandler { call, result ->
                if (call.method == "availableBytes") {
                    // Same private data volume as getApplicationSupportDirectory().
                    result.success(filesDir.usableSpace)
                } else {
                    result.notImplemented()
                }
            }
    }
}
