package com.hpace.tdtime

import android.content.Context
import android.telephony.TelephonyManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.hpace.tdtime/device",
        ).setMethodCallHandler { call, result ->
            if (call.method == "carrierName") {
                try {
                    val tm =
                        getSystemService(Context.TELEPHONY_SERVICE) as TelephonyManager
                    result.success(tm.networkOperatorName ?: "")
                } catch (e: Exception) {
                    result.success("")
                }
            } else {
                result.notImplemented()
            }
        }
    }
}
