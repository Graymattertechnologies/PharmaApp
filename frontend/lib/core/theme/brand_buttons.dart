import 'package:flutter/material.dart';

import 'brand_colors.dart';

/// The app's two button looks: dark green for the main action (like New
/// bill) and a green outline for the second one beside it.
abstract final class BrandButtons {
  static const TextStyle _label = TextStyle(
    fontSize: 14.5,
    fontWeight: FontWeight.w700,
  );
  static final RoundedRectangleBorder _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  );

  static ButtonStyle main({double height = 46}) => FilledButton.styleFrom(
    backgroundColor: BrandColors.header,
    foregroundColor: BrandColors.onHeader,
    minimumSize: Size.fromHeight(height),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    textStyle: _label,
    shape: _shape,
  );

  static ButtonStyle second({double height = 46}) => OutlinedButton.styleFrom(
    foregroundColor: BrandColors.header,
    side: const BorderSide(color: BrandColors.header),
    minimumSize: Size.fromHeight(height),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    textStyle: _label,
    shape: _shape,
  );
}
