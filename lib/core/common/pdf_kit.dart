// Shared PDF building blocks for every RentShield report.
// Pure Dart (package:pdf) - no Flutter, no dart:io. Output is always in-memory Uint8List.
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'disclaimer.dart';

/// The built-in PDF Type1 fonts only cover Latin-1. Every string that goes into a
/// PDF must pass through [pdfSafe] so glyphs like the Rupee sign or em dash never
/// render as blanks. Limitation: ASCII fallback; bundle a TTF if Devanagari PDFs are needed.
String pdfSafe(String input) {
  const replacements = {
    '₹': 'Rs.', // Rupee sign
    '—': '-', // em dash
    '–': '-', // en dash
    '‘': "'",
    '’': "'",
    '“': '"',
    '”': '"',
    '•': '*', // bullet
    '…': '...',
    ' ': ' ',
    '→': '->',
    '✓': 'OK',
    '✔': 'OK',
    '✗': 'X',
  };
  final sb = StringBuffer();
  for (final rune in input.runes) {
    final ch = String.fromCharCode(rune);
    final rep = replacements[ch];
    if (rep != null) {
      sb.write(rep);
    } else if (rune == 0x0A || rune == 0x09 || (rune >= 0x20 && rune <= 0xFF)) {
      sb.write(ch);
    } else {
      sb.write('?');
    }
  }
  return sb.toString();
}

final _inr = NumberFormat.decimalPattern('en_IN');

/// Indian digit grouping, e.g. 123456.7 -> "Rs. 1,23,457" (rounded to the rupee).
String inr(num amount, {bool symbol = true}) {
  final s = _inr.format(amount.round());
  return symbol ? 'Rs. $s' : s;
}

/// Same as [inr] but keeps paise, e.g. "Rs. 1,234.50".
String inrPaise(num amount) {
  final f = NumberFormat('#,##,##0.00', 'en_IN');
  return 'Rs. ${f.format(amount)}';
}

final _date = DateFormat('dd MMM yyyy');
String fmtDate(DateTime d) => _date.format(d);
String fmtDateTimeUtc(DateTime d) =>
    '${DateFormat('dd MMM yyyy, HH:mm:ss').format(d.toUtc())} UTC';

/// Brand colours used across reports.
class PdfBrand {
  static const primary = PdfColor.fromInt(0xFF1B5E52); // deep teal
  static const accent = PdfColor.fromInt(0xFFE0F2EF);
  static const red = PdfColor.fromInt(0xFFC62828);
  static const amber = PdfColor.fromInt(0xFFF9A825);
  static const green = PdfColor.fromInt(0xFF2E7D32);
  static const grey = PdfColor.fromInt(0xFF616161);
}

/// Standard report header: brand bar + title + optional subtitle + generated stamp.
pw.Widget pdfHeader(String title, {String? subtitle, DateTime? generatedAt}) {
  final at = generatedAt ?? DateTime.now();
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        color: PdfBrand.primary,
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text('RentShield',
                style: pw.TextStyle(
                    color: PdfColors.white,
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 14)),
            pw.Text(pdfSafe('Generated ${fmtDateTimeUtc(at)}'),
                style: const pw.TextStyle(color: PdfColors.white, fontSize: 8)),
          ],
        ),
      ),
      pw.SizedBox(height: 10),
      pw.Text(pdfSafe(title),
          style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
      if (subtitle != null) ...[
        pw.SizedBox(height: 2),
        pw.Text(pdfSafe(subtitle),
            style: const pw.TextStyle(fontSize: 10, color: PdfBrand.grey)),
      ],
      pw.SizedBox(height: 8),
      pw.Divider(color: PdfBrand.primary, thickness: 1),
    ],
  );
}

/// Section heading inside a report.
pw.Widget pdfSection(String title) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 10, bottom: 4),
      child: pw.Text(pdfSafe(title),
          style: pw.TextStyle(
              fontSize: 12,
              fontWeight: pw.FontWeight.bold,
              color: PdfBrand.primary)),
    );

/// Two-column key/value table.
pw.Widget pdfKeyValues(List<MapEntry<String, String>> rows) => pw.TableHelper.fromTextArray(
      data: [
        for (final r in rows) [pdfSafe(r.key), pdfSafe(r.value)]
      ],
      cellStyle: const pw.TextStyle(fontSize: 9),
      cellAlignment: pw.Alignment.centerLeft,
      columnWidths: {0: const pw.FlexColumnWidth(2), 1: const pw.FlexColumnWidth(3)},
      border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
      headerCount: 0,
    );

/// Generic table with header row.
pw.Widget pdfTable(List<String> headers, List<List<String>> rows) => pw.TableHelper.fromTextArray(
      headers: headers.map(pdfSafe).toList(),
      data: [for (final r in rows) r.map(pdfSafe).toList()],
      headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
      headerDecoration: const pw.BoxDecoration(color: PdfBrand.primary),
      cellStyle: const pw.TextStyle(fontSize: 8.5),
      cellAlignment: pw.Alignment.centerLeft,
      border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
    );

/// Signature / acknowledgement blocks, one per party (e.g. ['Tenant', 'Landlord']).
pw.Widget pdfSignatureBlocks(List<String> parties, {String? note}) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        if (note != null)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 8),
            child: pw.Text(pdfSafe(note), style: const pw.TextStyle(fontSize: 9)),
          ),
        pw.Row(
          children: [
            for (final p in parties)
              pw.Expanded(
                child: pw.Container(
                  margin: const pw.EdgeInsets.only(right: 12),
                  padding: const pw.EdgeInsets.all(8),
                  height: 70,
                  decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey500, width: 0.6)),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(pdfSafe('$p - Signature & Date'),
                          style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                      pw.Text(pdfSafe('Name: ______________________'), style: const pw.TextStyle(fontSize: 8)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );

/// Footer with disclaimer + page numbers. Use as `footer: pdfFooter` in pw.MultiPage.
pw.Widget pdfFooter(pw.Context context) => pw.Column(
      children: [
        pw.Divider(color: PdfColors.grey400, thickness: 0.5),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Text(pdfSafe(kLegalDisclaimerShort),
                  style: const pw.TextStyle(fontSize: 7, color: PdfBrand.grey)),
            ),
            pw.Text('Page ${context.pageNumber} of ${context.pagesCount}',
                style: const pw.TextStyle(fontSize: 7, color: PdfBrand.grey)),
          ],
        ),
      ],
    );

/// Builds a standard A4 multi-page report and returns its bytes.
Future<Uint8List> buildReportPdf({
  required String title,
  String? subtitle,
  required List<pw.Widget> body,
  DateTime? generatedAt,
  String? author,
}) async {
  final doc = pw.Document(title: pdfSafe(title), author: author ?? 'RentShield', creator: 'RentShield');
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      header: (_) => pw.SizedBox(),
      footer: pdfFooter,
      build: (_) => [
        pdfHeader(title, subtitle: subtitle, generatedAt: generatedAt),
        ...body,
      ],
    ),
  );
  return doc.save();
}

/// True when [bytes] look like a complete PDF file (header + EOF marker).
bool isValidPdf(Uint8List bytes) {
  if (bytes.length < 100) return false;
  final head = String.fromCharCodes(bytes.sublist(0, 5));
  final tail = String.fromCharCodes(bytes.sublist(bytes.length - 32));
  return head == '%PDF-' && tail.contains('%%EOF');
}
