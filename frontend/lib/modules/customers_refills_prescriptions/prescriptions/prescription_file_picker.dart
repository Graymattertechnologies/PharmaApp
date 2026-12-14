import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'prescription_image_file.dart';
import '../../../l10n/catalog.dart';

Future<PrescriptionImageFile?> pickPrescriptionImage([BuildContext? context]) async {
  final source = kIsWeb
      ? ImageSource.gallery
      : await showModalBottomSheet<ImageSource>(
          context: context!,
          builder: (sheetContext) => SafeArea(
            child: Wrap(children: [
              ListTile(leading: const Icon(Icons.photo_camera_outlined), title: Text(tx('Camera')), onTap: () => Navigator.pop(sheetContext, ImageSource.camera)),
              ListTile(leading: const Icon(Icons.photo_library_outlined), title: Text(tx('Gallery')), onTap: () => Navigator.pop(sheetContext, ImageSource.gallery)),
            ]),
          ),
        );
  if (source == null) return null;
  final picked = await ImagePicker().pickImage(
    source: source,
    imageQuality: 85,
    maxWidth: 1920,
    maxHeight: 1920,
  );
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();
  if (!PrescriptionImageFile.isSupported(name: picked.name, mimeType: picked.mimeType ?? '', size: bytes.length)) {
    throw const FormatException(PrescriptionImageFile.validationMessage);
  }
  return PrescriptionImageFile(name: picked.name, mimeType: picked.mimeType ?? '', bytes: bytes);
}
