class PrescriptionImageFile {
  const PrescriptionImageFile({
    required this.name,
    required this.bytes,
    this.mimeType = '',
  });

  final String name;
  final List<int> bytes;
  final String mimeType;

  static const int maxBytes = 10 * 1024 * 1024;
  static const String validationMessage =
      'Please select a JPG, JPEG, or PNG image up to 10 MB.';

  static bool isSupported({
    required String name,
    required String mimeType,
    required int size,
  }) {
    final extension = name.split('.').last.toLowerCase();
    final allowedExtension = const {'jpg', 'jpeg', 'png'}.contains(extension);
    final normalizedMime = mimeType.toLowerCase();
    final allowedMime =
        normalizedMime.isEmpty ||
        (normalizedMime == 'image/jpeg' &&
            const {'jpg', 'jpeg'}.contains(extension)) ||
        (normalizedMime == 'image/png' && extension == 'png');
    return allowedExtension && allowedMime && size > 0 && size <= maxBytes;
  }
}
