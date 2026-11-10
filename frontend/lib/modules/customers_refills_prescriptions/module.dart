import 'package:flutter/material.dart';

import '../../screens/customers_list_screen.dart';

export '../../prescriptions/prescription_file_picker.dart';
export '../../prescriptions/prescription_image_file.dart';
export '../../screens/add_customer_screen.dart';
export '../../screens/customer_profile_screen.dart';
export '../../screens/customers_list_screen.dart';
export '../../screens/refills_due_screen.dart';
export '../../screens/setup_refill_screen.dart';

class CustomersRefillsPrescriptionsScreen extends StatelessWidget {
  const CustomersRefillsPrescriptionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const CustomersListScreen();
  }
}
