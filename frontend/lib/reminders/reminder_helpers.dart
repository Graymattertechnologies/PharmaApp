import 'package:flutter/foundation.dart';

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'reminder_texts.dart';

bool isValidPhone(String? phone) =>
    phone != null && RegExp(r'^[6-9]\d{9}$').hasMatch(phone);

@immutable
class ReminderRefillData {
  const ReminderRefillData({
    required this.id,
    required this.medicineName,
    required this.quantity,
    required this.unit,
    required this.repeatDays,
    required this.nextDueDate,
    this.reminderOffsetDays = 0,
    this.status = 'active',
  });

  final String id;
  final String medicineName;
  final num quantity;
  final String unit;
  final int repeatDays;
  final DateTime nextDueDate;
  final int reminderOffsetDays;
  final String status;

  ReminderRefillData deliveredOn(DateTime today) => ReminderRefillData(
    id: id + '-next',
    medicineName: medicineName,
    quantity: quantity,
    unit: unit,
    repeatDays: repeatDays,
    nextDueDate: DateTime(today.year, today.month, today.day)
        .add(Duration(days: repeatDays)),
    reminderOffsetDays: reminderOffsetDays,
  );
}

@immutable
class ReminderCustomerData {
  const ReminderCustomerData({
    required this.id,
    required this.name,
    required this.phone,
    required this.language,
    required this.optedOut,
    required this.refills,
  });

  final String id;
  final String name;
  final String? phone;
  final String language;
  final bool optedOut;
  final List<ReminderRefillData> refills;
}

List<ReminderRefillData> dueRefills(
  ReminderCustomerData customer,
  DateTime today,
) {
  final day = DateTime(today.year, today.month, today.day);
  return customer.refills.where((refill) {
    if (refill.status == 'delivered') return false;
    final dueDay = DateTime(
      refill.nextDueDate.year,
      refill.nextDueDate.month,
      refill.nextDueDate.day,
    ).subtract(Duration(days: refill.reminderOffsetDays));
    return !dueDay.isAfter(day);
  }).toList(growable: false);
}

enum ReminderIneligibleReason { noRefills, invalidPhone, optedOut }

@immutable
class ReminderEligibility {
  const ReminderEligibility.eligible() : eligible = true, reason = null;
  const ReminderEligibility.ineligible(this.reason) : eligible = false;

  final bool eligible;
  final ReminderIneligibleReason? reason;
}

ReminderEligibility isReminderEligible(
  ReminderCustomerData customer,
  DateTime today,
) {
  if (dueRefills(customer, today).isEmpty) {
    return const ReminderEligibility.ineligible(
      ReminderIneligibleReason.noRefills,
    );
  }
  if (!isValidPhone(customer.phone)) {
    return const ReminderEligibility.ineligible(
      ReminderIneligibleReason.invalidPhone,
    );
  }
  if (customer.optedOut) {
    return const ReminderEligibility.ineligible(
      ReminderIneligibleReason.optedOut,
    );
  }
  return const ReminderEligibility.eligible();
}

String buildMessage(
  ReminderCustomerData customer,
  List<ReminderRefillData> refills,
  String shopName,
) {
  final medicineList = refills.map((refill) {
    final quantity = refill.quantity == refill.quantity.roundToDouble()
        ? refill.quantity.toInt().toString()
        : refill.quantity.toString();
    return refill.medicineName + ' (' + quantity + ' ' + refill.unit + ')';
  }).join(', ');
  final other = medicineList.isEmpty
      ? ReminderTexts.contact(customer.language, customer.name, shopName)
      : ReminderTexts.ready(customer.language, customer.name, medicineList, shopName);
  if (other != null) return other;
  if (customer.language == 'te') {
    if (medicineList.isEmpty) {
      return '\u0C28\u0C2E\u0C38\u0C4D\u0C24\u0C47 ' + customer.name +
          ' \u0C17\u0C3E\u0C30\u0C41, \u0C26\u0C2F\u0C1A\u0C47\u0C38\u0C3F ' +
          shopName + ' \u0C28\u0C41 \u0C38\u0C02\u0C2A\u0C4D\u0C30\u0C26\u0C3F\u0C02\u0C1A\u0C02\u0C21\u0C3F.';
    }
    return '\u0C28\u0C2E\u0C38\u0C4D\u0C24\u0C47 ' + customer.name +
        ' \u0C17\u0C3E\u0C30\u0C41, \u0C2E\u0C40 ' + medicineList +
        ' \u0C2E\u0C02\u0C26\u0C41\u0C32\u0C41 \u0C38\u0C3F\u0C26\u0C4D\u0C27\u0C02\u0C17\u0C3E \u0C09\u0C28\u0C4D\u0C28\u0C3E\u0C2F\u0C3F. \u2014 ' + shopName;
  }
  if (medicineList.isEmpty) {
    return 'Namaste ' + customer.name + ' garu \u{1F64F} Please contact ' +
        shopName + '.';
  }
  final verb = refills.length == 1 ? 'is' : 'are';
  return 'Namaste ' + customer.name + ' garu \u{1F64F} Your ' +
      medicineList + ' ' + verb + ' ready. \u2014 ' + shopName;
}

Uri? buildWhatsAppLink(String? phone, String? message) =>
    WhatsAppLink.build(phone, message);

class PhoneNormalizer {
  static String? normalize(String? input) {
    if (input == null) return null;
    final trimmed = input.trim();
    if (trimmed.isEmpty || !RegExp(r'^[+0-9 ()-]+$').hasMatch(trimmed))
      return null;
    var digits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 12 && digits.startsWith('91'))
      digits = digits.substring(2);
    if (digits.length != 10 || !RegExp(r'^[6-9]\d{9}$').hasMatch(digits))
      return null;
    return '91$digits';
  }

  /// Udhaar reminder cleaning is intentionally additive: refill reminder
  /// validation keeps its original accepted input format and behavior.
  static String? normalizeUdhaar(String? input) {
    if (input == null) return null;
    var digits = input.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 12 && digits.startsWith('91')) {
      digits = digits.substring(2);
    } else if (digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1);
    }
    if (!RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) return null;
    return '91$digits';
  }

  static String? maskedDisplay(String? input) {
    final normalized = normalize(input);
    if (normalized == null) return null;
    final local = normalized.substring(2);
    return '${local.substring(0, 2)}••• ••${local.substring(7)}';
  }
}

class ReminderMessageBuilder {
  static String build(
    String language,
    String name,
    List<String> medicines,
    String shopName,
  ) {
    final medicineText = medicines.join(', ');
    final other = ReminderTexts.ready(language, name, medicineText, shopName);
    if (other != null) return other;
    if (language == 'te') {
      return 'నమస్తే $name గారు, మీ $medicineText మందులు సిద్ధంగా ఉన్నాయి. — $shopName';
    }
    return 'Namaste $name garu 🙏 Your $medicineText is ready. — $shopName';
  }

  static String buildUdhaar(
    String language,
    String name,
    num amount,
    String date,
    String shopName,
  ) {
    final other = ReminderTexts.udhaar(language, name, '$amount', date, shopName);
    if (other != null) return other;
    if (language == 'te') {
      return 'నమస్కారం $name గారు, మీ ₹$amount బాకీ $date నుండి ఉంది. వీలైనప్పుడు చెల్లించగలరు. — $shopName';
    }
    return 'Namaste $name garu, a gentle reminder about ₹$amount pending since $date. Please pay when convenient. — $shopName';
  }
}

class WhatsAppLink {
  static Uri? build(String? phone, String? message) {
    final normalized = PhoneNormalizer.normalize(phone);
    if (normalized == null) return null;
    final digits = normalized.substring(2);
    if (digits.isEmpty) return null;
    final base = 'https://wa.me/91' + digits;
    if (message == null || message.isEmpty) return Uri.parse(base);
    return Uri.parse(base + '?text=' + Uri.encodeComponent(message));
  }
}

Uri? buildUdhaarWhatsAppLink(String? phone, String message) {
  final normalized = PhoneNormalizer.normalizeUdhaar(phone);
  if (normalized == null) return null;
  return Uri.parse(
    'https://wa.me/$normalized?text=${Uri.encodeComponent(message)}',
  );
}

enum WhatsAppOpenResult { opened, invalidPhone, failed }

Future<WhatsAppOpenResult> openWhatsAppReminder(
  String? phone,
  String message,
) async {
  final uri = WhatsAppLink.build(phone, message);
  if (uri == null) return WhatsAppOpenResult.invalidPhone;
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication)
        ? WhatsAppOpenResult.opened
        : WhatsAppOpenResult.failed;
  } catch (_) {
    return WhatsAppOpenResult.failed;
  }
}

/// Opens an Udhaar message through the tap's browser gesture. Keep this
/// separate from [openWhatsAppReminder] so refill launch behavior is unchanged.
Future<WhatsAppOpenResult> openUdhaarWhatsAppReminder(
  String? phone,
  String message,
) async {
  final uri = buildUdhaarWhatsAppLink(phone, message);
  if (uri == null) return WhatsAppOpenResult.invalidPhone;
  try {
    final launch = launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
      webOnlyWindowName: kIsWeb ? '_blank' : null,
    );
    return await launch
        ? WhatsAppOpenResult.opened
        : WhatsAppOpenResult.failed;
  } catch (_) {
    return WhatsAppOpenResult.failed;
  }
}

Future<bool> openPhoneDialer(String? phone) async {
  final normalized = PhoneNormalizer.normalize(phone);
  if (normalized == null) return false;
  try {
    return await launchUrl(
      Uri(scheme: 'tel', path: normalized.substring(2)),
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {
    return false;
  }
}

@immutable
class RecordMetadata {
  const RecordMetadata({
    required this.id,
    required this.storeId,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });
  final String id;
  final String storeId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
}

class ReminderLog {
  const ReminderLog({
    required this.metadata,
    required this.customerId,
    required this.refillCycleId,
    required this.language,
    required this.status,
    required this.idempotencyKey,
  });
  final RecordMetadata metadata;
  final String customerId, refillCycleId, language, status, idempotencyKey;
}

class AppNotification {
  const AppNotification({
    required this.metadata,
    required this.type,
    required this.title,
    required this.body,
    this.refId,
    this.readAt,
  });
  final RecordMetadata metadata;
  final String type, title, body;
  final String? refId;
  final DateTime? readAt;
}

class ReminderSettings {
  const ReminderSettings({
    this.reminderTime = '10:00',
    this.quietHoursStart = '21:00',
    this.quietHoursEnd = '08:00',
    this.maxRemindersPerCycle = 5,
    this.minHoursBetweenReminders = 20,
    this.defaultLanguage = 'en',
    this.shopName = '',
    this.sendingMode = 'click_to_chat',
  });
  final String reminderTime,
      quietHoursStart,
      quietHoursEnd,
      defaultLanguage,
      shopName,
      sendingMode;
  final int maxRemindersPerCycle, minHoursBetweenReminders;

  Map<String, Object?> toJson() => {
    'reminderTime': reminderTime,
    'quietHoursStart': quietHoursStart,
    'quietHoursEnd': quietHoursEnd,
    'maxRemindersPerCycle': maxRemindersPerCycle,
    'minHoursBetweenReminders': minHoursBetweenReminders,
    'defaultLanguage': defaultLanguage,
    'shopName': shopName,
    'sendingMode': sendingMode,
  };
  factory ReminderSettings.fromJson(Map<String, dynamic> json) =>
      ReminderSettings(
        reminderTime: json['reminderTime'] as String? ?? '10:00',
        quietHoursStart: json['quietHoursStart'] as String? ?? '21:00',
        quietHoursEnd: json['quietHoursEnd'] as String? ?? '08:00',
        maxRemindersPerCycle: json['maxRemindersPerCycle'] as int? ?? 5,
        minHoursBetweenReminders:
            json['minHoursBetweenReminders'] as int? ?? 20,
        defaultLanguage: json['defaultLanguage'] as String? ?? 'en',
        shopName: json['shopName'] as String? ?? '',
        sendingMode: json['sendingMode'] as String? ?? 'click_to_chat',
      );
}

class ReminderSettingsStore {
  ReminderSettingsStore._();
  static final instance = ReminderSettingsStore._();
  static const _channel = MethodChannel('pharmacy_app/reminder_queue');
  static String? _fallback;
  ReminderSettings current = const ReminderSettings();

  Future<ReminderSettings> load() async {
    try {
      _fallback =
          await _channel.invokeMethod<String>('loadSettings') ?? _fallback;
    } on MissingPluginException {
      /* Use in-memory settings on unsupported platforms. */
    }
    if (_fallback != null)
      current = ReminderSettings.fromJson(
        jsonDecode(_fallback!) as Map<String, dynamic>,
      );
    return current;
  }

  Future<void> save(ReminderSettings value) async {
    current = value;
    _fallback = jsonEncode(value.toJson());
    try {
      await _channel.invokeMethod<void>('saveSettings', _fallback);
    } on MissingPluginException {
      /* Settings remain in memory on unsupported platforms. */
    }
  }
}

class ConsentRecord {
  const ConsentRecord({
    required this.metadata,
    required this.customerId,
    required this.status,
  });
  final RecordMetadata metadata;
  final String customerId, status;
}

/// In-memory repositories implement the app's record contract until local persistence is added.
class RecordRepository<T> {
  final Map<String, T> _records = {};
  List<T> get all => List.unmodifiable(_records.values);
  T? getById(String id) => _records[id];
  void save(String id, T record) => _records[id] = record;
  void remove(String id) => _records.remove(id);
}

class ReminderLogRepository extends RecordRepository<ReminderLog> {
  ReminderLog? saveOnce(ReminderLog log) {
    if (all.any((item) => item.idempotencyKey == log.idempotencyKey))
      return null;
    save(log.metadata.id, log);
    return log;
  }
}

class AppNotificationRepository extends RecordRepository<AppNotification> {}

class ReminderSettingsRepository extends RecordRepository<ReminderSettings> {}

class ConsentRecordRepository extends RecordRepository<ConsentRecord> {}
