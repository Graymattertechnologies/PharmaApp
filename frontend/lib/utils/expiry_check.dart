import '../l10n/catalog.dart';

/// Last day a medicine may be sold, read from a typed expiry: `2028-10`,
/// `2028-10-31`, `31/10/2028`, `10/2028` or `10/28`, the forms the server
/// accepts. Without a day it is good until the month ends. Null when unreadable.
DateTime? lastSaleDay(String typed) {
  final text = typed.trim();
  int year, month;
  int? day;
  final yearFirst =
      RegExp(r'^(\d{4})[-/.](\d{1,2})(?:[-/.](\d{1,2}))?$').firstMatch(text);
  final dayFirst =
      RegExp(r'^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$').firstMatch(text);
  final monthFirst = RegExp(r'^(\d{1,2})[-/.](\d{4}|\d{2})$').firstMatch(text);
  if (yearFirst != null) {
    year = int.parse(yearFirst[1]!);
    month = int.parse(yearFirst[2]!);
    day = yearFirst[3] == null ? null : int.parse(yearFirst[3]!);
  } else if (dayFirst != null) {
    day = int.parse(dayFirst[1]!);
    month = int.parse(dayFirst[2]!);
    year = int.parse(dayFirst[3]!);
  } else if (monthFirst != null) {
    month = int.parse(monthFirst[1]!);
    year = int.parse(monthFirst[2]!);
    if (year < 100) year += 2000;
  } else {
    return null;
  }
  if (month < 1 || month > 12) return null;
  final monthEnd = DateTime(year, month + 1, 0);
  if (day == null) return monthEnd;
  if (day < 1 || day > monthEnd.day) return null;
  return DateTime(year, month, day);
}

/// Why this expiry cannot go into new stock, or null when it is fine.
String? expiryProblem(String typed, {DateTime? now}) {
  final last = lastSaleDay(typed);
  if (last == null) return tx('Enter expiry as YYYY-MM');
  final today = now ?? DateTime.now();
  if (last.isBefore(DateTime(today.year, today.month, today.day))) {
    return tx('Already expired');
  }
  return null;
}
