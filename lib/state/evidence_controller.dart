// Stage 3 (Live): the tamper-evident evidence vault (Day-1 photos, meter readings),
// room checklists and the repair ticket log.
import 'dart:typed_data';

import '../core/vault/evidence_service.dart';
import '../services/media_service.dart' show demoPhoto;
import 'feature_controller.dart';
import 'tenancy_controller.dart';

/// Evidence vault + Day-1 inspection + repairs.
class EvidenceController extends FeatureController {
  EvidenceController(super.services, this.tenancy);

  final TenancyController tenancy;
  static const _engine = EvidenceService();

  @override
  String get storageKey => 'evidence';

  /// Every sealed record, oldest first.
  List<EvidenceRecord> records = [];

  /// Keyed by room name (see [kInspectionRooms]).
  Map<String, RoomChecklist> checklists = {};
  List<MaintenanceTicket> tickets = [];

  EvidenceRecord? recordById(String id) => records.where((r) => r.id == id).firstOrNull;
  List<EvidenceRecord> recordsOf(EvidenceKind kind, {String? room}) =>
      [for (final r in records) if (r.kind == kind && (room == null || r.room == room)) r];
  List<EvidenceRecord> get day1Records => recordsOf(EvidenceKind.moveIn);
  List<EvidenceRecord> get meterReadings => recordsOf(EvidenceKind.meterReading);

  /// Checklist for [room] (empty if nothing was ticked yet).
  RoomChecklist checklistFor(String room) => checklists[room] ?? RoomChecklist(room: room);

  /// Rooms of [kInspectionRooms] that have no Day-1 photo or meter reading yet.
  List<String> get roomsMissingDay1 => [
        for (final room in kInspectionRooms)
          if (!records.any((r) =>
              r.room == room.name && (r.kind == EvidenceKind.moveIn || r.kind == EvidenceKind.meterReading)))
            room.name,
      ];

  Uint8List? photoBytes(String blobId) => services.store.readBlob(blobId);

  /// Seals a photo (SHA-256 + digest), tagging GPS when the device can provide it.
  Future<EvidenceRecord> capturePhoto({
    required EvidenceKind kind,
    required String room,
    required String title,
    required Uint8List bytes,
    String note = '',
    ItemCondition? condition,
    String? pairedWithId,
    String? meterType,
    double? meterValue,
  }) async {
    final id = newRecordId();
    final record = _engine.createRecord(
      id: id,
      kind: kind,
      room: room,
      title: title,
      photoBytes: bytes,
      photoBlobId: 'ev_$id',
      geo: await _gps(),
      note: note,
      condition: condition,
      pairedWithId: pairedWithId,
      meterType: meterType,
      meterValue: meterValue,
    );
    await services.store.writeBlob(record.photoBlobId!, bytes);
    records = [...records, record];
    await commit();
    return record;
  }

  /// Meter reading (room "Utility Meters"), with an optional photo of the dial.
  Future<EvidenceRecord> addMeterReading({required String meterType, required double value, Uint8List? bytes}) async {
    if (bytes != null) {
      return capturePhoto(
          kind: EvidenceKind.meterReading,
          room: _metersRoom,
          title: meterType,
          bytes: bytes,
          meterType: meterType,
          meterValue: value);
    }
    final record = _engine.createRecord(
        kind: EvidenceKind.meterReading,
        room: _metersRoom,
        title: meterType,
        geo: await _gps(),
        meterType: meterType,
        meterValue: value);
    records = [...records, record];
    await commit();
    return record;
  }

  /// Edits the unsealed annotations (the digest stays valid).
  Future<void> annotate(String recordId, {String? note, ItemCondition? condition}) async {
    records = [for (final r in records) r.id == recordId ? r.copyWith(note: note, condition: condition) : r];
    await commit();
  }

  Future<void> deleteRecord(String recordId) async {
    final r = recordById(recordId);
    if (r == null) return;
    if (r.photoBlobId != null) await services.store.deleteBlob(r.photoBlobId!);
    records = records.where((x) => x.id != recordId).toList();
    await commit();
  }

  /// Re-hashes the stored photo and recomputes the record digest.
  VerificationResult verify(String recordId) {
    final r = recordById(recordId);
    if (r == null) throw ArgumentError.value(recordId, 'recordId', 'Unknown record');
    return _engine.verify(r, photoBytes: r.photoBlobId == null ? null : photoBytes(r.photoBlobId!));
  }

  Future<void> setChecklistItem(String room, String item, ItemCondition condition, {String note = ''}) async {
    checklists = {...checklists, room: checklistFor(room).withItem(item, ItemCheck(condition: condition, note: note))};
    await commit();
  }

  /// Day-1 Condition Report PDF. Throws [StateError] without an active lease.
  Future<Uint8List> day1Pdf() {
    final lease = tenancy.lease;
    if (lease == null) throw StateError('Activate a lease first.');
    final recs = [...day1Records, ...meterReadings];
    return buildDay1ConditionReportPdf(
      lease: lease,
      checklists: [for (final room in kInspectionRooms) checklistFor(room.name)],
      records: recs,
      photoBytesById: photosOf(recs),
    );
  }

  /// Photo bytes for [recs] keyed by blob id, as the PDF builders expect.
  Map<String, Uint8List> photosOf(Iterable<EvidenceRecord> recs) => {
        for (final id in recs.map((r) => r.photoBlobId).nonNulls) id: ?photoBytes(id),
      };

  // ---- repairs ----

  MaintenanceTicket? ticketById(String id) => tickets.where((t) => t.id == id).firstOrNull;
  List<MaintenanceTicket> get openTickets => [for (final t in tickets) if (!t.status.isClosed) t];

  Future<MaintenanceTicket> addTicket({
    required String title,
    required TicketCategory category,
    String description = '',
    List<String> evidenceIds = const [],
    int slaDays = 7,
  }) async {
    final t = MaintenanceTicket.report(
        title: title, category: category, description: description, evidenceIds: evidenceIds, slaDays: slaDays);
    tickets = [...tickets, t];
    await commit();
    return t;
  }

  /// Edits title/category/description/evidence/SLA.
  Future<void> updateTicket(MaintenanceTicket t) async {
    tickets = [for (final x in tickets) x.id == t.id ? t : x];
    await commit();
  }

  /// Throws [StateError] for a move the ticket workflow does not allow.
  Future<void> transitionTicket(String id, TicketStatus status, {String note = ''}) async {
    final t = ticketById(id);
    if (t == null) throw ArgumentError.value(id, 'id', 'Unknown ticket');
    await updateTicket(t.transition(status, note: note));
  }

  Future<void> removeTicket(String id) async {
    tickets = tickets.where((t) => t.id != id).toList();
    await commit();
  }

  /// WhatsApp repair notice; null without a lease. Cites the first attached photo's hash.
  String? repairNoticeMessage(String ticketId, {bool preExisting = false}) {
    final t = ticketById(ticketId), lease = tenancy.lease;
    if (t == null || lease == null) return null;
    final sha = t.evidenceIds.map(recordById).whereType<EvidenceRecord>().map((r) => r.photoSha256).nonNulls.firstOrNull;
    return buildRepairNoticeMessage(t, lease, photoSha256: sha, preExisting: preExisting);
  }

  /// Reminder for an open ticket; null without a lease or once the ticket is closed.
  String? followUpMessage(String ticketId) {
    final t = ticketById(ticketId), lease = tenancy.lease;
    if (t == null || lease == null || t.status.isClosed) return null;
    return buildRepairFollowUpMessage(t, lease);
  }

  // ---- alerts ----

  @override
  List<AppAlert> alerts(DateTime now) {
    final lease = tenancy.lease;
    if (lease == null || tenancy.stage == LifecycleStage.hunt || tenancy.stage == LifecycleStage.sign) {
      return const [];
    }
    final open = openTickets;
    final overdue = [for (final t in open) if (t.isOverdue(now)) t];
    final missing = roomsMissingDay1;
    return [
      for (final t in overdue)
        AppAlert(
          id: 'ticket_overdue_${t.id}',
          title: 'Repair overdue: ${t.title}',
          detail: '${t.shortRef} is ${t.daysOpen(now)} days open (SLA ${t.slaDays} days). Send a follow-up.',
          severity: AlertSeverity.warning,
          stage: LifecycleStage.live,
          subTab: 1,
          dueDate: t.dueBy,
        ),
      if (open.length > overdue.length)
        AppAlert(
          id: 'tickets_open',
          title: '${open.length - overdue.length} repair ticket${open.length - overdue.length == 1 ? '' : 's'} open',
          detail: 'Track the landlord\'s response in Repairs.',
          severity: AlertSeverity.info,
          stage: LifecycleStage.live,
          subTab: 1,
        ),
      if (tenancy.stage == LifecycleStage.live && !now.isBefore(lease.possessionDate) && missing.isNotEmpty)
        AppAlert(
          id: 'day1_incomplete',
          title: 'Day-1 inspection incomplete',
          detail: 'No photos yet for ${missing.join(', ')}. Record them before any dispute arises.',
          severity: AlertSeverity.warning,
          stage: LifecycleStage.live,
        ),
    ];
  }

  // ---- persistence ----

  @override
  Map<String, dynamic> toJson() => {
        'records': [for (final r in records) r.toJson()],
        'checklists': [for (final c in checklists.values) c.toJson()],
        'tickets': [for (final t in tickets) t.toJson()],
      };

  @override
  void restore(Map<String, dynamic> j) {
    records = _list(j['records'], EvidenceRecord.fromJson);
    checklists = {for (final c in _list(j['checklists'], RoomChecklist.fromJson)) c.room: c};
    tickets = _list(j['tickets'], MaintenanceTicket.fromJson);
  }

  Future<void> _clear() async {
    for (final r in records) {
      if (r.photoBlobId != null) await services.store.deleteBlob(r.photoBlobId!);
    }
    records = [];
    checklists = {};
    tickets = [];
  }

  @override
  Future<void> reset() async {
    await _clear();
    await commit();
  }

  Future<GeoPoint?> _gps() async {
    if (!services.sensors.supportsGps) return null;
    try {
      final fix = await services.sensors.currentLocation();
      return fix == null ? null : GeoPoint(lat: fix.lat, lng: fix.lng, accuracyM: fix.accuracyM);
    } catch (_) {
      return null; // permission denied / no fix: the record is still sealed without GPS
    }
  }

  /// Day-1 (1 May 2026) photos for every room, meters, checklists, 3 tickets, and the
  /// move-out photos used by the Exit demo. Fixed ids/times: deterministic.
  @override
  Future<void> loadDemo() async {
    await _clear();
    const geo = GeoPoint(lat: 19.229012, lng: 72.984471, accuracyM: 6);
    final day1 = DateTime.utc(2026, 5, 1, 4, 30);
    var seed = 200;
    Future<EvidenceRecord> add(String id, EvidenceKind kind, String room, String title, DateTime at,
        {String note = '', ItemCondition? condition, String? meterType, double? meterValue, String? pairedWithId}) async {
      final bytes = demoPhoto(seed++);
      final r = _engine.createRecord(
        id: id,
        kind: kind,
        room: room,
        title: title,
        photoBytes: bytes,
        photoBlobId: 'ev_$id',
        geo: geo,
        now: at,
        note: note,
        condition: condition,
        meterType: meterType,
        meterValue: meterValue,
        pairedWithId: pairedWithId,
      );
      await services.store.writeBlob(r.photoBlobId!, bytes);
      return r;
    }

    const damaged = {
      'Bedroom 2': ('Wardrobe', 'Left door hinge loose, laminate chipped at the bottom edge'),
      'Bathroom 1': ('Tiles & seepage', 'Damp patch above the shower, two cracked wall tiles'),
    };
    final recs = <EvidenceRecord>[];
    var minute = 0;
    for (final room in kInspectionRooms) {
      if (room.name == _metersRoom) continue;
      final d = damaged[room.name];
      recs.add(await add(demoMoveInRecordId(room.name), EvidenceKind.moveIn, room.name, d?.$1 ?? room.items.first,
          day1.add(Duration(minutes: 4 * minute++)),
          note: d?.$2 ?? 'Clean, freshly painted at handover',
          condition: d == null ? ItemCondition.good : ItemCondition.damaged));
    }
    for (final (type, value) in const [('Electricity meter', 4521.3), ('Water meter', 812.0), ('Piped gas meter', 1290.5)]) {
      recs.add(await add('demo_meter_${type.split(' ').first.toLowerCase()}', EvidenceKind.meterReading, _metersRoom,
          type, day1.add(Duration(minutes: 4 * minute++)),
          meterType: type, meterValue: value));
    }
    // Pre-handover walkthrough photos paired with Day-1 records (verdicts live in Exit).
    final out = DateTime.utc(2027, 3, 31, 4, 30);
    for (final (room, title, note) in const [
      ('Living Room', 'Walls & paint', 'Light scuffs near the switchboard'),
      ('Kitchen', 'Platform & cabinets', 'Granite edge chipped near the sink'),
      ('Bedroom 1', 'Walls & paint', 'Same as move-in'),
    ]) {
      recs.add(await add(demoMoveOutRecordId(room), EvidenceKind.moveOut, room, title, out.add(Duration(minutes: minute++)),
          note: note, pairedWithId: demoMoveInRecordId(room)));
    }
    records = recs;

    checklists = {
      for (final room in kInspectionRooms)
        room.name: RoomChecklist(room: room.name, items: {
          for (final item in room.items)
            item: damaged[room.name]?.$1 == item
                ? ItemCheck(condition: ItemCondition.damaged, note: damaged[room.name]!.$2)
                : item == 'DG / power backup meter'
                    ? const ItemCheck(condition: ItemCondition.notApplicable)
                    : item == 'AC unit' && room.name == 'Bedroom 2'
                        ? const ItemCheck(condition: ItemCondition.fair, note: 'Cooling weak, needs service')
                        : const ItemCheck(condition: ItemCondition.good),
        }),
    };

    DateTime at(int month, int day) => DateTime.utc(2026, month, day, 4, 30); // 10:00 IST
    tickets = [
      MaintenanceTicket.report(
              id: '4f1c9a20demosink',
              title: 'Kitchen sink trap leaking',
              category: TicketCategory.plumbing,
              description: 'Water pooling under the sink cabinet.',
              now: at(5, 9))
          .transition(TicketStatus.notified, note: 'WhatsApp sent to Suresh Kulkarni', now: at(5, 9))
          .transition(TicketStatus.inProgress, note: 'Plumber visited', now: at(5, 11))
          .transition(TicketStatus.resolved, note: 'Trap replaced', now: at(5, 12)),
      MaintenanceTicket.report(
              id: '7b3e5d61demoac',
              title: 'Bedroom 2 AC not cooling',
              category: TicketCategory.appliance,
              description: 'AC runs but does not cool; noted as "fair" on Day-1.',
              slaDays: 14,
              now: at(11, 20))
          .transition(TicketStatus.acknowledged, note: 'Owner will send a technician next week', now: at(11, 21)),
      MaintenanceTicket.report(
        id: '9a2d7c48demoseep',
        title: 'Bathroom 1 seepage spreading',
        category: TicketCategory.structural,
        description: 'Damp patch recorded on Day-1 has grown to the ceiling corner.',
        evidenceIds: [demoMoveInRecordId('Bathroom 1')],
        now: at(11, 10),
      ),
    ];
    await commit();
  }
}

const _metersRoom = 'Utility Meters';

/// Ids of the demo Day-1 / move-out records (the Exit demo pairs them).
String demoMoveInRecordId(String room) => 'demo_in_${room.toLowerCase().replaceAll(' ', '_')}';
String demoMoveOutRecordId(String room) => 'demo_out_${room.toLowerCase().replaceAll(' ', '_')}';

List<T> _list<T>(Object? raw, T Function(Map<String, dynamic>) f) =>
    [for (final e in (raw as List? ?? const [])) f((e as Map).cast<String, dynamic>())];
