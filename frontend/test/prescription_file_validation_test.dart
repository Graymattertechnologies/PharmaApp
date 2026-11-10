import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/prescriptions/prescription_image_file.dart';

void main() {
  test('accepts JPG, JPEG, and PNG images within the size limit', () {
    for (final name in ['rx.jpg', 'rx.jpeg', 'rx.png']) {
      expect(
        PrescriptionImageFile.isSupported(
          name: name,
          mimeType: name.endsWith('png') ? 'image/png' : 'image/jpeg',
          size: 1024,
        ),
        isTrue,
      );
    }
  });

  test('rejects unsupported MIME, extension, empty, and oversized files', () {
    bool isSupported(String name, String mime, int size) =>
        PrescriptionImageFile.isSupported(
          name: name,
          mimeType: mime,
          size: size,
        );

    expect(isSupported('rx.gif', 'image/gif', 1024), isFalse);
    expect(isSupported('rx.jpg', 'image/png', 1024), isFalse);
    expect(isSupported('rx.png', 'image/png', 0), isFalse);
    expect(
      isSupported('rx.jpg', 'image/jpeg', PrescriptionImageFile.maxBytes + 1),
      isFalse,
    );
    expect(isSupported('rx.jpg', '', PrescriptionImageFile.maxBytes), isTrue);
  });
}
