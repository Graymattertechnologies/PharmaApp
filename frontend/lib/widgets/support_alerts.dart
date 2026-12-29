import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';

/// Super Admin: how many support tickets a shop is waiting on. The bottom
/// bar's Support tab, the Home card and the "new message" pop-up all read
/// this one number, so they always agree.
abstract final class SupportAlerts {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  /// The action-required item that counts tickets waiting for support.
  static const String ticketKey = 'open_issues';

  /// Tickets waiting for a reply; -1 until the first load.
  static final ValueNotifier<int> needsReply = ValueNotifier<int>(-1);

  /// Loads the signed-in user's pending steps and updates [needsReply].
  /// Returns the steps, or null when they could not be read.
  static Future<List<Map<String, dynamic>>?> refresh() async {
    if (ApiSession.accessToken == null) return null;
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/notifications/action-required'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final items = (data['items'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList(growable: false);
      needsReply.value = ticketCount(items);
      return items;
    } catch (error) {
      debugPrint('Could not read pending steps: $error');
      return null;
    }
  }

  /// Tickets waiting for support, from a list of pending steps.
  static int ticketCount(List<Map<String, dynamic>> items) {
    for (final item in items) {
      if (item['key'] == ticketKey) {
        final count = item['count'];
        return count is int ? count : 1;
      }
    }
    return 0;
  }

  /// Pending steps other than tickets (tickets have their own tab).
  static List<Map<String, dynamic>> withoutTickets(
    List<Map<String, dynamic>> items,
  ) => items.where((item) => item['key'] != ticketKey).toList(growable: false);
}
