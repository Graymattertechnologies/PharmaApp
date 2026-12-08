import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_upload_models.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/purchase_invoice_screen.dart';
import 'package:pharmacy_app/core/theme/brand_colors.dart';
import 'package:pharmacy_app/theme/pharmacy_theme.dart';

void main() {
  test('CareStock theme uses the shared app (Home dashboard) palette', () {
    final theme = CareStockTheme.light;

    expect(theme.colorScheme.primary, BrandColors.primary);
    expect(theme.scaffoldBackgroundColor, BrandColors.canvas);
    expect(theme.colorScheme.surface, BrandColors.surface);
    expect(CareStockColors.chai, BrandColors.warning);
    expect(CareStockColors.danger, BrandColors.danger);
    expect(CareStockColors.ink, BrandColors.ink);
    expect(CareStockColors.muted, BrandColors.muted);
  });

  testWidgets('mobile Purchase Inward uses the approved palette and shows primary options', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: CareStockTheme.light,
        home: const PurchaseInvoiceScreen(storeId: 'test_store'),
      ),
    );

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
    final appBar = tester.widget<AppBar>(find.byType(AppBar).first);

    expect(scaffold.backgroundColor, CareStockColors.background);
    // Same header as Home: dark green with white text.
    expect(appBar.backgroundColor, BrandColors.header);
    expect(appBar.foregroundColor, Colors.white);
    expect(find.byKey(const Key('option_upload_invoice')), findsOneWidget);
    expect(find.byKey(const Key('option_manual_entry')), findsOneWidget);
  });

  http.Client mockUploadClient() => MockClient(
    (_) async => http.Response(
      jsonEncode({
        'invoice_id': 'test-invoice',
        'store_id': 'test_store',
        'file_name': 'test-invoice.pdf',
        'file_size_bytes': 8,
        'content_type': 'application/pdf',
        'file_hash': 'test-hash',
        'status': 'UPLOADED',
        'preview_url': '/test-invoice/file',
        'is_duplicate': false,
        'created_at': '2026-10-16T00:00:00Z',
      }),
      201,
    ),
  );

  // Increase viewport so all upload option cards are always on screen.
  setUp(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher.views.first.physicalSize =
        const Size(800, 1400);
    TestWidgetsFlutterBinding.instance.platformDispatcher.views.first.devicePixelRatio = 1.0;
  });

  tearDown(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher.views.first.resetPhysicalSize();
    TestWidgetsFlutterBinding.instance.platformDispatcher.views.first.resetDevicePixelRatio();
  });

  testWidgets('PurchaseInvoiceScreen renders header and title correctly', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: PurchaseInvoiceScreen(storeId: 'test_store')),
    );
    await tester.pump();

    expect(find.text('Purchase Inward (కొనుగోలు ఇన్వాయిస్)'), findsOneWidget);
    expect(find.text('Supplier bills'), findsOneWidget);
    expect(find.byKey(const Key('option_upload_invoice')), findsOneWidget);
    expect(find.byKey(const Key('option_manual_entry')), findsOneWidget);
  });

  testWidgets(
    'Navigation: can navigate from Home to Upload and back, and Home to Manual and back',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: PurchaseInvoiceScreen(storeId: 'test_store')),
      );
      await tester.pump();

      // Tap Upload Invoice
      await tester.tap(find.byKey(const Key('option_upload_invoice')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('action_camera_capture')), findsOneWidget);
      expect(find.text('Upload Invoice'), findsOneWidget);

      // Back to Home
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('option_upload_invoice')), findsOneWidget);
      expect(find.byKey(const Key('option_manual_entry')), findsOneWidget);

      // Tap Manual Entry
      await tester.tap(find.byKey(const Key('option_manual_entry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('manual_invoice_entry_section')), findsOneWidget);
      expect(find.text('Manual Entry'), findsOneWidget);

      // Back to Home
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('option_upload_invoice')), findsOneWidget);
      expect(find.byKey(const Key('option_manual_entry')), findsOneWidget);
    },
  );

  testWidgets(
    'manual entry starts blank and saves editable line items as a draft',
    (WidgetTester tester) async {
      Map<String, dynamic>? submittedInvoice;
      await tester.pumpWidget(
        MaterialApp(
          home: PurchaseInvoiceScreen(
            storeId: 'test_store',
            apiBaseUrl: 'https://pharmacy.test',
            apiClient: MockClient((request) async {
              expect(request.method, 'POST');
              expect(
                request.url.path,
                '/api/v1/stores/test_store/purchase-invoices/manual',
              );
              submittedInvoice =
                  jsonDecode(request.body) as Map<String, dynamic>;
              return http.Response(
                jsonEncode({
                  'id': 'manual-draft-1',
                  'status': 'REVIEW_REQUIRED',
                }),
                201,
              );
            }),
          ),
        ),
      );
      await tester.pump();

      await tester.ensureVisible(
        find.byKey(const Key('option_manual_entry')),
      );
      await tester.tap(find.byKey(const Key('option_manual_entry')));
      await tester.pumpAndSettle();

      final supplierField = tester.widget<TextFormField>(
        find.byKey(const Key('manual_supplier_name')),
      );
      expect(supplierField.controller!.text, isEmpty);
      expect(find.byKey(const Key('manual_invoice_line_0')), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('add_manual_invoice_line')),
      );
      await tester.tap(find.byKey(const Key('add_manual_invoice_line')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('manual_invoice_line_1')), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const Key('remove_manual_invoice_line_1')),
      );
      await tester.tap(find.byKey(const Key('remove_manual_invoice_line_1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('manual_invoice_line_1')), findsNothing);

      await tester.enterText(
        find.byKey(const Key('manual_supplier_name')),
        'Entered supplier',
      );
      await tester.enterText(
        find.byKey(const Key('manual_invoice_number')),
        'USER-001',
      );
      await tester.enterText(
        find.byKey(const Key('manual_line_0_medicine')),
        'Entered medicine',
      );
      await tester.enterText(
        find.byKey(const Key('manual_line_0_batch')),
        'BATCH-1',
      );
      await tester.enterText(
        find.byKey(const Key('manual_line_0_expiry')),
        '2027-10',
      );
      await tester.enterText(
        find.byKey(const Key('manual_line_0_quantity')),
        '2',
      );
      await tester.enterText(
        find.byKey(const Key('manual_line_0_unit_price')),
        '25',
      );
      await tester.enterText(
        find.byKey(const Key('manual_line_0_mrp')),
        '30',
      );

      await tester.ensureVisible(
        find.byKey(const Key('save_manual_invoice_draft')),
      );
      await tester.tap(find.byKey(const Key('save_manual_invoice_draft')));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(submittedInvoice?['supplier_name'], 'Entered supplier');
      expect(submittedInvoice?['invoice_number'], 'USER-001');
      expect(submittedInvoice?['items'], hasLength(1));
      expect(find.textContaining('Invoice draft saved'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets(
    'PurchaseInvoiceScreen renders all three capture options: Camera, Photos, PDF after clicking Upload Invoice',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: PurchaseInvoiceScreen(storeId: 'test_store')),
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('option_upload_invoice')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('action_camera_capture')), findsOneWidget);
      expect(find.byKey(const Key('action_gallery_upload')), findsOneWidget);
      expect(find.byKey(const Key('action_pdf_upload')), findsOneWidget);
      expect(find.text('Take Photo'), findsOneWidget);
      expect(find.text('Upload Image'), findsOneWidget);
      expect(find.text('Upload PDF'), findsOneWidget);
    },
  );

  testWidgets(
    'Camera capture flow: open camera, shutter click, Retake, Use Photo, and upload',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PurchaseInvoiceScreen(
            storeId: 'test_store',
            forceSimulatedCamera: true,
            apiBaseUrl: 'https://pharmacy.test',
            apiClient: mockUploadClient(),
            initialView: 'upload',
          ),
        ),
      );
      await tester.pump();

      // 1. Tap Camera action
      await tester.ensureVisible(
        find.byKey(const Key('action_camera_capture')),
      );
      await tester.tap(find.byKey(const Key('action_camera_capture')));
      await tester.pumpAndSettle();

      // Verify Camera dialog is displayed with shutter
      expect(find.text('Scan Bill (ఇన్వాయిస్ స్కాన్)'), findsOneWidget);
      expect(find.byKey(const Key('camera_shutter_button')), findsOneWidget);

      // 2. Tap Shutter button to capture photo
      await tester.tap(find.byKey(const Key('camera_shutter_button')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // Verify Retake and Use Photo buttons appear
      expect(find.byKey(const Key('retake_photo_button')), findsOneWidget);
      expect(find.byKey(const Key('use_photo_button')), findsOneWidget);
      expect(find.text('Review Photo (ఫోటో సమీక్షించండి)'), findsOneWidget);

      // 3. Test Retake: clears preview and returns to viewfinder
      await tester.tap(find.byKey(const Key('retake_photo_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('camera_shutter_button')), findsOneWidget);

      // 4. Capture again
      await tester.tap(find.byKey(const Key('camera_shutter_button')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('use_photo_button')), findsOneWidget);

      // 5. Tap Use Photo: opens InvoicePreviewDialog
      await tester.tap(find.byKey(const Key('use_photo_button')));
      await tester.pumpAndSettle();

      expect(find.text('Document Preview (పత్రం ప్రివ్యూ)'), findsOneWidget);
      expect(find.byKey(const Key('confirm_upload_button')), findsOneWidget);

      // 6. Tap Confirm Upload
      await tester.tap(find.byKey(const Key('confirm_upload_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      // Verify success banner and status badge (before notice auto-dismiss)
      expect(find.textContaining('Invoice uploaded successfully'), findsOneWidget);
      expect(find.text('UPLOADED'), findsOneWidget);
      await tester.pump(
        const Duration(seconds: 5),
      ); // drain the 4s notice auto-dismiss timer
    },
  );

  testWidgets('Device image selection flow: pick image, preview, and upload', (
    WidgetTester tester,
  ) async {
    final mockImageBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PurchaseInvoiceScreen(
          storeId: 'test_store',
          apiBaseUrl: 'https://pharmacy.test',
          apiClient: mockUploadClient(),
          initialView: 'upload',
          onPickImage: () async => InvoiceFileItem(
            fileName: 'med_distributor_bill.png',
            fileSizeBytes: mockImageBytes.length,
            extension: '.png',
            bytes: mockImageBytes,
            sourceType: InvoiceSourceType.gallery,
            status: InvoiceUploadStatus.previewReady,
          ),
        ),
      ),
    );
    await tester.pump();

    // Tap Photos action
    await tester.ensureVisible(find.byKey(const Key('action_gallery_upload')));
    await tester.tap(find.byKey(const Key('action_gallery_upload')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    // Verify preview dialog opens with filename
    expect(find.text('Document Preview (పత్రం ప్రివ్యూ)'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('med_distributor_bill.png'),
      ),
      findsWidgets,
    );

    // Tap Confirm Upload
    await tester.tap(find.byKey(const Key('confirm_upload_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Invoice uploaded successfully'),
      findsOneWidget,
    );
    expect(find.text('UPLOADED'), findsOneWidget);
    expect(find.text('med_distributor_bill.png'), findsWidgets);
    await tester.pump(
      const Duration(seconds: 5),
    ); // drain the 4s notice auto-dismiss timer
  });

  testWidgets('Device PDF selection flow: pick PDF, preview, and upload', (
    WidgetTester tester,
  ) async {
    final mockPdfBytes = Uint8List.fromList([
      0x25,
      0x50,
      0x44,
      0x46,
      0x2D,
      ...List.filled(1000, 0x20),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: PurchaseInvoiceScreen(
          storeId: 'test_store',
          apiBaseUrl: 'https://pharmacy.test',
          apiClient: mockUploadClient(),
          initialView: 'upload',
          onPickPdf: () async => InvoiceFileItem(
            fileName: 'apollo_pharmacy_invoice.pdf',
            fileSizeBytes: mockPdfBytes.length,
            extension: '.pdf',
            bytes: mockPdfBytes,
            sourceType: InvoiceSourceType.pdfDocument,
            status: InvoiceUploadStatus.previewReady,
          ),
        ),
      ),
    );
    await tester.pump();

    // Tap PDF action
    await tester.ensureVisible(find.byKey(const Key('action_pdf_upload')));
    await tester.tap(find.byKey(const Key('action_pdf_upload')));
    await tester.pumpAndSettle();

    // Verify preview dialog opens with PDF icon
    expect(find.text('Document Preview (పత్రం ప్రివ్యూ)'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('apollo_pharmacy_invoice.pdf'),
      ),
      findsWidgets,
    );
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byIcon(Icons.picture_as_pdf_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.textContaining('1005 B'),
      ),
      findsOneWidget,
    );

    // Tap Confirm Upload
    await tester.tap(find.byKey(const Key('confirm_upload_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Invoice uploaded successfully'),
      findsOneWidget,
    );
    expect(find.text('UPLOADED'), findsOneWidget);
    expect(find.text('apollo_pharmacy_invoice.pdf'), findsWidgets);
    await tester.pump(
      const Duration(seconds: 5),
    ); // drain the 4s notice auto-dismiss timer
  });

  testWidgets(
    'User cancelling picker does not throw error and leaves screen idle',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PurchaseInvoiceScreen(
            storeId: 'test_store',
            initialView: 'upload',
            onPickImage: () async => null, // User cancelled picker
          ),
        ),
      );
      await tester.pump();

      // Tap Photos action
      await tester.ensureVisible(
        find.byKey(const Key('action_gallery_upload')),
      );
      await tester.tap(find.byKey(const Key('action_gallery_upload')));
      await tester.pumpAndSettle();

      // Verify dialog did not open and screen is still in normal state
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Supplier bills'), findsOneWidget);
    },
  );

  testWidgets('No file selected state is visible before choosing a document', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PurchaseInvoiceScreen(
          storeId: 'test_store',
          initialView: 'upload',
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('file_selection_status')), findsOneWidget);
    expect(find.text('No file selected'), findsOneWidget);
  });

  testWidgets('Unreadable image selection shows a persistent error', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PurchaseInvoiceScreen(
          storeId: 'test_store',
          initialView: 'upload',
          onPickImage: () async => InvoiceFileItem(
            fileName: 'broken.jpg',
            fileSizeBytes: 4,
            extension: '.jpg',
            bytes: Uint8List.fromList([1, 2, 3, 4]),
            sourceType: InvoiceSourceType.gallery,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.ensureVisible(find.byKey(const Key('action_gallery_upload')));
    await tester.tap(find.byKey(const Key('action_gallery_upload')));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const Key('file_selection_status')),
        matching: find.text(
          'The image file extension does not match its contents.',
        ),
      ),
      findsOneWidget,
    );
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('Invalid PDF content is rejected before upload', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PurchaseInvoiceScreen(
          storeId: 'test_store',
          initialView: 'upload',
          onPickPdf: () async => InvoiceFileItem(
            fileName: 'not-a-pdf.pdf',
            fileSizeBytes: 8,
            extension: '.pdf',
            bytes: Uint8List.fromList('not a pdf'.codeUnits),
            sourceType: InvoiceSourceType.pdfDocument,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.ensureVisible(find.byKey(const Key('action_pdf_upload')));
    await tester.tap(find.byKey(const Key('action_pdf_upload')));
    await tester.pumpAndSettle();

    expect(find.text('This file is not a valid PDF document.'), findsWidgets);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('Upload failure stays visible and offers retry', (
    WidgetTester tester,
  ) async {
    final pdfBytes = Uint8List.fromList('%PDF-1.4 invoice'.codeUnits);
    await tester.pumpWidget(
      MaterialApp(
        home: PurchaseInvoiceScreen(
          storeId: 'test_store',
          apiBaseUrl: 'https://pharmacy.test',
          initialView: 'upload',
          apiClient: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'detail': {
                  'code': 'UNSUPPORTED_FILE_TYPE',
                  'message': 'Unsupported file extension',
                },
              }),
              400,
            ),
          ),
          onPickPdf: () async => InvoiceFileItem(
            fileName: 'invoice.pdf',
            fileSizeBytes: pdfBytes.length,
            extension: '.pdf',
            bytes: pdfBytes,
            sourceType: InvoiceSourceType.pdfDocument,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.ensureVisible(find.byKey(const Key('action_pdf_upload')));
    await tester.tap(find.byKey(const Key('action_pdf_upload')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_upload_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Unsupported file extension'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('retry_invoice_upload_button')),
      findsOneWidget,
    );
  });

  testWidgets('Review and Edit screen renders fields, allows user corrections and adds items', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: CareStockTheme.light,
        home: PurchaseInvoiceScreen(
          storeId: 'test_store',
          apiBaseUrl: 'https://pharmacy.test',
          initialView: 'review',
          apiClient: MockClient(
            (request) async {
              if (request.method == 'PUT') {
                return http.Response(
                  jsonEncode({'status': 'REVIEW_REQUIRED', 'success': true}),
                  200,
                );
              }
              return http.Response('{}', 200);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('review_invoice_section')), findsOneWidget);
    expect(find.byKey(const Key('review_supplier_name')), findsOneWidget);
    expect(find.byKey(const Key('review_invoice_number')), findsOneWidget);
    expect(find.byKey(const Key('review_invoice_date')), findsOneWidget);
    expect(find.byKey(const Key('confirm_inward_button')), findsOneWidget);
    expect(find.byKey(const Key('review_save_draft_button')), findsOneWidget);

    // Edit supplier name and invoice number
    await tester.enterText(find.byKey(const Key('review_supplier_name')), 'Apollo Pharma Distributors');
    await tester.enterText(find.byKey(const Key('review_invoice_number')), 'AP-INV-9921');
    await tester.enterText(find.byKey(const Key('review_invoice_date')), '2026-10-22');
    await tester.pumpAndSettle();

    // Verify fields updated
    expect(find.text('Apollo Pharma Distributors'), findsOneWidget);
    expect(find.text('AP-INV-9921'), findsOneWidget);

    // Add another line item
    await tester.ensureVisible(find.byKey(const Key('review_add_line_button')));
    await tester.tap(find.byKey(const Key('review_add_line_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('manual_line_1_medicine')), findsOneWidget);
  });

  testWidgets('Review and Edit confirmation confirms inward and displays safe isolated status dialog', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(500, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: CareStockTheme.light,
        home: PurchaseInvoiceScreen(
          storeId: 'test_store',
          apiBaseUrl: 'https://pharmacy.test',
          initialView: 'review',
          apiClient: MockClient(
            (request) async {
              if (request.url.path.endsWith('/confirm')) {
                return http.Response(
                  jsonEncode({
                    'id': 'PINV-2026-TEST',
                    'status': 'CONFIRMED',
                    'subtotal': 500.0,
                    'tax_amount': 60.0,
                    'grand_total': 560.0,
                    'items_count': 1,
                  }),
                  200,
                );
              }
              return http.Response(jsonEncode({'status': 'OK'}), 200);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Populate valid details
    await tester.enterText(find.byKey(const Key('review_supplier_name')), 'MedPlus Wholesale');
    await tester.enterText(find.byKey(const Key('review_invoice_number')), 'MED-5501');
    await tester.enterText(find.byKey(const Key('review_invoice_date')), '2026-10-22');

    await tester.ensureVisible(find.byKey(const Key('manual_line_0_medicine')));
    await tester.enterText(find.byKey(const Key('manual_line_0_medicine')), 'Amoxicillin 500mg');
    await tester.enterText(find.byKey(const Key('manual_line_0_batch')), 'AMX-44');
    await tester.enterText(find.byKey(const Key('manual_line_0_expiry')), '2027-12-31');
    await tester.enterText(find.byKey(const Key('manual_line_0_quantity')), '10');
    await tester.enterText(find.byKey(const Key('manual_line_0_unit_price')), '50');
    await tester.pumpAndSettle();

    // Click confirm inward
    await tester.ensureVisible(find.byKey(const Key('confirm_inward_button')));
    await tester.tap(find.byKey(const Key('confirm_inward_button')));
    await tester.pumpAndSettle();

    expect(find.text('Invoice Confirmed'), findsOneWidget);
    expect(find.textContaining('stock ledgers and inventory are preserved'), findsOneWidget);

    // Dismiss dialog
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));

    // Verifies navigation back to home
    expect(find.byKey(const Key('option_upload_invoice')), findsOneWidget);
  });

  testWidgets('OCR review data does not populate or contaminate Manual Entry form', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(500, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: CareStockTheme.light,
        home: PurchaseInvoiceScreen(
          storeId: 'test_store',
          apiBaseUrl: 'https://pharmacy.test',
          initialView: 'review',
          apiClient: MockClient((_) async => http.Response('{}', 200)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // In Review view, enter OCR data
    await tester.enterText(find.byKey(const Key('review_supplier_name')), 'OCR Extracted Pharma');
    await tester.enterText(find.byKey(const Key('review_invoice_number')), 'OCR-INV-777');
    await tester.pumpAndSettle();

    // Navigate back to Home
    final backBtn = find.byType(BackButton);
    expect(backBtn, findsOneWidget);
    await tester.tap(backBtn);
    await tester.pumpAndSettle();

    // Navigate to Manual Entry
    await tester.tap(find.byKey(const Key('option_manual_entry')));
    await tester.pumpAndSettle();

    // Verify Manual Entry form is completely independent and untouched by OCR data
    final supplierField = tester.widget<TextFormField>(find.byKey(const Key('manual_supplier_name')));
    final invoiceNumField = tester.widget<TextFormField>(find.byKey(const Key('manual_invoice_number')));

    expect(supplierField.controller?.text, isEmpty);
    expect(invoiceNumField.controller?.text, isEmpty);
    expect(find.text('OCR Extracted Pharma'), findsNothing);
    expect(find.text('OCR-INV-777'), findsNothing);
  });

  testWidgets('Manual Entry works independently even when OCR extraction fails', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(500, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: CareStockTheme.light,
        home: PurchaseInvoiceScreen(
          storeId: 'test_store',
          apiBaseUrl: 'https://pharmacy.test',
          initialView: 'manual',
          apiClient: MockClient((request) async {
            if (request.url.path.endsWith('/manual')) {
              return http.Response(
                jsonEncode({
                  'id': 'PINV-MANUAL-001',
                  'status': 'REVIEW_REQUIRED',
                  'supplier_name': 'Direct Supplier',
                  'invoice_number': 'DIR-101',
                }),
                201,
              );
            }
            return http.Response('{}', 200);
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Fill in manual details
    await tester.enterText(find.byKey(const Key('manual_supplier_name')), 'Direct Supplier');
    await tester.enterText(find.byKey(const Key('manual_invoice_number')), 'DIR-101');
    await tester.enterText(find.byKey(const Key('manual_invoice_date')), '2026-10-23');

    await tester.enterText(find.byKey(const Key('manual_line_0_medicine')), 'Paracetamol 650mg');
    await tester.enterText(find.byKey(const Key('manual_line_0_batch')), 'BAT-99');
    await tester.enterText(find.byKey(const Key('manual_line_0_expiry')), '2027-10');
    await tester.enterText(find.byKey(const Key('manual_line_0_quantity')), '50');
    await tester.enterText(find.byKey(const Key('manual_line_0_unit_price')), '2.50');
    await tester.pumpAndSettle();

    // Save invoice
    await tester.ensureVisible(find.byKey(const Key('save_manual_invoice_draft')));
    await tester.tap(find.byKey(const Key('save_manual_invoice_draft')));
    await tester.pumpAndSettle();

    expect(find.textContaining('saved successfully to PostgreSQL'), findsOneWidget);
  });
}


