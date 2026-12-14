import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/supplier_ledger_models.dart';
import '../../../l10n/catalog.dart';

/// Builds and exports an official printable A4 Supplier Statement PDF.
class SupplierStatementPdfService {
  static Future<Uint8List> buildStatementPdf({
    required SupplierStatementModel statement,
    String pharmacyName = 'MediShop Pharmacy',
  }) async {
    final pdf = pw.Document();

    String fmtAmt(double v) => 'Rs. ${v.toStringAsFixed(2)}';

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    pharmacyName,
                    style: pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    tx('SUPPLIER LEDGER STATEMENT'),
                    style: pw.TextStyle(
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.teal800,
                    ),
                  ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'Supplier: ${statement.supplierName}',
                    style: pw.TextStyle(
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  if (statement.phone != null && statement.phone!.isNotEmpty)
                    pw.Text(
                      'Phone: ${statement.phone}',
                      style: const pw.TextStyle(fontSize: 9),
                    ),
                  pw.Text(
                    'Period: ${statement.fromDate ?? 'Start'} to ${statement.toDate ?? 'Today'}',
                    style: const pw.TextStyle(fontSize: 9),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: pw.BorderRadius.circular(4),
              border: pw.Border.all(color: PdfColors.grey300),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                _kpiBox('Opening Balance', fmtAmt(statement.openingBalance)),
                _kpiBox(
                  'Total Purchases',
                  fmtAmt(statement.summary.totalPurchases),
                ),
                _kpiBox(
                  'Total Payments',
                  fmtAmt(statement.summary.totalPayments),
                ),
                _kpiBox(
                  'Gross Payable',
                  fmtAmt(statement.summary.grossOutstandingPayable),
                ),
                _kpiBox(
                  'Available Advance',
                  fmtAmt(statement.summary.availableAdvance),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 16),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 8.5,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.teal800),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            cellAlignments: {
              0: pw.Alignment.centerLeft,
              1: pw.Alignment.centerLeft,
              2: pw.Alignment.centerLeft,
              3: pw.Alignment.centerRight,
              4: pw.Alignment.centerRight,
              5: pw.Alignment.centerRight,
            },
            headers: const [
              'Date',
              'Type',
              'Reference / Description',
              'Debit',
              'Credit',
              'Running Bal',
            ],
            data: statement.entries.map((e) {
              final ref = (e.referenceNumber != null &&
                      e.referenceNumber!.isNotEmpty)
                  ? '${e.referenceNumber} - ${e.description}'
                  : e.description;
              return [
                e.entryDate,
                e.transactionType,
                ref,
                e.debitAmount > 0 ? fmtAmt(e.debitAmount) : '-',
                e.creditAmount > 0 ? fmtAmt(e.creditAmount) : '-',
                fmtAmt(e.runningBalance),
              ];
            }).toList(),
          ),
          pw.SizedBox(height: 14),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Closing Balance: ${fmtAmt(statement.closingBalance)} '
              '(${statement.closingBalance >= 0 ? 'Payable' : 'Advance'})',
              style: pw.TextStyle(
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );

    return pdf.save();
  }

  static pw.Widget _kpiBox(String label, String value) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          label,
          style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey700),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          value,
          style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold),
        ),
      ],
    );
  }

  static Future<String?> exportStatementPdf({
    required SupplierStatementModel statement,
    String pharmacyName = 'MediShop Pharmacy',
  }) async {
    final bytes = await buildStatementPdf(
      statement: statement,
      pharmacyName: pharmacyName,
    );
    final safeName = statement.supplierName
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    return FileSaver.instance.saveFile(
      name: 'Supplier_Statement_$safeName',
      bytes: bytes,
      fileExtension: 'pdf',
      mimeType: MimeType.pdf,
    );
  }
}
