import 'package:flutter/material.dart';

import '../../widgets/app_shell.dart';
import 'hub_widgets.dart';

/// Customers tab: "My regular customers" — profiles, udhaar, special orders
/// and the reminders sent to them.
class CustomersHubScreen extends StatelessWidget {
  const CustomersHubScreen({super.key});

  @override
  Widget build(BuildContext context) {
    void open(String route) => Navigator.of(context).pushNamed(route);
    return AppShell(
      selectedTab: AppTab.customers,
      hideBackButton: true,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const HubHeading(
            title: 'Customers',
            subtitle: 'Your regulars, what they owe and what they ordered',
          ),
          HubTile(
            key: const Key('customers_list'),
            icon: Icons.people_alt_rounded,
            title: 'Customer list',
            subtitle: 'Profiles with prescriptions, refills and udhaar',
            color: const Color(0xFF0B4F3A),
            onTap: () => open('/customers'),
          ),
          HubTile(
            key: const Key('customers_udhaar'),
            icon: Icons.account_balance_wallet_outlined,
            title: 'Udhaar',
            subtitle: 'Who owes how much, payments and reminders',
            color: const Color(0xFFB86A00),
            onTap: () => open('/udhaar'),
          ),
          HubTile(
            key: const Key('customers_special_orders'),
            icon: Icons.shopping_basket_outlined,
            title: 'Special orders',
            subtitle: 'Medicines ordered in for a customer',
            color: const Color(0xFF1D4ED8),
            onTap: () => open('/customer-orders'),
          ),
          HubTile(
            key: const Key('customers_reminders'),
            icon: Icons.chat_bubble_outline_rounded,
            title: 'Refill reminders & messages',
            subtitle: 'Refills due, WhatsApp reminders and their log',
            color: const Color(0xFF15803D),
            onTap: () => open('/whatsapp-notifications'),
          ),
          HubTile(
            key: const Key('customers_prescriptions'),
            icon: Icons.medical_services_outlined,
            title: 'Prescriptions',
            subtitle: 'Prescriptions uploaded for the shop',
            color: const Color(0xFF6D28D9),
            onTap: () => open('/prescriptions'),
          ),
        ],
      ),
    );
  }
}
