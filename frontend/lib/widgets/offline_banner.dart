import 'package:flutter/material.dart';

import '../api_session.dart';
import '../core/offline/offline_sync.dart';
import '../l10n/catalog.dart';
import 'shop_in_use.dart' show appNavigatorKey;

/// A slim bar above every screen while the server cannot be reached: what
/// the screens are showing (data saved on this device, and from when) and
/// how many actions are waiting to sync. Tapping it opens Sync status.
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key, required this.child, this.sync});

  final Widget child;

  /// For tests; the app's own sync otherwise.
  final OfflineSync? sync;

  static String timeLabel(DateTime at) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final clock = '${two(at.hour)}:${two(at.minute)}';
    final sameDay = at.year == now.year && at.month == now.month && at.day == now.day;
    return sameDay ? clock : '${at.day}/${at.month} $clock';
  }

  /// The bar's text, or null when it is hidden.
  static String? message(OfflineSync sync) {
    if (sync.isOnline || !ApiSession.isSignedIn) return null;
    final waiting = sync.pendingCount;
    final saved = sync.offlineDataAt;
    final data = saved == null
        ? tx('Offline. Showing data saved on this device.')
        : tx('Offline. Showing data saved at {}.'.replaceFirst('{}', timeLabel(saved)));
    if (waiting == 0) return data;
    return '$data ${tx(waiting == 1 ? '1 action waiting to sync.' : '{} actions waiting to sync.'.replaceFirst('{}', '$waiting'))}';
  }

  @override
  Widget build(BuildContext context) {
    final s = sync ?? OfflineSync.instance;
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final text = message(s);
        if (text == null) return child;
        return Column(
          children: [
            Material(
              key: const Key('offline_banner'),
              color: const Color(0xFF92400E),
              child: SafeArea(
                bottom: false,
                child: InkWell(
                  onTap: () => appNavigatorKey.currentState?.pushNamed('/offline-sync'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      children: [
                        const Icon(Icons.cloud_off_rounded, color: Colors.white, size: 16),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            text,
                            style: const TextStyle(color: Colors.white, fontSize: 12.5, height: 1.25),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: MediaQuery.removePadding(context: context, removeTop: true, child: child),
            ),
          ],
        );
      },
    );
  }
}
