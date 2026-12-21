import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../l10n/catalog.dart';
import '../l10n/strings.dart';

const Color _green = Color(0xFF0B4F3A);
const Color _greenSoft = Color(0xFFE6F0EB);
const Color _muted = Color(0xFF64748B);
const Color _amber = Color(0xFF92400E);
const Color _amberSoft = Color(0xFFFFF3D6);

/// Shown after a bill is saved: the amount, how it was paid, and what to do
/// next. Done is the main action; the other two sit side by side above it.
class BillSavedDialog extends StatelessWidget {
  const BillSavedDialog({
    super.key,
    required this.bill,
    required this.onViewBill,
    required this.onInvoicePdf,
    this.upiUri,
    this.upiId = '',
  });

  final Map<String, dynamic> bill;
  final VoidCallback onViewBill;
  final VoidCallback onInvoicePdf;

  /// UPI payment link for an online bill; shown as a QR code.
  final String? upiUri;
  final String upiId;

  @override
  Widget build(BuildContext context) {
    final total = (bill['total'] as num?)?.toDouble() ?? 0;
    final due = (bill['dueAmount'] as num?)?.toDouble() ?? 0;
    final invoice = bill['invoiceNumber']?.toString() ?? '';
    final method = tr(bill['paymentMethod'] == 'ONLINE' ? 'online' : 'cash');
    final status = switch (bill['paymentStatus']) {
      'PARTIAL' => 'Part paid',
      'CREDIT' => 'Udhaar',
      _ => 'Paid',
    };
    final settled = due <= 0;
    // Nothing has been received on a full udhaar bill, so no payment mode.
    final statusText = status == 'Udhaar'
        ? tx(status)
        : '${tx(status)} · ${tx(method)}';

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        color: _green,
                        size: 52,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        tx('Bill saved'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (invoice.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            invoice,
                            style: const TextStyle(fontSize: 13, color: _muted),
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '₹${total.toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.w800,
                            color: _green,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: settled ? _greenSoft : _amberSoft,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          statusText,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: settled ? _green : _amber,
                          ),
                        ),
                      ),
                      if (!settled) ...[
                        const SizedBox(height: 8),
                        Text(
                          '${tx('To collect')}: ₹${due.toStringAsFixed(2)}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: _amber,
                          ),
                        ),
                      ],
                      if (upiUri != null) ..._qr(settled ? total : due),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _secondary(
                        key: const Key('new_bill_view'),
                        icon: Icons.receipt_long_outlined,
                        label: 'View bill',
                        onPressed: onViewBill,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _secondary(
                        key: const Key('new_bill_pdf'),
                        icon: Icons.picture_as_pdf_outlined,
                        label: 'Invoice PDF',
                        onPressed: onInvoicePdf,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              FilledButton(
                key: const Key('new_bill_done'),
                onPressed: () => Navigator.of(context).pop(),
                style: FilledButton.styleFrom(
                  backgroundColor: _green,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  tx('Done'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _secondary({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    return OutlinedButton(
      key: key,
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: _green,
        side: const BorderSide(color: _green),
        minimumSize: const Size(0, 64),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 22),
          const SizedBox(height: 4),
          Text(
            tx(label),
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  List<Widget> _qr(double amount) => [
    const SizedBox(height: 14),
    Text(
      tx(tr('scanToPay')),
      textAlign: TextAlign.center,
      style: const TextStyle(fontWeight: FontWeight.w700),
    ),
    Text(
      '₹${amount.toStringAsFixed(2)}',
      style: const TextStyle(
        fontWeight: FontWeight.w800,
        fontSize: 18,
        color: _green,
      ),
    ),
    QrImageView(
      data: upiUri!,
      size: 160,
      backgroundColor: Colors.white,
      eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: _green),
    ),
    Text(
      upiId,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 12, color: _muted),
    ),
  ];
}
