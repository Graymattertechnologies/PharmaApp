// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;

import 'prescription_image_file.dart';

Future<PrescriptionImageFile?> pickPrescriptionImage() async {
  final input = html.FileUploadInputElement()
    ..accept = '.jpg,.jpeg,.png,image/jpeg,image/png'
    ..multiple = false
    ..style.display = 'none';
  final body = html.document.body;
  if (body == null) {
    throw StateError('Could not open the image picker in this browser.');
  }
  body.append(input);
  final result = Completer<PrescriptionImageFile?>();
  input.onChange.listen((_) async {
    final files = input.files;
    if (files == null || files.isEmpty) {
      if (!result.isCompleted) result.complete(null);
      return;
    }
    final file = files.first;
    if (!PrescriptionImageFile.isSupported(
      name: file.name,
      mimeType: file.type,
      size: file.size,
    )) {
      if (!result.isCompleted) {
        result.completeError(
          FormatException(PrescriptionImageFile.validationMessage),
        );
      }
      return;
    }

    final reader = html.FileReader();
    try {
      final loaded = reader.onLoad.first;
      final failed = reader.onError.first.then<void>(
        (_) => throw StateError('Could not read the selected image.'),
      );
      // FileReader.result is not consistently exposed as a Dart ByteBuffer
      // across the current Flutter Web browser runtimes. A data URL has a
      // stable String result in Edge and Chrome; decode it back to the exact
      // selected file bytes before returning to the profile screen.
      reader.readAsDataUrl(file);
      await Future.any<void>([loaded, failed]);
      final data = reader.result;
      if (data is! String) {
        throw StateError('Could not read the selected image.');
      }
      final separator = data.indexOf(',');
      if (separator < 0) {
        throw StateError('Could not read the selected image.');
      }
      final bytes = base64Decode(data.substring(separator + 1));
      if (bytes.length != file.size) {
        throw StateError('Could not read the selected image.');
      }
      if (!result.isCompleted) {
        result.complete(
          PrescriptionImageFile(
            name: file.name,
            mimeType: file.type,
            bytes: bytes,
          ),
        );
      }
    } catch (error, stackTrace) {
      if (!result.isCompleted) result.completeError(error, stackTrace);
    }
  });
  input.addEventListener('cancel', (_) {
    if (!result.isCompleted) result.complete(null);
  });
  try {
    input.click();
    return await result.future;
  } finally {
    input.remove();
  }
}
