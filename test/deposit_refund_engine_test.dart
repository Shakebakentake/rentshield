import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rentshield/core/common/lease_terms.dart';
import 'package:rentshield/core/common/pdf_kit.dart';
import 'package:rentshield/core/common/pdf_text_extractor.dart';
import 'package:rentshield/core/exit/deposit_refund_engine.dart';
import 'package:rentshield/core/rules/state_rule_engine.dart';
import 'package:rentshield/core/vault/evidence_service.dart';

import 'support/fixtures.dart';

Uint8List png(int w, int h, {int r = 120, int g = 120, int b = 120}) {
  final im = img.Image(width: w, height: h);
  img.fill(im, color: img.ColorRgb8(r, g, b));
  return img.encodePng(im);
}

DeductionItem item(String id, double amount, DeductionCategory c, {String note = ''}) =>
    DeductionItem(id: id, label: id, amount: amount, category: c, note: note);

/// Visible PDF text with every whitespace run (line wraps included) collapsed to one space.
String pdfText(Uint8List bytes) => extractPdfText(bytes).replaceAll(RegExp(r'\s+'), ' ');

void main() {
  final rules = loadStateRules();
  final mh = rules.byCode('MH');
  final up = rules.byCode('UP');
  final generic = rules.byCode('GENERIC');
  final handover = DateTime(2026, 10, 31);

  final lease = LeaseTerms(
    flatLabel: 'A-1203, Tower A',
    propertyAddress: 'Green Acres, Powai, Mumbai 400076',
    tenantName: 'Asha Rao',
    landlordName: 'R. Mehta',
    stateCode: 'MH',
    monthlyRent: 40000,
    securityDeposit: 100000,
    possessionDate: DateTime(2025, 12, 1),
    landlordPhone: '919812345678',
  );

  final standardItems = [
    item('rent', 20000, DeductionCategory.unpaidRent),
    item('electricity', 3000.5, DeductionCategory.unpaidUtility),
    item('broken pane', 5000, DeductionCategory.agreedDamage),
    item('repainting', 15000, DeductionCategory.disputed, note: 'Normal wear and tear after 11 months'),
    item('deep cleaning', 2500, DeductionCategory.disputed),
  ];

  RefundComputation standard({StateRule? rule, double pct = 0}) => RefundComputation.compute(
        deposit: 100000,
        items: standardItems,
        handoverDate: handover,
        rule: rule ?? mh,
        delayInterestPctPa: pct,
      );

  group('refund maths', () {
    test('disputed items are listed but not deducted', () {
      final c = standard();
      expect(c.unpaidRent, 20000);
      expect(c.unpaidUtilities, 3000.5);
      expect(c.agreedDeductions, 5000);
      expect(c.acceptedDeductions, 28000.5);
      expect(c.disputedTotal, 17500);
      expect(c.netRefundable, 71999.5);
      expect(c.tenantOwes, 0);
      expect(c.disputedItems.map((i) => i.id), ['repainting', 'deep cleaning']);
      expect(c.items, hasLength(5));
    });

    test('deductions above the deposit become tenantOwes', () {
      final c = RefundComputation.compute(
        deposit: 20000,
        items: [item('rent', 25000, DeductionCategory.unpaidRent), item('d', 9000, DeductionCategory.disputed)],
        handoverDate: handover,
        rule: up,
      );
      expect(c.netRefundable, 0);
      expect(c.tenantOwes, 5000);
      expect(c.disputedTotal, 9000);
    });

    test('exact exhaustion, empty items and floating-point noise', () {
      final exact = RefundComputation.compute(
          deposit: 25000, items: [item('r', 25000, DeductionCategory.unpaidRent)], handoverDate: handover, rule: up);
      expect([exact.netRefundable, exact.tenantOwes], [0, 0]);
      final none = RefundComputation.compute(deposit: 50000, items: const [], handoverDate: handover, rule: up);
      expect(none.netRefundable, 50000);
      final fp = RefundComputation.compute(
        deposit: 0.3,
        items: [item('a', 0.1, DeductionCategory.unpaidRent), item('b', 0.2, DeductionCategory.unpaidUtility)],
        handoverDate: handover,
        rule: up,
      );
      expect(fp.netRefundable, 0);
      expect(fp.tenantOwes, 0);
    });

    test('rejects negative or non-finite amounts', () {
      expect(
          () => RefundComputation.compute(
              deposit: 1000, items: [item('x', -1, DeductionCategory.unpaidRent)], handoverDate: handover, rule: up),
          throwsArgumentError);
      expect(() => RefundComputation.compute(deposit: double.nan, items: const [], handoverDate: handover, rule: up),
          throwsArgumentError);
      expect(() => RefundComputation.compute(deposit: -5, items: const [], handoverDate: handover, rule: up),
          throwsArgumentError);
      expect(
          () => RefundComputation.compute(
              deposit: 5, items: const [], handoverDate: handover, rule: up, delayInterestPctPa: -1),
          throwsArgumentError);
    });

    test('delay interest per day is simple interest on the net refund', () {
      final c = RefundComputation.compute(
        deposit: 73000,
        items: const [],
        handoverDate: handover,
        rule: up,
        delayInterestPctPa: 18,
      );
      expect(c.interestPerDayAfterDue, 36);
      expect(standard().interestPerDayAfterDue, 0);
      expect(standard(rule: up, pct: 12).interestPerDayAfterDue, 23.67, reason: '71999.5 x 12% / 365, to the paisa');
    });

    test('the deposit itself is rounded to the paisa like every other amount', () {
      final c = RefundComputation.compute(
          deposit: 1000.004, items: [item('r', 0.001, DeductionCategory.unpaidRent)], handoverDate: handover, rule: up);
      expect(c.deposit, 1000);
      expect(c.unpaidRent, 0);
      expect(c.netRefundable, 1000);
    });
  });

  group('due dates', () {
    test('MTA state (UP): refundable on handover, statutory', () {
      final c = standard(rule: up);
      expect(up.depositRefundDays, 0);
      expect(c.dueDate, handover);
      expect(c.dueDateIsStatutory, isTrue);
      expect(c.dueDateLabel, 'statutory');
    });

    test('MH has no statutory timeline: handover + 30 days, requested', () {
      final c = standard(rule: mh);
      expect(c.dueDate, DateTime(2026, 11, 30));
      expect(c.dueDateIsStatutory, isFalse);
      expect(c.dueDateLabel, 'requested');
    });

    test('GENERIC preset: 30 days, statutory per JSON', () {
      final c = standard(rule: generic);
      expect(c.dueDate, DateTime(2026, 11, 30));
      expect(c.dueDateIsStatutory, isTrue);
    });

    test('calendar arithmetic across year end, time of day dropped, UTC kept', () {
      final c = RefundComputation.compute(deposit: 1, items: const [], handoverDate: DateTime(2026, 12, 15, 18, 45), rule: mh);
      expect(c.dueDate, DateTime(2027, 1, 14));
      final sameDay = RefundComputation.compute(deposit: 1, items: const [], handoverDate: DateTime(2026, 10, 31, 18, 45), rule: up);
      expect(sameDay.dueDate, DateTime(2026, 10, 31));
      final utc = RefundComputation.compute(deposit: 1, items: const [], handoverDate: DateTime.utc(2026, 2, 10), rule: mh);
      expect(utc.dueDate, DateTime.utc(2026, 3, 12));
    });
  });

  group('serialisation', () {
    test('DeductionItem, RefundComputation, MoveOutComparison, MeterClosing round-trip', () {
      final d = DeductionItem(
          id: 'd1', label: 'Repaint', amount: 1500.75, category: DeductionCategory.disputed, evidenceIds: const ['e1'], note: 'wear');
      expect(DeductionItem.fromJson(jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>).toJson(), d.toJson());
      expect(d.copyWith(category: DeductionCategory.agreedDamage).category, DeductionCategory.agreedDamage);

      final c = standard(rule: up, pct: 12);
      final back = RefundComputation.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
      expect(back.toJson(), c.toJson());
      expect(back.disputedItems, hasLength(2));

      const cmp = MoveOutComparison(
          moveInRecordId: 'in1', moveOutRecordId: 'out1', room: 'Kitchen', title: 'Sink', verdict: ComparisonVerdict.damage, note: 'chip');
      expect(MoveOutComparison.fromJson(jsonDecode(jsonEncode(cmp.toJson())) as Map<String, dynamic>).toJson(), cmp.toJson());

      const m = MeterClosing(meterType: 'Electricity meter', openingValue: 1000.5, closingValue: 1450.75);
      expect(m.unitsConsumed, 450.25);
      expect(MeterClosing.fromJson(jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>).toJson(), m.toJson());
    });
  });

  group('legal basis', () {
    test('MTA state cites the Act and vacant-possession refund', () {
      final text = refundLegalBasis(lease.copyWith(stateCode: 'UP'), up, standard(rule: up), now: DateTime(2026, 11, 5)).join('\n');
      expect(text, contains(up.demandCitation));
      expect(text, contains(up.depositRefundText));
      expect(text, contains('vacant possession'));
      expect(text, contains('fell due on 31 Oct 2026'));
      expect(text, isNot(contains('Section 55')));
    });

    test('MH cites Section 55 and requests a 30-day refund', () {
      final unregistered = refundLegalBasis(lease, mh, standard(rule: mh), now: handover).join('\n');
      expect(unregistered, contains('Section 55(2)'));
      expect(unregistered, contains(mh.depositRefundText));
      expect(unregistered, contains('request the refund within 30 days of handover, i.e. by 30 Nov 2026'));
      final registered = refundLegalBasis(lease.copyWith(registered: true), mh, standard(rule: mh), now: handover).join('\n');
      expect(registered, contains(mh.demandCitation));
      expect(registered, contains('registered under Section 55'));
      expect(registered, isNot(contains('55(2)')));
    });

    test('an unregistered MH agreement is never called "registered"', () {
      expect(mh.demandCitation, contains('registered Leave and Licence Agreement'), reason: 'preset assumption');
      final basis = refundLegalBasis(lease, mh, standard(rule: mh), now: handover).join('\n');
      expect(basis, isNot(contains(mh.demandCitation)));
      expect(basis, contains('refundable under the leave and licence agreement read with Section 55 of the '
          'Maharashtra Rent Control Act, 1999'));
      final whatsApp = buildRefundDemandWhatsApp(lease, standard(rule: mh), mh);
      expect(whatsApp, isNot(contains('registered Leave')));
      expect(whatsApp, contains('As per the leave and licence agreement read with Section 55'));
    });

    test('statutory wording switches between falls and fell due by calendar day', () {
      final c = standard(rule: generic);
      expect(refundLegalBasis(lease, generic, c, now: DateTime(2026, 11, 1)).join(), contains('falls due on 30 Nov 2026'));
      expect(refundLegalBasis(lease, generic, c, now: DateTime(2026, 11, 30, 18)).join(), contains('falls due on 30 Nov 2026'),
          reason: 'the due day itself is not late');
      expect(refundLegalBasis(lease, generic, c, now: DateTime(2026, 12, 1)).join(), contains('fell due on 30 Nov 2026'));
    });
  });

  group('demand PDF', () {
    const svc = EvidenceService();
    final dayOne = png(900, 600, g: 200);
    final moveOut = png(600, 900, r: 200);
    final corrupt = Uint8List.sublistView(png(32, 32), 0, 50);
    final records = [
      svc.createRecord(
          kind: EvidenceKind.moveIn,
          room: 'Living Room',
          title: 'North wall',
          photoBytes: dayOne,
          photoBlobId: 'in-wall',
          geo: const GeoPoint(lat: 19.1, lng: 72.9),
          now: DateTime.utc(2025, 12, 1, 5),
          id: 'in1'),
      svc.createRecord(
          kind: EvidenceKind.moveOut,
          room: 'Living Room',
          title: 'North wall',
          photoBytes: moveOut,
          photoBlobId: 'out-wall',
          now: DateTime.utc(2026, 10, 31, 5),
          pairedWithId: 'in1',
          id: 'out1'),
      svc.createRecord(
          kind: EvidenceKind.moveIn, room: 'Kitchen', title: 'Sink', photoBytes: corrupt, photoBlobId: 'bad', now: DateTime.utc(2025, 12, 1), id: 'in2'),
    ];
    final recordsById = {for (final r in records) r.id: r};
    final photos = {'in-wall': dayOne, 'out-wall': moveOut, 'bad': corrupt};
    const comparisons = [
      MoveOutComparison(
          moveInRecordId: 'in1', moveOutRecordId: 'out1', room: 'Living Room', title: 'North wall', verdict: ComparisonVerdict.normalWearAndTear, note: 'Minor scuffs'),
      MoveOutComparison(moveInRecordId: 'in2', room: 'Kitchen', title: 'Sink', verdict: ComparisonVerdict.unchanged),
      MoveOutComparison(moveInRecordId: 'missing', moveOutRecordId: 'also-missing', room: 'Balcony', title: 'Railing', verdict: ComparisonVerdict.damage),
    ];
    const meters = [
      MeterClosing(meterType: 'Electricity meter', openingValue: 12345.6, closingValue: 15012.4),
      MeterClosing(meterType: 'Water meter', openingValue: 88, closingValue: 140),
    ];

    Future<Uint8List> demand(
      StateRule rule,
      RefundComputation c, {
      LeaseTerms? onLease,
      List<MoveOutComparison>? compared,
      DateTime? at,
    }) =>
        buildMoveOutDemandPdf(
          lease: onLease ?? lease.copyWith(stateCode: rule.code),
          rule: rule,
          computation: c,
          comparisons: compared ?? comparisons,
          recordsById: recordsById,
          photoBytesById: photos,
          meters: meters,
          refundAccountDetails: 'UPI: asha@okbank',
          generatedAt: at ?? DateTime(2026, 11, 2),
        );

    for (final rule in [mh, up]) {
      test('valid, state-tailored PDF for ${rule.code}', () async {
        final bytes = await demand(rule, standard(rule: rule, pct: 12));
        expect(isValidPdf(bytes), isTrue);
        final text = pdfText(bytes);
        expect(text, contains('Move-Out Inspection & Deposit Refund Demand'));
        expect(text, contains('To R. Mehta (Landlord)'));
        expect(text, contains('Subject Refund of security deposit of Rs. 1,00,000 for A-1203, Tower A'));
        expect(text, contains('possession of the premises on 01 Dec 2025'));
        expect(text, contains('On 31 Oct 2026 I handed over vacant and peaceful possession'));
        expect(text, contains('returned all keys'));
        expect(text, contains('1 unchanged, 1 normal wear and tear, 1 damage, 0 improved'));
        expect(text, contains(rule.depositRefundText));
        expect(text, contains('Minor scuffs'));
        expect(text, contains('Move-out: no record'));
        expect(text, contains('Electricity meter 12345.6 15012.4 2666.8'));
        expect(text, contains('Water meter 88 140 52'));
        // Every line of the computation is exact, so the table adds up.
        expect(text, contains('Security deposit paid Rs. 1,00,000'));
        expect(text, contains('Less: unpaid rent - Rs. 20,000'));
        expect(text, contains('Less: unpaid utilities - Rs. 3,000.50'));
        expect(text, contains('Less: agreed damage - Rs. 5,000'));
        expect(text, contains('Net refundable to tenant Rs. 71,999.50'));
        expect(text, contains('Disputed claims (not accepted, not deducted) Rs. 17,500'));
        expect(text, contains('12% p.a. = Rs. 23.67 per day'));
        expect(text, contains('repainting Disputed Rs. 15,000 Rejected Normal wear and tear after 11 months'));
        expect(text, contains('I therefore call upon you to pay Rs. 71,999.50'));
        expect(text, contains('to: UPI: asha@okbank'));
        expect(text, contains('I reject the following claims, totalling Rs. 17,500: '
            '- repainting (Rs. 15,000): Normal wear and tear after 11 months. '
            '- deep cleaning (Rs. 2,500): not agreed and not supported by evidence'));
        expect(text, contains('approach the ${rule.disputeForum} for recovery'));
        expect(text, contains('Landlord (receipt) - Signature & Date'));
        expect(text, contains('RentShield is an informational tool, not legal or tax advice.'));
        if (rule.code == 'MH') {
          expect(text, contains('under a leave and licence agreement'));
          expect(text, contains('Section 55(2)'));
          expect(text, contains('Refund due date 30 Nov 2026 (requested)'));
          expect(text, contains('on or before 30 Nov 2026'));
          expect(text, isNot(contains('on the landlord taking over vacant possession')));
        } else {
          expect(text, contains(up.demandCitation));
          expect(text, contains('on the landlord taking over vacant possession of the premises'));
          expect(text, contains('Refund due date 31 Oct 2026 (statutory)'));
          expect(text, contains('immediately, the refund having fallen due on 31 Oct 2026'));
          expect(text, isNot(contains('Section 55')));
        }
      });
    }

    test('the forum is invoked for recovery only when money is demanded', () async {
      final owes = RefundComputation.compute(
        deposit: 20000,
        items: [item('rent', 25000, DeductionCategory.unpaidRent), item('paint', 9000, DeductionCategory.disputed)],
        handoverDate: handover,
        rule: up,
      );
      final text = pdfText(await demand(up, owes, compared: const []));
      expect(text, contains('Rs. 5,000 remains payable by me'));
      expect(text, contains('I reject the following claims, totalling Rs. 9,000'));
      expect(text, isNot(contains('If the amount is not paid')));
      expect(text, contains('If you pursue the rejected claims, I shall contest them before the ${up.disputeForum}.'));
      final settled = RefundComputation.compute(
          deposit: 5000, items: [item('rent', 5000, DeductionCategory.unpaidRent)], handoverDate: handover, rule: up);
      final quiet = pdfText(await demand(up, settled, compared: const []));
      expect(quiet, contains('no balance remains on either side'));
      expect(quiet, isNot(contains(up.disputeForum)));
    });

    test('a demand dated on the due day is not yet "fallen due"', () async {
      final c = standard(rule: generic);
      final onDueDay = pdfText(await demand(generic, c, at: DateTime(2026, 11, 30, 15)));
      expect(onDueDay, contains('on or before 30 Nov 2026'));
      expect(onDueDay, contains('falls due on 30 Nov 2026'));
      final dayAfter = pdfText(await demand(generic, c, at: DateTime(2026, 12, 1, 9)));
      expect(dayAfter, contains('immediately, the refund having fallen due on 30 Nov 2026'));
      expect(dayAfter, contains('fell due on 30 Nov 2026'));
    });

    test('very long notes and labels neither hang nor overflow a page', () async {
      final essay = List.filled(4000, 'scuff').join(' ');
      final c = RefundComputation.compute(
        deposit: 50000,
        items: [
          item('paint', 5000, DeductionCategory.disputed, note: essay),
          DeductionItem(id: 'l', label: essay, amount: 10, category: DeductionCategory.agreedDamage, note: essay),
        ],
        handoverDate: handover,
        rule: up,
      );
      final bytes = await demand(up, c, compared: [
        MoveOutComparison(
            moveInRecordId: 'in1', moveOutRecordId: 'out1', room: essay, title: essay, verdict: ComparisonVerdict.damage, note: essay),
      ]);
      expect(isValidPdf(bytes), isTrue);
      final text = pdfText(bytes);
      expect(text, contains('scuff...'));
      expect(text, contains('paint Disputed Rs. 5,000 Rejected scuff scuff'), reason: 'columns keep their width');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('valid PDF when the tenant owes money and nothing was compared', () async {
      final owes = RefundComputation.compute(
          deposit: 20000, items: [item('rent', 25000, DeductionCategory.unpaidRent)], handoverDate: handover, rule: up);
      final bytes = await buildMoveOutDemandPdf(
        lease: lease,
        rule: up,
        computation: owes,
        comparisons: const [],
        recordsById: const {},
        photoBytesById: const {},
        generatedAt: handover,
      );
      expect(isValidPdf(bytes), isTrue);
    });
  });

  group('WhatsApp demand', () {
    test('MH: net amount, requested due date, disputed total', () {
      final m = buildRefundDemandWhatsApp(lease.copyWith(registered: true), standard(rule: mh), mh);
      expect(m, startsWith('Dear R. Mehta,'));
      expect(m, contains('returned all keys on 31 Oct 2026'));
      expect(m, contains(mh.demandCitation));
      expect(m, contains('Deposit: Rs. 1,00,000'));
      // Shown to the paisa so that deposit - accepted = net holds on screen.
      expect(m, contains('Accepted deductions: Rs. 28,000.50'));
      expect(m, contains('Net refundable: Rs. 71,999.50, due by 30 Nov 2026 (requested)'));
      expect(m, contains('Disputed claims (not accepted): Rs. 17,500'));
      expect(m.trimRight(), endsWith('Asha Rao'));
    });

    test('UP: statutory due on handover; owes case', () {
      expect(buildRefundDemandWhatsApp(lease, standard(rule: up), up), contains('due by 31 Oct 2026 (statutory)'));
      final owes = RefundComputation.compute(
          deposit: 20000, items: [item('rent', 25000, DeductionCategory.unpaidRent)], handoverDate: handover, rule: up);
      final m = buildRefundDemandWhatsApp(lease, owes, up);
      expect(m, contains('Balance payable by me: Rs. 5,000'));
      expect(m, isNot(contains('Disputed')));
    });
  });
}
