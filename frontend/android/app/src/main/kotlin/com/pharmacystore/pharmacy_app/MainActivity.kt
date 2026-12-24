package com.pharmacystore.pharmacy_app

import android.media.RingtoneManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    // The phone's own notification sound, at its notification volume.
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pharmacy_app/alerts")
      .setMethodCallHandler { call, result ->
        if (call.method == "playSound") {
          val sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
          RingtoneManager.getRingtone(applicationContext, sound)?.play()
          result.success(null)
        } else {
          result.notImplemented()
        }
      }
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pharmacy_app/reminder_queue")
      .setMethodCallHandler { call, result ->
        val preferences = getSharedPreferences("reminder_queue", MODE_PRIVATE)
        when (call.method) {
          "save" -> {
            preferences.edit().putString("queue", call.arguments as String).apply()
            result.success(null)
          }
          "load" -> result.success(preferences.getString("queue", null))
          "clear" -> {
            preferences.edit().remove("queue").apply()
            result.success(null)
          }
          "saveSettings" -> {
            preferences.edit().putString("settings", call.arguments as String).apply()
            result.success(null)
          }
          "loadSettings" -> result.success(preferences.getString("settings", null))
          else -> result.notImplemented()
        }
      }
  }
}
