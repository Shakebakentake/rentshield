// Exit stage: deposit refund maths, move-out vs Day-1 photo comparison and the
// state-aware Deposit Refund Demand (PDF + WhatsApp). Pure Dart (VM + web).
import 'dart:math';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../common/disclaimer.dart';
import '../common/lease_terms.dart';
import '../common/pdf_kit.dart';
import '../rules/state_rule_engine.dart';
import '../vault/evidence_service.dart';

/// Refund window requested from the landlord when the state sets no statutory one.
const kRequestedRefundDays = 30;

/// How a deduction claimed against the deposit is treated.
enum DeductionCategory {
  unpaidRent('Unpaid rent'),
  unpaidUtility('Unpaid utility bill'),
  agreedDamage('Agreed damage'),

  /// Claimed by the landlord but not accepted by the tenant: listed, never deducted.
  disputed('Disputed');

  const DeductionCategory(this.label);

  final String label;
}

/// One deduction claimed against the security deposit.
class DeductionItem {
  DeductionItem({
    required this.id,
    required this.label,
    required this.amount,
    required this.category,
    List<String> evidenceIds = const [],
    this.note = '',
  }) : evidenceIds = List.unmodifiable(evidenceIds);

  final String id;
  final String label;

  /// Rupees, >= 0.
  final double amount;
  final DeductionCategory category;
  final List<String> evidenceIds;

  /// For disputed items: the tenant's reason for rejecting it.
  final String note;

  DeductionItem copyWith({
    String? label,
    double? amount,
    DeductionCategory? category,
    List<String>? evidenceIds,
    String? note,
  }) =>
      DeductionItem(
        id: id,
        label: label ?? this.label,
        amount: amount ?? this.amount,
        category: category ?? this.category,
        evidenceIds: evidenceIds ?? this.evidenceIds,
        note: note ?? this.note,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'amount': amount,
        'category': category.name,
        'evidenceIds': evidenceIds,
        'note': note,
      };

  factory DeductionItem.fromJson(Map<String, dynamic> j) => DeductionItem(
        id: j['id'] as String,
        label: j['label'] as String? ?? '',
        amount: (j['amount'] as num? ?? 0).toDouble(),
        category: DeductionCategory.values.asNameMap()[j['category']] ?? DeductionCategory.disputed,
        evidenceIds: [for (final e in (j['evidenceIds'] as List? ?? const [])) e as String],
        note: j['note'] as String? ?? '',
      );
}

/// Result of the deposit refund calculation.
///
/// Rounding: every amount (deposit included) is rounded to the paisa (2 decimals)
/// to cancel floating-point noise. PDFs and messages print whole-rupee amounts
/// as "Rs. 1,00,000" and keep paise otherwise ("Rs. 3,000.50"), so the printed
/// lines always add up.
class RefundComputation {
  RefundComputation({
    required this.deposit,
    required List<DeductionItem> items,
    required this.handoverDate,
    required this.unpaidRent,
    required this.unpaidUtilities,
    required this.agreedDeductions,
    required this.disputedTotal,
    required this.netRefundable,
    required this.tenantOwes,
    required this.dueDate,
    required this.dueDateIsStatutory,
    required this.delayInterestPctPa,
    required this.interestPerDayAfterDue,
  }) : items = List.unmodifiable(items);

  /// Computes the refund for [deposit] against [items], due per [rule].
  ///
  /// Due date: [handoverDate] + [StateRule.depositRefundDays] calendar days
  /// (statutory); when the rule has no timeline, + [kRequestedRefundDays] ("requested").
  /// Throws [ArgumentError] for negative or non-finite amounts.
  factory RefundComputation.compute({
    required double deposit,
    required List<DeductionItem> items,
    required DateTime handoverDate,
    required StateRule rule,
    double delayInterestPctPa = 0,
  }) {
    _checkAmount(deposit, 'deposit');
    _checkAmount(delayInterestPctPa, 'delayInterestPctPa');
    for (final i in items) {
      _checkAmount(i.amount, 'items[${i.id}].amount');
    }
    double sum(DeductionCategory c) =>
        _paise(items.where((i) => i.category == c).fold(0.0, (s, i) => s + i.amount));

    final paid = _paise(deposit);
    final rent = sum(DeductionCategory.unpaidRent);
    final utilities = sum(DeductionCategory.unpaidUtility);
    final agreed = sum(DeductionCategory.agreedDamage);
    final remainder = _paise(paid - rent - utilities - agreed);
    final net = max(0.0, remainder);
    final days = rule.depositRefundDays;
    final n = days ?? kRequestedRefundDays;
    final h = handoverDate;
    return RefundComputation(
      deposit: paid,
      items: items,
      handoverDate: handoverDate,
      unpaidRent: rent,
      unpaidUtilities: utilities,
      agreedDeductions: agreed,
      disputedTotal: sum(DeductionCategory.disputed),
      netRefundable: net,
      tenantOwes: max(0.0, -remainder),
      dueDate: h.isUtc ? DateTime.utc(h.year, h.month, h.day + n) : DateTime(h.year, h.month, h.day + n),
      dueDateIsStatutory: days != null,
      delayInterestPctPa: delayInterestPctPa,
      interestPerDayAfterDue: _paise(net * delayInterestPctPa / 100 / 365),
    );
  }

  final double deposit;
  final List<DeductionItem> items;

  /// Date vacant possession and keys were handed back.
  final DateTime handoverDate;
  final double unpaidRent;
  final double unpaidUtilities;
  final double agreedDeductions;

  /// Sum of disputed items: shown in the demand but NOT deducted.
  final double disputedTotal;

  /// max(0, deposit - unpaidRent - unpaidUtilities - agreedDeductions).
  final double netRefundable;

  /// Amount by which accepted deductions exceed the deposit (else 0).
  final double tenantOwes;

  /// Date-only (midnight) refund deadline.
  final DateTime dueDate;

  /// True when [dueDate] comes from the state rule; false when it is our 30-day request.
  final bool dueDateIsStatutory;
  final double delayInterestPctPa;

  /// Simple interest per day on [netRefundable] after [dueDate] (rate / 365).
  final double interestPerDayAfterDue;

  /// "statutory" or "requested".
  String get dueDateLabel => dueDateIsStatutory ? 'statutory' : 'requested';

  /// Total accepted deductions (rent + utilities + agreed damage).
  double get acceptedDeductions => _paise(unpaidRent + unpaidUtilities + agreedDeductions);

  List<DeductionItem> get disputedItems =>
      items.where((i) => i.category == DeductionCategory.disputed).toList();

  Map<String, dynamic> toJson() => {
        'deposit': deposit,
        'items': [for (final i in items) i.toJson()],
        'handoverDate': handoverDate.toIso8601String(),
        'unpaidRent': unpaidRent,
        'unpaidUtilities': unpaidUtilities,
        'agreedDeductions': agreedDeductions,
        'disputedTotal': disputedTotal,
        'netRefundable': netRefundable,
        'tenantOwes': tenantOwes,
        'dueDate': dueDate.toIso8601String(),
        'dueDateIsStatutory': dueDateIsStatutory,
        'delayInterestPctPa': delayInterestPctPa,
        'interestPerDayAfterDue': interestPerDayAfterDue,
      };

  factory RefundComputation.fromJson(Map<String, dynamic> j) {
    double d(String k) => (j[k] as num? ?? 0).toDouble();
    return RefundComputation(
      deposit: d('deposit'),
      items: [
        for (final i in (j['items'] as List? ?? const []))
          DeductionItem.fromJson((i as Map).cast<String, dynamic>()),
      ],
      handoverDate: DateTime.parse(j['handoverDate'] as String),
      unpaidRent: d('unpaidRent'),
      unpaidUtilities: d('unpaidUtilities'),
      agreedDeductions: d('agreedDeductions'),
      disputedTotal: d('disputedTotal'),
      netRefundable: d('netRefundable'),
      tenantOwes: d('tenantOwes'),
      dueDate: DateTime.parse(j['dueDate'] as String),
      dueDateIsStatutory: j['dueDateIsStatutory'] as bool? ?? false,
      delayInterestPctPa: d('delayInterestPctPa'),
      interestPerDayAfterDue: d('interestPerDayAfterDue'),
    );
  }

  static double _paise(double v) => (v * 100).round() / 100;

  static void _checkAmount(double v, String name) {
    if (!v.isFinite || v < 0) throw ArgumentError.value(v, name, 'must be a finite amount >= 0');
  }
}

/// Move-out finding for one photographed spot compared with Day-1.
enum ComparisonVerdict {
  unchanged('Unchanged'),
  normalWearAndTear('Normal wear & tear'),
  damage('Damage'),
  improved('Improved');

  const ComparisonVerdict(this.label);

  final String label;
}

/// Pairs a Day-1 record with its move-out counterpart and the verdict.
class MoveOutComparison {
  const MoveOutComparison({
    required this.moveInRecordId,
    this.moveOutRecordId,
    required this.room,
    required this.title,
    required this.verdict,
    this.note = '',
  });

  final String moveInRecordId;

  /// null when the spot was not re-photographed at move-out.
  final String? moveOutRecordId;
  final String room;
  final String title;
  final ComparisonVerdict verdict;
  final String note;

  Map<String, dynamic> toJson() => {
        'moveInRecordId': moveInRecordId,
        'moveOutRecordId': moveOutRecordId,
        'room': room,
        'title': title,
        'verdict': verdict.name,
        'note': note,
      };

  factory MoveOutComparison.fromJson(Map<String, dynamic> j) => MoveOutComparison(
        moveInRecordId: j['moveInRecordId'] as String,
        moveOutRecordId: j['moveOutRecordId'] as String?,
        room: j['room'] as String? ?? '',
        title: j['title'] as String? ?? '',
        verdict: ComparisonVerdict.values.asNameMap()[j['verdict']] ?? ComparisonVerdict.unchanged,
        note: j['note'] as String? ?? '',
      );
}

/// Opening (Day-1) and closing (move-out) reading of one meter.
class MeterClosing {
  const MeterClosing({required this.meterType, required this.openingValue, required this.closingValue});

  final String meterType;
  final double openingValue;
  final double closingValue;

  /// closing - opening; negative means the meter was reset or replaced.
  double get unitsConsumed => closingValue - openingValue;

  Map<String, dynamic> toJson() =>
      {'meterType': meterType, 'openingValue': openingValue, 'closingValue': closingValue};

  factory MeterClosing.fromJson(Map<String, dynamic> j) => MeterClosing(
        meterType: j['meterType'] as String? ?? '',
        openingValue: (j['openingValue'] as num? ?? 0).toDouble(),
        closingValue: (j['closingValue'] as num? ?? 0).toDouble(),
      );
}

/// The agreement / Act the deposit claim rests on. The MH preset cites a registered
/// leave and licence agreement, so an unregistered one cites Section 55 instead of
/// contradicting the Section 55(2) paragraph.
String _citation(LeaseTerms lease, StateRule rule) => rule.code == 'MH' && !lease.registered
    ? 'the leave and licence agreement read with Section 55 of the Maharashtra Rent Control Act, 1999'
    : rule.demandCitation;

/// True once [at]'s calendar day is after the date-only [due]: the due day itself is not late.
bool _pastDue(DateTime due, DateTime at) =>
    DateTime.utc(at.year, at.month, at.day).isAfter(DateTime.utc(due.year, due.month, due.day));

/// Whole rupees as "Rs. 1,00,000", otherwise with paise ("Rs. 3,000.50"), so that
/// independently printed amounts still add up.
String _money(double v) => v == v.roundToDouble() ? inr(v) : inrPaise(v);

/// State-tailored legal-basis paragraphs used in the demand letter.
/// [now] (default: current time) decides "fell due" vs "falls due" by calendar day.
List<String> refundLegalBasis(LeaseTerms lease, StateRule rule, RefundComputation c, {DateTime? now}) {
  final at = now ?? DateTime.now();
  final due = fmtDate(c.dueDate);
  return [
    'The security deposit is refundable under ${_citation(lease, rule)}. ${rule.depositRefundText}',
    if (rule.mtaAdopted)
      'Under the ${rule.frameworkShort}, the security deposit must be refunded on the landlord taking '
          'over vacant possession of the premises, subject only to lawful deductions. Vacant possession '
          'was handed over on ${fmtDate(c.handoverDate)}.',
    if (rule.code == 'MH')
      lease.registered
          ? 'The premises were let under a leave and licence agreement registered under Section 55 of the '
              'Maharashtra Rent Control Act, 1999, whose terms bind both parties.'
          : 'Section 55 of the Maharashtra Rent Control Act, 1999 requires every leave and licence '
              'agreement to be registered, and places that responsibility on the landlord. As the agreement '
              'was not registered, under Section 55(2) the licensee\'s version of the terms prevails.',
    c.dueDateIsStatutory
        ? 'Accordingly, the refund ${_pastDue(c.dueDate, at) ? 'fell' : 'falls'} due on $due.'
        : 'As no statutory refund timeline applies, I request the refund within $kRequestedRefundDays '
            'days of handover, i.e. by $due.',
    'Only unpaid rent, unpaid utility charges and damage beyond normal wear and tear that is agreed or '
        'proven may be deducted. Normal wear and tear, and defects recorded in the Day-1 condition report '
        'at possession, cannot be deducted.',
  ];
}

/// Builds the "Move-Out Inspection & Deposit Refund Demand" letter as PDF bytes.
///
/// Records and photos are looked up by id in [recordsById] and by
/// [EvidenceRecord.photoBlobId] in [photoBytesById]; missing ones show placeholders.
Future<Uint8List> buildMoveOutDemandPdf({
  required LeaseTerms lease,
  required StateRule rule,
  required RefundComputation computation,
  required List<MoveOutComparison> comparisons,
  required Map<String, EvidenceRecord> recordsById,
  required Map<String, Uint8List> photoBytesById,
  List<MeterClosing> meters = const [],
  String? refundAccountDetails,
  DateTime? generatedAt,
}) {
  final at = generatedAt ?? DateTime.now();
  final c = computation;
  final dueText = _pastDue(c.dueDate, at)
      ? 'immediately, the refund having fallen due on ${fmtDate(c.dueDate)}'
      : 'on or before ${fmtDate(c.dueDate)}';
  final account =
      refundAccountDetails == null ? 'my bank account / UPI ID (details available on request)' : pdfClip(refundAccountDetails);
  final counts = {
    for (final v in ComparisonVerdict.values) v: comparisons.where((x) => x.verdict == v).length,
  };
  final disputed = c.disputedItems;

  final body = <pw.Widget>[
    pdfKeyValues([
      MapEntry('To', '${lease.landlordName} (Landlord)'),
      MapEntry('Premises', '${lease.flatLabel}, ${lease.propertyAddress}'),
      MapEntry('From', '${lease.tenantName} (Tenant)'),
      MapEntry('Date', fmtDate(at)),
      MapEntry('Subject', 'Refund of security deposit of ${_money(c.deposit)} for ${lease.flatLabel}'),
    ]),
    pdfSection('Facts'),
    _para('1. I took possession of the premises on ${fmtDate(lease.possessionDate)} under '
        '${rule.code == 'MH' ? 'a leave and licence agreement' : 'a tenancy agreement'} at a monthly '
        'rent of ${inr(lease.monthlyRent)}, and paid a security deposit of ${_money(c.deposit)}.'),
    _para('2. On ${fmtDate(c.handoverDate)} I handed over vacant and peaceful possession of the premises '
        'and returned all keys.'),
    if (comparisons.isNotEmpty)
      _para('3. The premises were inspected at move-out and compared with the Day-1 condition report. '
          'Timestamped, SHA-256 sealed photographs are reproduced below: '
          '${counts[ComparisonVerdict.unchanged]} unchanged, '
          '${counts[ComparisonVerdict.normalWearAndTear]} normal wear and tear, '
          '${counts[ComparisonVerdict.damage]} damage, ${counts[ComparisonVerdict.improved]} improved.'),
    pdfSection('Legal basis'),
    for (final p in refundLegalBasis(lease, rule, c, now: at)) _para(p),
    if (comparisons.isNotEmpty) ...[
      pdfSection('Move-out inspection vs Day-1'),
      _comparisonTable(comparisons, recordsById, photoBytesById),
    ],
    if (meters.isNotEmpty) ...[
      pdfSection('Meter closing readings'),
      pdfTable(['Meter', 'Opening (Day-1)', 'Closing (move-out)', 'Units consumed'], [
        for (final m in meters)
          [
            pdfClip(m.meterType, 120),
            _num.format(m.openingValue),
            _num.format(m.closingValue),
            _num.format(m.unitsConsumed),
          ],
      ]),
    ],
    pdfSection('Deposit computation'),
    pdfTable(['Particulars', 'Amount'], [
      ['Security deposit paid', _money(c.deposit)],
      ['Less: unpaid rent', '- ${_money(c.unpaidRent)}'],
      ['Less: unpaid utilities', '- ${_money(c.unpaidUtilities)}'],
      ['Less: agreed damage', '- ${_money(c.agreedDeductions)}'],
      ['Net refundable to tenant', _money(c.netRefundable)],
      if (c.tenantOwes > 0) ['Balance payable by tenant', _money(c.tenantOwes)],
      ['Disputed claims (not accepted, not deducted)', _money(c.disputedTotal)],
      ['Refund due date', '${fmtDate(c.dueDate)} (${c.dueDateLabel})'],
      if (c.interestPerDayAfterDue > 0)
        [
          'Delay interest after due date',
          '${_num.format(c.delayInterestPctPa)}% p.a. = ${inrPaise(c.interestPerDayAfterDue)} per day',
        ],
    ]),
    if (c.items.isNotEmpty) ...[
      pdfSection('Itemised deductions'),
      pdfFlexTable(['Deduction', 'Category', 'Amount', 'Tenant position', 'Reason / evidence'], [
        for (final i in c.items)
          [
            pdfClip(i.label, 120),
            i.category.label,
            _money(i.amount),
            i.category == DeductionCategory.disputed ? 'Rejected' : 'Accepted',
            [
              if (i.note.isNotEmpty) pdfClip(i.note),
              if (i.evidenceIds.isNotEmpty) '${i.evidenceIds.length} evidence record(s)',
            ].join('; '),
          ],
      ], const [2.2, 1.6, 1.3, 1.1, 3.5]),
    ],
    pdfSection('Demand'),
    if (c.netRefundable > 0)
      _para('I therefore call upon you to pay ${_money(c.netRefundable)}, being the net refundable security '
          'deposit, $dueText, to: $account.'
          '${c.interestPerDayAfterDue > 0 ? ' Any delay will attract interest at ${_num.format(c.delayInterestPctPa)}% per annum (${inrPaise(c.interestPerDayAfterDue)} per day) from the due date until payment.' : ''}')
    else if (c.tenantOwes > 0)
      _para('After the deductions I accept, ${_money(c.tenantOwes)} remains payable by me. I will pay it on '
          'receiving your written, itemised confirmation of those deductions.')
    else
      _para('After the deductions I accept, no balance remains on either side. Please confirm closure of '
          'the deposit account in writing.'),
    // One bounded paragraph per claim: package:pdf cannot split a padded paragraph
    // across pages, so a single paragraph holding every reason could overflow.
    if (disputed.isNotEmpty) _para('I reject the following claims, totalling ${_money(c.disputedTotal)}:'),
    for (final d in disputed)
      _para('- ${pdfClip(d.label, 120)} (${_money(d.amount)}): ${d.note.isEmpty ? 'not agreed and not '
          'supported by evidence of damage beyond normal wear and tear' : pdfClip(d.note)}.'),
    // Recovery is threatened only when money is actually demanded.
    if (c.netRefundable > 0)
      _para('If the amount is not paid as demanded, I shall be constrained to approach the '
          '${rule.disputeForum} for recovery of the deposit with interest and costs, without further '
          'notice to you.')
    else if (disputed.isNotEmpty)
      _para('If you pursue the rejected claims, I shall contest them before the ${rule.disputeForum}.'),
    pw.SizedBox(height: 8),
    pdfSignatureBlocks(['Tenant', 'Landlord (receipt)']),
    pw.SizedBox(height: 8),
    pw.Text(pdfSafe(kLegalDisclaimer), style: const pw.TextStyle(fontSize: 7, color: PdfBrand.grey)),
  ];

  return buildReportPdf(
    title: 'Move-Out Inspection & Deposit Refund Demand',
    subtitle: '${lease.flatLabel}, ${lease.propertyAddress}',
    body: body,
    generatedAt: at,
  );
}

/// Short WhatsApp version of the refund demand (send with the PDF attached).
String buildRefundDemandWhatsApp(LeaseTerms lease, RefundComputation c, StateRule rule) => [
      'Dear ${lease.landlordName},',
      '',
      'I handed over vacant possession of ${lease.flatLabel} and returned all keys on '
          '${fmtDate(c.handoverDate)}. As per ${_citation(lease, rule)}, please refund my security deposit.',
      '',
      'Deposit: ${_money(c.deposit)}',
      'Accepted deductions: ${_money(c.acceptedDeductions)}',
      if (c.netRefundable > 0)
        'Net refundable: ${_money(c.netRefundable)}, due by ${fmtDate(c.dueDate)} (${c.dueDateLabel})'
      else if (c.tenantOwes > 0)
        'Balance payable by me: ${_money(c.tenantOwes)} - please share the itemised statement'
      else
        'Net refundable: ${inr(0)}',
      if (c.disputedTotal > 0) 'Disputed claims (not accepted): ${_money(c.disputedTotal)}',
      '',
      'The move-out inspection report with timestamped, hash-verified photos is attached.',
      '',
      'Regards,',
      lease.tenantName,
    ].join('\n');

// Pinned to en_US so an app locale with native digits (e.g. 'mr') cannot reach the PDF.
final _num = NumberFormat('0.###', 'en_US');

String _prefix16(String? hex) => hex == null ? '-' : hex.substring(0, min(16, hex.length));

pw.Widget _para(String text) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      child: pw.Text(pdfSafe(text), style: const pw.TextStyle(fontSize: 9)),
    );

pw.Widget _cell(String text, {double size = 7, PdfColor color = PdfColors.black, bool bold = false}) =>
    pw.Text(
      pdfSafe(text),
      style: pw.TextStyle(fontSize: size, color: color, fontWeight: bold ? pw.FontWeight.bold : null),
    );

PdfColor _verdictColor(ComparisonVerdict v) => switch (v) {
      ComparisonVerdict.damage => PdfBrand.red,
      ComparisonVerdict.normalWearAndTear => PdfBrand.amber,
      ComparisonVerdict.unchanged || ComparisonVerdict.improved => PdfBrand.green,
    };

pw.Widget _comparisonTable(
  List<MoveOutComparison> comparisons,
  Map<String, EvidenceRecord> recordsById,
  Map<String, Uint8List> photoBytesById,
) {
  Uint8List? bytesOf(EvidenceRecord? r) => r?.photoBlobId == null ? null : photoBytesById[r!.photoBlobId];
  pw.Widget pad(pw.Widget w) => pw.Padding(padding: const pw.EdgeInsets.all(4), child: w);
  pw.Widget thumb(EvidenceRecord? r) =>
      pad(r == null ? _cell('Not photographed') : evidenceThumbnail(bytesOf(r), width: 107, height: 80));
  List<pw.Widget> evidenceLines(String label, EvidenceRecord? r) => r == null
      ? [_cell('$label: no record', bold: true)]
      : [
          _cell(label, bold: true),
          _cell(fmtDateTimeUtc(r.capturedAtUtc), size: 6.5),
          _cell('SHA-256 ${_prefix16(r.photoSha256)}', size: 6.5),
          _cell(integrityLabel(r, bytesOf(r)), size: 6.5),
        ];

  pw.TableRow row(MoveOutComparison cmp) {
    final moveIn = recordsById[cmp.moveInRecordId];
    final moveOut = cmp.moveOutRecordId == null ? null : recordsById[cmp.moveOutRecordId];
    return pw.TableRow(children: [
      thumb(moveIn),
      thumb(moveOut),
      pad(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        _cell(pdfClip('${cmp.room} - ${cmp.title}', 120), size: 8, bold: true),
        _cell(cmp.verdict.label, size: 8, color: _verdictColor(cmp.verdict), bold: true),
        if (cmp.note.isNotEmpty) _cell(pdfClip(cmp.note)),
      ])),
      pad(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        ...evidenceLines('Day-1', moveIn),
        pw.SizedBox(height: 3),
        ...evidenceLines('Move-out', moveOut),
      ])),
    ]);
  }

  return pw.Table(
    border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
    columnWidths: const {
      0: pw.FixedColumnWidth(115),
      1: pw.FixedColumnWidth(115),
      2: pw.FlexColumnWidth(1),
      3: pw.FlexColumnWidth(1.2),
    },
    children: [
      pw.TableRow(
        decoration: const pw.BoxDecoration(color: PdfBrand.primary),
        children: [
          for (final h in ['Day-1 (move-in)', 'Move-out', 'Item & verdict', 'Hashes & timestamps'])
            pad(_cell(h, size: 8, color: PdfColors.white, bold: true)),
        ],
      ),
      for (final cmp in comparisons) row(cmp),
    ],
  );
}
