import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rentshield/core/common/lease_terms.dart';
import 'package:rentshield/core/common/pdf_kit.dart';
import 'package:rentshield/core/common/pdf_text_extractor.dart';
import 'package:rentshield/core/vault/evidence_service.dart';

Uint8List png(int w, int h, {int r = 200, int g = 60, int b = 60}) {
  final im = img.Image(width: w, height: h);
  img.fill(im, color: img.ColorRgb8(r, g, b));
  return img.encodePng(im);
}

/// A PNG cut off mid-stream: recognised as PNG, but undecodable.
Uint8List corruptPng() => Uint8List.sublistView(png(64, 64), 0, 60);

/// Visible PDF text with every whitespace run (line wraps included) collapsed to one space.
String pdfText(Uint8List bytes) => extractPdfText(bytes).replaceAll(RegExp(r'\s+'), ' ');

/// Builds a meter report and a repair notice in a fresh isolate whose app locale is
/// Marathi (Devanagari digits), so lazily created formatters cannot already be cached.
Future<List<String>> _outputsUnderMarathiLocale() async {
  await initializeDateFormatting('mr');
  Intl.defaultLocale = 'mr';
  final meter = const EvidenceService().createRecord(
    kind: EvidenceKind.meterReading,
    room: 'Utility Meters',
    title: 'Electricity meter',
    meterType: 'Electricity meter',
    meterValue: 12345.6,
    now: DateTime.utc(2026, 4, 1),
  );
  final pdf = await buildDay1ConditionReportPdf(
    lease: lease,
    checklists: const [],
    records: [meter],
    photoBytesById: const {},
    generatedAt: DateTime.utc(2026, 4, 1),
  );
  final reported = DateTime.utc(2026, 11, 28, 4, 30);
  final ticket =
      MaintenanceTicket.report(title: 'Leak', category: TicketCategory.plumbing, id: 'a1b2c3d4', now: reported);
  return [pdfText(pdf), buildRepairNoticeMessage(ticket, lease, now: reported)];
}

final lease = LeaseTerms(
  flatLabel: 'A-1203, Tower A',
  propertyAddress: 'Green Acres, Powai, Mumbai 400076',
  tenantName: 'Asha Rao',
  landlordName: 'R. Mehta',
  stateCode: 'MH',
  monthlyRent: 40000,
  securityDeposit: 200000,
  possessionDate: DateTime(2026, 4, 1),
);

void main() {
  const svc = EvidenceService();
  final t0 = DateTime.utc(2026, 4, 1, 4, 30);
  final photo = png(8, 8);
  const geo = GeoPoint(lat: 19.076, lng: 72.8777, accuracyM: 5);

  EvidenceRecord base({
    DateTime? now,
    GeoPoint? g = geo,
    Uint8List? bytes,
    String id = 'r1',
    String note = '',
    String room = 'Living Room',
    String title = 'North wall',
  }) =>
      svc.createRecord(
        kind: EvidenceKind.moveIn,
        room: room,
        title: title,
        photoBytes: bytes ?? photo,
        photoBlobId: 'b1',
        geo: g,
        now: now ?? t0,
        note: note,
        id: id,
      );

  group('sha256Hex', () {
    test('known vectors', () {
      expect(svc.sha256Hex(Uint8List.fromList(utf8.encode('abc'))),
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(svc.sha256Hex(Uint8List(0)), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    });
  });

  group('createRecord / canonical payload', () {
    test('payload follows the documented v1 format and seals the digest', () {
      final r = base();
      final photoHash = svc.sha256Hex(photo);
      expect(r.photoSha256, photoHash);
      expect(svc.canonicalPayload(r),
          'v1|moveIn|Living Room|North wall|2026-04-01T04:30:00.000Z|19.076000,72.877700|$photoHash||');
      expect(r.recordDigest, svc.sha256Hex(utf8.encode(svc.canonicalPayload(r))));
      expect(r.id, 'r1');
      expect(r.photoBlobId, 'b1');
    });

    test('meter reading without photo or GPS leaves those fields empty', () {
      final r = svc.createRecord(
        kind: EvidenceKind.meterReading,
        room: 'Utility Meters',
        title: 'Electricity meter',
        meterType: 'Electricity meter',
        meterValue: 12345.6,
        now: t0,
      );
      expect(svc.canonicalPayload(r),
          'v1|meterReading|Utility Meters|Electricity meter|2026-04-01T04:30:00.000Z|||Electricity meter|12345.600');
      expect(r.photoSha256, isNull);
    });

    test('digest is deterministic and independent of id and annotations', () {
      final a = base(id: 'one');
      final b = base(id: 'two', note: 'hairline crack');
      expect(a.recordDigest, b.recordDigest);
      expect(base(g: const GeoPoint(lat: 19.076, lng: 72.8777, accuracyM: 50)).recordDigest, a.recordDigest);
    });

    test('digest changes with timestamp, GPS, photo, room, title, kind and meter value', () {
      final d = base().recordDigest;
      expect(base(now: t0.add(const Duration(milliseconds: 1))).recordDigest, isNot(d));
      expect(base(g: const GeoPoint(lat: 19.076001, lng: 72.8777)).recordDigest, isNot(d));
      expect(base(g: null).recordDigest, isNot(d));
      expect(base(bytes: png(8, 8, r: 201)).recordDigest, isNot(d));
      expect(base(room: 'Kitchen').recordDigest, isNot(d));
      expect(base(title: 'South wall').recordDigest, isNot(d));
      final moveOut = svc.createRecord(
          kind: EvidenceKind.moveOut, room: 'Living Room', title: 'North wall', photoBytes: photo, geo: geo, now: t0);
      expect(moveOut.recordDigest, isNot(d));
      String meterDigest(double v) => svc
          .createRecord(kind: EvidenceKind.meterReading, room: 'M', title: 'E', meterValue: v, now: t0)
          .recordDigest;
      expect(meterDigest(100.25), isNot(meterDigest(100.26)));
    });

    test('pipes and backslashes in text cannot shift field boundaries', () {
      final a = base(room: 'A|B', title: 'C');
      final b = base(room: 'A', title: 'B|C');
      expect(a.recordDigest, isNot(b.recordDigest));
      expect(svc.canonicalPayload(a), contains(r'|A\|B|C|'));
      expect(svc.canonicalPayload(base(title: r'x\y')), contains(r'|x\\y|'));
    });

    test('a forged photo hash cannot shift field boundaries either', () {
      EvidenceRecord rec(String hash, String meterType) => EvidenceRecord(
            id: 'f',
            kind: EvidenceKind.meterReading,
            room: 'M',
            title: 'E',
            capturedAtUtc: t0,
            photoSha256: hash,
            meterType: meterType,
            recordDigest: '',
          );
      // Unescaped, both would read "...|ab|x\|a|": the forgery moves "x\" into the hash.
      final genuine = rec('ab', 'x|a');
      final forged = rec(r'ab|x\', 'a');
      expect(svc.canonicalPayload(forged), isNot(svc.canonicalPayload(genuine)));
    });

    test('rejects meter values and GPS fixes that cannot be persisted or plotted', () {
      for (final v in [double.nan, double.infinity, double.negativeInfinity]) {
        expect(
            () => svc.createRecord(kind: EvidenceKind.meterReading, room: 'M', title: 'E', meterValue: v, now: t0),
            throwsArgumentError,
            reason: '$v');
      }
      const badFixes = [
        GeoPoint(lat: double.nan, lng: 72.8),
        GeoPoint(lat: 90.000001, lng: 72.8),
        GeoPoint(lat: 19, lng: -180.5),
        GeoPoint(lat: 19, lng: 72.8, accuracyM: double.infinity),
        GeoPoint(lat: 19, lng: 72.8, accuracyM: -1),
      ];
      for (final g in badFixes) {
        expect(() => base(g: g), throwsArgumentError, reason: g.label);
      }
      final edge = base(g: const GeoPoint(lat: -90, lng: 180, accuracyM: 0));
      expect(jsonEncode(edge.toJson()), contains('"lat":-90'));
      expect(svc.verify(edge).ok, isTrue);
    });

    test('negative zero coordinates hash like zero (VM and web agree)', () {
      expect(base(g: const GeoPoint(lat: -0.0, lng: -0.0)).recordDigest,
          base(g: const GeoPoint(lat: 0, lng: 0)).recordDigest);
      expect(svc.canonicalPayload(base(g: const GeoPoint(lat: -0.0, lng: 0))), contains('|0.000000,0.000000|'));
    });

    test('local DateTime input yields the same digest as the equivalent UTC instant', () {
      final local = DateTime(2026, 4, 1, 10, 0);
      final a = base(now: local);
      final b = base(now: local.toUtc());
      expect(a.recordDigest, b.recordDigest);
      expect(a.capturedAtUtc.isUtc, isTrue);
      expect(a.capturedAtUtc, local.toUtc());
      expect(svc.canonicalPayload(a), contains('Z|'));
    });

    test('timestamps are sealed at millisecond precision', () {
      final withMicros = base(now: DateTime.utc(2026, 4, 1, 4, 30, 0, 0, 999));
      expect(withMicros.recordDigest, base().recordDigest);
      expect(withMicros.capturedAtUtc.microsecond, 0);
    });

    test('generates a fresh 32-hex id and uses the current time by default', () {
      final before = DateTime.now().toUtc().subtract(const Duration(seconds: 1));
      final a = svc.createRecord(kind: EvidenceKind.other, room: 'R', title: 'T');
      final b = svc.createRecord(kind: EvidenceKind.other, room: 'R', title: 'T');
      expect(a.id, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(a.id, isNot(b.id));
      expect(a.capturedAtUtc.isAfter(before), isTrue);
    });
  });

  group('verify', () {
    test('genuine record and photo pass', () {
      final v = svc.verify(base(), photoBytes: photo);
      expect(v.photoOk, isTrue);
      expect(v.digestOk, isTrue);
      expect(v.ok, isTrue);
    });

    test('tampered photo is detected', () {
      final v = svc.verify(base(), photoBytes: png(8, 8, g: 61));
      expect(v.photoOk, isFalse);
      expect(v.digestOk, isTrue);
      expect(v.ok, isFalse);
    });

    test('no photo bytes: photo unchecked, digest still verified', () {
      final v = svc.verify(base());
      expect(v.photoOk, isNull);
      expect(v.ok, isTrue);
    });

    test('photo bytes supplied for a record without a photo hash fail', () {
      final r = svc.createRecord(kind: EvidenceKind.other, room: 'R', title: 'T', now: t0);
      expect(svc.verify(r, photoBytes: photo).photoOk, isFalse);
    });

    test('tampered sealed fields in persisted JSON are detected', () {
      final json = base().toJson();
      final tamperings = <String, Object?>{
        'title': 'South wall',
        'room': 'Kitchen',
        'kind': 'moveOut',
        'capturedAtUtc': '2026-04-02T04:30:00.000Z',
        'geo': {'lat': 19.1, 'lng': 72.8777},
        'photoSha256': svc.sha256Hex(png(2, 2)),
        'meterValue': 1.0,
      };
      for (final t in tamperings.entries) {
        final forged = EvidenceRecord.fromJson({...json, t.key: t.value});
        expect(svc.verify(forged).digestOk, isFalse, reason: t.key);
      }
      final genuine = EvidenceRecord.fromJson(jsonDecode(jsonEncode(json)) as Map<String, dynamic>);
      expect(svc.verify(genuine, photoBytes: photo).ok, isTrue);
    });

    test('JSON round trip preserves every field', () {
      final r = svc.createRecord(
        kind: EvidenceKind.meterReading,
        room: 'Utility Meters',
        title: 'Water meter',
        photoBytes: photo,
        photoBlobId: 'blob-9',
        geo: geo,
        now: t0,
        note: 'dial clear',
        meterType: 'Water meter',
        meterValue: 88.5,
        condition: ItemCondition.fair,
        pairedWithId: 'p1',
        id: 'm1',
      );
      final back = EvidenceRecord.fromJson(jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>);
      expect(back.toJson(), r.toJson());
      expect(back.geo!.accuracyM, 5);
      expect(back.condition, ItemCondition.fair);
      expect(svc.verify(back, photoBytes: photo).ok, isTrue);
    });

    test('copyWith edits only annotations, so the seal survives', () {
      final r = base().copyWith(note: 'paint peeling', condition: ItemCondition.damaged, pairedWithId: 'out1');
      expect(r.note, 'paint peeling');
      expect(r.condition, ItemCondition.damaged);
      expect(r.pairedWithId, 'out1');
      expect(svc.verify(r, photoBytes: photo).ok, isTrue);
    });

    test('integrityLabel reflects verification', () {
      final r = base();
      expect(integrityLabel(r, photo), 'Photo and record verified');
      expect(integrityLabel(r, null), contains('unavailable'));
      expect(integrityLabel(r, png(3, 3)), 'PHOTO HASH MISMATCH');
      final forged = EvidenceRecord.fromJson({...r.toJson(), 'title': 'x'});
      expect(integrityLabel(forged, photo), 'RECORD DIGEST MISMATCH');
      final noPhoto = svc.createRecord(kind: EvidenceKind.other, room: 'R', title: 'T', now: t0);
      expect(integrityLabel(noPhoto, null), 'Record digest verified');
    });
  });

  group('inspection checklist', () {
    test('rooms are in wizard order with 4-7 unique items each', () {
      expect(kInspectionRooms.map((r) => r.name), [
        'Living Room',
        'Kitchen',
        'Bedroom 1',
        'Bedroom 2',
        'Bathroom 1',
        'Bathroom 2',
        'Balcony',
        'Utility Meters',
      ]);
      for (final room in kInspectionRooms) {
        expect(room.items.length, inInclusiveRange(4, 7), reason: room.name);
        expect(room.items.toSet().length, room.items.length, reason: room.name);
      }
      expect(kInspectionRooms.last.items, contains('Electricity meter'));
      expect(kInspectionRooms[1].items, contains('Gas pipeline & valve'));
    });

    test('RoomChecklist is immutable, ordered and JSON round-trips', () {
      final empty = RoomChecklist(room: 'Kitchen');
      final c = empty
          .withItem('Sink & taps', const ItemCheck(condition: ItemCondition.damaged, note: 'tap leaks'))
          .withItem('Walls & tiles', const ItemCheck(condition: ItemCondition.good));
      expect(empty.items, isEmpty);
      expect(() => c.items['x'] = const ItemCheck(condition: ItemCondition.good), throwsUnsupportedError);
      final back = RoomChecklist.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
      expect(back.room, 'Kitchen');
      expect(back.items.keys, ['Sink & taps', 'Walls & tiles']);
      expect(back.items['Sink & taps']!.condition, ItemCondition.damaged);
      expect(back.items['Sink & taps']!.note, 'tap leaks');
      expect(c.withItem('Sink & taps', const ItemCheck(condition: ItemCondition.good)).items.length, 2);
    });
  });

  group('MaintenanceTicket', () {
    final reported = DateTime.utc(2026, 11, 28, 4, 30);
    MaintenanceTicket fresh({TicketCategory category = TicketCategory.plumbing}) => MaintenanceTicket.report(
          title: 'Kitchen sink leaking',
          category: category,
          description: 'Water dripping under the sink cabinet',
          evidenceIds: const ['e1'],
          id: 'a1b2c3d4e5f6',
          now: reported,
        );

    test('report opens a ticket with one history event and a 7-day SLA', () {
      final t = fresh();
      expect(t.status, TicketStatus.open);
      expect(t.history.single.status, TicketStatus.open);
      expect(t.reportedAt.isUtc, isTrue);
      expect(t.dueBy, DateTime.utc(2026, 12, 5, 4, 30));
      expect(t.shortRef, '#a1b2c3d4');
      expect(MaintenanceTicket.report(title: 'x', category: TicketCategory.other, id: 'ab').shortRef, '#ab');
      expect(t.closedAt, isNull);
    });

    test('valid lifecycle appends history', () {
      var t = fresh();
      for (final s in [TicketStatus.notified, TicketStatus.acknowledged, TicketStatus.inProgress, TicketStatus.resolved]) {
        t = t.transition(s, note: s.name, now: reported.add(const Duration(days: 1)));
      }
      expect(t.status, TicketStatus.resolved);
      expect(t.history.map((e) => e.status), [
        TicketStatus.open,
        TicketStatus.notified,
        TicketStatus.acknowledged,
        TicketStatus.inProgress,
        TicketStatus.resolved,
      ]);
      expect(t.history.last.note, 'resolved');
      expect(t.transition(TicketStatus.open, now: reported).status, TicketStatus.open);
      final rejected = fresh().transition(TicketStatus.notified, now: reported).transition(TicketStatus.rejected, now: reported);
      expect(rejected.allowedNext, {TicketStatus.open});
    });

    test('invalid transitions throw StateError and leave the ticket untouched', () {
      final t = fresh();
      expect(() => t.transition(TicketStatus.open), throwsStateError);
      final inProgress = t.transition(TicketStatus.inProgress, now: reported);
      expect(() => inProgress.transition(TicketStatus.acknowledged), throwsStateError);
      final resolved = inProgress.transition(TicketStatus.resolved, now: reported);
      expect(() => resolved.transition(TicketStatus.inProgress), throwsStateError);
      expect(() => resolved.transition(TicketStatus.rejected), throwsStateError);
      expect(t.history, hasLength(1));
    });

    test('transition table: every status reachable, closed tickets only reopen', () {
      const s = TicketStatus.values;
      final expected = {
        TicketStatus.open: {s[1], s[2], s[3], s[4], s[5]},
        TicketStatus.notified: {s[2], s[3], s[4], s[5]},
        TicketStatus.acknowledged: {s[3], s[4], s[5]},
        TicketStatus.inProgress: {s[4], s[5]},
        TicketStatus.resolved: {s[0]},
        TicketStatus.rejected: {s[0]},
      };
      for (final from in TicketStatus.values) {
        final t = MaintenanceTicket(
            id: 'x', title: 't', category: TicketCategory.other, reportedAt: reported, status: from);
        expect(t.allowedNext, expected[from], reason: from.name);
        for (final to in TicketStatus.values) {
          if (expected[from]!.contains(to)) {
            expect(t.transition(to, now: reported).status, to);
          } else {
            expect(() => t.transition(to, now: reported), throwsStateError, reason: '${from.name}->${to.name}');
          }
        }
      }
    });

    test('a landlord can refuse without a logged notice, or abandon work midway', () {
      final refused = fresh().transition(TicketStatus.rejected, note: 'refused on call', now: reported);
      expect(refused.closedAt, reported);
      final abandoned = fresh()
          .transition(TicketStatus.inProgress, now: reported)
          .transition(TicketStatus.rejected, now: reported.add(const Duration(days: 2)));
      expect(abandoned.isOverdue(reported.add(const Duration(days: 30))), isFalse);
      expect(abandoned.transition(TicketStatus.open, now: reported).status, TicketStatus.open);
    });

    test('overdue only after dueBy and only while open', () {
      final t = fresh();
      expect(t.isOverdue(t.dueBy), isFalse);
      expect(t.isOverdue(t.dueBy.add(const Duration(seconds: 1))), isTrue);
      final fixedLate = t.transition(TicketStatus.resolved, now: t.dueBy.add(const Duration(days: 2)));
      expect(fixedLate.isOverdue(t.dueBy.add(const Duration(days: 3))), isFalse);
    });

    test('daysOpen counts whole days and freezes at closure', () {
      final t = fresh();
      expect(t.daysOpen(reported.add(const Duration(days: 3, hours: 5))), 3);
      expect(t.daysOpen(reported.subtract(const Duration(days: 1))), 0);
      final resolved = t.transition(TicketStatus.resolved, now: reported.add(const Duration(days: 2, hours: 1)));
      expect(resolved.closedAt, reported.add(const Duration(days: 2, hours: 1)));
      expect(resolved.daysOpen(reported.add(const Duration(days: 10))), 2);
    });

    test('JSON round trip and copyWith', () {
      final t = fresh().transition(TicketStatus.notified, note: 'sent on WhatsApp', now: reported);
      final back = MaintenanceTicket.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>);
      expect(back.toJson(), t.toJson());
      expect(back.history.last.note, 'sent on WhatsApp');
      final edited = back.copyWith(title: 'Sink and pipe leaking', evidenceIds: ['e1', 'e2'], slaDays: 3);
      expect(edited.status, TicketStatus.notified);
      expect(edited.history, hasLength(2));
      expect(edited.dueBy, reported.add(const Duration(days: 3)));
      expect(edited.evidenceIds, ['e1', 'e2']);
    });
  });

  group('repair messages', () {
    final reported = DateTime.utc(2026, 11, 28, 4, 30);
    final hash = svc.sha256Hex(photo);
    final ticket = MaintenanceTicket.report(
      title: 'Kitchen sink leaking',
      category: TicketCategory.plumbing,
      description: 'Water dripping under the sink cabinet',
      id: 'a1b2c3d4e5f6',
      now: reported,
    );

    test('notice carries ref, IST + UTC time, dates, hash prefix and sign-off', () {
      final m = buildRepairNoticeMessage(ticket, lease, photoSha256: hash, now: reported);
      expect(m, startsWith('Dear R. Mehta,'));
      expect(m, contains('#a1b2c3d4'));
      expect(m, contains('Date/time: 28 Nov 2026, 10:00 AM IST (28 Nov 2026, 04:30 UTC)'));
      expect(m, contains('A-1203, Tower A'));
      expect(m, contains('Leak / plumbing - Kitchen sink leaking'));
      expect(m, contains('Water dripping under the sink cabinet'));
      expect(m, contains('First reported: 28 Nov 2026'));
      expect(m, contains('repair by 05 Dec 2026'));
      expect(m, contains('SHA-256 ${hash.substring(0, 16)}'));
      expect(m, isNot(contains(hash.substring(0, 17))));
      expect(m, contains('not been caused by any misuse'));
      expect(m.trimRight(), endsWith('Asha Rao\nTenant, A-1203, Tower A'));
    });

    test('pre-existing defects cite the possession date; appliances get no cause line', () {
      final pre = buildRepairNoticeMessage(ticket, lease, preExisting: true, now: reported);
      expect(pre, contains('already existed when I took possession on 01 Apr 2026'));
      expect(pre, isNot(contains('SHA-256')));
      final appliance = MaintenanceTicket.report(
          title: 'Fridge not cooling', category: TicketCategory.appliance, id: 'f1', now: reported);
      final m = buildRepairNoticeMessage(appliance, lease, now: reported);
      expect(m, isNot(contains('misuse')));
      expect(m, isNot(contains('already existed')));
    });

    test('dates use the IST calendar day; the UTC stamp keeps its own date', () {
      final lateNight = MaintenanceTicket.report(
          title: 'Fuse tripping', category: TicketCategory.electrical, id: 'e1', now: DateTime.utc(2026, 11, 27, 20));
      final m = buildRepairNoticeMessage(lateNight, lease, now: DateTime.utc(2026, 11, 27, 20));
      expect(m, contains('First reported: 28 Nov 2026'));
      expect(m, contains('28 Nov 2026, 01:30 AM IST (27 Nov 2026, 20:00 UTC)'));
      expect(m, contains('repair by 05 Dec 2026'));
      // Same instant given as a local DateTime renders identically.
      final local = buildRepairNoticeMessage(lateNight, lease, now: DateTime.utc(2026, 11, 27, 20).toLocal());
      expect(local, m);
    });

    test('follow-up reports days overdue and the notice date', () {
      final notified = ticket.transition(TicketStatus.notified, now: reported.add(const Duration(hours: 2)));
      final m = buildRepairFollowUpMessage(notified, lease, now: ticket.dueBy.add(const Duration(days: 3)));
      expect(m, contains('Reminder'));
      expect(m, contains('#a1b2c3d4'));
      expect(m, contains('Notice sent: 28 Nov 2026'));
      expect(m, contains('3 day(s) past the requested date'));
      expect(m, contains('IST'));
      final hoursLate = buildRepairFollowUpMessage(ticket, lease, now: ticket.dueBy.add(const Duration(hours: 2)));
      expect(hoursLate, contains('1 day(s) past'));
      expect(hoursLate, isNot(contains('Notice sent')));
      final early = buildRepairFollowUpMessage(ticket, lease, now: reported.add(const Duration(days: 1)));
      expect(early, contains('Status: still pending.'));
    });

    test('no "still pending" reminder for a closed ticket', () {
      final late = ticket.dueBy.add(const Duration(days: 3));
      for (final closed in [
        ticket.transition(TicketStatus.resolved, now: reported),
        ticket.transition(TicketStatus.rejected, now: reported),
      ]) {
        expect(() => buildRepairFollowUpMessage(closed, lease, now: late), throwsStateError);
      }
    });
  });

  group('locale independence', () {
    test('meter readings and message dates ignore the app locale', () async {
      final out = await Isolate.run(_outputsUnderMarathiLocale);
      expect(out[0], contains('Electricity meter 12345.6'));
      expect(out[1], contains('Date/time: 28 Nov 2026, 10:00 AM IST (28 Nov 2026, 04:30 UTC)'));
      expect(out[1], contains('repair by 05 Dec 2026'));
    });
  });

  group('photo processing', () {
    test('downscaleJpeg caps the longest side at 600 px', () {
      final landscape = img.decodeJpg(downscaleJpeg(png(1200, 900))!)!;
      expect([landscape.width, landscape.height], [600, 450]);
      final portrait = img.decodeJpg(downscaleJpeg(png(400, 1000))!)!;
      expect([portrait.width, portrait.height], [240, 600]);
      final small = img.decodeJpg(downscaleJpeg(png(300, 200))!)!;
      expect([small.width, small.height], [300, 200]);
    });

    test('downscaleJpeg bakes the EXIF orientation into the pixels', () {
      Uint8List jpg(int w, int h, int orientation) {
        final im = img.Image(width: w, height: h);
        img.fill(im, color: img.ColorRgb8(10, 20, 30));
        im.exif.imageIfd.orientation = orientation;
        return img.encodeJpg(im);
      }

      final rotated = img.decodeJpg(downscaleJpeg(jpg(1200, 900, 6))!)!;
      expect([rotated.width, rotated.height], [450, 600]);
      expect(rotated.exif.imageIfd.orientation ?? 1, 1, reason: 'viewers must not rotate again');
      final small = img.decodeJpg(downscaleJpeg(jpg(300, 200, 8))!)!;
      expect([small.width, small.height], [200, 300]);
      final upright = img.decodeJpg(downscaleJpeg(jpg(900, 1200, 1))!)!;
      expect([upright.width, upright.height], [450, 600]);
    });

    test('undecodable bytes return null', () {
      expect(downscaleJpeg(corruptPng()), isNull);
      expect(downscaleJpeg(Uint8List(0)), isNull);
    });

    test('evidenceThumbnail renders images and placeholders into a PDF', () async {
      final doc = pw.Document()
        ..addPage(pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (_) => pw.Column(children: [
            evidenceThumbnail(png(900, 600)),
            evidenceThumbnail(corruptPng()),
            evidenceThumbnail(null),
          ]),
        ));
      expect(isValidPdf(await doc.save()), isTrue);
    });

    test('groupedHex splits into 16-character groups', () {
      expect(groupedHex('0123456789abcdef0123'), '0123456789abcdef 0123');
      expect(groupedHex(''), '');
    });

    test('pdfClip shortens only text over the limit', () {
      expect(pdfClip('short'), 'short');
      expect(pdfClip('x' * 500), 'x' * 500);
      expect(pdfClip('x' * 501), '${'x' * 497}...');
      expect(pdfClip('abcdefgh', 6), 'abc...');
    });
  });

  group('Day-1 condition report PDF', () {
    test('builds with synthetic photos, a corrupt photo, a missing blob and meters', () async {
      final big = png(1200, 900);
      final small = png(320, 240, g: 180);
      final corrupt = corruptPng();
      final records = [
        svc.createRecord(
            kind: EvidenceKind.moveIn, room: 'Living Room', title: 'North wall', photoBytes: big, photoBlobId: 'big', geo: geo, now: t0),
        svc.createRecord(
            kind: EvidenceKind.moveIn,
            room: 'Living Room',
            title: 'Ceiling fan',
            photoBytes: small,
            photoBlobId: 'small',
            now: t0,
            condition: ItemCondition.fair,
            note: 'wobbles slightly'),
        svc.createRecord(
            kind: EvidenceKind.moveIn, room: 'Kitchen', title: 'Sink', photoBytes: corrupt, photoBlobId: 'bad', now: t0),
        svc.createRecord(
            kind: EvidenceKind.moveIn, room: 'Kitchen', title: 'Chimney', photoBytes: small, photoBlobId: 'gone', now: t0),
        svc.createRecord(
            kind: EvidenceKind.meterReading,
            room: 'Utility Meters',
            title: 'Electricity meter',
            photoBytes: small,
            photoBlobId: 'small',
            meterType: 'Electricity meter',
            meterValue: 12345.6,
            now: t0),
        svc.createRecord(
            kind: EvidenceKind.meterReading,
            room: 'Utility Meters',
            title: 'Water meter',
            meterType: 'Water meter',
            meterValue: 88,
            now: t0),
        svc.createRecord(kind: EvidenceKind.other, room: 'Terrace', title: 'Water tank', photoBytes: big, photoBlobId: 'big', now: t0),
      ];
      final checklists = [
        RoomChecklist(room: 'Living Room', items: {
          'Walls & paint': const ItemCheck(condition: ItemCondition.good),
          'Fans & lights': const ItemCheck(condition: ItemCondition.fair, note: 'fan wobbles - pre-existing'),
        }),
        RoomChecklist(room: 'Kitchen', items: {
          'Sink & taps': const ItemCheck(condition: ItemCondition.damaged, note: 'tap leaks — ₹ repair'),
        }),
        RoomChecklist(room: 'Bedroom 1'),
      ];
      final bytes = await buildDay1ConditionReportPdf(
        lease: lease.copyWith(monthlyMaintenance: 3500),
        checklists: checklists,
        records: records,
        photoBytesById: {'big': big, 'small': small, 'bad': corrupt},
        generatedAt: DateTime.utc(2026, 4, 1, 6),
      );
      expect(isValidPdf(bytes), isTrue);
      final text = pdfText(bytes);
      expect(text, contains('Day-1 Move-In Condition Report'));
      expect(text, contains('Monthly maintenance Rs. 3,500'));
      expect(text, contains('Security deposit Rs. 2,00,000'));
      expect(text, contains('Fans & lights Fair fan wobbles - pre-existing'));
      expect(text, contains('Sink & taps Damaged tap leaks - Rs. repair'), reason: 'pdfSafe applied');
      expect(text, contains('Terrace'), reason: 'rooms found only in records are still reported');
      expect(text, contains('Photo could not be decoded'));
      expect(text, contains('Photo not available'));
      expect(text, contains('Photo file unavailable - hash retained'));
      expect(text, contains(groupedHex(svc.sha256Hex(corrupt))), reason: 'undecodable photo keeps its hash');
      expect(text, contains('GPS: 19.076000, 72.877700 (+/-5 m)'));
      expect(text, contains('Captured: 01 Apr 2026, 04:30:00 UTC'));
      expect(text, contains('Condition: Fair'));
      expect(text, contains('Electricity meter 12345.6'));
      expect(text, contains('Water meter 88'));
      expect(text, contains('recompute SHA-256 of the canonical payload'));
      expect(text, contains('reflects the condition of the premises at the time of possession on 01 Apr 2026'));
      expect(text, contains('shall not be deducted from the security deposit'));
      expect(text, contains('Tenant - Signature & Date'));
      expect(text, contains('Landlord - Signature & Date'));
    });

    test('integrity appendix prints every record\'s exact canonical payload', () async {
      final records = [
        svc.createRecord(
            kind: EvidenceKind.moveIn,
            room: 'Living Room',
            title: 'North wall',
            photoBytes: photo,
            photoBlobId: 'b1',
            geo: geo,
            now: DateTime.utc(2026, 4, 1, 4, 30, 0, 123)),
        svc.createRecord(
            kind: EvidenceKind.meterReading,
            room: 'Utility Meters',
            title: 'Water meter',
            meterType: 'Water meter',
            meterValue: 88.25,
            now: DateTime.utc(2026, 4, 1, 4, 31, 5, 987)),
      ];
      final text = pdfText(await buildDay1ConditionReportPdf(
          lease: lease, checklists: const [], records: records, photoBytesById: {'b1': photo}, generatedAt: t0));
      final compact = text.replaceAll(' ', '');
      for (final r in records) {
        // Milliseconds are sealed, so a verifier needs them: the payload must be printed in full.
        expect(compact, contains(svc.canonicalPayload(r).replaceAll(' ', '')), reason: r.title);
        expect(text, contains('Id: ${r.id}'));
        expect(text, contains(groupedHex(r.recordDigest)));
      }
    });

    test('very long notes and titles neither hang nor overflow a page', () async {
      final essay = List.filled(4000, 'damp').join(' ');
      final record = svc.createRecord(
          kind: EvidenceKind.moveIn, room: 'Kitchen', title: essay, photoBytes: photo, photoBlobId: 'b1', now: t0, note: essay);
      final bytes = await buildDay1ConditionReportPdf(
        lease: lease,
        checklists: [
          RoomChecklist(room: 'Kitchen', items: {'Sink & taps': ItemCheck(condition: ItemCondition.damaged, note: essay)}),
        ],
        records: [record],
        photoBytesById: {'b1': photo},
        generatedAt: t0,
      );
      expect(isValidPdf(bytes), isTrue);
      final text = pdfText(bytes);
      expect(text, contains('Sink & taps Damaged damp damp'));
      expect(text, contains('damp...'));
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('builds with no checklists or records', () async {
      final bytes = await buildDay1ConditionReportPdf(
        lease: lease,
        checklists: const [],
        records: const [],
        photoBytesById: const {},
        generatedAt: DateTime.utc(2026, 4, 1),
      );
      expect(isValidPdf(bytes), isTrue);
    });
  });
}
