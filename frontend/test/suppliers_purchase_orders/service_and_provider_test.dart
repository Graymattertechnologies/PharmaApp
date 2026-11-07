import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/core/api/api_client.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/models/goods_receipt.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/models/purchase_order.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/models/supplier.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/providers/supplier_po_provider.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/services/supplier_po_service.dart';

void main() {
  late SupplierPOService service;
  late SupplierPOProvider provider;

  setUp(() {
    service = SupplierPOService(freshInstance: true);
    service.useLocalOnly = true;
    provider = SupplierPOProvider(service);
  });

  group('SupplierPOService Unit Tests', () {
    test('Supplier CRUD operations', () async {
      // 1. List initial suppliers
      final suppliers = await service.getSuppliers();
      final initialCount = suppliers.length;
      expect(initialCount >= 2, true);

      // 2. Create new supplier
      const newSup = Supplier(
        id: '',
        code: '',
        name: 'Hetero Healthcare Distributors',
        phone: '9848998877',
        paymentTerms: 'Credit 30 Days',
        city: 'Hyderabad',
      );
      final created = await service.createSupplier(newSup);
      expect(created.name, 'Hetero Healthcare Distributors');
      expect(created.code.startsWith('SUP-'), true);

      // 3. Get supplier by ID
      final fetched = await service.getSupplier(created.id);
      expect(fetched.id, created.id);
      expect(fetched.phone, '9848998877');

      // 4. Update supplier
      final updated = await service.updateSupplier(
        created.copyWith(contactPerson: 'Dr. Srinivas', paymentTerms: 'Immediate'),
      );
      expect(updated.contactPerson, 'Dr. Srinivas');
      expect(updated.paymentTerms, 'Immediate');

      // 5. Delete supplier
      await service.deleteSupplier(created.id);
      final activeList = await service.getSuppliers(activeOnly: true);
      expect(activeList.any((s) => s.id == created.id), false);
    });

    test('Supplier deletion with active purchase orders fails with ApiException', () async {
      // Create supplier
      const sup = Supplier(
        id: '',
        code: '',
        name: 'Active Orders Supplier',
        phone: '9988776655',
        paymentTerms: 'Net 30',
      );
      final createdSup = await service.createSupplier(sup);

      // Create draft PO for this supplier
      final po = PurchaseOrder(
        id: '',
        poNumber: '',
        supplierId: createdSup.id,
        supplierName: createdSup.name,
        status: POStatus.draft,
        items: const [
          POLineItem(
            productId: 'MED-1',
            productName: 'Paracetamol',
            orderedQuantity: 10,
            unitRatePaise: 1000,
          ),
        ],
        totalOrderedUnits: 10,
        estimatedTotalPaise: 10000,
      );
      await service.createPurchaseOrder(po);

      // Attempt deletion -> should throw ApiException with SUPPLIER_HAS_ACTIVE_ORDERS
      expect(
        () => service.deleteSupplier(createdSup.id),
        throwsA(isA<ApiException>().having(
          (e) => e.code,
          'code',
          'SUPPLIER_HAS_ACTIVE_ORDERS',
        )),
      );

      // Delete non-existent supplier -> throws ApiException with SUPPLIER_NOT_FOUND
      expect(
        () => service.deleteSupplier('non-existent-id'),
        throwsA(isA<ApiException>().having(
          (e) => e.code,
          'code',
          'SUPPLIER_NOT_FOUND',
        )),
      );
    });

    test('Purchase Order Lifecycle & Full Flow', () async {
      final suppliers = await service.getSuppliers();
      final supplier = suppliers.first;

      // 1. Create PO in Draft
      final draftPO = PurchaseOrder(
        id: '',
        poNumber: '',
        supplierId: supplier.id,
        supplierName: supplier.name,
        status: POStatus.draft,
        items: const [
          POLineItem(
            productId: 'MED-000101',
            productName: 'Dolo 650mg',
            orderedQuantity: 100,
            unitRatePaise: 3000,
          ),
        ],
        totalOrderedUnits: 100,
        estimatedTotalPaise: 300000,
      );

      final createdPO = await service.createPurchaseOrder(draftPO);
      expect(createdPO.status, POStatus.draft);
      expect(createdPO.poNumber.startsWith('PO-'), true);
      expect(createdPO.totalOrderedUnits, 100);

      // 2. Add Line Item to Draft PO
      const newItem = POLineItem(
        productId: 'MED-000103',
        productName: 'Pan 40',
        orderedQuantity: 50,
        unitRatePaise: 4000,
      );
      final poWith2Items = await service.addLineItem(createdPO.id, newItem);
      expect(poWith2Items.items.length, 2);
      expect(poWith2Items.totalOrderedUnits, 150);
      expect(poWith2Items.estimatedTotalPaise, 500000); // 300k + 200k

      // 3. Send PO
      final sentPO = await service.sendPurchaseOrder(createdPO.id);
      expect(sentPO.status, POStatus.sent);
      expect(sentPO.sentAt, isNotNull);

      // 4. Record Partial Goods Receipt (60 units of Dolo received, 5 damaged -> 55 accepted)
      final partialReceipt = await service.recordGoodsReceipt(
        sentPO.id,
        verifiedBy: 'Aditya (Pharmacist)',
        items: [
          const ReceiptLineItem(
            productId: 'MED-000101',
            productName: 'Dolo 650mg',
            receivedNow: 60,
            damagedOrShort: 5,
            batchNumber: 'BAT-2026-DL',
            expiryDate: '2028-11',
          ),
        ],
      );

      expect(partialReceipt.poStatusAfterReceipt, 'Partially Received');
      final poAfterPartial = await service.getPurchaseOrder(sentPO.id);
      expect(poAfterPartial.status, POStatus.partiallyReceived);
      expect(poAfterPartial.totalReceivedUnits, 60);

      // 5. Complete Remainder Receipts (40 units of Dolo + 50 units of Pan 40)
      final finalReceipt = await service.recordGoodsReceipt(
        sentPO.id,
        verifiedBy: 'Aditya (Pharmacist)',
        items: [
          const ReceiptLineItem(
            productId: 'MED-000101',
            productName: 'Dolo 650mg',
            receivedNow: 40,
            damagedOrShort: 0,
            batchNumber: 'BAT-2026-DL2',
            expiryDate: '2028-12',
          ),
          const ReceiptLineItem(
            productId: 'MED-000103',
            productName: 'Pan 40',
            receivedNow: 50,
            damagedOrShort: 0,
            batchNumber: 'BAT-2026-PN',
            expiryDate: '2028-10',
          ),
        ],
      );

      expect(finalReceipt.poStatusAfterReceipt, 'Received');
      final poFinal = await service.getPurchaseOrder(sentPO.id);
      expect(poFinal.status, POStatus.received);
      expect(poFinal.isFulfilled, true);
    });

    test('Purchase Order validation: empty items throws exception', () async {
      const invalidPO = PurchaseOrder(
        id: '',
        poNumber: '',
        supplierId: 'sup-001',
        supplierName: 'Balaji Drugs',
        status: POStatus.draft,
        items: [],
        totalOrderedUnits: 0,
        estimatedTotalPaise: 0,
      );

      expect(() => service.createPurchaseOrder(invalidPO), throwsException);
    });
  });

  group('SupplierPOProvider Tests', () {
    test('Provider loads purchase orders and applies filters', () async {
      await provider.initialize();
      expect(provider.purchaseOrders.isNotEmpty, true);

      // Test status filter
      await provider.setStatusFilter('Draft');
      expect(provider.purchaseOrders.isNotEmpty, true);
      for (final po in provider.purchaseOrders) {
        expect(po.status, POStatus.draft);
      }

      // Test reset filter
      await provider.setStatusFilter('All');
      expect(provider.purchaseOrders.length >= 2, true);
    });

    test('Provider deleteSupplier updates state and handles errors', () async {
      await provider.initialize();
      const newSup = Supplier(
        id: '',
        code: '',
        name: 'Provider Delete Test',
        phone: '9123456789',
      );
      final created = await provider.createSupplier(newSup);
      expect(created, true);

      final addedSup = provider.suppliers.firstWhere((s) => s.name == 'Provider Delete Test');
      await provider.selectSupplier(addedSup.id);
      expect(provider.selectedSupplier?.id, addedSup.id);

      // Delete successfully
      final deleted = await provider.deleteSupplier(addedSup.id);
      expect(deleted, true);
      expect(provider.suppliers.any((s) => s.id == addedSup.id), false);
      expect(provider.selectedSupplier, isNull);

      // Deleting again should return false and set errorMessage
      final deleteAgain = await provider.deleteSupplier(addedSup.id);
      expect(deleteAgain, false);
      expect(provider.hasError, true);
      expect(provider.errorMessage, contains('not found'));
    });
  });
}
