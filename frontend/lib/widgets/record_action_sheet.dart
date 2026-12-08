import 'package:flutter/material.dart';

import '../features/camera/screens/camera_capture_screen.dart';
import '../modules/purchase_invoice_scanning/module.dart';

/// The centre ＋ button: one place to record anything that changes stock or
/// money. Replaces the old floating "New Bill" bar and the Scan tab.
class RecordActionSheet extends StatelessWidget {
  const RecordActionSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const RecordActionSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    void go(Widget Function() page) {
      final navigator = Navigator.of(context);
      navigator.pop();
      navigator.push(MaterialPageRoute<void>(builder: (_) => page()));
    }

    void goNamed(String route) {
      final navigator = Navigator.of(context);
      navigator.pop();
      navigator.pushNamed(route);
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Record something',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            const Text(
              'What happened at the counter?',
              style: TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 16),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.15,
              children: [
                _ActionTile(
                  key: const Key('record_new_bill'),
                  icon: Icons.receipt_rounded,
                  title: 'New bill',
                  subtitle: 'Sell to a customer',
                  color: const Color(0xFF0B4F3A),
                  onTap: () => goNamed('/new-bill'),
                ),
                _ActionTile(
                  key: const Key('record_scan_supplier_bill'),
                  icon: Icons.document_scanner_outlined,
                  title: 'Scan supplier bill',
                  subtitle: 'Stock in',
                  color: const Color(0xFF1D4ED8),
                  onTap: () => go(() => const PurchaseInvoiceScanningScreen()),
                ),
                _ActionTile(
                  key: const Key('record_scan_sales_register'),
                  icon: Icons.point_of_sale_rounded,
                  title: 'Scan sales register',
                  subtitle: 'Stock out',
                  color: const Color(0xFFB45309),
                  onTap: () => go(
                    () => const CameraCaptureScreen(
                      scanType: DocumentScanType.salesReport,
                    ),
                  ),
                ),
                _ActionTile(
                  key: const Key('record_adjust_stock'),
                  icon: Icons.edit_note_rounded,
                  title: 'Add or adjust stock',
                  subtitle: 'Enter it by hand',
                  color: const Color(0xFF6D28D9),
                  onTap: () => goNamed('/scan'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: 0.08),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: color.withValues(alpha: 0.25)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: color, size: 24),
              ),
              const Spacer(),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
