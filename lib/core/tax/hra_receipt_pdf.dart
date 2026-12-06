// HRA rent receipts - one per month or per tax-year quarter - built in memory as a PDF.
// Pure Dart (package:pdf); no Flutter, no dart:io.
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../common/disclaimer.dart';
import '../common/pdf_kit.dart';
import 'rent_tds_engine.dart';

/// Receipt granularity. Quarters follow the tax year: Apr-Jun, Jul-Sep, Oct-Dec, Jan-Mar.
enum ReceiptPeriod { monthly, quarterly }

/// Annual rent above which the employer needs the landlord's PAN to allow HRA.
const double kHraLandlordPanLimit = 100000;

/// Cash received above this needs a revenue stamp on the receipt.
const double kRevenueStampLimit = 5000;

/// One receipt: all payments whose rent month falls in the receipt's period.
class HraReceipt {
  HraReceipt._(this.periodStart, this.period, this.payments);

  /// First day of the month or quarter.
  final DateTime periodStart;
  final ReceiptPeriod period;

  /// Sorted by rent month, then payment date.
  final List<RentPayment> payments;

  /// Last day of the month or quarter.
  DateTime get periodEnd =>
      DateTime(periodStart.year, periodStart.month + (period == ReceiptPeriod.monthly ? 1 : 3), 0);

  TaxYear get taxYear => TaxYear.forDate(periodStart);

  /// 1 = Apr-Jun ... 4 = Jan-Mar.
  int get quarter => (periodStart.month + 8) % 12 ~/ 3 + 1;

  /// Stable per period, e.g. "HRA/2026-27/M01" (April) or "HRA/2026-27/Q4".
  String get receiptNo => period == ReceiptPeriod.monthly
      ? 'HRA/${taxYear.label}/M${((periodStart.month + 8) % 12 + 1).toString().padLeft(2, '0')}'
      : 'HRA/${taxYear.label}/Q$quarter';

  /// "April 2026" or "Q1 FY 2026-27 (Apr 2026 - Jun 2026)".
  String get periodLabel {
    if (period == ReceiptPeriod.monthly) return DateFormat('MMMM yyyy').format(periodStart);
    final f = DateFormat('MMM yyyy');
    return 'Q$quarter FY ${taxYear.label} (${f.format(periodStart)} - ${f.format(periodEnd)})';
  }

  double get amount => payments.fold(0.0, (s, p) => s + p.amount);

  double get cashAmount =>
      payments.where((p) => p.mode == PaymentMode.cash).fold(0.0, (s, p) => s + p.amount);

  /// Cash above Rs 5,000 needs a Re. 1 revenue stamp signed across by the landlord.
  bool get needsRevenueStamp => cashAmount > kRevenueStampLimit;

  /// e.g. "Rupees Fifty Two Thousand Five Hundred Only".
  String get amountInWords => rupeesInWords(amount);
}

/// Groups [payments] into receipts by [period], in chronological order.
List<HraReceipt> buildHraReceipts(List<RentPayment> payments, {ReceiptPeriod period = ReceiptPeriod.monthly}) {
  final groups = <DateTime, List<RentPayment>>{};
  for (final p in payments) {
    final start = period == ReceiptPeriod.monthly
        ? p.month
        : DateTime(p.month.year, (p.month.month - 1) ~/ 3 * 3 + 1); // tax-year quarters align with calendar quarters
    (groups[start] ??= []).add(p);
  }
  final starts = groups.keys.toList()..sort();
  return [
    for (final s in starts)
      HraReceipt._(
        s,
        period,
        groups[s]!
          ..sort((a, b) {
            final byMonth = a.month.compareTo(b.month);
            return byMonth != 0 ? byMonth : a.paidOn.compareTo(b.paidOn);
          }),
      ),
  ];
}

/// Warnings to show on screen and in the PDF: one per tax year whose rent exceeds
/// Rs 1,00,000 while [landlordPan] is missing (HRA exemption needs the landlord's PAN).
List<String> hraReceiptWarnings({String? landlordPan, required List<RentPayment> payments}) {
  if ((landlordPan?.trim() ?? '').isNotEmpty) return const [];
  final byYear = <TaxYear, double>{};
  for (final p in payments) {
    final ty = TaxYear.forDate(p.month);
    byYear[ty] = (byYear[ty] ?? 0) + p.amount;
  }
  final years = byYear.keys.toList()..sort((a, b) => a.startYear.compareTo(b.startYear));
  return [
    for (final ty in years)
      if (byYear[ty]! > kHraLandlordPanLimit)
        'Landlord PAN missing: rent for tax year ${ty.label} is ${inr(byYear[ty]!)}, above Rs. 1,00,000. '
            'Your employer needs the landlord\'s PAN to allow the HRA exemption - ask the landlord for it.',
  ];
}

/// Indian-system words for [n] >= 0 (lakh/crore), e.g. 52500 -> "Fifty Two Thousand
/// Five Hundred", 100000 -> "One Lakh", 0 -> "Zero". Throws [ArgumentError] if negative.
String numberToIndianWords(int n) {
  if (n < 0) throw ArgumentError.value(n, 'n', 'must be non-negative');
  if (n == 0) return 'Zero';
  final parts = <String>[
    if (n >= 10000000) '${numberToIndianWords(n ~/ 10000000)} Crore',
    if (n ~/ 100000 % 100 > 0) '${_below1000(n ~/ 100000 % 100)} Lakh',
    if (n ~/ 1000 % 100 > 0) '${_below1000(n ~/ 1000 % 100)} Thousand',
    if (n % 1000 > 0) _below1000(n % 1000),
  ];
  return parts.join(' ');
}

/// "Rupees ... Only", with "and ... Paise" when [amount] has paise (rounded to the paisa).
String rupeesInWords(double amount) {
  final paise = (amount * 100).round();
  final p = paise % 100;
  return 'Rupees ${numberToIndianWords(paise ~/ 100)}${p > 0 ? ' and ${numberToIndianWords(p)} Paise' : ''} Only';
}

const _ones = [
  '', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', //
  'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen',
];
const _tens = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];

String _below1000(int n) {
  final r = n % 100;
  return [
    if (n >= 100) '${_ones[n ~/ 100]} Hundred',
    if (r >= 20) _tens[r ~/ 10],
    if (r >= 20 && r % 10 > 0) _ones[r % 10],
    if (r > 0 && r < 20) _ones[r],
  ].join(' ');
}

/// Builds the receipts PDF. [payments] must not be empty ([ArgumentError] otherwise).
///
/// Each receipt shows its number, period, amount in figures and words, every
/// payment's mode and UTR/reference, the landlord's name and PAN, a signature
/// box, and a revenue-stamp box when cash above Rs 5,000 was received. A red
/// warning heads the document when the landlord's PAN is missing and a tax year's
/// rent exceeds Rs 1,00,000.
Future<Uint8List> buildHraReceiptsPdf({
  required String tenantName,
  required String landlordName,
  String? landlordPan,
  required String propertyAddress,
  required List<RentPayment> payments,
  ReceiptPeriod period = ReceiptPeriod.monthly,
  DateTime? generatedAt,
}) async {
  if (payments.isEmpty) throw ArgumentError.value(payments, 'payments', 'must not be empty');
  final receipts = buildHraReceipts(payments, period: period);
  final pan = (landlordPan?.trim() ?? '').isEmpty ? 'Not provided' : landlordPan!.trim().toUpperCase();
  final total = receipts.fold(0.0, (s, r) => s + r.amount);

  return buildReportPdf(
    title: 'Rent Receipts for HRA',
    subtitle: '${period == ReceiptPeriod.monthly ? 'Monthly' : 'Quarterly'} receipts: '
        '${receipts.first.periodLabel} to ${receipts.last.periodLabel}',
    generatedAt: generatedAt,
    body: [
      for (final w in hraReceiptWarnings(landlordPan: landlordPan, payments: payments)) _warningBox(w),
      pdfKeyValues([
        MapEntry('Tenant', tenantName),
        MapEntry('Landlord', landlordName),
        MapEntry('Landlord PAN', pan),
        MapEntry('Property', propertyAddress),
        MapEntry('Receipts', '${receipts.length}'),
        MapEntry('Total rent', _money(total)),
      ]),
      pdfSection('Receipts'),
      for (final r in receipts)
        _receiptBlock(r,
            tenantName: tenantName, landlordName: landlordName, pan: pan, propertyAddress: propertyAddress),
      pdfSection('Notes'),
      _note('Each receipt is valid only when signed by the landlord. Non-cash payments are backed by the '
          'bank/UPI reference shown.'),
      _note('Cash receipts above Rs. 5,000 must carry a Re. 1 revenue stamp signed across by the landlord.'),
      _note(kLegalDisclaimer),
    ],
  );
}

pw.Widget _receiptBlock(
  HraReceipt r, {
  required String tenantName,
  required String landlordName,
  required String pan,
  required String propertyAddress,
}) {
  const small = pw.TextStyle(fontSize: 9);
  return pw.Container(
    margin: const pw.EdgeInsets.only(bottom: 12),
    padding: const pw.EdgeInsets.all(10),
    decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfBrand.primary, width: 0.8)),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(pdfSafe('RENT RECEIPT'),
                style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: PdfBrand.primary)),
            pw.Text(pdfSafe('Receipt No. ${r.receiptNo}'), style: small),
          ],
        ),
        pw.SizedBox(height: 4),
        pw.Text(pdfSafe('Period: ${r.periodLabel} (${fmtDate(r.periodStart)} to ${fmtDate(r.periodEnd)})'),
            style: small),
        pw.SizedBox(height: 6),
        pw.Text(
          pdfSafe('Received with thanks from $tenantName the sum of ${_money(r.amount)} (${r.amountInWords}) '
              'towards rent of $propertyAddress for the period above.'),
          style: const pw.TextStyle(fontSize: 9.5),
        ),
        pw.SizedBox(height: 6),
        pdfTable(
          ['Rent month', 'Paid on', 'Mode', 'UTR / Reference', 'Amount'],
          [
            for (final p in r.payments)
              [
                DateFormat('MMM yyyy').format(p.month),
                fmtDate(p.paidOn),
                p.mode.label,
                (p.reference?.trim() ?? '').isEmpty ? '-' : p.reference!.trim(),
                _money(p.amount),
              ],
          ],
        ),
        pw.SizedBox(height: 6),
        pw.Text(pdfSafe('Landlord: $landlordName     PAN: $pan'), style: small),
        pw.SizedBox(height: 6),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Expanded(child: pdfSignatureBlocks(['Landlord'])),
            if (r.needsRevenueStamp)
              pw.Container(
                width: 72,
                height: 70,
                alignment: pw.Alignment.center,
                decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfBrand.red, width: 0.8)),
                child: pw.Text(pdfSafe('Affix Re. 1\nrevenue stamp'),
                    textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 7, color: PdfBrand.red)),
              ),
          ],
        ),
      ],
    ),
  );
}

pw.Widget _warningBox(String text) => pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 8),
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(
        color: const PdfColor.fromInt(0xFFFFEBEE),
        border: pw.Border.all(color: PdfBrand.red, width: 1),
      ),
      child: pw.Text(pdfSafe('WARNING: $text'),
          style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfBrand.red)),
    );

pw.Widget _note(String text) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 4),
      child: pw.Text(pdfSafe(text), style: const pw.TextStyle(fontSize: 8, color: PdfBrand.grey)),
    );

String _money(double v) => v == v.roundToDouble() ? inr(v) : inrPaise(v);
