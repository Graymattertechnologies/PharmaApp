import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/prescriptions/prescription_image_file.dart';
import 'package:pharmacy_app/screens/customer_profile_screen.dart';

Map<String, dynamic> _customer() => {
  'id': 'customer-42',
  'name': 'Suresh',
  'honorific': true,
  'mobile_masked': '98******10',
  'whatsapp_same': true,
  'reminder_language': 'te',
  'whatsapp_consent': false,
  'delivers_to_home': false,
  'address': null,
  'landmark': null,
  'notes': null,
  'opening_udhaar_balance': 0,
  'outstanding_balance': 900,
  'archived': false,
  'created_at': '2026-10-15T00:00:00+00:00',
  'updated_at': '2026-10-15T00:00:00+00:00',
};

final _uploadedRecord = {
  'id': 'prescription-2',
  'customer_id': 'customer-42',
  'notes': null,
  'photo_ref': 'opaque.png',
  'photo_upload_enabled': true,
  'status': 'uploaded',
  'created_at': '2026-10-23T00:00:00Z',
  'updated_at': '2026-10-23T00:00:00Z',
};

Widget _profile(
  List<Map<String, dynamic>> prescriptions, {
  Future<PrescriptionImageFile?> Function()? picker,
  List<http.Request>? requests,
}) {
  final savedPrescriptions = List<Map<String, dynamic>>.of(prescriptions);
  final client = MockClient((request) async {
    requests?.add(request);
    if (request.method == 'POST' &&
        request.url.path.endsWith('/customers/customer-42/prescriptions/photo')) {
      savedPrescriptions.add(_uploadedRecord);
      return http.Response(jsonEncode(_uploadedRecord), 200);
    }
    if (request.method == 'GET' &&
        request.url.path.endsWith('/customers/customer-42/prescriptions/photo')) {
      return http.Response.bytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/nXcAAAAASUVORK5CYII=',
        ),
        200,
        headers: {'content-type': 'image/png'},
      );
    }
    if (request.url.path.endsWith('/customers/customer-42/refills')) {
      return http.Response('[]', 200);
    }
    if (request.url.path.endsWith('/customers/customer-42/prescriptions')) {
      return http.Response(jsonEncode(savedPrescriptions), 200);
    }
    if (request.url.path.endsWith('/customers/customer-42')) {
      return http.Response(jsonEncode(_customer()), 200);
    }
    return http.Response('{}', 404);
  });
  return AppScope(
    api: ApiClient(
      baseUrl: 'http://test/api/v1',
      headers: const {},
      client: client,
    ),
    strings: AppStrings('en'),
    onLanguageChanged: (_) {},
    child: MaterialApp(
      home: CustomerProfileScreen(
        customerId: 'customer-42',
        initialName: 'Suresh',
        prescriptionPicker: picker,
      ),
    ),
  );
}

void main() {
  testWidgets('customer without a prescription can upload from their profile', (
    tester,
  ) async {
    await tester.pumpWidget(_profile(const []));
    await tester.pumpAndSettle();

    expect(find.text('Suresh garu'), findsOneWidget);
    expect(find.text('Prescription'), findsOneWidget);
    expect(find.text('No prescription uploaded'), findsOneWidget);
    expect(find.text('Upload Prescription'), findsOneWidget);
  });

  testWidgets('customer with a prescription can view or replace it', (
    tester,
  ) async {
    await tester.pumpWidget(
      _profile([
        {
          'id': 'prescription-1',
          'customer_id': 'customer-42',
          'notes': null,
          'photo_ref': 'opaque.jpg',
          'photo_upload_enabled': true,
          'status': 'uploaded',
          'created_at': '2026-10-23T00:00:00Z',
          'updated_at': '2026-10-23T00:00:00Z',
        },
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.text('View Prescription'), findsOneWidget);
    expect(find.text('Replace Prescription'), findsOneWidget);
    expect(find.text('Upload Prescription'), findsNothing);
  });

  testWidgets('selected image previews and cancel does not upload', (
    tester,
  ) async {
    const imageBytes =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/nXcAAAAASUVORK5CYII=';
    final requests = <http.Request>[];
    await tester.pumpWidget(
      _profile(
        const [],
        requests: requests,
        picker: () async => PrescriptionImageFile(
          name: 'prescription.png',
          mimeType: 'image/png',
          bytes: base64Decode(imageBytes),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upload Prescription'));
    await tester.pumpAndSettle();

    expect(find.text('Selected prescription'), findsOneWidget);
    expect(find.text('prescription.png'), findsOneWidget);
    expect(find.byType(Image), findsWidgets);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('No prescription uploaded'), findsOneWidget);
    expect(requests.where((request) => request.method == 'POST'), isEmpty);
  });

  testWidgets('cancelling file selection leaves the profile unchanged', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await tester.pumpWidget(
      _profile(
        const [],
        requests: requests,
        picker: () async => null,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upload Prescription'));
    await tester.pumpAndSettle();

    expect(find.text('No prescription uploaded'), findsOneWidget);
    expect(find.text('Selected prescription'), findsNothing);
    expect(requests.where((request) => request.method == 'POST'), isEmpty);
  });

  testWidgets('upload is scoped to this customer and refreshes the profile', (
    tester,
  ) async {
    const imageBytes =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/nXcAAAAASUVORK5CYII=';
    final requests = <http.Request>[];
    await tester.pumpWidget(
      _profile(
        const [],
        requests: requests,
        picker: () async => PrescriptionImageFile(
          name: 'prescription.png',
          mimeType: 'image/png',
          bytes: base64Decode(imageBytes),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upload Prescription'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upload Prescription').last);
    await tester.pumpAndSettle();

    final upload = requests.singleWhere((request) => request.method == 'POST');
    expect(
      upload.url.path,
      '/api/v1/stores/s1/customers/customer-42/prescriptions/photo',
    );
    expect(upload.headers['content-type'], startsWith('multipart/form-data;'));
    expect(find.text('View Prescription'), findsOneWidget);
    expect(find.text('Replace Prescription'), findsOneWidget);
  });
}
