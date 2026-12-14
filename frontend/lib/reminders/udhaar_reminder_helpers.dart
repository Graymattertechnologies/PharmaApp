import 'package:intl/intl.dart';

import '../api/models.dart';
import '../l10n/app_strings.dart';
import 'reminder_helpers.dart';
import 'reminder_texts.dart';

// ignore_for_file: constant_identifier_names
// Keep production behavior at 15 days; pass
// --dart-define=UDHAAR_REMINDER_OVERDUE_DAYS=0 to make accounts eligible today
// while manually testing the reminder flow.
const int UDHAAR_OVERDUE_DAYS = int.fromEnvironment(
  'UDHAAR_REMINDER_OVERDUE_DAYS',
  defaultValue: 15,
);
const int UDHAAR_REMINDER_GAP_DAYS = 7;

enum UdhaarReminderSkipReason {
  collected,
  optedOut,
  invalidPhone,
  recentlyReminded,
  notOverdue,
  userSkipped,
}

class UdhaarReminderStatus {
  const UdhaarReminderStatus({required this.customerId, required this.sentAt});

  final String customerId;
  final DateTime sentAt;
}

int? udhaarReminderDaysAgo(DateTime? sentAt, DateTime now) {
  if (sentAt == null) return null;
  final days = now.toLocal().difference(sentAt.toLocal()).inDays;
  return days < 0 ? 0 : days;
}

UdhaarReminderSkipReason? udhaarReminderSkipReason(
  UdhaarCustomer customer, {
  required DateTime now,
  DateTime? lastReminderAt,
  bool requireOverdue = true,
}) {
  if (customer.outstandingBalance <= 0) {
    return UdhaarReminderSkipReason.collected;
  }
  if (!customer.whatsappConsent) return UdhaarReminderSkipReason.optedOut;
  if (PhoneNormalizer.normalizeUdhaar(customer.mobile) == null) {
    return UdhaarReminderSkipReason.invalidPhone;
  }
  final lastReminderDays = udhaarReminderDaysAgo(lastReminderAt, now);
  if (lastReminderDays != null && lastReminderDays < UDHAAR_REMINDER_GAP_DAYS) {
    return UdhaarReminderSkipReason.recentlyReminded;
  }
  if (requireOverdue && customer.pendingDays < UDHAAR_OVERDUE_DAYS) {
    return UdhaarReminderSkipReason.notOverdue;
  }
  return null;
}

String udhaarReminderSkipText(
  AppStrings strings,
  UdhaarReminderSkipReason reason, {
  int? daysAgo,
}) => switch (reason) {
  UdhaarReminderSkipReason.collected => strings.udhaarCollectedNothingPending,
  UdhaarReminderSkipReason.optedOut => strings.optedOutReason,
  UdhaarReminderSkipReason.invalidPhone => strings.invalidPhoneReason,
  UdhaarReminderSkipReason.recentlyReminded =>
    strings.remindedDaysAgo(daysAgo ?? 0),
  UdhaarReminderSkipReason.notOverdue => strings.notOverdueForUdhaarReminder,
  UdhaarReminderSkipReason.userSkipped => strings.skippedByUser,
};

String formatUdhaarReminderAmount(num amount) {
  final formatted = NumberFormat('0.##', 'en_US').format(amount.abs());
  final parts = formatted.split('.');
  final digits = parts.first;
  final sign = amount < 0 ? '-' : '';
  if (digits.length <= 3) {
    return parts.length == 1
        ? '$sign$digits'
        : '$sign$digits.${parts[1]}';
  }

  final prefixEnd = digits.length - 3;
  final prefix = digits.substring(0, prefixEnd);
  final groups = <String>[];
  for (var end = prefix.length; end > 0; end -= 2) {
    final start = end - 2 < 0 ? 0 : end - 2;
    groups.insert(0, prefix.substring(start, end));
  }
  final grouped = '${groups.join(',')},${digits.substring(prefixEnd)}';
  return parts.length == 1
      ? '$sign$grouped'
      : '$sign$grouped.${parts[1]}';
}

String formatUdhaarReminderDate(String? value) {
  final parsed = DateTime.tryParse(value ?? '');
  return parsed == null ? '—' : DateFormat('d MMM').format(parsed.toLocal());
}

String buildUdhaarPaymentReminderMessage({
  required String language,
  required String customerName,
  required num amount,
  required String? pendingSince,
  required String shopName,
}) {
  final amountText = formatUdhaarReminderAmount(amount);
  final date = formatUdhaarReminderDate(pendingSince);
  final other = ReminderTexts.udhaar(language, customerName, amountText, date, shopName);
  if (other != null) return other;
  if (language == 'te') {
    return 'నమస్కారం $customerName గారు, మీ ₹$amountText బాకీ $date నుండి ఉంది. వీలైనప్పుడు చెల్లించగలరు. — $shopName';
  }
  return 'Namaste $customerName garu, a gentle reminder about ₹$amountText pending since $date. Please pay when convenient. — $shopName';
}
