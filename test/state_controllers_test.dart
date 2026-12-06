import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/core/exit/deposit_refund_engine.dart';
import 'package:rentshield/core/hunt/flat_scorer.dart';
import 'package:rentshield/core/rules/state_rule_engine.dart';
import 'package:rentshield/core/sign/verification_and_clause_engine.dart';
import 'package:rentshield/core/tax/rent_tds_engine.dart';
import 'package:rentshield/core/vault/evidence_service.dart';
import 'package:rentshield/data/local_store.dart';
import 'package:rentshield/services/entitlement_service.dart';
import 'package:rentshield/services/media_service.dart';
import 'package:rentshield/services/ocr_service.dart';
import 'package:rentshield/services/sensor_service.dart';
import 'package:rentshield/services/share_service.dart';
import 'package:rentshield/state/app_services.dart';
import 'package:rentshield/state/app_state.dart';
import 'package:rentshield/state/feature_controller.dart';

final _rules = File('assets/data/state_tenancy_rules.json').readAsStringSync();
final _traps = File('assets/data/agreement_traps.json').readAsStringSync();
final _now = DateTime(2026, 11, 28, 10);

AppState _state([MemoryLocalStore? store]) {
  final s = store ?? MemoryLocalStore();
  return AppState(AppServices(
    store: s,
    sensors: FakeSensorService(),
    ocr: FakeOcrService('Name: SURESH KULKARNI\nFlat No. B-1104, Tower B'),
    media: FakeMediaService(),
    share: RecordingShareService(),
    entitlements: EntitlementService(s),
    rules: StateRuleEngine.fromJsonString(_rules),
    trapsJson: _traps,
  ))
    ..loadAll();
}

String _dump(AppState s) => jsonEncode({for (final c in s.controllers) c.storageKey: c.toJson()});

FlatCandidate _flat(String id, double rent) =>
    FlatCandidate(id: id, label: 'Flat $id', costInputs: CostInputs(baseRent: rent, securityDeposit: rent * 3));

bool _isPdf(Uint8List b) => utf8.decode(b.sublist(0, 4)) == '%PDF';

void main() {
  test('loadDemo populates every controller quickly and repeatably', () async {
    final s = _state();
    final sw = Stopwatch()..start();
    await s.loadDemo();
    final elapsed = sw.elapsed;
    // ignore: avoid_print
    print('demo load: ${elapsed.inMilliseconds} ms');
    expect(elapsed, lessThan(const Duration(seconds: 2)));

    expect(s.tenancy.stage, LifecycleStage.live);
    expect(s.hunt.flats.map((f) => f.label), contains('B-1104, Tower B, Lodha Amara'));
    expect(s.hunt.flats, hasLength(3));
    expect(s.hunt.ranking.flats, hasLength(3));
    expect(s.hunt.profile?.fullName, 'Aarav Mehta');
    expect(s.hunt.idDocs.map((d) => d.maskAadhaar), [true, false]);

    final flags = s.sign.chatFlags.map((f) => f.id);
    expect(flags, containsAll([DealFlagIds.tokenNoRefundTerms, DealFlagIds.verbalPromise]));
    final scan = s.sign.trapReport!;
    expect(scan.redCount, greaterThan(0));
    expect(scan.amberCount, greaterThan(0));
    expect(scan.findings.where((f) => f.trapId == 'registration_missing' && f.severity != RiskLevel.green), isEmpty);
    expect(s.sign.crossCheck.ownerName, isNotNull);
    expect(s.sign.draft.flatLabel, 'B-1104, Tower B, Lodha Amara');

    expect(s.evidence.roomsMissingDay1, isEmpty);
    expect(s.evidence.day1Records.where((r) => r.condition == ItemCondition.damaged), hasLength(2));
    expect({for (final r in s.evidence.meterReadings) r.meterType: r.meterValue},
        {'Electricity meter': 4521.3, 'Water meter': 812.0, 'Piped gas meter': 1290.5});
    expect(s.evidence.tickets.map((t) => t.status),
        [TicketStatus.resolved, TicketStatus.acknowledged, TicketStatus.open]);

    expect(s.ledger.flatmates.map((f) => f.name), ['Aarav Mehta', 'Rohan Desai', 'Kabir Shah', 'Ishaan Rao']);
    expect(s.ledger.depositChain.totalWithLandlord, 156000);
    expect(s.ledger.handoverResult, isNotNull);
    expect(s.ledger.handoverResult!.assetBuyOuts, isNotEmpty);
    expect(s.ledger.settlementWhatsApp, contains('Ishaan'));

    expect(s.tax.payments, hasLength(7));
    expect(s.exit.comparisons.map((c) => c.verdict).toSet(),
        {ComparisonVerdict.normalWearAndTear, ComparisonVerdict.damage, ComparisonVerdict.unchanged});
    expect(s.exit.meterClosings.firstWhere((m) => m.meterType == 'Electricity meter').openingValue, 4521.3);

    // From a non-empty state: same data, no leaked blobs.
    final blobs = s.services.store.blobCount;
    final dump = _dump(s);
    await s.loadDemo();
    expect(s.services.store.blobCount, blobs);
    expect(_dump(s).replaceAll(RegExp(r'"validUntil":"[^"]*"'), ''),
        dump.replaceAll(RegExp(r'"validUntil":"[^"]*"'), ''));
  });

  test('persistence round trip over the same store keeps data, blobs and hashes', () async {
    final store = MemoryLocalStore();
    final a = _state(store);
    await a.loadDemo();
    final b = _state(store);
    expect(_dump(b), _dump(a));
    for (final r in b.evidence.records) {
      expect(b.evidence.verify(r.id).ok, isTrue, reason: r.id);
      expect(b.evidence.verify(r.id).photoOk, isTrue, reason: r.id);
    }
    for (final d in b.hunt.idDocs) {
      expect(b.services.store.readBlob(d.blobId), isNotNull);
    }
    expect(b.hunt.photoBytes(b.hunt.flats.first.photoNotes.first.blobId!), isNotNull);
  });

  test('demo alerts include TDS, overdue repair and flatmate balance', () async {
    final s = _state();
    await s.loadDemo();
    final alerts = s.alerts(_now);
    final ids = alerts.map((a) => a.id).toList();
    expect(ids, containsAll(['tds_status', 'ticket_overdue_9a2d7c48demoseep', 'flatmate_balance']));
    expect(ids, isNot(contains('day1_incomplete')));
    expect(alerts.firstWhere((a) => a.id == 'tds_status').subTab, 3);
    expect(alerts.firstWhere((a) => a.id == 'flatmate_balance').subTab, 2);
    expect(alerts.firstWhere((a) => a.id.startsWith('ticket_overdue')).subTab, 1);
    expect(s.ledger.myBalance, greaterThan(500));
  });

  test('hunt -> sign -> live flow', () async {
    final s = _state();
    await s.hunt.saveFlat(FlatCandidate(
      id: 'f1',
      label: 'A-1203, Tower A',
      address: 'Powai, Mumbai 400076',
      costInputs: CostInputs(baseRent: 40000, maintenance: 2000, brokerage: 40000, securityDeposit: 120000),
    ));
    await s.hunt.selectForSign('f1');
    expect(s.tenancy.stage, LifecycleStage.sign);
    expect(s.tenancy.prefill!.rent, 40000);
    expect(s.tenancy.prefill!.deposit, 120000);
    expect(s.sign.expectedFlat, isNotNull);

    expect(s.sign.draft.flatLabel, 'A-1203, Tower A');
    expect(s.sign.draft.monthlyRent, 40000);
    expect(await s.sign.activateLease(), isNotEmpty); // tenant + landlord missing
    expect(s.tenancy.stage, LifecycleStage.sign);

    await s.sign.updateDraft(s.sign.draft.copyWith(tenantName: 'Priya Nair', landlordName: 'Rajesh Sharma'));
    expect(s.sign.draftErrors, isEmpty);
    expect(await s.sign.activateLease(), isEmpty);
    expect(s.tenancy.stage, LifecycleStage.live);
    expect(s.tenancy.lease!.landlordName, 'Rajesh Sharma');
    expect(s.tenancy.lease!.securityDeposit, 120000);
  });

  test('sign importDocument: image OCR, scanned PDF asks to paste', () async {
    final s = _state();
    expect(await s.sign.importDocument(DocKind.ownerId, PickedMedia(bytes: demoPhoto(1), name: 'pan.png')), isNull);
    expect(s.sign.docText(DocKind.ownerId), contains('SURESH KULKARNI'));
    final msg = await s.sign.importDocument(
        DocKind.agreement, PickedMedia(bytes: Uint8List.fromList(utf8.encode('%PDF-1.4\n%%EOF')), name: 'a.pdf'));
    expect(msg, contains('Paste'));
    expect(s.sign.docText(DocKind.agreement), isEmpty);
  });

  test('tax: resident landlord with PAN, 52,000 rent -> 2% TDS', () async {
    final s = _state();
    await s.loadDemo();
    final r = s.tax.tdsResult(_now)!;
    expect(r.applicable, isTrue);
    expect(r.regime, TdsRegime.resident393_1);
    expect(r.ratePct, 2);
    expect(r.totalTds, 11 * 52000 * 0.02);
    expect(s.tax.tdsResult(_now)!.form141DueDate, isNotNull);

    await s.tenancy.updateLease(s.tenancy.lease!.copyWith(landlordResidency: LandlordResidency.nri));
    expect(s.alerts(_now).firstWhere((a) => a.id == 'tds_nri').severity, AlertSeverity.critical);
  });

  test('exit refund = deposit minus agreed deductions; disputed excluded', () async {
    final s = _state();
    await s.loadDemo();
    final c = s.exit.refundComputation!;
    expect(c.deposit, 156000);
    expect(c.netRefundable, 156000 - 2960);
    expect(c.disputedTotal, 52000);
    expect(s.exit.refundWhatsApp, isNotEmpty);

    final moveIn = s.evidence.day1Records.firstWhere((r) => r.room == 'Bedroom 2');
    final cmp = await s.exit.addMoveOutPhoto(moveIn.id, demoPhoto(9));
    expect(s.evidence.recordById(cmp.moveOutRecordId!)!.pairedWithId, moveIn.id);
    await s.exit.setVerdict(moveIn.id, ComparisonVerdict.damage);
    expect(s.exit.comparisonFor(moveIn.id)!.verdict, ComparisonVerdict.damage);
    expect(s.exit.comparisons, hasLength(4));
  });

  test('every PDF export builds from demo data', () async {
    final s = _state();
    await s.loadDemo();
    for (final pdf in [
      await s.hunt.buildKycPdf(),
      await s.evidence.day1Pdf(),
      await s.ledger.settlementPdf(),
      await s.tax.hraPdf(),
      await s.exit.demandPdf(),
    ]) {
      expect(_isPdf(pdf), isTrue);
    }
  });

  test('resetAll empties everything', () async {
    final s = _state();
    await s.loadDemo();
    await s.resetAll();
    expect(_dump(s), _dump(_state()));
    expect(s.services.store.blobCount, 0);
    expect(s.alerts(_now), isEmpty);
    expect(s.tax.tdsResult(_now), isNull);
    expect(s.exit.refundComputation, isNull);
  });

  test('free flat limit enforced unless entitled', () async {
    final s = _state();
    for (var i = 0; i < kFreeFlatLimit; i++) {
      expect(await s.hunt.saveFlat(_flat('f$i', 30000 + i * 1000)), isTrue);
    }
    expect(s.hunt.canAddFlat, isFalse);
    expect(await s.hunt.saveFlat(_flat('extra', 45000)), isFalse);
    expect(await s.hunt.saveFlat(_flat('f0', 31000)), isTrue, reason: 'editing an existing flat is allowed');
    expect(s.hunt.flats, hasLength(kFreeFlatLimit));
    await s.services.entitlements.setDevUnlock(true);
    expect(s.hunt.canAddFlat, isTrue);
    expect(await s.hunt.saveFlat(_flat('extra', 45000)), isTrue);
    expect(s.hunt.flats, hasLength(kFreeFlatLimit + 1));
  });
}
