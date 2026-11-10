import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/models/goods_receipt.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/models/purchase_order.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/models/supplier.dart';

void main() {
  group('Supplier Model Tests', () {
    test('Supplier fromJson and toJson preserves all fields and audit metadata', () {
      final json = {
        'id': 'sup-101',
        'store_id': 'main_store',
        'code': 'SUP-000101',
        'name': 'Sri Venkateswara Pharma',
        'contact_person': 'K. Ramesh',
        'phone': '9848012345',
        'email': 'ramesh@svpharma.in',
        'address': 'Governorpet',
        'city': 'Vijayawada',
        'gst_number': '37AAAAA0000A1Z5',
        'payment_terms': 'Credit 30 Days',
        'notes': 'Reliable acute distributor',
        'active': true,
        'created_date': '2026-10-15T10:00:00Z',
        'modified_date': '2026-10-15T12:00:00Z',
        'is_deleted': false,
      };

      final supplier = Supplier.fromJson(json);

      expect(supplier.id, 'sup-101');
      expect(supplier.code, 'SUP-000101');
      expect(supplier.name, 'Sri Venkateswara Pharma');
      expect(supplier.phone, '9848012345');
      expect(supplier.active, true);
      expect(supplier.isDeleted, false);

      final outJson = supplier.toJson();
      expect(outJson['code'], 'SUP-000101');
      expect(outJson['name'], 'Sri Venkateswara Pharma');
      expect(outJson['payment_terms'], 'Credit 30 Days');
    });

    test('Supplier copyWith modifies requested properties correctly', () {
      const original = Supplier(
        id: 'sup-001',
        code: 'SUP-000001',
        name: 'Apollo Wholesale',
        phone: '9440112233',
        active: true,
      );

      final modified = original.copyWith(name: 'Apollo Wholesale Ltd', active: false);
      expect(modified.id, 'sup-001');
      expect(modified.name, 'Apollo Wholesale Ltd');
      expect(modified.active, false);
      expect(modified.phone, '9440112233');
    });
  });

  group('Purchase Order & Line Item Model Tests', () {
    test('POLineItem calculations and fulfillment properties', () {
      const item = POLineItem(
        productId: 'MED-000101',
        productName: 'Dolo 650mg',
        orderedQuantity: 100,
        receivedQuantity: 40,
        unit: 'strip',
        unitRatePaise: 3250, // Rs 32.50
      );

      expect(item.lineTotalPaise, 325000);
      expect(item.unitRateRupees, 32.50);
      expect(item.lineTotalRupees, 3250.00);
      expect(item.remainingQuantity, 60);
      expect(item.isFulfilled, false);

      final fulfilledItem = item.copyWith(receivedQuantity: 100);
      expect(fulfilledItem.remainingQuantity, 0);
      expect(fulfilledItem.isFulfilled, true);
    });

    test('PurchaseOrder status helpers and progress calculation', () {
      const po = PurchaseOrder(
        id: 'po-01',
        poNumber: 'PO-000101',
        supplierId: 'sup-001',
        supplierName: 'Balaji Drugs',
        status: POStatus.partiallyReceived,
        items: [
          POLineItem(
            productId: 'MED-000101',
            productName: 'Dolo 650mg',
            orderedQuantity: 100,
            receivedQuantity: 60,
            unitRatePaise: 3000,
          ),
          POLineItem(
            productId: 'MED-000102',
            productName: 'Augmentin 625',
            orderedQuantity: 50,
            receivedQuantity: 15,
            unitRatePaise: 15000,
          ),
        ],
        totalOrderedUnits: 150,
        totalReceivedUnits: 75,
        estimatedTotalPaise: 1050000,
      );

      expect(po.isDraft, false);
      expect(po.isPartiallyReceived, true);
      expect(po.progressPercentage, 0.5); // 75 / 150 = 50%
      expect(po.estimatedTotalRupees, 10500.00);
      expect(po.canReceive, true);
      expect(po.canEdit, false); // Only Draft can edit
    });

    test('POStatus string parsing and labels', () {
      expect(POStatus.fromString('Draft'), POStatus.draft);
      expect(POStatus.fromString('Sent'), POStatus.sent);
      expect(POStatus.fromString('Partially Received'), POStatus.partiallyReceived);
      expect(POStatus.fromString('Received'), POStatus.received);
      expect(POStatus.fromString('Cancelled'), POStatus.cancelled);
      expect(POStatus.fromString('invalid'), POStatus.draft);
    });
  });

  group('Goods Receipt Model Tests', () {
    test('ReceiptLineItem accepted quantity calculation', () {
      const line = ReceiptLineItem(
        productId: 'MED-000103',
        productName: 'Pan 40',
        receivedNow: 50,
        damagedOrShort: 5,
        batchNumber: 'PN-2026-A',
        expiryDate: '2028-10',
      );

      expect(line.acceptedQuantity, 45); // 50 - 5 = 45
    });

    test('GoodsReceipt fromJson deserializes cleanly', () {
      final json = {
        'id': 'gr-01',
        'receipt_number': 'GRN-000101',
        'po_id': 'po-01',
        'po_number': 'PO-000101',
        'invoice_number': 'INV-9032',
        'verified_by': 'Aditya (Pharmacist)',
        'items_received': [
          {
            'product_id': 'MED-000101',
            'product_name': 'Dolo 650mg',
            'received_now': 60,
            'damaged_or_short': 0,
            'batch_number': 'BAT-DL-99',
            'expiry_date': '2028-12',
          }
        ],
        'po_status_after_receipt': 'Partially Received',
      };

      final gr = GoodsReceipt.fromJson(json);
      expect(gr.receiptNumber, 'GRN-000101');
      expect(gr.verifiedBy, 'Aditya (Pharmacist)');
      expect(gr.itemsReceived.length, 1);
      expect(gr.itemsReceived.first.acceptedQuantity, 60);
    });
  });
}
