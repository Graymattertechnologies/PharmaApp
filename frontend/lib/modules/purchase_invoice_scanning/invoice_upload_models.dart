import 'dart:typed_data';
import '../../l10n/catalog.dart';

enum InvoiceUploadStatus {
  idle,
  selecting,
  previewReady,
  uploading,
  uploaded,
  error,
}

enum InvoiceSourceType { camera, gallery, pdfDocument }

class InvoiceFileItem {
  final String fileName;
  final int fileSizeBytes;
  final String extension;
  final Uint8List? bytes;
  final InvoiceSourceType sourceType;
  final String? supplierName;
  final String? invoiceNumber;
  final String? invoiceId;
  final String? serverStatus;
  final String? previewUrl;
  final double progress;
  final InvoiceUploadStatus status;
  final String? errorMessage;
  final bool isDuplicate;
  final String? warningMessage;

  const InvoiceFileItem({
    required this.fileName,
    required this.fileSizeBytes,
    required this.extension,
    this.bytes,
    required this.sourceType,
    this.supplierName,
    this.invoiceNumber,
    this.invoiceId,
    this.serverStatus,
    this.previewUrl,
    this.progress = 0.0,
    this.status = InvoiceUploadStatus.idle,
    this.errorMessage,
    this.isDuplicate = false,
    this.warningMessage,
  });

  InvoiceFileItem copyWith({
    String? fileName,
    int? fileSizeBytes,
    String? extension,
    Uint8List? bytes,
    InvoiceSourceType? sourceType,
    String? supplierName,
    String? invoiceNumber,
    String? invoiceId,
    String? serverStatus,
    String? previewUrl,
    double? progress,
    InvoiceUploadStatus? status,
    String? errorMessage,
    bool? isDuplicate,
    String? warningMessage,
  }) {
    return InvoiceFileItem(
      fileName: fileName ?? this.fileName,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      extension: extension ?? this.extension,
      bytes: bytes ?? this.bytes,
      sourceType: sourceType ?? this.sourceType,
      supplierName: supplierName ?? this.supplierName,
      invoiceNumber: invoiceNumber ?? this.invoiceNumber,
      invoiceId: invoiceId ?? this.invoiceId,
      serverStatus: serverStatus ?? this.serverStatus,
      previewUrl: previewUrl ?? this.previewUrl,
      progress: progress ?? this.progress,
      status: status ?? this.status,
      errorMessage: errorMessage ?? this.errorMessage,
      isDuplicate: isDuplicate ?? this.isDuplicate,
      warningMessage: warningMessage ?? this.warningMessage,
    );
  }

  String get formattedSize {
    if (fileSizeBytes < 1024) return '$fileSizeBytes B';
    if (fileSizeBytes < 1024 * 1024) {
      return '${(fileSizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(fileSizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  /// English label; show it through tx() so it follows the app language.
  String get sourceLabel {
    switch (sourceType) {
      case InvoiceSourceType.camera:
        return 'Camera photo';
      case InvoiceSourceType.gallery:
        return 'Gallery image';
      case InvoiceSourceType.pdfDocument:
        return 'PDF document';
    }
  }
}
