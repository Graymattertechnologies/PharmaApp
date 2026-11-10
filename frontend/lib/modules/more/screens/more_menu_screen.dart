import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/localization/language_controller.dart';

class MoreMenuScreen extends StatelessWidget {
  final VoidCallback onLogout;

  const MoreMenuScreen({super.key, required this.onLogout});

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final langController = LanguageController();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Store Profile Header
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.outline),
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: AppColors.matcha.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.local_pharmacy_rounded, color: AppColors.matchaDeep, size: 28),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Sri Balaji Medical Store', style: AppTypography.screenTitle.copyWith(fontSize: 16)),
                        const SizedBox(height: 2),
                        Text('Vijayawada, Andhra Pradesh', style: AppTypography.caption.copyWith(color: AppColors.inkSoft)),
                        const SizedBox(height: 2),
                        Text('Licensed Retail & Wholesale Pharmacy', style: AppTypography.caption.copyWith(color: AppColors.matchaDeep, fontSize: 11)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Settings & Preferences
            Text(strings.settingsAndPreferences, style: AppTypography.section),
            const SizedBox(height: 8),
            Material(
              color: AppColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: AppColors.outline),
              ),
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.language_rounded, color: AppColors.matchaDeep),
                    title: Text(strings.language, style: AppTypography.bodyStrong),
                    subtitle: Text(
                      langController.isTelugu ? 'తెలుగు (Telugu)' : 'English',
                      style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                    ),
                    trailing: Switch(
                      value: langController.isTelugu,
                      activeColor: AppColors.matchaDeep,
                      onChanged: (val) {
                        langController.setLocale(val ? const Locale('te') : const Locale('en'));
                      },
                    ),
                  ),
                  const Divider(height: 1, color: AppColors.outline),
                  ListTile(
                    leading: const Icon(Icons.verified_user_outlined, color: AppColors.matchaDeep),
                    title: const Text('Logged In Pharmacist', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: const Text('Aditya Pakki (Module 4 Lead)', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.matcha.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text('Active', style: TextStyle(fontSize: 11, color: AppColors.matchaDeep, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Modules Status (kept for visuals, other actions do nothing)
            Text('Pharmacy Modules', style: AppTypography.section),
            const SizedBox(height: 8),
            Material(
              color: AppColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: AppColors.outline),
              ),
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.shopping_cart_checkout_rounded, color: AppColors.matchaDeep),
                    title: const Text('Supplier & Purchase Orders', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text('Module 4: Orders, Suppliers, Goods Receipts', style: TextStyle(fontSize: 12)),
                    trailing: const Icon(Icons.check_circle_rounded, color: AppColors.matchaDeep, size: 20),
                    onTap: () {
                      // Already on primary module
                    },
                  ),
                  const Divider(height: 1, color: AppColors.outline),
                  ListTile(
                    leading: const Icon(Icons.inventory_2_outlined, color: AppColors.inkSoft),
                    title: const Text('Medicine Catalogue', style: TextStyle(fontWeight: FontWeight.w500)),
                    subtitle: const Text('Module 3 (External Feature)', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                    trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: AppColors.inkSoft),
                    onTap: () {
                      // Kept for visuals, feature inactive per requirements
                    },
                  ),
                  const Divider(height: 1, color: AppColors.outline),
                  ListTile(
                    leading: const Icon(Icons.point_of_sale_outlined, color: AppColors.inkSoft),
                    title: const Text('Outward Sales Scanning', style: TextStyle(fontWeight: FontWeight.w500)),
                    subtitle: const Text('Module 8 (External Feature)', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                    trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: AppColors.inkSoft),
                    onTap: () {
                      // Kept for visuals, feature inactive per requirements
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Logout Button
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.logout_rounded, color: AppColors.crimson),
                label: Text(strings.logout, style: const TextStyle(color: AppColors.crimson, fontWeight: FontWeight.w700)),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  side: const BorderSide(color: AppColors.crimson),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: onLogout,
              ),
            ),
            const SizedBox(height: 20),
            Center(
              child: Text(
                'PharmaPro • Modular Monolith v1.0.0',
                style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
