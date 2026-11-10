import '../../../reminders/bulk_reminder_planner.dart';
import 'package:flutter/material.dart';
import '../../../api/api_client.dart';
import '../../../reminders/guided_bulk_sender.dart';
import '../../../reminders/bulk_queue.dart';
import '../../../reminders/reminder_helpers.dart';

abstract interface class BulkSender {
  Future<void> start(
    List<RecipientEntry> selected, {
    List<SkippedEntry> skipped = const [],
  });
}

class PlaceholderBulkSender implements BulkSender {
  @override
  Future<void> start(
    List<RecipientEntry> selected, {
    List<SkippedEntry> skipped = const [],
  }) async {}
}

class GuidedBulkSender implements BulkSender {
  GuidedBulkSender({required this.navigator, required this.api, required this.settings});
  final NavigatorState navigator;
  final ApiClient api;
  final ReminderSettings settings;

  @override
  Future<void> start(
    List<RecipientEntry> selected, {
    List<SkippedEntry> skipped = const [],
  }) async {
    await navigator.push<void>(MaterialPageRoute(
      builder: (_) => GuidedSendingScreen(
        entries: selected,
        api: api,
        settings: settings,
        skipped: skipped,
      ),
    ));
  }

  Future<void> resume(BulkQueue queue) async {
    await navigator.push<void>(MaterialPageRoute(
      builder: (_) => GuidedSendingScreen(entries: queue.recipients, api: api,
        settings: settings, restoredQueue: queue),
    ));
  }
}
