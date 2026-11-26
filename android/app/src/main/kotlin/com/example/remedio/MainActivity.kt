package com.example.remedio

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
	override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
		super.configureFlutterEngine(flutterEngine)
		MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dose_certa/settings")
			.setMethodCallHandler { call, result ->
				val intent = when (call.method) {
					"openNotificationSettings" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
						putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
					}
					"openAlarmSettings" -> Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).apply {
						data = Uri.parse("package:$packageName")
					}
					else -> null
				}
				if (intent == null) {
					result.notImplemented()
				} else {
					startActivity(intent)
					result.success(null)
				}
			}
	}
}
