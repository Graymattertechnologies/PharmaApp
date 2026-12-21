import '../l10n/catalog.dart';

/// Wording for plans as the API sends them (see backend/app/modules/plans).

/// "Free · 1 month", "₹199 · 1 month", "₹1999 · 1 year".
String planPrice(Map<String, dynamic> plan) {
  final price = plan['priceInr'] as num? ?? 0;
  final days = plan['durationDays'] as num? ?? 0;
  final length = switch (days) {
    30 => tx('1 month'),
    365 => tx('1 year'),
    _ => tx('$days days'),
  };
  return '${price == 0 ? tx('Free') : '₹$price'} · $length';
}

String planLimit(Map<String, dynamic> plan) {
  final limit = plan['maxMedicines'];
  return limit == null
      ? tx('Unlimited medicines')
      : tx('Up to $limit medicines');
}

/// "15 Jan 2027", or empty when there is no date.
String planDate(Object? raw) {
  final date = raw is DateTime
      ? raw
      : DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
  if (date == null) return '';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}
