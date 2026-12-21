import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/screens/new_bill_screen.dart';

void main() {
  test('a discount percentage becomes rupees off the subtotal', () {
    expect(billDiscountAmount(2095, '10'), 209.50);
    expect(billDiscountAmount(2095, '12.5'), 261.88);
    expect(billDiscountAmount(2095, '100'), 2095);
    expect(billDiscountAmount(2095, '0'), 0);
    expect(billDiscountAmount(2095, ''), 0);
    expect(billDiscountAmount(2095, '250'), 2095);
  });

  test('only 0 to 100 with two decimals can be typed', () {
    String type(String before, String after) => billPercentFormatter
        .formatEditUpdate(
          TextEditingValue(text: before),
          TextEditingValue(text: after),
        )
        .text;
    expect(type('1', '10'), '10');
    expect(type('010', '0100'), '0100');
    expect(type('12.', '12.5'), '12.5');
    expect(type('12', ''), '');
    expect(type('20', '200'), '20');
    expect(type('12.55', '12.555'), '12.55');
    expect(type('', '-'), '');
    expect(type('5', '5a'), '5');
  });
}
