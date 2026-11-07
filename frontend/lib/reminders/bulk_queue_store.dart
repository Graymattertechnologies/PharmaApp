import 'package:flutter/services.dart';

class BulkQueueStore {
  static const _channel = MethodChannel('pharmacy_app/reminder_queue');
  static String? _fallback;

  static Future<void> save(String value) async {
    _fallback = value;
    try { await _channel.invokeMethod<void>('save', value); }
    on MissingPluginException { /* Keep the queue in memory on unsupported platforms. */ }
  }

  static Future<String?> load() async {
    try { return await _channel.invokeMethod<String>('load'); }
    on MissingPluginException { return _fallback; }
  }

  static Future<void> clear() async {
    _fallback = null;
    try { await _channel.invokeMethod<void>('clear'); }
    on MissingPluginException { /* Nothing to clear on unsupported platforms. */ }
  }
}
