import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/core/common/pdf_kit.dart' show isValidPdf;
import 'package:rentshield/core/tax/hra_receipt_pdf.dart';
import 'package:rentshield/core/tax/rent_tds_engine.dart';

const ty = TaxYear(2026);

/// [count] consecutive months of [rent] starting April 2026 (or [from]).
Map<DateTime, double> flat(double rent, {DateTime? from, int count = 12}) {
  final f = from ?? DateTime(2026, 4);
  return {for (var i = 0; i < count; i++) DateTime(f.year, f.month + i): rent};
}

TdsResult run(
  Map<DateTime, double> rent, {
  TdsProfile profile = const TdsProfile(),
  DateTime? start,
  DateTime? end,
  TdsActuals? actuals,
  DateTime? asOf,
}) =>
    RentTdsEngine.compute(
      monthlyRent: rent,
      tenancyStart: start ?? DateTime(2026, 4, 1),
      tenancyEnd: end ?? DateTime(2027, 3, 31),
      profile: profile,
      taxYear: ty,
      actuals: actuals,
      asOf: asOf ?? DateTime(2026, 6, 1),
    );

void main() {
  group('TaxYear', () {
    test('2026-27 spans 1 Apr 2026 - 31 Mar 2027', () {
      expect(ty.start, DateTime(2026, 4, 1));
      expect(ty.end, DateTime(2027, 3, 31));
      expect(ty.label, '2026-27');
      expect(ty.months.length, 12);
      expect(ty.months.first, DateTime(2026, 4));
      expect(ty.months.last, DateTime(2027, 3));
      expect(const TaxYear(2099).label, '2099-00');
    });

    test('forDate boundaries', () {
      expect(TaxYear.forDate(DateTime(2026, 4, 1)), ty);
      expect(TaxYear.forDate(DateTime(2027, 3, 31, 23, 59)), ty);
      expect(TaxYear.forDate(DateTime(2026, 3, 31)), const TaxYear(2025));
      expect(TaxYear.forDate(DateTime(2027, 4, 1)), const TaxYear(2027));
      expect(ty.contains(DateTime(2027, 3, 31, 18)), isTrue);
      expect(ty.contains(DateTime(2027, 4, 1)), isFalse);
      expect(ty.contains(DateTime(2026, 3, 31)), isFalse);
    });
  });

  group('monthsOrPart', () {
    test('rounds any partial month up', () {
      expect(monthsOrPart(DateTime(2027, 3, 31), DateTime(2027, 3, 31)), 0);
      expect(monthsOrPart(DateTime(2027, 4, 2), DateTime(2027, 4, 1)), 0);
      expect(monthsOrPart(DateTime(2027, 3, 31), DateTime(2027, 4, 1)), 1);
      expect(monthsOrPart(DateTime(2027, 3, 31), DateTime(2027, 4, 30)), 1);
      expect(monthsOrPart(DateTime(2027, 3, 31), DateTime(2027, 5, 15)), 2);
      expect(monthsOrPart(DateTime(2027, 4, 30), DateTime(2027, 6, 14)), 2);
      expect(monthsOrPart(DateTime(2027, 3, 31), DateTime(2027, 6, 15)), 3);
      expect(monthsOrPart(DateTime(2027, 1, 31), DateTime(2027, 2, 28)), 1);
      expect(monthsOrPart(DateTime(2027, 1, 31), DateTime(2027, 3, 1)), 2);
      expect(monthsOrPart(DateTime(2026, 4, 1), DateTime(2027, 4, 1)), 12);
    });
  });

  group('Section 393(1) resident landlord', () {
    test('rent exactly 50,000 x 12 does not trigger', () {
      final r = run(flat(50000));
      expect(r.regime, TdsRegime.notApplicable);
      expect(r.applicable, isFalse);
      expect(r.totalTds, 0);
      expect(r.ratePct, 0);
      expect(r.status, TdsStatus.notRequired);
      expect(r.severity, TdsSeverity.info);
      expect(r.deductionMonth, isNull);
      expect(r.form141DueDate, isNull);
      expect(r.daysToForm141, isNull);
      expect(r.form141Checklist, isEmpty);
      expect(r.perOwner.single.regime, TdsRegime.notApplicable);
      expect(r.bannerDetail, contains('exceeds Rs. 50,000'));
    });

    test('50,000.01 is strictly above the threshold', () {
      expect(run(flat(50000.01)).regime, TdsRegime.resident393_1);
    });

    test('50,001 x 12 -> 2% of 6,00,012 = 12,000.24, rounded to 12,000', () {
      final r = run(flat(50001));
      final o = r.perOwner.single;
      expect(r.regime, TdsRegime.resident393_1);
      expect(r.applicable, isTrue);
      expect(r.ratePct, 2);
      expect(o.base, 600012);
      expect(o.base * o.ratePct / 100, closeTo(12000.24, 1e-9));
      expect(o.tds, 12000);
      expect(r.totalTds, 12000);
      expect(o.triggerMonths.length, 12);
      expect(o.capped, isFalse);
    });

    test('rounding is to the nearest rupee, half away from zero', () {
      final r = run({DateTime(2027, 3): 50025}, start: DateTime(2027, 3, 1));
      expect(r.perOwner.single.base, 50025);
      expect(r.totalTds, 1001); // 1,000.50
    });

    test('mid-year hike 45,000 -> 55,000: default vs conservative basis', () {
      final rent = {...flat(45000, count: 6), ...flat(55000, from: DateTime(2026, 10), count: 6)};
      final r = run(rent);
      expect(r.perOwner.single.base, 330000);
      expect(r.totalTds, 6600);
      expect(r.perOwner.single.triggerMonths, [for (var m = 10; m <= 15; m++) DateTime(2026, m)]);
      expect(r.warnings.any((w) => w.contains('entire period')), isTrue);

      final c = run(rent, profile: const TdsProfile(basis: TdsBasis.entirePeriodOnceTriggered));
      expect(c.perOwner.single.base, 600000);
      expect(c.totalTds, 12000);
      expect(c.warnings.any((w) => w.startsWith('Conservative basis')), isTrue);
    });

    test('missing PAN 60,000 x 12 -> 20% = 1,44,000 capped at 60,000', () {
      final r = run(flat(60000), profile: const TdsProfile(landlordPanAvailable: false));
      final o = r.perOwner.single;
      expect(r.ratePct, 20);
      expect(o.base, 720000);
      expect(o.base * 0.20, 144000);
      expect(o.capped, isTrue);
      expect(o.tds, 60000);
      expect(r.warnings.first, contains('Section 397(2)'));
      expect(r.warnings.first, contains('capped'));
    });

    test('missing PAN, short tenancy below the cap', () {
      final r = run(flat(55000, from: DateTime(2027, 2), count: 2),
          start: DateTime(2027, 2, 1), profile: const TdsProfile(landlordPanAvailable: false));
      final o = r.perOwner.single;
      expect(o.base, 110000);
      expect(o.tds, 22000);
      expect(o.capped, isFalse);
      expect(r.deductionMonth, DateTime(2027, 3));
    });

    test('mid-year exit Apr-Sep at 60,000 -> deduct in Sep, Form 141 30 Oct, Form 132 14 Nov', () {
      final r = run(flat(60000), end: DateTime(2026, 9, 30), asOf: DateTime(2026, 9, 10));
      expect(r.perOwner.single.base, 360000);
      expect(r.totalTds, 7200);
      expect(r.deductionMonth, DateTime(2026, 9));
      expect(r.deductionDueDate, DateTime(2026, 9, 30));
      expect(r.form141DueDate, DateTime(2026, 10, 30));
      expect(r.form132DueDate, DateTime(2026, 11, 14));
      expect(r.status, TdsStatus.deductThisMonth);
      expect(r.form141Checklist.join(), contains('last month of your tenancy'));
    });

    test('March deduction -> Form 141 by 30 Apr 2027, Form No. 132 by 15 May 2027', () {
      for (final end in [DateTime(2027, 3, 31), DateTime(2028, 6, 30)]) {
        final r = run(flat(60000), end: end);
        expect(r.deductionMonth, DateTime(2027, 3));
        expect(r.deductionDueDate, DateTime(2027, 3, 31));
        expect(r.form141DueDate, DateTime(2027, 4, 30));
        expect(r.form132DueDate, DateTime(2027, 5, 15));
      }
    });

    test('tenancy spanning tax years: March for the first, tenancy end for the second', () {
      final rent = flat(60000, count: 15); // Apr 2026 - Jun 2027
      final first = run(rent, end: DateTime(2027, 6, 30));
      expect(first.perOwner.single.base, 720000);
      expect(first.deductionMonth, DateTime(2027, 3));

      final second = RentTdsEngine.compute(
        monthlyRent: rent,
        tenancyStart: DateTime(2026, 4, 1),
        tenancyEnd: DateTime(2027, 6, 30),
        profile: const TdsProfile(),
        taxYear: const TaxYear(2027),
        asOf: DateTime(2027, 6, 1),
      );
      expect(second.perOwner.single.base, 180000);
      expect(second.totalTds, 3600);
      expect(second.deductionMonth, DateTime(2027, 6));
      expect(second.form141DueDate, DateTime(2027, 7, 30));
      expect(second.form132DueDate, DateTime(2027, 8, 14));
    });

    test('Form 141 / 132 dates: January exit and leap-year February exit', () {
      final jan = run(flat(60000, count: 10), end: DateTime(2027, 1, 31));
      expect(jan.deductionMonth, DateTime(2027, 1));
      expect(jan.form141DueDate, DateTime(2027, 3, 2)); // 31 Jan + 30 days
      expect(jan.form132DueDate, DateTime(2027, 3, 17));

      final leap = RentTdsEngine.compute(
        monthlyRent: flat(60000, from: DateTime(2027, 4), count: 11),
        tenancyStart: DateTime(2027, 4, 1),
        tenancyEnd: DateTime(2028, 2, 29),
        profile: const TdsProfile(),
        taxYear: const TaxYear(2027),
        asOf: DateTime(2027, 6, 1),
      );
      expect(leap.deductionMonth, DateTime(2028, 2));
      expect(leap.form141DueDate, DateTime(2028, 3, 30)); // 29 Feb + 30 days
      expect(leap.form132DueDate, DateTime(2028, 4, 14));
    });

    test('a prorated first or last month is tested at the monthly rate', () {
      // 16 Apr - 15 Sep at 60,000/month: April and September prorated to 30,000.
      final rent = {...flat(60000, count: 6), DateTime(2026, 4): 30000.0, DateTime(2026, 9): 30000.0};
      final r = run(rent, start: DateTime(2026, 4, 16), end: DateTime(2026, 9, 15));
      final o = r.perOwner.single;
      expect(o.triggerMonths.length, 6);
      expect(o.base, 300000); // 30,000 + 4 x 60,000 + 30,000
      expect(r.totalTds, 6000);
      expect(r.deductionMonth, DateTime(2026, 9));
      expect(r.deductionDueDate, DateTime(2026, 9, 15));

      final noPan = run(rent,
          start: DateTime(2026, 4, 16), end: DateTime(2026, 9, 15), profile: const TdsProfile(landlordPanAvailable: false));
      expect(noPan.perOwner.single.capped, isTrue);
      expect(noPan.totalTds, 30000); // 20% of 3,00,000 capped at September's 30,000
    });

    test('a tenancy shorter than a month is scaled to a monthly rate', () {
      // 1-15 Mar 2027, 30,000 prorated from 60,000/month -> rate 62,000 (31/15 days).
      final r = run({DateTime(2027, 3): 30000}, start: DateTime(2027, 3, 1), end: DateTime(2027, 3, 15));
      expect(r.regime, TdsRegime.resident393_1);
      expect(r.perOwner.single.base, 30000);
      expect(r.totalTds, 600);
      // Two prorated part months, 15 Apr - 14 May at 60,000/month.
      final two = run({DateTime(2026, 4): 32000, DateTime(2026, 5): 28000},
          start: DateTime(2026, 4, 15), end: DateTime(2026, 5, 14));
      expect(two.perOwner.single.base, 60000);
      expect(two.totalTds, 1200);
      // Same stay at 45,000/month stays below the threshold.
      expect(run({DateTime(2026, 4): 24000, DateTime(2026, 5): 21000},
              start: DateTime(2026, 4, 15), end: DateTime(2026, 5, 14))
          .regime, TdsRegime.notApplicable);
    });

    test('full rent keyed to a mid-month start is not inflated', () {
      final lease = LeaseTerms(
        flatLabel: 'B-2',
        propertyAddress: 'Pune',
        tenantName: 'T',
        landlordName: 'L',
        stateCode: 'MH',
        monthlyRent: 45000,
        securityDeposit: 90000,
        leaseMonths: 12,
        possessionDate: DateTime(2026, 4, 15),
      );
      for (final l in [lease, lease.copyWith(leaseMonths: 1)]) {
        final r = run(rentScheduleFromLease(l), start: l.possessionDate, end: l.endDate);
        expect(r.regime, TdsRegime.notApplicable, reason: '${l.leaseMonths} months');
      }
    });

    test('rent outside the tenancy or tax year is ignored', () {
      final rent = {...flat(60000, from: DateTime(2026, 1), count: 3), ...flat(60000)};
      expect(run(rent).perOwner.single.base, 720000);
      final none = run(flat(60000, from: DateTime(2025, 4)), start: DateTime(2025, 4, 1), end: DateTime(2026, 3, 31));
      expect(none.regime, TdsRegime.notApplicable);
      expect(none.bannerDetail, contains('No rent'));
    });

    test('joint owners 50/50 on 90,000 -> 45,000 each -> not applicable', () {
      final r = run(flat(90000),
          profile: const TdsProfile(owners: [
            LandlordShare(name: 'Asha', pan: 'AAAPA1234A', share: 0.5),
            LandlordShare(name: 'Ravi', pan: 'AAAPR1234R', share: 0.5),
          ]));
      expect(r.regime, TdsRegime.notApplicable);
      expect(r.perOwner.map((o) => o.regime), everyElement(TdsRegime.notApplicable));
      expect(r.totalTds, 0);
    });

    test('joint owners 50/50 on 1,20,000, one without PAN: separate payees', () {
      final r = run(flat(120000),
          profile: const TdsProfile(owners: [
            LandlordShare(name: 'Asha', pan: 'AAAPA1234A', share: 0.5),
            LandlordShare(name: 'Ravi', share: 0.5),
          ]));
      expect(r.perOwner[0].tds, 14400);
      expect(r.perOwner[1].ratePct, 20);
      expect(r.perOwner[1].capped, isTrue);
      expect(r.perOwner[1].tds, 60000);
      expect(r.totalTds, 74400);
      expect(r.ratePct, 20);
      expect(r.form141Checklist.join(), contains('separate Form 141 for each landlord'));
    });

    test('co-tenant paying 50% of 1,20,000 -> 60,000 share -> applicable', () {
      final r = run(flat(120000), profile: const TdsProfile(tenantShare: 0.5));
      expect(r.regime, TdsRegime.resident393_1);
      expect(r.perOwner.single.base, 720000);
      expect(r.totalTds, 14400);
    });

    test('a third of 1,50,000 is exactly 50,000 (paise rounding) -> not applicable', () {
      final r = run(flat(150000), profile: const TdsProfile(tenantShare: 1 / 3));
      expect(r.regime, TdsRegime.notApplicable);
    });

    test('Form 121 on file -> exempt, keep the declaration', () {
      final r = run(flat(60000), profile: const TdsProfile(form121Submitted: true));
      expect(r.regime, TdsRegime.exemptForm121);
      expect(r.applicable, isFalse);
      expect(r.totalTds, 0);
      expect(r.status, TdsStatus.notRequired);
      expect(r.perOwner.single.base, 720000);
      expect(r.form141DueDate, isNull);
      expect(r.bannerTitle, contains('Form 121'));
      expect(r.warnings.any((w) => w.contains('copy of the landlord\'s Form 121')), isTrue);
    });

    test('Form 121 without the landlord\'s PAN does not exempt', () {
      final r = run(flat(60000), profile: const TdsProfile(form121Submitted: true, landlordPanAvailable: false));
      expect(r.regime, TdsRegime.resident393_1);
      expect(r.perOwner.single.ratePct, 20);
      expect(r.totalTds, 60000);
      expect(r.warnings.first, allOf(contains('Section 397(2)'), contains('Form 121')));
    });

    test('owner shares not adding to 100% are flagged', () {
      final r = run(flat(120000), profile: const TdsProfile(owners: [LandlordShare(name: 'A', pan: 'X', share: 0.6)]));
      expect(r.warnings.any((w) => w.contains('60%, not 100%')), isTrue);
    });

    test('checklist walks through Form 141 and Form No. 132', () {
      final steps = run(flat(60000)).form141Checklist;
      expect(steps.length, 8);
      expect(steps[0], contains('PAN'));
      expect(steps[1], contains('Rs. 14,400 (2% of Rs. 7,20,000)'));
      expect(steps[3], allOf(contains('e-Pay Tax'), contains('Form 141 (Schedule A)'), contains('30 Apr 2027')));
      expect(steps[6], allOf(contains('Form No. 132'), contains('15 May 2027')));
      expect(steps.last, contains('Keep proofs'));
    });
  });

  group('status and interest (Section 398(3))', () {
    final rent = flat(60000); // TDS 14,400

    test('countdown: asOf 10 Apr 2027 -> depositDue, 20 days', () {
      final r = run(rent, asOf: DateTime(2027, 4, 10));
      expect(r.status, TdsStatus.depositDue);
      expect(r.daysToForm141, 20);
      expect(r.severity, TdsSeverity.warning);
      expect(r.bannerTitle, contains('20 days left'));
    });

    test('upcoming, then deduct this month', () {
      expect(run(rent, asOf: DateTime(2026, 11, 1)).status, TdsStatus.upcoming);
      final march = run(rent, asOf: DateTime(2027, 3, 15));
      expect(march.status, TdsStatus.deductThisMonth);
      expect(march.interest.total, 0);
    });

    test('deducted on time, deposit pending within due date -> no interest', () {
      final r = run(rent, actuals: TdsActuals(deductedOn: DateTime(2027, 3, 31)), asOf: DateTime(2027, 4, 5));
      expect(r.status, TdsStatus.depositDue);
      expect(r.interest.total, 0);
    });

    test('deducted on time, deposited 45 days after deduction -> 1.5% x 2 months', () {
      final r = run(rent,
          actuals: TdsActuals(deductedOn: DateTime(2027, 3, 31), depositedOn: DateTime(2027, 5, 15)),
          asOf: DateTime(2027, 5, 20));
      expect(r.status, TdsStatus.completed);
      expect(r.daysToForm141, isNull);
      expect(r.interest.nonDeduction, 0);
      expect(r.interest.lateDepositMonths, 2);
      expect(r.interest.lateDeposit, 432); // 14,400 x 1.5% x 2
      expect(r.interest.monthsLate, 2);
      expect(r.warnings.any((w) => w.contains('Form No. 132 was due')), isTrue);
    });

    test('never deducted -> 1% per month or part, overdue', () {
      final r = run(rent, asOf: DateTime(2027, 6, 15));
      expect(r.status, TdsStatus.overdue);
      expect(r.severity, TdsSeverity.critical);
      expect(r.daysToForm141, -46);
      expect(r.interest.nonDeductionMonths, 3);
      expect(r.interest.nonDeduction, 432); // 14,400 x 1% x 3
      expect(r.interest.lateDeposit, 0);
      expect(r.warnings.any((w) => w.contains('late-filing fee')), isTrue);
      expect(r.bannerTitle, contains('overdue'));
    });

    test('deducted late but deposited by the due date -> 1% for one month', () {
      final r = run(rent,
          actuals: TdsActuals(deductedOn: DateTime(2027, 4, 10), depositedOn: DateTime(2027, 4, 25)),
          asOf: DateTime(2027, 4, 26));
      expect(r.interest.nonDeduction, 144);
      expect(r.interest.lateDeposit, 0);
    });

    test('a late deduction moves Form 141 to 30 days after the month it was made', () {
      final r = run(rent, actuals: TdsActuals(deductedOn: DateTime(2027, 4, 10)), asOf: DateTime(2027, 5, 15));
      expect(r.form141DueDate, DateTime(2027, 5, 30));
      expect(r.form132DueDate, DateTime(2027, 6, 14));
      expect(r.status, TdsStatus.depositDue);
      expect(r.daysToForm141, 15);

      final paid = run(rent,
          actuals: TdsActuals(deductedOn: DateTime(2027, 4, 10), depositedOn: DateTime(2027, 5, 20)),
          asOf: DateTime(2027, 5, 21));
      expect(paid.interest.nonDeduction, 144); // 31 Mar -> 10 Apr: 1% x 1
      expect(paid.interest.lateDeposit, 0); // deposited before 30 May
    });

    test('a deposit recorded without a deduction date stops interest accruing', () {
      final onTime = run(rent, actuals: TdsActuals(depositedOn: DateTime(2027, 4, 20)), asOf: DateTime(2027, 8, 1));
      expect(onTime.status, TdsStatus.completed);
      expect(onTime.interest.total, 0);

      final late = run(rent, actuals: TdsActuals(depositedOn: DateTime(2027, 5, 15)), asOf: DateTime(2027, 8, 1));
      expect(late.interest.nonDeduction, 0);
      expect(late.interest.lateDeposit, 432); // taken as deducted 31 Mar: 1.5% x 2
    });

    test('short deduction accrues 1% on the shortfall', () {
      final r = run(rent,
          actuals: TdsActuals(
              deductedOn: DateTime(2027, 3, 31), depositedOn: DateTime(2027, 4, 20), amountDeducted: 10000),
          asOf: DateTime(2027, 6, 15));
      expect(r.interest.nonDeduction, 132); // 4,400 x 1% x 3
      expect(r.warnings.any((w) => w.contains('Short deduction of Rs. 4,400')), isTrue);
    });

    test('completed with certificate issued', () {
      final r = run(rent,
          actuals: TdsActuals(
              deductedOn: DateTime(2027, 3, 31),
              depositedOn: DateTime(2027, 4, 20),
              certificateIssuedOn: DateTime(2027, 5, 1)),
          asOf: DateTime(2027, 5, 2));
      expect(r.status, TdsStatus.completed);
      expect(r.severity, TdsSeverity.info);
      expect(r.interest.total, 0);
      expect(r.bannerDetail, contains('01 May 2027'));
    });
  });

  group('Section 393(2) NRI landlord', () {
    const nri = TdsProfile(landlordResidency: LandlordResidency.nri);

    test('20,000/month -> from the first rupee at 31.2% every month', () {
      final r = run(flat(20000), profile: nri);
      expect(r.regime, TdsRegime.nri393_2);
      expect(r.applicable, isTrue);
      expect(r.ratePct, 31.2);
      expect(r.nriMonthly.length, 12);
      expect(r.nriMonthly.map((m) => m.tds), everyElement(6240));
      expect(r.totalTds, 74880);
      expect(r.nriMonthly.first.depositDue, DateTime(2026, 5, 7));
      expect(r.nriMonthly[5].depositDue, DateTime(2026, 10, 7));
      expect(r.nriMonthly.last.depositDue, DateTime(2027, 4, 30));
      expect(r.severity, TdsSeverity.critical);
      expect(r.status, TdsStatus.deductThisMonth);
      expect(r.warnings.first, contains('threshold does NOT apply'));
      expect(r.warnings.any((w) => w.contains('TAN')), isTrue);
      expect(r.bannerDetail, contains('first rupee'));
      expect(r.form141Checklist, isEmpty);
      expect(r.form141DueDate, isNull);
    });

    test('surcharge, lower deduction certificate and missing PAN', () {
      expect(run(flat(20000), profile: nri.copyWith(nriSurchargePct: 10)).ratePct, 34.32);
      expect(run(flat(20000), profile: nri.copyWith(nriSurchargePct: 10)).nriMonthly.first.tds, 6864);
      expect(run(flat(20000), profile: nri.copyWith(nriSurchargePct: 15)).ratePct, 35.88);
      expect(run(flat(20000), profile: nri.copyWith(nriSurchargePct: 25)).ratePct, 39);

      final cert = run(flat(20000), profile: nri.copyWith(lowerDeductionCertificateRatePct: 5));
      expect(cert.ratePct, 5);
      expect(cert.totalTds, 12000);
      expect(cert.warnings.any((w) => w.contains('Lower deduction certificate')), isTrue);

      final noPan = run(flat(20000), profile: nri.copyWith(lowerDeductionCertificateRatePct: 5, landlordPanAvailable: false));
      expect(noPan.ratePct, 31.2);
      expect(noPan.warnings.any((w) => w.contains('No PAN')), isTrue);
    });

    test('Form 121 does not exempt an NRI landlord', () {
      final r = run(flat(20000), profile: nri.copyWith(form121Submitted: true));
      expect(r.regime, TdsRegime.nri393_2);
      expect(r.warnings.any((w) => w.contains('does not stop TDS')), isTrue);
    });

    test('status across the year', () {
      expect(run(flat(20000), profile: nri, asOf: DateTime(2026, 3, 15)).status, TdsStatus.upcoming);
      expect(run(flat(20000), profile: nri, asOf: DateTime(2027, 4, 10)).status, TdsStatus.depositDue);
      expect(run(flat(20000), profile: nri, asOf: DateTime(2027, 5, 1)).status, TdsStatus.overdue);
      final done = run(flat(20000),
          profile: nri, actuals: TdsActuals(depositedOn: DateTime(2027, 4, 25)), asOf: DateTime(2027, 5, 1));
      expect(done.status, TdsStatus.completed);
    });

    test('mixed residency joint owners: NRI share monthly, resident share once', () {
      final r = run(flat(120000),
          profile: const TdsProfile(owners: [
            LandlordShare(name: 'Asha', pan: 'AAAPA1234A', share: 0.5),
            LandlordShare(name: 'Ravi', pan: 'AAAPR1234R', share: 0.5, residency: LandlordResidency.nri),
          ]));
      expect(r.regime, TdsRegime.nri393_2);
      expect(r.perOwner[0].regime, TdsRegime.resident393_1);
      expect(r.perOwner[0].tds, 14400);
      expect(r.perOwner[1].tds, 224640); // 60,000 x 31.2% x 12
      expect(r.totalTds, 239040);
      expect(r.nriMonthly.first.rent, 60000);
      expect(r.form141DueDate, DateTime(2027, 4, 30));
      expect(r.status, TdsStatus.deductThisMonth);
      expect(r.warnings.any((w) => w.startsWith('Resident co-owner')), isTrue);
    });
  });

  group('validation', () {
    test('rejects impossible inputs', () {
      expect(() => run(flat(60000), profile: const TdsProfile(tenantShare: 0)), throwsArgumentError);
      expect(() => run(flat(60000), profile: const TdsProfile(tenantShare: 1.5)), throwsArgumentError);
      expect(() => run(flat(60000), profile: const TdsProfile(owners: [LandlordShare(name: 'A', share: 0)])),
          throwsArgumentError);
      expect(() => run({DateTime(2026, 4): -1}), throwsArgumentError);
      expect(() => run(flat(60000), end: DateTime(2026, 3, 1)), throwsArgumentError);
      expect(() => run(flat(60000), profile: const TdsProfile(nriSurchargePct: -1)), throwsArgumentError);
    });
  });

  group('rentScheduleFromLease', () {
    final lease = LeaseTerms(
      flatLabel: 'A-1203',
      propertyAddress: 'Pune',
      tenantName: 'T',
      landlordName: 'L',
      stateCode: 'MH',
      monthlyRent: 50000,
      securityDeposit: 100000,
      leaseMonths: 24,
      possessionDate: DateTime(2026, 4, 15),
      annualEscalationPct: 5,
    );

    test('annual escalation compounds on each anniversary', () {
      final s = rentScheduleFromLease(lease);
      expect(s.length, 24);
      expect(s.keys.first, DateTime(2026, 4));
      expect(s.keys.last, DateTime(2028, 3));
      expect(s[DateTime(2027, 3)], 50000);
      expect(s[DateTime(2027, 4)], 52500);
    });

    test('hikes override from their month onward', () {
      final s = rentScheduleFromLease(lease, hikes: {DateTime(2026, 10, 5): 55000});
      expect(s[DateTime(2026, 9)], 50000);
      expect(s[DateTime(2026, 10)], 55000);
      expect(s[DateTime(2027, 3)], 55000);
      expect(s[DateTime(2027, 4)], 57750);
    });

    test('feeds compute: 11-month lease ending 28 Feb deducts in February', () {
      final short = lease.copyWith(possessionDate: DateTime(2026, 4, 1), leaseMonths: 11, monthlyRent: 60000);
      final r = RentTdsEngine.compute(
        monthlyRent: rentScheduleFromLease(short),
        tenancyStart: short.possessionDate,
        tenancyEnd: short.endDate,
        profile: const TdsProfile(),
        taxYear: ty,
        asOf: DateTime(2026, 6, 1),
      );
      expect(r.deductionMonth, DateTime(2027, 2));
      expect(r.form141DueDate, DateTime(2027, 3, 30));
      expect(r.totalTds, 13200); // 2% of 6,60,000
    });
  });

  group('JSON round trips', () {
    test('RentPayment', () {
      final p = RentPayment(
          id: 'p1',
          month: DateTime(2026, 4, 20),
          amount: 52500.5,
          paidOn: DateTime(2026, 4, 3),
          mode: PaymentMode.neft,
          reference: 'UTR123',
          note: 'April');
      expect(p.month, DateTime(2026, 4));
      final back = RentPayment.fromJson(p.toJson());
      expect(back.toJson(), p.toJson());
      expect(back.mode, PaymentMode.neft);
      expect(p.copyWith(amount: 1).amount, 1);
    });

    test('TdsProfile with owners, and TdsActuals', () {
      const profile = TdsProfile(
        landlordResidency: LandlordResidency.nri,
        landlordPanAvailable: false,
        form121Submitted: true,
        owners: [LandlordShare(name: 'A', pan: 'P', share: 0.5, residency: LandlordResidency.nri)],
        tenantShare: 0.5,
        basis: TdsBasis.entirePeriodOnceTriggered,
        lowerDeductionCertificateRatePct: 2.5,
        nriSurchargePct: 10,
      );
      expect(TdsProfile.fromJson(profile.toJson()).toJson(), profile.toJson());
      expect(TdsProfile.fromJson(const {}).toJson(), const TdsProfile().toJson());

      final a = TdsActuals(deductedOn: DateTime(2027, 3, 31), amountDeducted: 14400);
      expect(TdsActuals.fromJson(a.toJson()).toJson(), a.toJson());
    });
  });

  group('HRA receipts', () {
    test('numberToIndianWords', () {
      expect(numberToIndianWords(0), 'Zero');
      expect(numberToIndianWords(1), 'One');
      expect(numberToIndianWords(15), 'Fifteen');
      expect(numberToIndianWords(40), 'Forty');
      expect(numberToIndianWords(100), 'One Hundred');
      expect(numberToIndianWords(52500), 'Fifty Two Thousand Five Hundred');
      expect(numberToIndianWords(100000), 'One Lakh');
      expect(numberToIndianWords(1234567), 'Twelve Lakh Thirty Four Thousand Five Hundred Sixty Seven');
      expect(numberToIndianWords(100000000), 'Ten Crore');
      expect(numberToIndianWords(1234567890),
          'One Hundred Twenty Three Crore Forty Five Lakh Sixty Seven Thousand Eight Hundred Ninety');
      expect(() => numberToIndianWords(-1), throwsArgumentError);
      expect(rupeesInWords(52500), 'Rupees Fifty Two Thousand Five Hundred Only');
      expect(rupeesInWords(1001.5), 'Rupees One Thousand One and Fifty Paise Only');
    });

    List<RentPayment> year(double amount, {PaymentMode mode = PaymentMode.upi}) => [
          for (var i = 11; i >= 0; i--) // deliberately out of order
            RentPayment(
                id: 'p$i',
                month: DateTime(2026, 4 + i),
                amount: amount,
                paidOn: DateTime(2026, 4 + i, 5),
                mode: mode,
                reference: 'UTR$i'),
        ];

    test('monthly grouping, numbering and aggregation', () {
      final payments = [
        ...year(26000),
        RentPayment(id: 'x', month: DateTime(2026, 4), amount: 500, paidOn: DateTime(2026, 4, 1), mode: PaymentMode.cash),
      ];
      final receipts = buildHraReceipts(payments);
      expect(receipts.length, 12);
      expect(receipts.first.receiptNo, 'HRA/2026-27/M01');
      expect(receipts.last.receiptNo, 'HRA/2026-27/M12');
      expect(receipts.first.periodLabel, 'April 2026');
      expect(receipts.first.periodEnd, DateTime(2026, 4, 30));
      expect(receipts.first.amount, 26500);
      expect(receipts.first.payments.first.id, 'x');
      expect(receipts.first.needsRevenueStamp, isFalse);
    });

    test('quarterly grouping follows the tax year', () {
      final receipts = buildHraReceipts(year(26000), period: ReceiptPeriod.quarterly);
      expect(receipts.length, 4);
      expect(receipts.map((r) => r.receiptNo), ['HRA/2026-27/Q1', 'HRA/2026-27/Q2', 'HRA/2026-27/Q3', 'HRA/2026-27/Q4']);
      expect(receipts.first.periodLabel, 'Q1 FY 2026-27 (Apr 2026 - Jun 2026)');
      expect(receipts.last.periodStart, DateTime(2027, 1));
      expect(receipts.last.periodEnd, DateTime(2027, 3, 31));
      expect(receipts.first.amount, 78000);
      expect(receipts.first.amountInWords, 'Rupees Seventy Eight Thousand Only');
    });

    test('revenue stamp only for cash above Rs 5,000', () {
      RentPayment p(double amount, PaymentMode mode) =>
          RentPayment(id: '1', month: DateTime(2026, 4), amount: amount, paidOn: DateTime(2026, 4, 1), mode: mode);
      expect(buildHraReceipts([p(5001, PaymentMode.cash)]).single.needsRevenueStamp, isTrue);
      expect(buildHraReceipts([p(5000, PaymentMode.cash)]).single.needsRevenueStamp, isFalse);
      expect(buildHraReceipts([p(52500, PaymentMode.upi)]).single.needsRevenueStamp, isFalse);
    });

    test('landlord PAN warning above Rs 1,00,000 a year', () {
      expect(hraReceiptWarnings(payments: year(10000)).single, contains('Rs. 1,20,000'));
      expect(hraReceiptWarnings(landlordPan: 'AAAPL1234C', payments: year(10000)), isEmpty);
      expect(hraReceiptWarnings(landlordPan: '  ', payments: year(10000)), isNotEmpty);
      expect(hraReceiptWarnings(payments: year(100000 / 12)), isEmpty); // exactly 1,00,000
    });

    test('PDF is valid for monthly and quarterly receipts', () async {
      for (final period in ReceiptPeriod.values) {
        final bytes = await buildHraReceiptsPdf(
          tenantName: 'Priya Sharma',
          landlordName: 'Ramesh Kumar',
          propertyAddress: 'A-1203, Tower A, Baner, Pune ₹',
          payments: [...year(26000).take(11), ...year(6000, mode: PaymentMode.cash).take(1)],
          period: period,
          generatedAt: DateTime.utc(2027, 4, 1),
        );
        expect(isValidPdf(bytes), isTrue, reason: period.name);
      }
    });

    test('PDF needs at least one payment', () async {
      await expectLater(
        buildHraReceiptsPdf(tenantName: 'T', landlordName: 'L', propertyAddress: 'P', payments: const []),
        throwsArgumentError,
      );
    });
  });
}
