// Rent-TDS compliance for Indian tenants under the Income-tax Act, 2025 (tax year
// 2026-27 onwards) plus the rent-payment ledger model shared with HRA receipts.
// Pure Dart - no Flutter, no dart:io - so it compiles for web and VM.
//
//   Resident landlord: Section 393(1), Table Sl. No. 2(i) (successor of old 194-IB).
//   NRI landlord:      Section 393(2) (successor of old 195).
//
// Rounding policy: attributable rent is kept to the paisa; every TDS amount (per
// payee, per deduction) and every interest amount is rounded to the nearest rupee,
// half away from zero (12,000.24 -> 12,000; 12,000.50 -> 12,001).
import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../common/lease_terms.dart';
import '../common/pdf_kit.dart' show fmtDate, inr;

export '../common/lease_terms.dart' show LandlordResidency, LeaseTerms;

// ---------------------------------------------------------------------------
// Ledger models
// ---------------------------------------------------------------------------

/// How a rent payment was made. Serialised by [Enum.name].
enum PaymentMode {
  upi('UPI'),
  neft('NEFT'),
  imps('IMPS'),
  cheque('Cheque'),
  cash('Cash'),
  other('Other');

  const PaymentMode(this.label);

  /// Human-readable label, e.g. "UPI".
  final String label;
}

/// One rent payment in the tenant's ledger.
class RentPayment {
  /// [month] is normalised to the first day of its calendar month.
  RentPayment({
    required this.id,
    required DateTime month,
    required this.amount,
    required this.paidOn,
    required this.mode,
    this.reference,
    this.note,
  }) : month = DateTime(month.year, month.month);

  final String id;

  /// Rent month this payment covers (first of the month).
  final DateTime month;

  /// Rupees paid.
  final double amount;
  final DateTime paidOn;
  final PaymentMode mode;

  /// UTR / transaction id / cheque number.
  final String? reference;
  final String? note;

  RentPayment copyWith({
    String? id,
    DateTime? month,
    double? amount,
    DateTime? paidOn,
    PaymentMode? mode,
    String? reference,
    String? note,
  }) =>
      RentPayment(
        id: id ?? this.id,
        month: month ?? this.month,
        amount: amount ?? this.amount,
        paidOn: paidOn ?? this.paidOn,
        mode: mode ?? this.mode,
        reference: reference ?? this.reference,
        note: note ?? this.note,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'month': month.toIso8601String(),
        'amount': amount,
        'paidOn': paidOn.toIso8601String(),
        'mode': mode.name,
        'reference': reference,
        'note': note,
      };

  factory RentPayment.fromJson(Map<String, dynamic> j) => RentPayment(
        id: j['id'] as String,
        month: DateTime.parse(j['month'] as String),
        amount: (j['amount'] as num).toDouble(),
        paidOn: DateTime.parse(j['paidOn'] as String),
        mode: PaymentMode.values.asNameMap()[j['mode']] ?? PaymentMode.other,
        reference: j['reference'] as String?,
        note: j['note'] as String?,
      );
}

/// An Indian tax year, 1 April to 31 March. `TaxYear(2026)` is "2026-27".
class TaxYear {
  const TaxYear(this.startYear);

  /// The tax year that contains [date] (January-March belong to the previous start year).
  factory TaxYear.forDate(DateTime date) =>
      TaxYear(date.month >= DateTime.april ? date.year : date.year - 1);

  /// Calendar year in which the tax year starts (2026 for 2026-27).
  final int startYear;

  /// 1 April of [startYear].
  DateTime get start => DateTime(startYear, DateTime.april, 1);

  /// 31 March of the following year (date only).
  DateTime get end => DateTime(startYear + 1, DateTime.march, 31);

  /// e.g. "2026-27".
  String get label => '$startYear-${((startYear + 1) % 100).toString().padLeft(2, '0')}';

  /// The 12 months April..March, each as the first of the month.
  List<DateTime> get months => [for (var i = 0; i < 12; i++) DateTime(startYear, DateTime.april + i)];

  /// True when [date] (any time of day) falls within this tax year.
  bool contains(DateTime date) => TaxYear.forDate(date) == this;

  @override
  bool operator ==(Object other) => other is TaxYear && other.startYear == startYear;

  @override
  int get hashCode => startYear.hashCode;

  @override
  String toString() => 'TaxYear($label)';
}

// ---------------------------------------------------------------------------
// TDS inputs
// ---------------------------------------------------------------------------

/// Which rent forms the Section 393(1) base once the Rs 50,000 threshold is crossed.
///
/// The Act triggers deduction when rent "for a month or part of a month" exceeds
/// Rs 50,000 but does not spell out the base when only some months exceed it.
/// [monthsAboveThreshold] (default) reads the threshold per month and taxes only
/// those months. [entirePeriodOnceTriggered] is the conservative reading - all rent
/// of the tax year/tenancy once any month triggers - and the UI offers it as a toggle.
enum TdsBasis { monthsAboveThreshold, entirePeriodOnceTriggered }

/// One owner of the rented property. Each owner is a separate payee.
class LandlordShare {
  const LandlordShare({
    required this.name,
    this.pan,
    this.share = 1.0,
    this.residency = LandlordResidency.resident,
  });

  final String name;
  final String? pan;

  /// Ownership fraction in (0, 1], e.g. 0.5 for a 50/50 joint owner.
  final double share;
  final LandlordResidency residency;

  /// True when a non-blank PAN is recorded.
  bool get hasPan => (pan?.trim() ?? '').isNotEmpty;

  Map<String, dynamic> toJson() => {
        'name': name,
        'pan': pan,
        'share': share,
        'residency': residency.name,
      };

  factory LandlordShare.fromJson(Map<String, dynamic> j) => LandlordShare(
        name: j['name'] as String? ?? '',
        pan: j['pan'] as String?,
        share: (j['share'] as num? ?? 1).toDouble(),
        residency: LandlordResidency.values.asNameMap()[j['residency']] ?? LandlordResidency.resident,
      );
}

/// The tenant's TDS situation for a tenancy.
///
/// With [owners] empty (the default) the landlord is a single owner holding 100%,
/// described by [landlordResidency] and [landlordPanAvailable] (reported in
/// [TdsResult.perOwner] under the name "Landlord"). With explicit
/// [owners], each owner's own [LandlordShare.residency] and [LandlordShare.pan]
/// apply and the two profile-level landlord fields are ignored.
class TdsProfile {
  const TdsProfile({
    this.landlordResidency = LandlordResidency.resident,
    this.landlordPanAvailable = true,
    this.form121Submitted = false,
    this.owners = const [],
    this.tenantShare = 1.0,
    this.basis = TdsBasis.monthsAboveThreshold,
    this.lowerDeductionCertificateRatePct,
    this.nriSurchargePct = 0,
  });

  final LandlordResidency landlordResidency;
  final bool landlordPanAvailable;

  /// Resident landlord gave a Form 121 declaration for non-deduction. Honoured only
  /// for an owner with a PAN; without one the declaration is invalid and 20% applies.
  final bool form121Submitted;
  final List<LandlordShare> owners;

  /// This user's share of the rent in (0, 1], e.g. 0.5 when two co-tenants split it.
  final double tenantShare;
  final TdsBasis basis;

  /// NRI only: rate from a lower/nil deduction certificate, replacing 30% + surcharge + cess.
  final double? lowerDeductionCertificateRatePct;

  /// NRI only: surcharge on the landlord's income, typically 0, 10, 15 or 25.
  final double nriSurchargePct;

  TdsProfile copyWith({
    LandlordResidency? landlordResidency,
    bool? landlordPanAvailable,
    bool? form121Submitted,
    List<LandlordShare>? owners,
    double? tenantShare,
    TdsBasis? basis,
    double? lowerDeductionCertificateRatePct,
    double? nriSurchargePct,
  }) =>
      TdsProfile(
        landlordResidency: landlordResidency ?? this.landlordResidency,
        landlordPanAvailable: landlordPanAvailable ?? this.landlordPanAvailable,
        form121Submitted: form121Submitted ?? this.form121Submitted,
        owners: owners ?? this.owners,
        tenantShare: tenantShare ?? this.tenantShare,
        basis: basis ?? this.basis,
        lowerDeductionCertificateRatePct:
            lowerDeductionCertificateRatePct ?? this.lowerDeductionCertificateRatePct,
        nriSurchargePct: nriSurchargePct ?? this.nriSurchargePct,
      );

  Map<String, dynamic> toJson() => {
        'landlordResidency': landlordResidency.name,
        'landlordPanAvailable': landlordPanAvailable,
        'form121Submitted': form121Submitted,
        'owners': [for (final o in owners) o.toJson()],
        'tenantShare': tenantShare,
        'basis': basis.name,
        'lowerDeductionCertificateRatePct': lowerDeductionCertificateRatePct,
        'nriSurchargePct': nriSurchargePct,
      };

  factory TdsProfile.fromJson(Map<String, dynamic> j) => TdsProfile(
        landlordResidency:
            LandlordResidency.values.asNameMap()[j['landlordResidency']] ?? LandlordResidency.resident,
        landlordPanAvailable: j['landlordPanAvailable'] as bool? ?? true,
        form121Submitted: j['form121Submitted'] as bool? ?? false,
        owners: [
          for (final o in (j['owners'] as List? ?? const []))
            LandlordShare.fromJson((o as Map).cast<String, dynamic>()),
        ],
        tenantShare: (j['tenantShare'] as num? ?? 1).toDouble(),
        basis: TdsBasis.values.asNameMap()[j['basis']] ?? TdsBasis.monthsAboveThreshold,
        lowerDeductionCertificateRatePct: (j['lowerDeductionCertificateRatePct'] as num?)?.toDouble(),
        nriSurchargePct: (j['nriSurchargePct'] as num? ?? 0).toDouble(),
      );
}

/// What the tenant actually did, recorded in the app. All fields optional.
class TdsActuals {
  const TdsActuals({this.deductedOn, this.depositedOn, this.certificateIssuedOn, this.amountDeducted});

  /// Date TDS was deducted; its month sets the Form 141 due date. Left null with
  /// [depositedOn] set, the deduction is taken as made on time.
  final DateTime? deductedOn;

  /// Date the Form 141 challan was paid.
  final DateTime? depositedOn;

  /// Date Form No. 132 was given to the landlord.
  final DateTime? certificateIssuedOn;

  /// Rupees actually deducted; null means the computed TDS.
  final double? amountDeducted;

  Map<String, dynamic> toJson() => {
        'deductedOn': deductedOn?.toIso8601String(),
        'depositedOn': depositedOn?.toIso8601String(),
        'certificateIssuedOn': certificateIssuedOn?.toIso8601String(),
        'amountDeducted': amountDeducted,
      };

  factory TdsActuals.fromJson(Map<String, dynamic> j) {
    DateTime? date(String k) => j[k] == null ? null : DateTime.parse(j[k] as String);
    return TdsActuals(
      deductedOn: date('deductedOn'),
      depositedOn: date('depositedOn'),
      certificateIssuedOn: date('certificateIssuedOn'),
      amountDeducted: (j['amountDeducted'] as num?)?.toDouble(),
    );
  }
}

// ---------------------------------------------------------------------------
// TDS outputs
// ---------------------------------------------------------------------------

/// Which deduction regime applies; values mirror the statute's section numbers.
enum TdsRegime { notApplicable, resident393_1, nri393_2, exemptForm121 }

/// Where the tenant stands today.
enum TdsStatus { notRequired, upcoming, deductThisMonth, depositDue, overdue, completed }

/// Banner colour hint: info (neutral/green), warning (amber), critical (red).
enum TdsSeverity { info, warning, critical }

/// TDS for one payee (owner).
class OwnerTds {
  const OwnerTds({
    required this.owner,
    required this.regime,
    required this.ratePct,
    required this.base,
    required this.tds,
    required this.capped,
    required this.triggerMonths,
  });

  final LandlordShare owner;

  /// Regime for this payee (joint owners can differ in residency).
  final TdsRegime regime;

  /// 0 when no TDS applies to this payee.
  final double ratePct;

  /// Attributable rent (rent x tenantShare x owner share) the rate applies to.
  final double base;

  /// TDS in whole rupees.
  final double tds;

  /// True when the no-PAN 20% TDS was cut down to the final month's rent.
  final bool capped;

  /// Resident: months whose attributable monthly rent rate exceeded Rs 50,000 (a
  /// prorated part month is tested at the monthly rate). NRI: every rent month.
  final List<DateTime> triggerMonths;
}

/// Estimated interest under Section 398(3), in whole rupees.
class InterestEstimate {
  const InterestEstimate({
    this.nonDeduction = 0,
    this.lateDeposit = 0,
    this.nonDeductionMonths = 0,
    this.lateDepositMonths = 0,
  });

  static const none = InterestEstimate();

  /// 1% per month or part, from when TDS was deductible until deducted (or asOf).
  final double nonDeduction;

  /// 1.5% per month or part, from deduction until deposit (or asOf), once past the due date.
  final double lateDeposit;
  final int nonDeductionMonths;
  final int lateDepositMonths;

  double get total => nonDeduction + lateDeposit;

  /// The longer of the two interest periods.
  int get monthsLate => math.max(nonDeductionMonths, lateDepositMonths);
}

/// One month of NRI (Section 393(2)) deduction, summed over NRI owners.
class NriMonthTds {
  const NriMonthTds({required this.month, required this.rent, required this.tds, required this.depositDue});

  final DateTime month;

  /// Rent attributable to NRI owner(s) for the month.
  final double rent;

  /// TDS in whole rupees.
  final double tds;

  /// 7th of the following month; 30 April for March.
  final DateTime depositDue;
}

/// Full answer from [RentTdsEngine.compute].
class TdsResult {
  const TdsResult({
    required this.regime,
    required this.ratePct,
    required this.perOwner,
    required this.totalTds,
    required this.deductionMonth,
    required this.deductionDueDate,
    required this.form141DueDate,
    required this.form132DueDate,
    required this.interest,
    required this.status,
    required this.severity,
    required this.daysToForm141,
    required this.bannerTitle,
    required this.bannerDetail,
    required this.warnings,
    required this.form141Checklist,
    required this.nriMonthly,
  });

  /// Overall regime: nri393_2 if any NRI owner has rent, else resident393_1 if any
  /// resident payee triggers, else exemptForm121, else notApplicable.
  final TdsRegime regime;

  /// Highest rate among payees that bear TDS; 0 when none do.
  final double ratePct;
  final List<OwnerTds> perOwner;

  /// Sum of every payee's TDS, whole rupees.
  final double totalTds;

  /// Section 393(1) fields below are non-null only when a resident payee owes TDS.
  /// Month whose rent bears the single deduction (March, or the last tenancy month).
  final DateTime? deductionMonth;

  /// Latest date to deduct: end of [deductionMonth] (or the tenancy end if earlier).
  final DateTime? deductionDueDate;

  /// 30 days from the end of the month the deduction is made in: [deductionMonth],
  /// or the month of [TdsActuals.deductedOn] when recorded (a late deduction in
  /// April moves it to 30 May).
  final DateTime? form141DueDate;

  /// 15 days from [form141DueDate].
  final DateTime? form132DueDate;

  /// Resident deduction only; NRI monthly interest is flagged in [warnings].
  final InterestEstimate interest;
  final TdsStatus status;
  final TdsSeverity severity;

  /// Days from asOf to [form141DueDate] (negative once overdue); null when not
  /// applicable or completed.
  final int? daysToForm141;
  final String bannerTitle;
  final String bannerDetail;
  final List<String> warnings;

  /// Step-by-step Form 141 / Form No. 132 guide; empty unless Section 393(1) applies.
  final List<String> form141Checklist;

  /// Monthly Section 393(2) schedule; empty without NRI owners.
  final List<NriMonthTds> nriMonthly;

  bool get applicable => regime == TdsRegime.resident393_1 || regime == TdsRegime.nri393_2;
}

// ---------------------------------------------------------------------------
// Engine
// ---------------------------------------------------------------------------

/// Computes rent TDS for one tenancy and tax year.
abstract final class RentTdsEngine {
  /// Resident trigger: attributable rent for a month must EXCEED this (50,000 itself does not).
  static const double threshold = 50000;
  static const double residentRatePct = 2;

  /// Section 397(2) rate when the landlord's PAN is missing.
  static const double noPanRatePct = 20;
  static const double nriBaseRatePct = 30;
  static const double cessPct = 4;
  static const double nonDeductionInterestPct = 1;
  static const double lateDepositInterestPct = 1.5;

  static const _urgency = [
    TdsStatus.overdue,
    TdsStatus.depositDue,
    TdsStatus.deductThisMonth,
    TdsStatus.upcoming,
    TdsStatus.completed,
    TdsStatus.notRequired,
  ];

  /// Computes TDS for [taxYear].
  ///
  /// [monthlyRent] maps a month (any day; normalised to the first) to the rent for
  /// that month, or the prorated rent for a part month; months outside
  /// [tenancyStart]..[tenancyEnd] or [taxYear] are ignored. [actuals] records what
  /// was really deducted/deposited; [asOf] defaults to now. Throws [ArgumentError]
  /// for impossible inputs (shares outside (0, 1], negative rent, tenancy ending
  /// before it starts).
  ///
  /// The Rs 50,000 test is on the monthly rent rate ("rent for a month or part of a
  /// month"), so a prorated first or last month cannot dodge it: a part month at
  /// either edge of the tenancy is tested at the higher of its own rent and the
  /// adjacent full month's rent, or, with no full month next to it, at the tenancy's
  /// average monthly rent (a 15-day stay paying 30,000 tests as about 60,000). The
  /// base still uses the rent actually given. Full rent keyed to a mid-month start, as
  /// [rentScheduleFromLease] produces, is never inflated.
  static TdsResult compute({
    required Map<DateTime, double> monthlyRent,
    required DateTime tenancyStart,
    required DateTime tenancyEnd,
    required TdsProfile profile,
    required TaxYear taxYear,
    TdsActuals? actuals,
    DateTime? asOf,
  }) {
    _validate(profile, monthlyRent, tenancyStart, tenancyEnd);
    final today = _dateOnly(asOf ?? DateTime.now());
    final from = _dateOnly(tenancyStart), to = _dateOnly(tenancyEnd);
    final periodEnd = _earlier(to, taxYear.end);

    // Whole tenancy (any tax year): neighbouring months feed the part-month rate test.
    final tenancyRent = <DateTime, double>{};
    for (final e in monthlyRent.entries) {
      final m = _monthOf(e.key);
      if (e.value > 0 && !m.isBefore(_monthOf(from)) && !m.isAfter(to)) {
        tenancyRent[m] = (tenancyRent[m] ?? 0) + e.value;
      }
    }
    final rent = {for (final e in tenancyRent.entries) if (taxYear.contains(e.key)) e.key: e.value};
    final months = rent.keys.toList()..sort();
    final monthlyRate = {for (final m in months) m: _thresholdRate(m, tenancyRent, from, to)};
    final DateTime? deductionMonth =
        months.isEmpty ? null : (!to.isBefore(taxYear.end) ? _monthOf(taxYear.end) : months.last);

    final payees = profile.owners.isEmpty
        ? [
            (
              owner: LandlordShare(name: 'Landlord', residency: profile.landlordResidency),
              hasPan: profile.landlordPanAvailable,
            ),
          ]
        : [for (final o in profile.owners) (owner: o, hasPan: o.hasPan)];

    final perOwner = <OwnerTds>[];
    final nriByMonth = <DateTime, ({double rent, double tds})>{};
    final warnings = <String>[];
    var maxResidentRent = 0.0;
    var excludedRent = 0.0;
    var nriRate = 0.0;

    for (final payee in payees) {
      final owner = payee.owner;
      final attrib = {for (final m in months) m: _paise(rent[m]! * profile.tenantShare * owner.share)};

      if (owner.residency == LandlordResidency.nri) {
        final useCertificate = payee.hasPan && profile.lowerDeductionCertificateRatePct != null;
        nriRate = useCertificate
            ? profile.lowerDeductionCertificateRatePct!
            : _round4(nriBaseRatePct * (1 + profile.nriSurchargePct / 100) * (1 + cessPct / 100));
        var tds = 0.0;
        for (final m in months) {
          final t = (attrib[m]! * nriRate / 100).roundToDouble();
          final prev = nriByMonth[m] ?? (rent: 0.0, tds: 0.0);
          nriByMonth[m] = (rent: prev.rent + attrib[m]!, tds: prev.tds + t);
          tds += t;
        }
        perOwner.add(OwnerTds(
          owner: owner,
          regime: months.isEmpty ? TdsRegime.notApplicable : TdsRegime.nri393_2,
          ratePct: months.isEmpty ? 0 : nriRate,
          base: _sum(attrib.values),
          tds: tds,
          capped: false,
          triggerMonths: months,
        ));
        if (!payee.hasPan) {
          warnings.add('No PAN from ${owner.name}: a lower deduction certificate cannot be used and '
              'the rate cannot fall below 20% under Section 397(2). Ask the landlord for PAN.');
        }
        continue;
      }

      final attribRate = {for (final m in months) m: _paise(monthlyRate[m]! * profile.tenantShare * owner.share)};
      final triggers = [for (final m in months) if (attribRate[m]! > threshold) m];
      for (final v in attribRate.values) {
        maxResidentRent = math.max(maxResidentRent, v);
      }
      if (triggers.isEmpty) {
        perOwner.add(OwnerTds(
            owner: owner, regime: TdsRegime.notApplicable, ratePct: 0, base: 0, tds: 0, capped: false, triggerMonths: const []));
        continue;
      }
      final periodRent = _sum(attrib.values);
      final triggerRent = _sum(triggers.map((m) => attrib[m]!));
      final base = profile.basis == TdsBasis.monthsAboveThreshold ? triggerRent : periodRent;
      excludedRent += periodRent - base;
      // A non-deduction declaration is valid only with the landlord's PAN.
      if (profile.form121Submitted && payee.hasPan) {
        perOwner.add(OwnerTds(
            owner: owner, regime: TdsRegime.exemptForm121, ratePct: 0, base: base, tds: 0, capped: false, triggerMonths: triggers));
        continue;
      }
      final rate = payee.hasPan ? residentRatePct : noPanRatePct;
      final raw = base * rate / 100;
      final cap = attrib[deductionMonth] ?? attrib[months.last]!;
      final capped = !payee.hasPan && raw > cap;
      perOwner.add(OwnerTds(
        owner: owner,
        regime: TdsRegime.resident393_1,
        ratePct: rate,
        base: base,
        tds: (capped ? cap : raw).roundToDouble(),
        capped: capped,
        triggerMonths: triggers,
      ));
      if (!payee.hasPan) {
        warnings.add('No PAN from ${owner.name}: TDS is 20% under Section 397(2) instead of 2%'
            '${capped ? ', capped at the final month\'s rent of ${inr(cap)}' : ''}. '
            '${profile.form121Submitted ? 'A Form 121 declaration is not valid without PAN, so it does not stop the deduction. ' : ''}'
            'Get the landlord\'s PAN before deducting.');
      }
    }

    bool any(TdsRegime r) => perOwner.any((o) => o.regime == r);
    final hasResident = any(TdsRegime.resident393_1);
    final hasNri = any(TdsRegime.nri393_2);
    final regime = hasNri
        ? TdsRegime.nri393_2
        : hasResident
            ? TdsRegime.resident393_1
            : any(TdsRegime.exemptForm121)
                ? TdsRegime.exemptForm121
                : TdsRegime.notApplicable;
    final totalTds = _sum(perOwner.map((o) => o.tds));
    final ratePct = perOwner.fold(0.0, (r, o) => math.max(r, o.ratePct));
    final residentOwners = perOwner.where((o) => o.regime == TdsRegime.resident393_1).toList();
    final residentTds = _sum(residentOwners.map((o) => o.tds));

    // Section 393(1): one deduction, one Form 141, one Form No. 132 per payee.
    DateTime? dueDate, form141Due, form132Due;
    TdsStatus? residentStatus;
    int? days;
    var interest = InterestEstimate.none;
    if (hasResident) {
      final dm = deductionMonth!;
      dueDate = _earlier(_lastDayOfMonth(dm), periodEnd);
      // 30 days from the end of the month the deduction is actually made in.
      final madeIn = actuals?.deductedOn == null ? dm : _monthOf(actuals!.deductedOn!);
      form141Due = DateTime(madeIn.year, madeIn.month + 1, 30); // last day of madeIn + 30 days
      form132Due = DateTime(form141Due.year, form141Due.month, form141Due.day + 15);
      residentStatus = _residentStatus(today, dm, dueDate, form141Due, actuals);
      interest = _interest(residentTds, dueDate, form141Due, actuals, today);
      if (residentStatus != TdsStatus.completed) days = _daysBetween(today, form141Due);
    }

    // Section 393(2): every month, deposit by the 7th of the next month.
    final nriMonthly = [
      for (final m in nriByMonth.keys.toList()..sort())
        NriMonthTds(month: m, rent: nriByMonth[m]!.rent, tds: nriByMonth[m]!.tds, depositDue: _nriDepositDue(m)),
    ];
    // Limitation: one TdsActuals record serves both regimes; NRI months are not tracked
    // individually, so NRI status keys off the final month and NRI interest is not
    // estimated. Add per-month actuals if NRI tenants need a full ledger.
    final nriStatus = nriMonthly.isEmpty ? null : _nriStatus(today, nriMonthly, actuals);

    final statuses = [?residentStatus, ?nriStatus];
    final status = statuses.isEmpty
        ? TdsStatus.notRequired
        : statuses.reduce((a, b) => _urgency.indexOf(a) <= _urgency.indexOf(b) ? a : b);
    final severity = hasNri || status == TdsStatus.overdue
        ? TdsSeverity.critical
        : (status == TdsStatus.deductThisMonth || status == TdsStatus.depositDue)
            ? TdsSeverity.warning
            : TdsSeverity.info;

    // Warnings, most important first.
    if (hasNri) {
      warnings.insertAll(0, [
        'NRI landlord: Section 393(2) applies from the first rupee - the Rs. 50,000 threshold does NOT apply.',
        'Obtain a TAN (Tax Deduction Account Number) before the first deduction; Form 141 is only for '
            'resident landlords.',
        profile.lowerDeductionCertificateRatePct != null && nriRate == profile.lowerDeductionCertificateRatePct
            ? 'Lower deduction certificate rate of ${_pct(nriRate)}% applied - keep the certificate and check '
                'its validity period and amount limit.'
            : 'TDS rate ${_pct(nriRate)}% = 30% + ${_pct(profile.nriSurchargePct)}% surcharge + 4% health & '
                'education cess. A lower deduction certificate can reduce it.',
        'Deduct from every payment, deposit each month\'s TDS by the 7th of the next month (March: 30 April), '
            'file the quarterly TDS statement and issue the TDS certificate to the landlord.',
        'Interest under Section 398(3) applies to each monthly default: 1% per month or part for '
            'non-deduction, 1.5% per month or part for late deposit.',
      ]);
      if (profile.form121Submitted) {
        warnings.add('Form 121 is a resident landlord\'s declaration - it does not stop TDS for an NRI landlord.');
      }
    }
    if (hasResident) {
      if (hasNri) {
        warnings.add('Resident co-owner(s): ${inr(residentTds)} TDS under Section 393(1), Table Sl. No. 2(i) - '
            'deduct from the rent for ${_monthLabel(deductionMonth!)} and deposit with Form 141 by '
            '${fmtDate(form141Due!)}.');
      }
      if (profile.basis == TdsBasis.monthsAboveThreshold && excludedRent > 0) {
        warnings.add('Rent of ${inr(excludedRent)} for months at or below Rs. 50,000 is left out of the base. '
            'Conservative view: deduct on the entire period\'s rent - switch on the "entire period" toggle.');
      } else if (profile.basis == TdsBasis.entirePeriodOnceTriggered) {
        warnings.add('Conservative basis: TDS is computed on all rent for the period because at least one '
            'month exceeded Rs. 50,000.');
      }
      final deducted = actuals?.amountDeducted;
      if (actuals?.deductedOn != null && deducted != null && deducted < residentTds) {
        warnings.add('Short deduction of ${inr(residentTds - deducted)}: deduct and deposit the balance to '
            'avoid interest under Section 398(3).');
      }
      if (interest.total > 0) {
        warnings.add('Estimated interest under Section 398(3): ${inr(interest.total)} '
            '(1% per month or part for non-deduction, 1.5% per month or part for late deposit).');
      }
      if (status == TdsStatus.overdue) {
        warnings.add('A late-filing fee may also apply for a Form 141 filed after its due date.');
      }
      if (actuals?.depositedOn != null && actuals?.certificateIssuedOn == null) {
        warnings.add(today.isAfter(form132Due!)
            ? 'Form No. 132 was due to the landlord by ${fmtDate(form132Due)} - issue it now; a late fee may apply.'
            : 'Issue Form No. 132 (TDS certificate) to the landlord by ${fmtDate(form132Due)}.');
      }
      warnings.add('Section 393(1), Table Sl. No. 2(i) covers individual/HUF tenants not liable to tax audit; '
          'if you are, deduct under the regular rent provisions with a TAN.');
    }
    if (any(TdsRegime.exemptForm121)) {
      warnings.add('Keep a signed copy of the landlord\'s Form 121 declaration with your tax records.');
    }
    final shareTotal = _sum(profile.owners.map((o) => o.share));
    if (profile.owners.isNotEmpty && (shareTotal - 1).abs() > 0.001) {
      warnings.add('Owner shares add up to ${_pct(_round4(shareTotal * 100))}%, not 100% - TDS covers only '
          'the shares entered.');
    }

    final (title, detail) = hasNri
        ? _nriBanner(nriMonthly, nriStatus!, nriRate, today)
        : hasResident
            ? _residentBanner(
                status: residentStatus!,
                tds: residentTds,
                ratePct: ratePct,
                triggerCount: residentOwners.map((o) => o.triggerMonths.length).reduce(math.max),
                deductionMonth: deductionMonth!,
                dueDate: dueDate!,
                form141Due: form141Due!,
                form132Due: form132Due!,
                days: days,
                interest: interest,
                actuals: actuals,
                taxYear: taxYear,
              )
            : regime == TdsRegime.exemptForm121
                ? (
                    'No TDS - Form 121 declaration on file',
                    'Your landlord has submitted Form 121, so no TDS is deducted under Section 393(1), '
                        'Table Sl. No. 2(i). Keep a signed copy of the declaration.',
                  )
                : (
                    'No rent TDS needed for ${taxYear.label}',
                    months.isEmpty
                        ? 'No rent of this tenancy falls in tax year ${taxYear.label}.'
                        : 'Your monthly rent per landlord is at most ${inr(maxResidentRent)}. TDS under Section '
                            '393(1), Table Sl. No. 2(i) starts only when rent for a month exceeds Rs. 50,000.',
                  );

    return TdsResult(
      regime: regime,
      ratePct: ratePct,
      perOwner: perOwner,
      totalTds: totalTds,
      deductionMonth: hasResident ? deductionMonth : null,
      deductionDueDate: dueDate,
      form141DueDate: form141Due,
      form132DueDate: form132Due,
      interest: interest,
      status: status,
      severity: severity,
      daysToForm141: days,
      bannerTitle: title,
      bannerDetail: detail,
      warnings: warnings,
      form141Checklist: hasResident
          ? _checklist(residentOwners, deductionMonth!, dueDate!, form141Due!, form132Due!, taxYear)
          : const [],
      nriMonthly: nriMonthly,
    );
  }

  static void _validate(TdsProfile p, Map<DateTime, double> rent, DateTime start, DateTime end) {
    if (!(p.tenantShare > 0 && p.tenantShare <= 1)) {
      throw ArgumentError.value(p.tenantShare, 'tenantShare', 'must be in (0, 1]');
    }
    for (final o in p.owners) {
      if (!(o.share > 0 && o.share <= 1)) throw ArgumentError.value(o.share, 'owners.share', 'must be in (0, 1]');
    }
    if (rent.values.any((v) => !(v >= 0))) {
      throw ArgumentError.value(rent, 'monthlyRent', 'rent must be a non-negative number');
    }
    final cert = p.lowerDeductionCertificateRatePct;
    if (p.nriSurchargePct < 0 || (cert != null && !(cert >= 0 && cert <= 100))) {
      throw ArgumentError('NRI surcharge must be >= 0 and certificate rate within 0-100%');
    }
    if (end.isBefore(start)) throw ArgumentError.value(end, 'tenancyEnd', 'is before tenancyStart');
  }

  /// Monthly rent rate of [m] for the threshold test (see [compute]). [rent] covers
  /// the whole tenancy [from]..[to].
  // Limitation: neighbour-month heuristic - a hike right next to a prorated edge month
  // tests that month at the hiked rate. Take an explicit per-month rate if that matters.
  static double _thresholdRate(DateTime m, Map<DateTime, double> rent, DateTime from, DateTime to) {
    bool startsPart(DateTime x) => x == _monthOf(from) && from.day > 1;
    bool isPart(DateTime x) => startsPart(x) || (x == _monthOf(to) && to != _lastDayOfMonth(to));
    final amount = rent[m]!;
    if (!isPart(m)) return amount;
    final side = DateTime(m.year, m.month + (startsPart(m) ? 1 : -1));
    final neighbour = isPart(side) ? null : rent[side];
    final average = _sum(rent.values) * _lastDayOfMonth(m).day / (_daysBetween(from, to) + 1);
    return math.max(amount, neighbour ?? average);
  }

  static TdsStatus _residentStatus(
      DateTime today, DateTime deductionMonth, DateTime dueDate, DateTime form141Due, TdsActuals? a) {
    if (a?.depositedOn != null) return TdsStatus.completed;
    if (a?.deductedOn == null) {
      if (today.isBefore(deductionMonth)) return TdsStatus.upcoming;
      if (!today.isAfter(dueDate)) return TdsStatus.deductThisMonth;
    }
    return today.isAfter(form141Due) ? TdsStatus.overdue : TdsStatus.depositDue;
  }

  static TdsStatus _nriStatus(DateTime today, List<NriMonthTds> rows, TdsActuals? a) {
    if (today.isBefore(rows.first.month)) return TdsStatus.upcoming;
    if (!today.isAfter(_lastDayOfMonth(rows.last.month))) return TdsStatus.deductThisMonth;
    if (a?.depositedOn != null) return TdsStatus.completed;
    return today.isAfter(rows.last.depositDue) ? TdsStatus.overdue : TdsStatus.depositDue;
  }

  /// Section 398(3). Without a recorded deduction or deposit the TDS is treated as
  /// not yet deducted, so interest runs from [dueDate] to [today]. A deposit recorded
  /// without a deduction date counts as deducted on time (by [dueDate]).
  static InterestEstimate _interest(
      double tds, DateTime dueDate, DateTime form141Due, TdsActuals? a, DateTime today) {
    double pct(double amount, double ratePct, int months) => (amount * ratePct / 100 * months).roundToDouble();
    final depositedOn = a?.depositedOn == null ? null : _dateOnly(a!.depositedOn!);
    final deductedOn = a?.deductedOn != null
        ? _dateOnly(a!.deductedOn!)
        : (depositedOn == null ? null : _earlier(dueDate, depositedOn));
    if (deductedOn == null) {
      final n = monthsOrPart(dueDate, today);
      return InterestEstimate(nonDeduction: pct(tds, nonDeductionInterestPct, n), nonDeductionMonths: n);
    }
    final deducted = a?.amountDeducted ?? tds;
    final shortfall = math.max(0.0, tds - deducted);
    final lateDeductMonths = monthsOrPart(dueDate, deductedOn);
    final shortMonths = shortfall > 0 ? monthsOrPart(dueDate, today) : 0;
    final depositEnd = depositedOn ?? today;
    final lateMonths = depositEnd.isAfter(form141Due) ? monthsOrPart(deductedOn, depositEnd) : 0;
    return InterestEstimate(
      nonDeduction: pct(deducted, nonDeductionInterestPct, lateDeductMonths) +
          pct(shortfall, nonDeductionInterestPct, shortMonths),
      nonDeductionMonths: math.max(lateDeductMonths, shortMonths),
      lateDeposit: pct(deducted, lateDepositInterestPct, lateMonths),
      lateDepositMonths: lateMonths,
    );
  }

  static (String, String) _residentBanner({
    required TdsStatus status,
    required double tds,
    required double ratePct,
    required int triggerCount,
    required DateTime deductionMonth,
    required DateTime dueDate,
    required DateTime form141Due,
    required DateTime form132Due,
    required int? days,
    required InterestEstimate interest,
    required TdsActuals? actuals,
    required TaxYear taxYear,
  }) {
    final month = _monthLabel(deductionMonth);
    final f141 = fmtDate(form141Due), f132 = fmtDate(form132Due);
    return switch (status) {
      TdsStatus.upcoming => (
          'TDS due in $month: ${inr(tds)}',
          'Rent exceeds Rs. 50,000 in $triggerCount month(s), so Section 393(1), Table Sl. No. 2(i) applies. '
              'Deduct ${_pct(ratePct)}% once, from the rent for $month, then deposit it with Form 141 '
              '(Schedule A) by $f141.',
        ),
      TdsStatus.deductThisMonth => (
          'Deduct ${inr(tds)} TDS from this month\'s rent',
          'Deduct by ${fmtDate(dueDate)} under Section 393(1), Table Sl. No. 2(i), deposit it with Form 141 '
              '(Schedule A) by $f141 and send Form No. 132 to the landlord by $f132.',
        ),
      TdsStatus.depositDue => (
          'Deposit ${inr(tds)} TDS by $f141 (${_daysLeft(days!)})',
          'Pay through e-Pay Tax choosing Form 141 (Schedule A), then issue Form No. 132 to the landlord by $f132.'
              '${actuals?.deductedOn == null ? ' Not deducted yet? Deduct now - interest of 1% per month or part runs from ${fmtDate(dueDate)}.' : ''}',
        ),
      TdsStatus.overdue => (
          'TDS overdue: Form 141 was due $f141',
          'Deposit ${inr(tds)} now. Estimated interest under Section 398(3): ${inr(interest.total)}. '
              'A late-filing fee may also apply.',
        ),
      _ => (
          'Rent TDS for ${taxYear.label} deposited',
          actuals?.certificateIssuedOn != null
              ? 'Form No. 132 issued on ${fmtDate(actuals!.certificateIssuedOn!)}. Keep the challan and certificate.'
              : 'Now issue Form No. 132 (TDS certificate) to the landlord by $f132.',
        ),
    };
  }

  static (String, String) _nriBanner(List<NriMonthTds> rows, TdsStatus status, double rate, DateTime today) {
    final thisMonth = _monthOf(today);
    final next = rows.firstWhere((r) => !r.month.isBefore(thisMonth), orElse: () => rows.last);
    final last = rows.last;
    const rule = 'Section 393(2) applies from the first rupee - the Rs. 50,000 threshold does NOT apply.';
    final deduct = 'Deduct ${_pct(rate)}% (${inr(next.tds)}) from the rent for ${_monthLabel(next.month)} and '
        'deposit it by ${fmtDate(next.depositDue)}.';
    return switch (status) {
      TdsStatus.upcoming => ('NRI landlord: TDS on every rent payment', '$rule $deduct'),
      TdsStatus.deductThisMonth => ('NRI landlord: deduct ${inr(next.tds)} from this month\'s rent', '$rule $deduct'),
      TdsStatus.depositDue => (
          'NRI landlord: deposit ${inr(last.tds)} by ${fmtDate(last.depositDue)}',
          '$rule Deposit the TDS for ${_monthLabel(last.month)}, file the quarterly statement and issue the '
              'TDS certificate.',
        ),
      TdsStatus.overdue => (
          'NRI landlord: TDS deposit overdue',
          'TDS for ${_monthLabel(last.month)} was due by ${fmtDate(last.depositDue)}. Deposit immediately - '
              'interest under Section 398(3) is accruing. $rule',
        ),
      _ => (
          'NRI landlord: TDS deposited',
          'Issue the TDS certificate to the landlord and keep every challan and the quarterly statements.',
        ),
    };
  }

  static List<String> _checklist(List<OwnerTds> owners, DateTime deductionMonth, DateTime dueDate,
      DateTime form141Due, DateTime form132Due, TaxYear taxYear) {
    final amounts = owners
        .map((o) => '${inr(o.tds)} (${_pct(o.ratePct)}% of ${inr(o.base)}) for ${o.owner.name}')
        .join('; ');
    final which = deductionMonth == _monthOf(taxYear.end) ? 'the last month of the tax year' : 'the last month of your tenancy';
    return [
      'Verify the landlord\'s PAN (self-attested copy) on the e-filing portal - without it TDS is 20% under '
          'Section 397(2), capped at the final month\'s rent.',
      'Compute TDS for tax year ${taxYear.label}: $amounts.',
      'Deduct it once, from the rent for ${_monthLabel(deductionMonth)} ($which), on or before ${fmtDate(dueDate)}.',
      'Pay on the e-filing portal via e-Pay Tax (or the TIN portal), choosing Form 141 (Schedule A) - '
          'challan-cum-statement for rent - by ${fmtDate(form141Due)}.${owners.length > 1 ? ' File a separate Form 141 for each landlord.' : ''}',
      'Enter tenant PAN, landlord PAN, both addresses, the tenancy period, total rent and the TDS amount.',
      'Download and save the payment acknowledgement (challan receipt).',
      'Generate Form No. 132 (TDS certificate) and send it to the landlord by ${fmtDate(form132Due)} '
          '(within 15 days of the Form 141 due date).',
      'Keep proofs: rent agreement, rent receipts, bank statements, challan, Form 141 acknowledgement and Form No. 132.',
    ];
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// Months "or part of a month" from [from] to [to] (date parts only), the unit of
/// Section 398(3) interest. Counts whole calendar-month spans from [from] (a span
/// ending on a shorter month clamps to its last day) and rounds any remainder up.
/// Returns 0 when [to] is not after [from].
///
/// Examples: 31 Mar -> 30 Apr = 1; 31 Mar -> 1 Apr = 1; 31 Mar -> 15 May = 2
/// (45 days); 30 Apr -> 14 Jun = 2; 31 Mar -> 15 Jun = 3.
int monthsOrPart(DateTime from, DateTime to) {
  final a = _dateOnly(from), b = _dateOnly(to);
  if (!b.isAfter(a)) return 0;
  var months = (b.year - a.year) * 12 + b.month - a.month;
  if (_addMonths(a, months).isAfter(b)) months--;
  return _addMonths(a, months).isBefore(b) ? months + 1 : months;
}

/// Month -> rent for every lease month of [lease], keyed by the calendar month in
/// which each lease month starts (possession on 15 Apr -> keys Apr, May, ...).
///
/// [LeaseTerms.annualEscalationPct] compounds on each 12-month anniversary of
/// possession. [hikes] (month -> new rent) set the rent from that month onward and
/// win over an escalation falling in the same month; later escalations compound on
/// the hiked rent. Amounts are rounded to the paisa.
Map<DateTime, double> rentScheduleFromLease(LeaseTerms lease, {Map<DateTime, double> hikes = const {}}) {
  final hikeByMonth = {for (final e in hikes.entries) _monthOf(e.key): e.value};
  final start = _monthOf(lease.possessionDate);
  final schedule = <DateTime, double>{};
  var rent = lease.monthlyRent;
  for (var i = 0; i < lease.leaseMonths; i++) {
    final m = DateTime(start.year, start.month + i);
    if (i > 0 && i % 12 == 0) rent = _paise(rent * (1 + lease.annualEscalationPct / 100));
    rent = hikeByMonth[m] ?? rent;
    schedule[m] = _paise(rent);
  }
  return schedule;
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime _monthOf(DateTime d) => DateTime(d.year, d.month);
DateTime _lastDayOfMonth(DateTime d) => DateTime(d.year, d.month + 1, 0);
DateTime _earlier(DateTime a, DateTime b) => a.isBefore(b) ? a : b;

DateTime _addMonths(DateTime d, int n) {
  final lastDay = DateTime(d.year, d.month + n + 1, 0).day;
  return DateTime(d.year, d.month + n, math.min(d.day, lastDay));
}

/// Whole days between two dates, immune to DST shifts.
int _daysBetween(DateTime from, DateTime to) =>
    DateTime.utc(to.year, to.month, to.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// Section 393(2) deposit: 7th of the next month; March deductions by 30 April.
DateTime _nriDepositDue(DateTime month) =>
    month.month == DateTime.march ? DateTime(month.year, DateTime.april, 30) : DateTime(month.year, month.month + 1, 7);

double _sum(Iterable<double> xs) => xs.fold(0.0, (a, b) => a + b);
double _paise(double v) => (v * 100).roundToDouble() / 100;
double _round4(double v) => (v * 10000).roundToDouble() / 10000;
String _pct(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';
String _monthLabel(DateTime m) => DateFormat('MMMM yyyy').format(m);
String _daysLeft(int days) => days == 0 ? 'due today' : days == 1 ? '1 day left' : '$days days left';
