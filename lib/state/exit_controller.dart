// Stage 4 (Exit): move-out photo comparison against Day-1, deductions, closing meter
// readings and the deposit refund demand.
import 'dart:typed_data';

import '../core/exit/deposit_refund_engine.dart';
import '../core/vault/evidence_service.dart';
import 'evidence_controller.dart';
import 'feature_controller.dart';
import 'ledger_controller.dart';
import 'tenancy_controller.dart';

/// Exit stage state. Move-out photos are sealed into the [evidence] vault.
class ExitController extends FeatureController {
  ExitController(super.services, this.tenancy, this.evidence, this.ledger);

  final TenancyController tenancy;
  final EvidenceController evidence;

  /// Shared-flat context for the Handover section (settlement lives in [LedgerController]).
  final LedgerController ledger;

  @override
  String get storageKey => 'exit';

  DateTime? _handover;
  bool keysReturned = false;

  /// One per Day-1 record compared, keyed by [MoveOutComparison.moveInRecordId].
  List<MoveOutComparison> comparisons = [];
  List<DeductionItem> deductions = [];
  List<MeterClosing> meterClosings = [];

  /// Where the refund should go, e.g. "UPI: name@bank".
  String refundAccountDetails = '';

  /// Explicit date, else the tenancy's handover date, else today.
  DateTime get handoverDate {
    final now = DateTime.now();
    return _handover ?? tenancy.handoverDate ?? DateTime(now.year, now.month, now.day);
  }

  Future<void> setHandoverDate(DateTime d) async {
    _handover = DateTime(d.year, d.month, d.day);
    await commit();
  }

  Future<void> setKeysReturned(bool v) async {
    keysReturned = v;
    await commit();
  }

  Future<void> setRefundAccountDetails(String v) async {
    refundAccountDetails = v;
    await commit();
  }

  // ---- move-out comparison ----

  MoveOutComparison? comparisonFor(String moveInRecordId) =>
      comparisons.where((c) => c.moveInRecordId == moveInRecordId).firstOrNull;

  /// Seals a move-out photo paired with the Day-1 record and links it in the comparison
  /// (verdict defaults to unchanged until set).
  Future<MoveOutComparison> addMoveOutPhoto(String moveInRecordId, Uint8List bytes, {String note = ''}) async {
    final moveIn = _moveIn(moveInRecordId);
    final out = await evidence.capturePhoto(
        kind: EvidenceKind.moveOut,
        room: moveIn.room,
        title: moveIn.title,
        bytes: bytes,
        note: note,
        pairedWithId: moveInRecordId);
    final old = comparisonFor(moveInRecordId);
    final c = MoveOutComparison(
      moveInRecordId: moveInRecordId,
      moveOutRecordId: out.id,
      room: moveIn.room,
      title: moveIn.title,
      verdict: old?.verdict ?? ComparisonVerdict.unchanged,
      note: old?.note ?? note,
    );
    await _putComparison(c);
    return c;
  }

  /// Works with or without a move-out photo.
  Future<void> setVerdict(String moveInRecordId, ComparisonVerdict verdict, {String? note}) async {
    final old = comparisonFor(moveInRecordId);
    final moveIn = old == null ? _moveIn(moveInRecordId) : null;
    await _putComparison(MoveOutComparison(
      moveInRecordId: moveInRecordId,
      moveOutRecordId: old?.moveOutRecordId,
      room: old?.room ?? moveIn!.room,
      title: old?.title ?? moveIn!.title,
      verdict: verdict,
      note: note ?? old?.note ?? '',
    ));
  }

  Future<void> removeComparison(String moveInRecordId) async {
    comparisons = comparisons.where((c) => c.moveInRecordId != moveInRecordId).toList();
    await commit();
  }

  EvidenceRecord _moveIn(String id) =>
      evidence.recordById(id) ?? (throw ArgumentError.value(id, 'moveInRecordId', 'Unknown Day-1 record'));

  Future<void> _putComparison(MoveOutComparison c) async {
    comparisons = comparisonFor(c.moveInRecordId) == null
        ? [...comparisons, c]
        : [for (final x in comparisons) x.moveInRecordId == c.moveInRecordId ? c : x];
    await commit();
  }

  // ---- deductions ----

  /// Throws ArgumentError for a negative or non-finite amount.
  Future<void> saveDeduction(DeductionItem d) async {
    if (!d.amount.isFinite || d.amount < 0) throw ArgumentError.value(d.amount, 'amount', 'Must be 0 or more');
    deductions = deductions.any((x) => x.id == d.id)
        ? [for (final x in deductions) x.id == d.id ? d : x]
        : [...deductions, d];
    await commit();
  }

  Future<void> removeDeduction(String id) async {
    deductions = deductions.where((d) => d.id != id).toList();
    await commit();
  }

  // ---- meters ----

  /// Day-1 reading per meter type (earliest meter record of that type).
  Map<String, double> get meterOpenings {
    final out = <String, double>{};
    final recs = [...evidence.meterReadings]..sort((a, b) => a.capturedAtUtc.compareTo(b.capturedAtUtc));
    for (final r in recs) {
      if (r.meterType != null && r.meterValue != null) out.putIfAbsent(r.meterType!, () => r.meterValue!);
    }
    return out;
  }

  /// Opening defaults to the Day-1 reading (else [opening], else the closing value).
  Future<void> setMeterClosing(String meterType, double closing, {double? opening}) async {
    final m = MeterClosing(
        meterType: meterType, openingValue: opening ?? meterOpenings[meterType] ?? closing, closingValue: closing);
    meterClosings = [...meterClosings.where((x) => x.meterType != meterType), m];
    await commit();
  }

  Future<void> removeMeterClosing(String meterType) async {
    meterClosings = meterClosings.where((x) => x.meterType != meterType).toList();
    await commit();
  }

  // ---- refund ----

  /// Deposit minus unpaid rent/utilities and agreed damage; disputed items excluded.
  /// Null without a lease.
  RefundComputation? get refundComputation {
    final l = tenancy.lease;
    if (l == null) return null;
    return RefundComputation.compute(
        deposit: l.securityDeposit, items: deductions, handoverDate: handoverDate, rule: tenancy.stateRule);
  }

  /// "Move-Out Inspection & Deposit Refund Demand" PDF. Throws [StateError] without a lease.
  Future<Uint8List> demandPdf() {
    final l = tenancy.lease, c = refundComputation;
    if (l == null || c == null) throw StateError('Activate a lease first.');
    final recs = <String, EvidenceRecord>{
      for (final cmp in comparisons)
        for (final id in [cmp.moveInRecordId, ?cmp.moveOutRecordId])
          id: ?evidence.recordById(id),
    };
    return buildMoveOutDemandPdf(
      lease: l,
      rule: tenancy.stateRule,
      computation: c,
      comparisons: comparisons,
      recordsById: recs,
      photoBytesById: evidence.photosOf(recs.values),
      meters: meterClosings,
      refundAccountDetails: refundAccountDetails.trim().isEmpty ? null : refundAccountDetails,
    );
  }

  /// Null without a lease.
  String? get refundWhatsApp {
    final l = tenancy.lease, c = refundComputation;
    return l == null || c == null ? null : buildRefundDemandWhatsApp(l, c, tenancy.stateRule);
  }

  // ---- alerts ----

  @override
  List<AppAlert> alerts(DateTime now) {
    if (tenancy.stage != LifecycleStage.exit) return const [];
    final c = refundComputation;
    if (c == null || c.netRefundable <= 0) return const [];
    final today = DateTime.utc(now.year, now.month, now.day);
    final days = DateTime.utc(c.dueDate.year, c.dueDate.month, c.dueDate.day).difference(today).inDays;
    return [
      AppAlert(
        id: 'refund_due',
        title: days < 0 ? 'Deposit refund overdue by ${-days} days' : 'Deposit refund due in $days days',
        detail: 'Rs ${c.netRefundable.round()} is due by ${c.dueDate.day}/${c.dueDate.month}/${c.dueDate.year} '
            '(${c.dueDateLabel}). Send the demand letter if it is late.',
        severity: days < 0
            ? AlertSeverity.critical
            : days <= 7
                ? AlertSeverity.warning
                : AlertSeverity.info,
        stage: LifecycleStage.exit,
        subTab: 1,
        dueDate: c.dueDate,
      ),
    ];
  }

  // ---- persistence ----

  @override
  Map<String, dynamic> toJson() => {
        'handoverDate': _handover?.toIso8601String(),
        'keysReturned': keysReturned,
        'comparisons': [for (final c in comparisons) c.toJson()],
        'deductions': [for (final d in deductions) d.toJson()],
        'meterClosings': [for (final m in meterClosings) m.toJson()],
        'refundAccountDetails': refundAccountDetails,
      };

  @override
  void restore(Map<String, dynamic> j) {
    _handover = j['handoverDate'] == null ? null : DateTime.parse(j['handoverDate'] as String);
    keysReturned = j['keysReturned'] as bool? ?? false;
    comparisons = _list(j['comparisons'], MoveOutComparison.fromJson);
    deductions = _list(j['deductions'], DeductionItem.fromJson);
    meterClosings = _list(j['meterClosings'], MeterClosing.fromJson);
    refundAccountDetails = j['refundAccountDetails'] as String? ?? '';
  }

  void _clear() {
    _handover = null;
    keysReturned = false;
    comparisons = [];
    deductions = [];
    meterClosings = [];
    refundAccountDetails = '';
  }

  @override
  Future<void> reset() async {
    _clear();
    await commit();
  }

  /// Handover at lease end (31 Mar 2027). Uses the Day-1 and move-out records that the
  /// Evidence demo seals, so evidence must load first.
  @override
  Future<void> loadDemo() async {
    _clear();
    _handover = DateTime(2027, 3, 31);
    keysReturned = true;
    comparisons = [
      for (final (room, title, verdict, note) in const [
        ('Living Room', 'Walls & paint', ComparisonVerdict.normalWearAndTear, 'Light scuffs after 11 months: normal use'),
        ('Kitchen', 'Platform & cabinets', ComparisonVerdict.damage, 'Granite edge chipped - tenant accepts'),
        ('Bedroom 1', 'Walls & paint', ComparisonVerdict.unchanged, ''),
      ])
        MoveOutComparison(
          moveInRecordId: demoMoveInRecordId(room),
          moveOutRecordId: demoMoveOutRecordId(room),
          room: room,
          title: title,
          verdict: verdict,
          note: note,
        ),
    ];
    deductions = [
      DeductionItem(
          id: 'demo_ded_power',
          label: 'Unpaid MSEDCL electricity bill (March 2027)',
          amount: 2960,
          category: DeductionCategory.unpaidUtility,
          note: 'Agreed: bill arrives after handover'),
      DeductionItem(
          id: 'demo_ded_paint',
          label: 'Repainting charge (one month rent)',
          amount: 52000,
          category: DeductionCategory.disputed,
          evidenceIds: [demoMoveInRecordId('Living Room'), demoMoveOutRecordId('Living Room')],
          note: 'Disputed: walls show only normal wear and tear'),
    ];
    final openings = meterOpenings;
    meterClosings = [
      for (final (type, closing) in const [('Electricity meter', 6890.4), ('Water meter', 1004.5), ('Piped gas meter', 1452.0)])
        MeterClosing(meterType: type, openingValue: openings[type] ?? closing, closingValue: closing),
    ];
    refundAccountDetails = 'UPI: aarav.mehta@okhdfc';
    await commit();
  }
}

List<T> _list<T>(Object? raw, T Function(Map<String, dynamic>) f) =>
    [for (final e in (raw as List? ?? const [])) f((e as Map).cast<String, dynamic>())];
