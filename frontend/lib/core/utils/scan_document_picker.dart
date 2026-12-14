import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';

/// A photo or PDF chosen for OCR, ready to send to `/ocr/scan-image`.
class PickedScanDocument {
  const PickedScanDocument(this.bytes, this.name, this.mimeType);
  final List<int> bytes;
  final String name;
  final String mimeType;
}

const _scanExtensions = ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'tif', 'tiff', 'pdf'];

String scanMimeType(String fileName, [String? reported]) {
  if (reported != null && reported.isNotEmpty && reported != 'application/octet-stream') {
    return reported;
  }
  switch (fileName.split('.').last.toLowerCase()) {
    case 'pdf':
      return 'application/pdf';
    case 'png':
      return 'image/png';
    case 'webp':
      return 'image/webp';
    case 'bmp':
      return 'image/bmp';
    case 'tif':
    case 'tiff':
      return 'image/tiff';
    default:
      return 'image/jpeg';
  }
}

/// Lets the owner pick a photo or PDF of a document, the same inputs the
/// supplier-bill scanner accepts.
Future<PickedScanDocument?> pickScanFile({String? dialogTitle}) async {
  final picked = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: _scanExtensions,
    dialogTitle: dialogTitle ?? 'Pick a photo or PDF',
  );
  if (picked.isEmpty) return null;
  final file = picked.single;
  final bytes = await file.xFile.readAsBytes();
  return PickedScanDocument(bytes, file.name, scanMimeType(file.name, file.xFile.mimeType));
}

/// Takes a photo with the camera. Kept sharp (not shrunk to 1024px) so the
/// OCR can read small print on registers and bills.
Future<PickedScanDocument?> captureScanPhoto() async {
  final image = await ImagePicker().pickImage(
    source: ImageSource.camera,
    maxWidth: 2400,
    maxHeight: 2400,
    imageQuality: 90,
  );
  if (image == null) return null;
  final bytes = await image.readAsBytes();
  return PickedScanDocument(bytes, image.name, scanMimeType(image.name, image.mimeType));
}
