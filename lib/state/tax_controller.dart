// Stage 3 (Live): rent payment log, rent-TDS (Sec 393 / Form 141) tracking and HRA receipts.
import 'dart:typed_data';

import '../core/tax/hra_receipt_pdf.dart';
import '../core/tax/rent_tds_engine.dart';
import 'feature_controller.dart';
import 'tenancy_controller.dart';

/// Rent & TDS tab state.
class TaxController extends FeatureController {
  TaxController(super.services, this.tenancy);

  final TenancyController tenancy;

  @override
  String get storageKey => 'tax';

  /// UPI/bank rent payments, oldest first.
  List<RentPayment> payments = [];

  /// User edits; null means "derive from the lease" (see [profile]).
  TdsProfile? profileOverride;
  TdsActuals? actuals;

  /// Conservative reading: once triggered, TDS on the entire period.
  bool conservative = false;

  /// Month (1st) -> new monthly rent from that month onward.
  Map<DateTime, double> hikes = {};

  /// Effective TDS profile: the override, else one owner from the lease (name, PAN,
  /// residency). The [conservative] toggle always sets the basis.
  TdsProfile get profile {
    final l = tenancy.lease;
    final base = profileOverride ??
        (l == null
            ? const TdsProfile()
            : TdsProfile(owners: [LandlordShare(name: l.landlordName, pan: l.landlordPan, residency: l.landlordResidency)]));
    return base.copyWith(basis: conservative ? TdsBasis.entirePeriodOnceTriggered : TdsBasis.monthsAboveThreshold);
  }

  /// Rent per calendar month from the lease plus [hikes]; empty without a lease.
  Map<DateTime, double> get rentSchedule {
    final l = tenancy.lease;
    return l == null ? const {} : rentScheduleFromLease(l, hikes: hikes);
  }

  /// TDS for the tax year containing [now]; null without a lease or when the
  /// profile/dates are invalid (e.g. a co-tenant share outside 0-100%).
  TdsResult? tdsResult(DateTime now) {
    final l = tenancy.lease;
    if (l == null) return null;
    try {
      return RentTdsEngine.compute(
        monthlyRent: rentSchedule,
        tenancyStart: l.possessionDate,
        tenancyEnd: tenancy.handoverDate ?? l.endDate,
        profile: profile,
        taxYear: TaxYear.forDate(now),
        actuals: actuals,
        asOf: now,
      );
    } on ArgumentError {
      return null;
    }
  }

  List<String> get hraWarnings => hraReceiptWarnings(landlordPan: tenancy.lease?.landlordPan, payments: payments);

  /// HRA receipts PDF for all logged payments. Throws [StateError] without a lease
  /// (the engine fails with ArgumentError when no payments are logged).
  Future<Uint8List> hraPdf({ReceiptPeriod period = ReceiptPeriod.monthly}) {
    final l = tenancy.lease;
    if (l == null) throw StateError('Activate a lease first.');
    return buildHraReceiptsPdf(
      tenantName: l.tenantName,
      landlordName: l.landlordName,
      landlordPan: l.landlordPan,
      propertyAddress: '${l.flatLabel}, ${l.propertyAddress}',
      payments: payments,
      period: period,
    );
  }

  // ---- mutations ----

  Future<void> savePayment(RentPayment p) async {
    payments = [...payments.where((x) => x.id != p.id), p]..sort((a, b) => a.month.compareTo(b.month));
    await commit();
  }

  Future<void> removePayment(String id) async {
    payments = payments.where((p) => p.id != id).toList();
    await commit();
  }

  /// Null reverts to the lease-derived profile.
  Future<void> setProfileOverride(TdsProfile? p) async {
    profileOverride = p;
    await commit();
  }

  Future<void> setActuals(TdsActuals? a) async {
    actuals = a;
    await commit();
  }

  Future<void> setConservative(bool v) async {
    conservative = v;
    await commit();
  }

  /// A null [rent] removes the hike for that month.
  Future<void> setHike(DateTime month, double? rent) async {
    final m = DateTime(month.year, month.month);
    hikes = {...hikes}..remove(m);
    if (rent != null) hikes[m] = rent;
    await commit();
  }

  // ---- alerts ----

  @override
  List<AppAlert> alerts(DateTime now) {
    final r = tdsResult(now);
    if (r == null) return const [];
    if (r.regime == TdsRegime.nri393_2) {
      return [
        AppAlert(
          id: 'tds_nri',
          title: r.bannerTitle,
          detail: r.bannerDetail,
          severity: AlertSeverity.critical,
          stage: LifecycleStage.live,
          subTab: 3,
          dueDate: r.nriMonthly.where((m) => !m.depositDue.isBefore(now)).firstOrNull?.depositDue,
        ),
      ];
    }
    if (!r.applicable || r.status == TdsStatus.completed || r.status == TdsStatus.notRequired) return const [];
    final days = r.daysToForm141;
    final severity = r.status == TdsStatus.overdue || (days != null && days < 7)
        ? AlertSeverity.critical
        : r.status == TdsStatus.upcoming
            ? AlertSeverity.info
            : AlertSeverity.warning;
    return [
      AppAlert(
        id: 'tds_status',
        title: r.bannerTitle,
        detail: days == null
            ? r.bannerDetail
            : '${r.bannerDetail} Form 141 ${days < 0 ? 'overdue by ${-days} days' : 'due in $days days'}.',
        severity: severity,
        stage: LifecycleStage.live,
        subTab: 3,
        dueDate: r.form141DueDate,
      ),
    ];
  }

  // ---- persistence ----

  @override
  Map<String, dynamic> toJson() => {
        'payments': [for (final p in payments) p.toJson()],
        'profileOverride': profileOverride?.toJson(),
        'actuals': actuals?.toJson(),
        'conservative': conservative,
        'hikes': {for (final e in hikes.entries) e.key.toIso8601String(): e.value},
      };

  @override
  void restore(Map<String, dynamic> j) {
    payments = [
      for (final p in (j['payments'] as List? ?? const [])) RentPayment.fromJson((p as Map).cast<String, dynamic>()),
    ];
    profileOverride =
        j['profileOverride'] == null ? null : TdsProfile.fromJson((j['profileOverride'] as Map).cast<String, dynamic>());
    actuals = j['actuals'] == null ? null : TdsActuals.fromJson((j['actuals'] as Map).cast<String, dynamic>());
    conservative = j['conservative'] as bool? ?? false;
    hikes = {
      for (final e in ((j['hikes'] as Map?) ?? const {}).entries)
        DateTime.parse(e.key as String): (e.value as num).toDouble(),
    };
  }

  void _clear() {
    payments = [];
    profileOverride = null;
    actuals = null;
    conservative = false;
    hikes = {};
  }

  @override
  Future<void> reset() async {
    _clear();
    await commit();
  }

  /// UPI rent for May-Nov 2026 at Rs 52,000; the resident landlord with PAN comes from the lease.
  @override
  Future<void> loadDemo() async {
    _clear();
    payments = [
      for (var m = 5; m <= 11; m++)
        RentPayment(
          id: 'demo_rent_2026_$m',
          month: DateTime(2026, m),
          amount: 52000,
          paidOn: DateTime(2026, m, 3, 9, 30),
          mode: PaymentMode.upi,
          reference: '61${(2604000 + m * 1117).toString().padLeft(10, '0')}',
          note: 'UPI to suresh.kulkarni@oksbi',
        ),
    ];
    await commit();
  }
}
