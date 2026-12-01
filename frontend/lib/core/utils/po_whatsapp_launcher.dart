import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api_session.dart';
import '../../app_config.dart';

enum PoWhatsAppStatus {
  opened,
  invalidPhone,
  failed,
}

@immutable
class PoWhatsAppItem {
  final String productName;
  final int orderedQuantity;
  final String unit;
  final double? unitRateRupees;

  const PoWhatsAppItem({
    required this.productName,
    required this.orderedQuantity,
    required this.unit,
    this.unitRateRupees,
  });
}

@immutable
class PoWhatsAppResult {
  final PoWhatsAppStatus status;
  final Uri? uri;
  final String message;

  const PoWhatsAppResult({
    required this.status,
    required this.message,
    this.uri,
  });

  bool get isOpened => status == PoWhatsAppStatus.opened;
}

class SupplierPoWhatsApp {
  /// Optional override used by widget/unit tests to capture launched URIs
  /// without invoking the platform browser or external application.
  @visibleForTesting
  static Future<bool> Function(Uri uri)? debugLaunchOverride;

  /// Normalizes Indian 10-digit mobile numbers (`9848022338` -> `919848022338`),
  /// leading-zero numbers (`09848022338` -> `919848022338`), and international
  /// numbers (`+91 98480 22338` -> `919848022338`).
  static String? normalizePhone(String? rawPhone) {
    if (rawPhone == null) return null;
    final digits = rawPhone.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return null;

    if (digits.length == 10) {
      return '91$digits';
    }
    if (digits.length == 11 && digits.startsWith('0')) {
      return '91${digits.substring(1)}';
    }
    if (digits.length >= 11 && digits.length <= 15) {
      return digits;
    }
    return null;
  }

  static String resolveStoreName() {
    final fromSession = (ApiSession.user['shopName'] ??
            ApiSession.user['storeName'] ??
            ApiSession.user['pharmacyName'] ??
            '')
        .toString()
        .trim();
    if (fromSession.isNotEmpty) return fromSession;

    final fromConfig = AppConfig.storeName.trim();
    if (fromConfig.isNotEmpty) return fromConfig;

    return 'Pharmacy Store';
  }

  static String _formatDate(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';

  /// Builds a clean, structured WhatsApp Purchase Order message for the supplier.
  static String buildMessage({
    required String poNumber,
    required String supplierName,
    String? contactPerson,
    String? storeName,
    DateTime? orderDate,
    DateTime? expectedDeliveryDate,
    required List<PoWhatsAppItem> items,
    double? totalAmountRupees,
    String? notes,
  }) {
    final shop = (storeName != null && storeName.trim().isNotEmpty)
        ? storeName.trim()
        : resolveStoreName();
    final recipient = (contactPerson != null && contactPerson.trim().isNotEmpty)
        ? '${contactPerson.trim()} ($supplierName)'
        : supplierName;
    final date = orderDate ?? DateTime.now();
    final totalUnits =
        items.fold<int>(0, (sum, item) => sum + item.orderedQuantity);

    final buf = StringBuffer()
      ..writeln('Hello $recipient,')
      ..writeln()
      ..writeln('Please find our Purchase Order from *$shop*:')
      ..writeln('*PO Number:* $poNumber')
      ..writeln('*Order Date:* ${_formatDate(date)}');

    if (expectedDeliveryDate != null) {
      buf.writeln('*Expected Delivery:* ${_formatDate(expectedDeliveryDate)}');
    }

    buf
      ..writeln()
      ..writeln('*Order Items (${items.length}):*');

    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      final rateSuffix = (it.unitRateRupees != null && it.unitRateRupees! > 0)
          ? ' @ ₹${it.unitRateRupees!.toStringAsFixed(2)}'
          : '';
      buf.writeln(
        '${i + 1}. ${it.productName} — *${it.orderedQuantity} ${it.unit}*$rateSuffix',
      );
    }

    buf
      ..writeln()
      ..writeln('*Total Quantity:* $totalUnits units');

    if (totalAmountRupees != null && totalAmountRupees > 0) {
      buf.writeln(
        '*Estimated Total:* ₹${totalAmountRupees.toStringAsFixed(2)}',
      );
    }

    if (notes != null && notes.trim().isNotEmpty) {
      buf
        ..writeln()
        ..writeln('*Notes:* ${notes.trim()}');
    }

    buf
      ..writeln()
      ..write('Please confirm availability and expected dispatch. Thank you!');

    return buf.toString();
  }

  static Uri? buildWhatsAppUri({
    required String? supplierPhone,
    required String message,
  }) {
    final normalized = normalizePhone(supplierPhone);
    if (normalized == null) return null;
    return Uri.parse(
      'https://wa.me/$normalized?text=${Uri.encodeComponent(message)}',
    );
  }

  static Future<PoWhatsAppResult> sendOrderViaWhatsApp({
    required String? supplierPhone,
    required String poNumber,
    required String supplierName,
    String? contactPerson,
    String? storeName,
    DateTime? orderDate,
    DateTime? expectedDeliveryDate,
    required List<PoWhatsAppItem> items,
    double? totalAmountRupees,
    String? notes,
  }) async {
    final message = buildMessage(
      poNumber: poNumber,
      supplierName: supplierName,
      contactPerson: contactPerson,
      storeName: storeName,
      orderDate: orderDate,
      expectedDeliveryDate: expectedDeliveryDate,
      items: items,
      totalAmountRupees: totalAmountRupees,
      notes: notes,
    );

    final uri = buildWhatsAppUri(
      supplierPhone: supplierPhone,
      message: message,
    );
    if (uri == null) {
      return PoWhatsAppResult(
        status: PoWhatsAppStatus.invalidPhone,
        message: message,
      );
    }

    try {
      final override = debugLaunchOverride;
      final launched = override != null
          ? await override(uri)
          : await launchUrl(
              uri,
              mode: LaunchMode.externalApplication,
              webOnlyWindowName: kIsWeb ? '_blank' : null,
            );
      return PoWhatsAppResult(
        status: launched ? PoWhatsAppStatus.opened : PoWhatsAppStatus.failed,
        uri: uri,
        message: message,
      );
    } catch (_) {
      return PoWhatsAppResult(
        status: PoWhatsAppStatus.failed,
        uri: uri,
        message: message,
      );
    }
  }
}
