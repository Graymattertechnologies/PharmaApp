import 'package:flutter/material.dart';

import '../core/offline/offline_sync.dart';
import '../core/theme/brand_colors.dart';
import '../widgets/app_shell.dart';
import '../widgets/offline_banner.dart';
import '../l10n/catalog.dart';

/// Sync status: whether the app can reach the server, what is waiting to be
/// sent, and anything the server refused. Opened from the cloud icon.
class SyncStatusScreen extends StatelessWidget {
  const SyncStatusScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final sync = OfflineSync.instance;
    return AppShell(
      selectedTab: AppTab.none,
      showBack: true,
      showSyncButton: false,
      body: AnimatedBuilder(
        animation: sync,
        builder: (context, _) => RefreshIndicator(
          onRefresh: sync.syncNow,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _StatusCard(sync: sync),
              const SizedBox(height: 16),
              SizedBox(
                height: 48,
                child: FilledButton.icon(
                  key: const Key('sync_now'),
                  onPressed: sync.isSyncing ? null : sync.syncNow,
                  icon: sync.isSyncing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.sync_rounded),
                  label: Text(tx(sync.isSyncing ? 'Syncing…' : 'Sync now')),
                  style: FilledButton.styleFrom(backgroundColor: BrandColors.header),
                ),
              ),
              const SizedBox(height: 16),
              _OfflineDataCard(sync: sync),
              const SizedBox(height: 24),
              _Section(
                title: tx('Waiting to sync (${sync.pendingCount})'),
                empty: 'Nothing waiting. Everything you did has reached the server.',
                children: [
                  for (final action in sync.pending)
                    _ActionTile(action: action, icon: Icons.schedule_rounded, color: BrandColors.warning),
                ],
              ),
              if (sync.failed.isNotEmpty) ...[
                const SizedBox(height: 24),
                _Section(
                  title: tx('Could not sync (${sync.failed.length})'),
                  empty: '',
                  children: [
                    for (final action in sync.failed)
                      _ActionTile(
                        action: action,
                        icon: Icons.error_outline_rounded,
                        color: BrandColors.danger,
                        actions: [
                          TextButton(
                            onPressed: () => sync.retryFailed(action),
                            child: Text(tx('Retry')),
                          ),
                          TextButton(
                            onPressed: () => _confirmDiscard(context, sync, action),
                            style: TextButton.styleFrom(foregroundColor: BrandColors.danger),
                            child: Text(tx('Discard')),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 24),
              const _HowItWorks(),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDiscard(BuildContext context, OfflineSync sync, PendingAction action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tx('Discard this action?')),
        content: Text(tx('${action.label} will not be saved on the server.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tx('Keep'))),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: BrandColors.danger),
            child: Text(tx('Discard')),
          ),
        ],
      ),
    );
    if (ok == true) await sync.discard(action);
  }
}

String _ago(DateTime? time) {
  if (time == null) return 'never';
  final diff = DateTime.now().difference(time);
  if (diff.inSeconds < 45) return 'just now';
  if (diff.inMinutes < 60) return tx('${diff.inMinutes} min ago');
  if (diff.inHours < 24) return tx('${diff.inHours} h ago');
  return '${time.day}/${time.month}/${time.year}';
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.sync});

  final OfflineSync sync;

  @override
  Widget build(BuildContext context) {
    final online = sync.isOnline;
    final waiting = sync.pendingCount;
    final color = !online
        ? BrandColors.warning
        : waiting > 0
            ? BrandColors.info
            : BrandColors.success;
    final title = !online
        ? "You're offline"
        : waiting > 0
            ? tx('Online · $waiting waiting')
            : 'Online · All synced';
    final subtitle = !online
        ? 'Keep working. Bills and stock changes are saved on this device and '
            'sent automatically when the connection is back.'
        : tx('Last synced ${_ago(sync.lastSyncedAt)}.');
    return Card(
      key: const Key('sync_status_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: color.withValues(alpha: 0.10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: color.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(
              !online
                  ? Icons.cloud_off_rounded
                  : waiting > 0
                      ? Icons.cloud_upload_outlined
                      : Icons.cloud_done_rounded,
              size: 36,
              color: color,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tx(title), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: color)),
                  const SizedBox(height: 4),
                  Text(tx(subtitle), style: const TextStyle(color: BrandColors.body)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.empty, required this.children});

  final String title;
  final String empty;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tx(title), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (children.isEmpty)
          Text(tx(empty), style: const TextStyle(color: BrandColors.muted))
        else
          ...children,
      ],
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({required this.action, required this.icon, required this.color, this.actions = const []});

  final PendingAction action;
  final IconData icon;
  final Color color;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final time = TimeOfDay.fromDateTime(action.createdAt).format(context);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: BrandColors.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tx(action.label), style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                    tx(action.error == null ? tx('Saved at $time') : tx('${action.error} · saved at $time')),
                    style: TextStyle(fontSize: 12, color: action.error == null ? BrandColors.muted : BrandColors.danger),
                  ),
                ],
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  @override
  Widget build(BuildContext context) {
    return const Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: BrandColors.surfaceMuted,
      child: Padding(
        padding: EdgeInsets.all(14),
        child: Text(
          'When the connection drops, the app keeps showing the last data it '
          'loaded and saves your bills, stock changes, customers and payments '
          'on this device. As soon as the server can be reached again they are '
          'sent in the order you made them. If the server refuses one (for '
          'example, not enough stock left) it stays here so you can retry or '
          'discard it.',
          style: TextStyle(color: BrandColors.body),
        ),
      ),
    );
  }
}

/// What is saved on this device for offline use, and a button to refresh it.
class _OfflineDataCard extends StatelessWidget {
  const _OfflineDataCard({required this.sync});

  final OfflineSync sync;

  @override
  Widget build(BuildContext context) {
    final at = sync.offlineDataAt;
    final text = at == null
        ? tx('Shop data is not downloaded on this device yet. It downloads by itself while you are online.')
        : tx('Shop data was saved on this device at ${OfflineBanner.timeLabel(at)}: stock, batches, suppliers, orders and the screens you opened.');
    return Card(
      key: const Key('offline_data_card'),
      elevation: 0,
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.download_for_offline_outlined, color: BrandColors.header),
                const SizedBox(width: 8),
                Text(tx('Offline data'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              ],
            ),
            const SizedBox(height: 8),
            Text(text, style: const TextStyle(height: 1.35)),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const Key('offline_download_now'),
              onPressed: sync.isDownloading || !sync.isOnline
                  ? null
                  : () => sync.downloadForOffline(quiet: false),
              icon: sync.isDownloading
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.download_rounded),
              label: Text(tx(sync.isDownloading ? 'Downloading…' : 'Download now')),
            ),
          ],
        ),
      ),
    );
  }
}
