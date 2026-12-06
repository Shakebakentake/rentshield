// End-to-end smoke test of every PDF export the app offers, fed with demo-like
// inputs and synthetic images, so a regression in any engine or in pdf_kit shows up here.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/widgets.dart' as pw;
import 'package:rentshield/core/common/pdf_kit.dart';
import 'package:rentshield/core/exit/deposit_refund_engine.dart';
import 'package:rentshield/core/passport/passport_watermark_service.dart';
import 'package:rentshield/core/shared_flat/handover_ledger.dart';
import 'package:rentshield/core/tax/hra_receipt_pdf.dart';
import 'package:rentshield/core/tax/rent_tds_engine.dart';
import 'package:rentshield/core/vault/evidence_service.dart';

import 'support/fixtures.dart';

/// Seeded random-noise photo: every encoding is distinctive, unlike a flat fill.
img.Image noisePhoto(int width, int height, {int seed = 1}) {
  final rnd = math.Random(seed);
  final image = img.Image(width: width, height: height);
  for (final p in image) {
    p
      ..r = rnd.nextInt(256)
      ..g = rnd.nextInt(256)
      ..b = rnd.nextInt(256);
  }
  return image;
}

Uint8List noiseJpeg(int width, int height, {int seed = 1}) =>
    img.encodeJpg(noisePhoto(width, height, seed: seed), quality: 95);

Uint8List noisePng(int width, int height, {int seed = 1}) => img.encodePng(noisePhoto(width, height, seed: seed));

/// True when [needle] occurs anywhere in [haystack].
bool containsBytes(Uint8List haystack, Uint8List needle) {
  outer:
  for (var i = 0; i <= haystack.length - needle.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

/// A 256-byte run from the middle of an encoded image: its entropy-coded pixel data,
/// which any verbatim embedding of the original file would carry.
Uint8List payloadSample(Uint8List encoded) => Uint8List.sublistView(encoded, encoded.length ~/ 2, encoded.length ~/ 2 + 256);

/// The export contract every builder must meet.
void expectExportablePdf(Uint8List bytes) {
  expect(bytes.length, greaterThan(1024));
  expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
  expect(isValidPdf(bytes), isTrue);
}

void main() {
  final rules = loadStateRules();
  final svc = const EvidenceService();
  final possession = DateTime(2026, 4, 1);

  final lease = LeaseTerms(
    flatLabel: 'A-1203, Tower A',
    propertyAddress: 'Green Acres, Powai, Mumbai 400076',
    tenantName: 'Asha Rao',
    landlordName: 'R. Mehta',
    landlordPan: 'AAAPM1234C',
    stateCode: 'MH',
    monthlyRent: 40000,
    securityDeposit: 120000,
    monthlyMaintenance: 3500,
    lockInMonths: 6,
    possessionDate: possession,
    landlordPhone: '919812345678',
  );

  // Move-in evidence shared by the Day-1 report and the move-out demand.
  final livingPhoto = noiseJpeg(1200, 900, seed: 11);
  final kitchenPhoto = noisePng(800, 600, seed: 12);
  final geo = const GeoPoint(lat: 19.1176, lng: 72.906, accuracyM: 6);
  final moveIn = [
    svc.createRecord(
        kind: EvidenceKind.moveIn,
        room: 'Living Room',
        title: 'North wall – hairline crack',
        photoBytes: livingPhoto,
        photoBlobId: 'blob-living',
        geo: geo,
        condition: ItemCondition.fair,
        now: DateTime.utc(2026, 4, 1, 4, 30),
        id: 'in-living'),
    svc.createRecord(
        kind: EvidenceKind.moveIn,
        room: 'Kitchen',
        title: 'Sink & taps',
        photoBytes: kitchenPhoto,
        photoBlobId: 'blob-kitchen',
        condition: ItemCondition.good,
        now: DateTime.utc(2026, 4, 1, 4, 35),
        id: 'in-kitchen'),
    svc.createRecord(
        kind: EvidenceKind.meterReading,
        room: 'Utility Meters',
        title: 'Electricity meter',
        meterType: 'Electricity meter',
        meterValue: 12345.6,
        now: DateTime.utc(2026, 4, 1, 4, 40),
        id: 'in-meter'),
  ];
  final photosByBlob = {'blob-living': livingPhoto, 'blob-kitchen': kitchenPhoto};

  test('Watermarked Passport KYC pack: valid PDF with the redaction burned in', () async {
    final aadhaar = noisePng(1000, 630, seed: 21);
    final pan = noiseJpeg(856, 540, seed: 22);
    final pdf = await buildKycPack(
      profile: const RenterProfile(
        fullName: 'Asha Rao',
        phone: '+91 98123 45678',
        email: 'asha.rao@example.com',
        employer: 'Acme Analytics Pvt Ltd',
        designation: 'Senior Data Engineer',
        currentAddress: 'Flat 4B, Lake Road, Bengaluru 560034',
        monthlyIncomeBand: '₹1–2 lakh',
      ),
      purpose: PassportPurpose(flatLabel: lease.flatLabel, recipient: 'R. Mehta (owner)', validUntil: DateTime(2026, 12, 15)),
      documents: [
        IdDocumentInput(type: IdDocumentType.aadhaar, label: 'Aadhaar (front)', bytes: aadhaar),
        IdDocumentInput(
          type: IdDocumentType.pan,
          label: 'PAN card',
          bytes: pan,
          maskRegions: [MaskRegion(left: 0.05, top: 0.55, width: 0.5, height: 0.15)],
        ),
      ],
      generatedAt: DateTime.utc(2026, 11, 28, 10),
    );
    expectExportablePdf(pdf);
    for (final original in [aadhaar, pan]) {
      expect(containsBytes(pdf, payloadSample(original)), isFalse, reason: 'original image bytes must never be embedded');
    }

    // Control: the probe does find an image that is embedded verbatim.
    final doc = pw.Document()..addPage(pw.Page(build: (_) => pw.Image(pw.MemoryImage(pan))));
    expect(containsBytes(await doc.save(), payloadSample(pan)), isTrue);
  });

  test('HRA receipts: valid PDF monthly and quarterly', () async {
    final payments = [
      for (var m = 0; m < 12; m++)
        RentPayment(
          id: 'p$m',
          month: DateTime(2026, 4 + m),
          amount: m < 11 ? 40000 : 4500,
          paidOn: DateTime(2026, 4 + m, 3),
          mode: m < 11 ? PaymentMode.upi : PaymentMode.cash,
          reference: m < 11 ? 'UTR61${m}2845' : null,
        ),
    ];
    for (final period in ReceiptPeriod.values) {
      final pdf = await buildHraReceiptsPdf(
        tenantName: lease.tenantName,
        landlordName: lease.landlordName,
        landlordPan: lease.landlordPan,
        propertyAddress: '${lease.flatLabel}, ${lease.propertyAddress}',
        payments: payments,
        period: period,
        generatedAt: DateTime.utc(2027, 4, 2),
      );
      expectExportablePdf(pdf);
    }
  });

  test('Day-1 Condition Report: valid PDF with photos, checklist and meters', () async {
    final pdf = await buildDay1ConditionReportPdf(
      lease: lease,
      checklists: [
        RoomChecklist(room: 'Living Room', items: {
          'Walls & paint': const ItemCheck(condition: ItemCondition.fair, note: 'hairline crack, north wall'),
          'Fans & lights': const ItemCheck(condition: ItemCondition.good),
        }),
        RoomChecklist(room: 'Kitchen', items: {'Sink & taps': const ItemCheck(condition: ItemCondition.good)}),
      ],
      records: moveIn,
      photoBytesById: photosByBlob,
      generatedAt: DateTime.utc(2026, 4, 1, 6),
    );
    expectExportablePdf(pdf);
  });

  group('Move-Out Deposit Refund Demand', () {
    final moveOutPhoto = noiseJpeg(1200, 900, seed: 31);
    final moveOut = svc.createRecord(
        kind: EvidenceKind.moveOut,
        room: 'Living Room',
        title: 'North wall – hairline crack',
        photoBytes: moveOutPhoto,
        photoBlobId: 'blob-living-out',
        pairedWithId: 'in-living',
        now: DateTime.utc(2027, 2, 28, 5),
        id: 'out-living');
    final records = {for (final r in [...moveIn, moveOut]) r.id: r};
    final photos = {...photosByBlob, 'blob-living-out': moveOutPhoto};
    final handover = DateTime(2027, 2, 28);

    for (final code in ['MH', 'TN']) {
      test('$code: valid PDF', () async {
        final rule = rules.byCode(code);
        if (code == 'TN') expect(rule.mtaAdopted, isTrue, reason: 'covers a Model Tenancy Act state');
        final computation = RefundComputation.compute(
          deposit: lease.securityDeposit,
          items: [
            DeductionItem(id: 'elec', label: 'Electricity bill (Feb)', amount: 2310.5, category: DeductionCategory.unpaidUtility),
            DeductionItem(
                id: 'paint',
                label: 'Full repainting',
                amount: 18000,
                category: DeductionCategory.disputed,
                evidenceIds: const ['in-living', 'out-living'],
                note: 'Crack was recorded on Day 1'),
          ],
          handoverDate: handover,
          rule: rule,
          delayInterestPctPa: 12,
        );
        final pdf = await buildMoveOutDemandPdf(
          lease: lease.copyWith(stateCode: code),
          rule: rule,
          computation: computation,
          comparisons: [
            const MoveOutComparison(
                moveInRecordId: 'in-living',
                moveOutRecordId: 'out-living',
                room: 'Living Room',
                title: 'North wall – hairline crack',
                verdict: ComparisonVerdict.normalWearAndTear,
                note: 'Unchanged since move-in'),
            const MoveOutComparison(
                moveInRecordId: 'in-kitchen', room: 'Kitchen', title: 'Sink & taps', verdict: ComparisonVerdict.unchanged),
          ],
          recordsById: records,
          photoBytesById: photos,
          meters: const [MeterClosing(meterType: 'Electricity meter', openingValue: 12345.6, closingValue: 14012.2)],
          refundAccountDetails: 'UPI: asha.rao@okbank',
          generatedAt: DateTime(2027, 3, 1, 10),
        );
        expectExportablePdf(pdf);
      });
    }
  });

  test('Flatmate Exit Settlement: valid PDF', () async {
    final outgoing = Flatmate(
        id: 'rahul', name: 'Rahul Verma', roomLabel: 'Master', roomWeight: 1.4, moveIn: DateTime(2025, 6, 1), phone: '919800000001');
    final incoming = Flatmate(id: 'neha', name: 'Neha Iyer', roomLabel: 'Master', roomWeight: 1.4, moveIn: DateTime(2026, 11, 16));
    final remaining = [
      Flatmate(id: 'kabir', name: 'Kabir Shah', roomLabel: 'Room 2', moveIn: DateTime(2025, 6, 1)),
      Flatmate(id: 'ira', name: 'Ira Das', roomLabel: 'Room 3', moveIn: DateTime(2025, 9, 1)),
    ];
    final chain = DepositChain.compute([
      DepositChainEvent.paidToLandlord(id: 'd1', date: DateTime(2025, 6, 1), flatmateId: 'rahul', amount: 50000),
      DepositChainEvent.paidToLandlord(id: 'd2', date: DateTime(2025, 6, 1), flatmateId: 'kabir', amount: 35000),
      DepositChainEvent.paidToLandlord(id: 'd3', date: DateTime(2025, 9, 1), flatmateId: 'ira', amount: 35000),
      DepositChainEvent.buyIn(id: 'd4', date: DateTime(2026, 11, 16), buyerId: 'neha', sellerId: 'rahul', amount: 50000),
    ]);
    final result = HandoverSettlement.compute(
      outgoing: outgoing,
      incoming: incoming,
      handoverDate: DateTime(2026, 11, 16),
      monthlyRentShare: 18000,
      utilityShares: const {'Wi-Fi': 450, 'Cook': 2500, 'Maid': 1200},
      outgoingPrepaidMonth: true,
      outgoingDepositStake: 50000,
      assets: [
        SharedAsset(
            id: 'fridge',
            name: 'Fridge',
            purchasePrice: 28000,
            purchaseDate: DateTime(2025, 6, 10),
            ownerShares: const {'rahul': 0.5, 'kabir': 0.5}),
      ],
    );
    final pdf = await buildFlatmateExitSettlementPdf(
      result: result,
      outgoing: outgoing,
      incoming: incoming,
      remaining: remaining,
      chain: chain,
      flatLabel: 'B-702, Lake View',
      generatedAt: DateTime.utc(2026, 11, 16, 10),
    );
    expectExportablePdf(pdf);
  });
}
