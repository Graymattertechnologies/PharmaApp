/// Indian-grouped rupee text: 123456.5 -> ₹1,23,456.50 (paise kept when set).
String rupees(num value, {bool paise = true}) {
  final negative = value < 0;
  final fixed = value.abs().toStringAsFixed(paise ? 2 : 0);
  final parts = fixed.split('.');
  final whole = parts.first;
  String grouped;
  if (whole.length <= 3) {
    grouped = whole;
  } else {
    final last3 = whole.substring(whole.length - 3);
    var rest = whole.substring(0, whole.length - 3);
    final groups = <String>[];
    while (rest.length > 2) {
      groups.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) groups.insert(0, rest);
    grouped = '${groups.join(',')},$last3';
  }
  final decimals = parts.length > 1 && parts[1] != '00' ? '.${parts[1]}' : '';
  return '${negative ? '-' : ''}₹$grouped$decimals';
}
