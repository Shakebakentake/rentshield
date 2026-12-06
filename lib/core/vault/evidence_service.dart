// Evidence Vault (Live stage): SHA-256 sealed photo / meter records, the Day-1
// inspection checklist, maintenance tickets with WhatsApp repair notices, and the
// Day-1 Condition Report PDF. Pure Dart (VM + web): no Flutter, no dart:io.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../common/lease_terms.dart';
import '../common/pdf_kit.dart';

// ---------------------------------------------------------------------------
// Ids and time helpers
// ---------------------------------------------------------------------------

final Random _rng = Random.secure();

/// A fresh random 128-bit id as 32 lowercase hex characters (UUID-v4 strength).
/// Used for evidence records and tickets; callers may use it for any other model.
String newRecordId() =>
    [for (var i = 0; i < 16; i++) _rng.nextInt(256).toRadixString(16).padLeft(2, '0')].join();

/// UTC with millisecond precision. Web DateTimes have no microseconds, so sealing at
/// millisecond precision keeps digests identical on VM and web.
DateTime _utcMillis(DateTime t) =>
    DateTime.fromMillisecondsSinceEpoch(t.millisecondsSinceEpoch, isUtc: true);

DateTime _parseUtc(Object? iso) => DateTime.parse(iso as String).toUtc();

/// India Standard Time is a fixed UTC+5:30 (no DST).
DateTime _ist(DateTime t) => t.toUtc().add(const Duration(hours: 5, minutes: 30));

// ---------------------------------------------------------------------------
// Core value types
// ---------------------------------------------------------------------------

/// A GPS fix attached to a piece of evidence.
class GeoPoint {
  const GeoPoint({required this.lat, required this.lng, this.accuracyM});

  final double lat;
  final double lng;

  /// Horizontal accuracy radius in metres, if the sensor reported one.
  /// Informational only: it is not sealed by the record digest.
  final double? accuracyM;

  /// Human label, e.g. "19.076000, 72.877700 (+/-5 m)". A non-finite accuracy is omitted.
  String get label {
    final a = accuracyM;
    final acc = a == null || !a.isFinite ? '' : ' (+/-${a.round()} m)';
    return '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}$acc';
  }

  Map<String, dynamic> toJson() => {'lat': lat, 'lng': lng, 'accuracyM': accuracyM};

  factory GeoPoint.fromJson(Map<String, dynamic> j) => GeoPoint(
        lat: (j['lat'] as num).toDouble(),
        lng: (j['lng'] as num).toDouble(),
        accuracyM: (j['accuracyM'] as num?)?.toDouble(),
      );
}

/// What a piece of evidence documents.
enum EvidenceKind { moveIn, moveOut, meterReading, repair, other }

/// Condition of a checklist item or photographed fixture.
enum ItemCondition {
  good('Good'),
  fair('Fair'),
  damaged('Damaged'),
  missing('Missing'),
  notApplicable('N/A');

  const ItemCondition(this.label);

  /// Display label (also used in PDFs).
  final String label;
}

/// One room of the Day-1 inspection wizard with its checklist items.
class InspectionRoom {
  const InspectionRoom({required this.name, required this.items});

  final String name;
  final List<String> items;
}

/// Ordered rooms and checklist items for the Day-1 inspection wizard.
const kInspectionRooms = <InspectionRoom>[
  InspectionRoom(name: 'Living Room', items: [
    'Walls & paint',
    'Flooring',
    'Windows & grills',
    'Main door & locks',
    'Switches & sockets',
    'Fans & lights',
    'AC unit',
  ]),
  InspectionRoom(name: 'Kitchen', items: [
    'Walls & tiles',
    'Platform & cabinets',
    'Sink & taps',
    'Gas pipeline & valve',
    'Chimney / exhaust fan',
    'Switches & sockets',
    'Drainage',
  ]),
  InspectionRoom(name: 'Bedroom 1', items: [
    'Walls & paint',
    'Flooring',
    'Windows & grills',
    'Wardrobe',
    'Fans & lights',
    'Switches & sockets',
    'AC unit',
  ]),
  InspectionRoom(name: 'Bedroom 2', items: [
    'Walls & paint',
    'Flooring',
    'Windows & grills',
    'Wardrobe',
    'Fans & lights',
    'Switches & sockets',
    'AC unit',
  ]),
  InspectionRoom(name: 'Bathroom 1', items: [
    'Tiles & seepage',
    'Geyser',
    'Flush & WC',
    'Taps & shower',
    'Wash basin',
    'Exhaust fan',
    'Drainage',
  ]),
  InspectionRoom(name: 'Bathroom 2', items: [
    'Tiles & seepage',
    'Geyser',
    'Flush & WC',
    'Taps & shower',
    'Wash basin',
    'Exhaust fan',
    'Drainage',
  ]),
  InspectionRoom(name: 'Balcony', items: [
    'Railing',
    'Flooring',
    'Drainage',
    'Walls & seepage',
    'Lights',
  ]),
  InspectionRoom(name: 'Utility Meters', items: [
    'Electricity meter',
    'Water meter',
    'Piped gas meter',
    'DG / power backup meter',
  ]),
];

// ---------------------------------------------------------------------------
// Evidence records
// ---------------------------------------------------------------------------

/// One sealed piece of evidence (photo and/or meter reading).
///
/// Sealed fields (covered by [recordDigest]): kind, room, title, capturedAtUtc,
/// geo lat/lng, photoSha256, meterType, meterValue. Annotations that may be edited
/// later without breaking the seal: note, condition, pairedWithId, photoBlobId,
/// geo accuracy. Create records with [EvidenceService.createRecord].
class EvidenceRecord {
  EvidenceRecord({
    required this.id,
    required this.kind,
    required this.room,
    required this.title,
    this.note = '',
    required DateTime capturedAtUtc,
    this.geo,
    this.photoBlobId,
    this.photoSha256,
    this.meterType,
    this.meterValue,
    this.condition,
    this.pairedWithId,
    required this.recordDigest,
  }) : capturedAtUtc = capturedAtUtc.toUtc();

  final String id;
  final EvidenceKind kind;

  /// Room name, normally one of [kInspectionRooms] names.
  final String room;

  /// Angle / subject label, e.g. "North wall" or "Electricity meter".
  final String title;
  final String note;
  final DateTime capturedAtUtc;
  final GeoPoint? geo;

  /// Key of the original photo bytes in the app's blob store.
  final String? photoBlobId;

  /// Lowercase hex SHA-256 of the original photo file bytes.
  final String? photoSha256;

  /// Free-form meter label, e.g. "Electricity meter".
  final String? meterType;
  final double? meterValue;
  final ItemCondition? condition;

  /// Id of the matching Day-1 / move-out record, once paired.
  final String? pairedWithId;

  /// Lowercase hex SHA-256 of [EvidenceService.canonicalPayload].
  final String recordDigest;

  /// Copies the record changing only unsealed annotations, so the digest stays valid.
  EvidenceRecord copyWith({
    String? note,
    ItemCondition? condition,
    String? pairedWithId,
    String? photoBlobId,
  }) =>
      _copy(
        note: note ?? this.note,
        condition: condition ?? this.condition,
        pairedWithId: pairedWithId ?? this.pairedWithId,
        photoBlobId: photoBlobId ?? this.photoBlobId,
        recordDigest: recordDigest,
      );

  EvidenceRecord _copy({
    required String note,
    required ItemCondition? condition,
    required String? pairedWithId,
    required String? photoBlobId,
    required String recordDigest,
  }) =>
      EvidenceRecord(
        id: id,
        kind: kind,
        room: room,
        title: title,
        note: note,
        capturedAtUtc: capturedAtUtc,
        geo: geo,
        photoBlobId: photoBlobId,
        photoSha256: photoSha256,
        meterType: meterType,
        meterValue: meterValue,
        condition: condition,
        pairedWithId: pairedWithId,
        recordDigest: recordDigest,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'room': room,
        'title': title,
        'note': note,
        'capturedAtUtc': capturedAtUtc.toIso8601String(),
        'geo': geo?.toJson(),
        'photoBlobId': photoBlobId,
        'photoSha256': photoSha256,
        'meterType': meterType,
        'meterValue': meterValue,
        'condition': condition?.name,
        'pairedWithId': pairedWithId,
        'recordDigest': recordDigest,
      };

  factory EvidenceRecord.fromJson(Map<String, dynamic> j) => EvidenceRecord(
        id: j['id'] as String,
        kind: EvidenceKind.values.asNameMap()[j['kind']] ?? EvidenceKind.other,
        room: j['room'] as String? ?? '',
        title: j['title'] as String? ?? '',
        note: j['note'] as String? ?? '',
        capturedAtUtc: _parseUtc(j['capturedAtUtc']),
        geo: j['geo'] == null ? null : GeoPoint.fromJson((j['geo'] as Map).cast<String, dynamic>()),
        photoBlobId: j['photoBlobId'] as String?,
        photoSha256: j['photoSha256'] as String?,
        meterType: j['meterType'] as String?,
        meterValue: (j['meterValue'] as num?)?.toDouble(),
        condition: ItemCondition.values.asNameMap()[j['condition']],
        pairedWithId: j['pairedWithId'] as String?,
        recordDigest: j['recordDigest'] as String? ?? '',
      );
}

/// Outcome of [EvidenceService.verify].
class VerificationResult {
  const VerificationResult({required this.photoOk, required this.digestOk});

  /// Photo bytes hash to the sealed photoSha256. null when no photo bytes were supplied.
  final bool? photoOk;

  /// The record's sealed fields still hash to its recordDigest.
  final bool digestOk;

  /// Digest intact and the photo (if checked) matches.
  bool get ok => digestOk && photoOk != false;
}

/// Hashing, sealing and verification of evidence records.
class EvidenceService {
  const EvidenceService();

  /// Lowercase hex SHA-256 of [bytes].
  String sha256Hex(Uint8List bytes) => sha256.convert(bytes).toString();

  /// Captures and seals a new record. [now] defaults to the current time and is
  /// stored as UTC with millisecond precision; [id] defaults to [newRecordId].
  ///
  /// Throws [ArgumentError] for a non-finite [meterValue], or a [geo] fix outside
  /// lat -90..90 / lng -180..180 or with a negative or non-finite accuracy: such
  /// values cannot be persisted as JSON (NaN, Infinity) or are not real positions.
  EvidenceRecord createRecord({
    required EvidenceKind kind,
    required String room,
    required String title,
    Uint8List? photoBytes,
    String? photoBlobId,
    GeoPoint? geo,
    DateTime? now,
    String note = '',
    String? meterType,
    double? meterValue,
    ItemCondition? condition,
    String? pairedWithId,
    String? id,
  }) {
    if (meterValue != null && !meterValue.isFinite) {
      throw ArgumentError.value(meterValue, 'meterValue', 'must be a finite number');
    }
    // Negated range checks so NaN (which fails every comparison) is rejected too.
    final acc = geo?.accuracyM ?? 0;
    if (geo != null && !(geo.lat.abs() <= 90 && geo.lng.abs() <= 180 && acc >= 0 && acc.isFinite)) {
      throw ArgumentError.value(geo.label, 'geo', 'must be a real GPS fix');
    }
    final draft = EvidenceRecord(
      id: id ?? newRecordId(),
      kind: kind,
      room: room,
      title: title,
      note: note,
      capturedAtUtc: _utcMillis(now ?? DateTime.now()),
      geo: geo,
      photoBlobId: photoBlobId,
      photoSha256: photoBytes == null ? null : sha256Hex(photoBytes),
      meterType: meterType,
      meterValue: meterValue,
      condition: condition,
      pairedWithId: pairedWithId,
      recordDigest: '',
    );
    return draft._copy(
      note: note,
      condition: condition,
      pairedWithId: pairedWithId,
      photoBlobId: photoBlobId,
      recordDigest: _digest(draft),
    );
  }

  /// The exact string sealed by [EvidenceRecord.recordDigest]:
  ///
  /// `v1|kind|room|title|capturedAtUtc|lat,lng|photoSha256|meterType|meterValue`
  ///
  /// * kind: the [EvidenceKind] name, e.g. `moveIn`.
  /// * room, title, photoSha256, meterType: verbatim, with `\` written as `\\` and
  ///   `|` as `\|`, so no stored text can shift a field boundary (a real hash is
  ///   lowercase hex and is therefore printed unchanged).
  /// * capturedAtUtc: ISO-8601 UTC at millisecond precision, e.g. `2026-04-01T04:30:00.000Z`.
  /// * lat,lng: each with exactly 6 decimals, e.g. `19.076000,72.877700`.
  /// * meterValue: exactly 3 decimals, e.g. `12345.600`.
  /// * Absent (null) values are empty strings; geo absent leaves the whole field empty.
  String canonicalPayload(EvidenceRecord r) {
    final g = r.geo;
    return [
      'v1',
      r.kind.name,
      _esc(r.room),
      _esc(r.title),
      _utcMillis(r.capturedAtUtc).toIso8601String(),
      g == null ? '' : '${_fixed(g.lat, 6)},${_fixed(g.lng, 6)}',
      _esc(r.photoSha256 ?? ''),
      _esc(r.meterType ?? ''),
      r.meterValue == null ? '' : _fixed(r.meterValue!, 3),
    ].join('|');
  }

  /// Re-derives the digest (and, when [photoBytes] are given, the photo hash) and
  /// compares them with what the record claims.
  VerificationResult verify(EvidenceRecord record, {Uint8List? photoBytes}) => VerificationResult(
        digestOk: _digest(record) == record.recordDigest,
        photoOk: photoBytes == null
            ? null
            : record.photoSha256 != null && sha256Hex(photoBytes) == record.photoSha256,
      );

  String _digest(EvidenceRecord r) => sha256Hex(utf8.encode(canonicalPayload(r)));

  static String _esc(String s) => s.replaceAll(r'\', r'\\').replaceAll('|', r'\|');

  // -0.0 prints as "-0.0..." on the VM but "0.0..." on web; normalise it.
  static String _fixed(double v, int digits) => (v == 0 ? 0.0 : v).toStringAsFixed(digits);
}

// ---------------------------------------------------------------------------
// Day-1 checklist
// ---------------------------------------------------------------------------

/// Condition of one checklist item.
class ItemCheck {
  const ItemCheck({required this.condition, this.note = ''});

  final ItemCondition condition;
  final String note;

  Map<String, dynamic> toJson() => {'condition': condition.name, 'note': note};

  factory ItemCheck.fromJson(Map<String, dynamic> j) => ItemCheck(
        condition: ItemCondition.values.asNameMap()[j['condition']] ?? ItemCondition.notApplicable,
        note: j['note'] as String? ?? '',
      );
}

/// Filled-in checklist for one room; [items] keeps insertion order.
class RoomChecklist {
  RoomChecklist({required this.room, Map<String, ItemCheck> items = const {}})
      : items = Map.unmodifiable(items);

  final String room;
  final Map<String, ItemCheck> items;

  /// Returns a copy with [item] set (added or replaced).
  RoomChecklist withItem(String item, ItemCheck check) =>
      RoomChecklist(room: room, items: {...items, item: check});

  Map<String, dynamic> toJson() => {
        'room': room,
        'items': {for (final e in items.entries) e.key: e.value.toJson()},
      };

  factory RoomChecklist.fromJson(Map<String, dynamic> j) => RoomChecklist(
        room: j['room'] as String? ?? '',
        items: {
          for (final e in ((j['items'] as Map?) ?? const {}).entries)
            e.key as String: ItemCheck.fromJson((e.value as Map).cast<String, dynamic>()),
        },
      );
}

// ---------------------------------------------------------------------------
// Maintenance log
// ---------------------------------------------------------------------------

/// What kind of repair a ticket is about.
enum TicketCategory {
  plumbing('Leak / plumbing'),
  electrical('Electrical'),
  appliance('Appliance'),
  structural('Structural'),
  pest('Pest control'),
  internet('Internet / cable'),
  other('Other');

  const TicketCategory(this.label);

  final String label;
}

/// Lifecycle of a maintenance ticket. See [MaintenanceTicket.allowedNext].
enum TicketStatus {
  open('Open'),
  notified('Landlord notified'),
  acknowledged('Acknowledged'),
  inProgress('In progress'),
  resolved('Resolved'),
  rejected('Rejected');

  const TicketStatus(this.label);

  final String label;

  /// Resolved and rejected tickets are closed (they may be reopened).
  bool get isClosed => this == resolved || this == rejected;
}

const _transitions = <TicketStatus, Set<TicketStatus>>{
  // A landlord may answer outside the app (call, visit), so every open state can
  // jump ahead or be refused, including work abandoned midway.
  TicketStatus.open: {
    TicketStatus.notified,
    TicketStatus.acknowledged,
    TicketStatus.inProgress,
    TicketStatus.resolved,
    TicketStatus.rejected,
  },
  TicketStatus.notified: {
    TicketStatus.acknowledged,
    TicketStatus.inProgress,
    TicketStatus.resolved,
    TicketStatus.rejected,
  },
  TicketStatus.acknowledged: {TicketStatus.inProgress, TicketStatus.resolved, TicketStatus.rejected},
  TicketStatus.inProgress: {TicketStatus.resolved, TicketStatus.rejected},
  TicketStatus.resolved: {TicketStatus.open},
  TicketStatus.rejected: {TicketStatus.open},
};

/// One status change in a ticket's history.
class TicketEvent {
  TicketEvent({required DateTime at, required this.status, this.note = ''}) : at = at.toUtc();

  final DateTime at;
  final TicketStatus status;
  final String note;

  Map<String, dynamic> toJson() => {'at': at.toIso8601String(), 'status': status.name, 'note': note};

  factory TicketEvent.fromJson(Map<String, dynamic> j) => TicketEvent(
        at: _parseUtc(j['at']),
        status: TicketStatus.values.asNameMap()[j['status']] ?? TicketStatus.open,
        note: j['note'] as String? ?? '',
      );
}

/// A repair request in the tenant's maintenance log.
class MaintenanceTicket {
  MaintenanceTicket({
    required this.id,
    required this.title,
    required this.category,
    this.description = '',
    required DateTime reportedAt,
    this.status = TicketStatus.open,
    List<String> evidenceIds = const [],
    List<TicketEvent> history = const [],
    this.slaDays = 7,
  })  : reportedAt = reportedAt.toUtc(),
        evidenceIds = List.unmodifiable(evidenceIds),
        history = List.unmodifiable(history);

  /// Opens a new ticket at [now] (default: current time) with a "reported" history entry.
  factory MaintenanceTicket.report({
    required String title,
    required TicketCategory category,
    String description = '',
    List<String> evidenceIds = const [],
    int slaDays = 7,
    String? id,
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    return MaintenanceTicket(
      id: id ?? newRecordId(),
      title: title,
      category: category,
      description: description,
      reportedAt: at,
      evidenceIds: evidenceIds,
      history: [TicketEvent(at: at, status: TicketStatus.open, note: 'Reported')],
      slaDays: slaDays,
    );
  }

  final String id;
  final String title;
  final TicketCategory category;
  final String description;

  /// UTC.
  final DateTime reportedAt;
  final TicketStatus status;
  final List<String> evidenceIds;
  final List<TicketEvent> history;

  /// Days the landlord is given to fix the issue, counted from [reportedAt].
  final int slaDays;

  /// User-facing reference, e.g. "#3f9a01bc" (first 8 characters of [id]).
  String get shortRef => '#${id.length <= 8 ? id : id.substring(0, 8)}';

  /// Repair deadline: [reportedAt] + [slaDays] days (UTC).
  DateTime get dueBy => reportedAt.add(Duration(days: slaDays));

  /// Statuses [transition] accepts from the current [status].
  Set<TicketStatus> get allowedNext => _transitions[status]!;

  /// When the ticket was last resolved/rejected; null while it is open.
  DateTime? get closedAt =>
      status.isClosed ? history.where((e) => e.status == status).lastOrNull?.at : null;

  /// Whole days (24 h periods) from [reportedAt] until closure, or until [now] while open.
  int daysOpen([DateTime? now]) {
    final end = closedAt ?? (now ?? DateTime.now()).toUtc();
    return max(0, end.difference(reportedAt).inDays);
  }

  /// Still open after [dueBy].
  bool isOverdue([DateTime? now]) => !status.isClosed && (now ?? DateTime.now()).isAfter(dueBy);

  /// Moves to [newStatus], appending a history event at [now].
  /// Throws [StateError] when the move is not in [allowedNext].
  MaintenanceTicket transition(TicketStatus newStatus, {String note = '', DateTime? now}) {
    if (!allowedNext.contains(newStatus)) {
      throw StateError('Ticket $shortRef cannot move from ${status.name} to ${newStatus.name}.');
    }
    return MaintenanceTicket(
      id: id,
      title: title,
      category: category,
      description: description,
      reportedAt: reportedAt,
      status: newStatus,
      evidenceIds: evidenceIds,
      history: [...history, TicketEvent(at: now ?? DateTime.now(), status: newStatus, note: note)],
      slaDays: slaDays,
    );
  }

  /// Edits descriptive fields; status changes go through [transition].
  MaintenanceTicket copyWith({
    String? title,
    TicketCategory? category,
    String? description,
    List<String>? evidenceIds,
    int? slaDays,
  }) =>
      MaintenanceTicket(
        id: id,
        title: title ?? this.title,
        category: category ?? this.category,
        description: description ?? this.description,
        reportedAt: reportedAt,
        status: status,
        evidenceIds: evidenceIds ?? this.evidenceIds,
        history: history,
        slaDays: slaDays ?? this.slaDays,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'category': category.name,
        'description': description,
        'reportedAt': reportedAt.toIso8601String(),
        'status': status.name,
        'evidenceIds': evidenceIds,
        'history': [for (final e in history) e.toJson()],
        'slaDays': slaDays,
      };

  factory MaintenanceTicket.fromJson(Map<String, dynamic> j) => MaintenanceTicket(
        id: j['id'] as String,
        title: j['title'] as String? ?? '',
        category: TicketCategory.values.asNameMap()[j['category']] ?? TicketCategory.other,
        description: j['description'] as String? ?? '',
        reportedAt: _parseUtc(j['reportedAt']),
        status: TicketStatus.values.asNameMap()[j['status']] ?? TicketStatus.open,
        evidenceIds: [for (final e in (j['evidenceIds'] as List? ?? const [])) e as String],
        history: [
          for (final e in (j['history'] as List? ?? const []))
            TicketEvent.fromJson((e as Map).cast<String, dynamic>()),
        ],
        slaDays: j['slaDays'] as int? ?? 7,
      );
}

// Pinned to en_US: the app's Intl.defaultLocale (e.g. 'mr', Devanagari digits)
// must not change what is sent to the landlord or printed in a PDF.
final _istDate = DateFormat('dd MMM yyyy', 'en_US');
final _istDateTime = DateFormat('dd MMM yyyy, hh:mm a', 'en_US');
final _utcDateTime = DateFormat('dd MMM yyyy, HH:mm', 'en_US');

/// "28 Nov 2026, 10:00 AM IST (28 Nov 2026, 04:30 UTC)"; the UTC part keeps its own
/// date because it differs from the IST date between 18:30 and 24:00 UTC.
String _stamp(DateTime t) => '${_istDateTime.format(_ist(t))} IST (${_utcDateTime.format(t.toUtc())} UTC)';

String _istDay(DateTime t) => _istDate.format(_ist(t));

/// Formal-but-polite WhatsApp repair notice for [ticket]. Dates are shown in IST.
///
/// [photoSha256] adds the first 16 hex characters of the evidence photo hash.
/// [preExisting] states the defect was recorded at possession; otherwise building
/// fixtures (plumbing, electrical, structural, pest) get a "not caused by misuse" line.
String buildRepairNoticeMessage(
  MaintenanceTicket ticket,
  LeaseTerms lease, {
  String? photoSha256,
  bool preExisting = false,
  DateTime? now,
}) {
  final at = now ?? DateTime.now();
  final causeLine = preExisting
      ? 'This defect already existed when I took possession on ${fmtDate(lease.possessionDate)} '
          '(recorded in my Day-1 condition report) and was not caused by me.'
      : switch (ticket.category) {
          TicketCategory.plumbing ||
          TicketCategory.electrical ||
          TicketCategory.structural ||
          TicketCategory.pest =>
            'The issue concerns the building and its fittings and has not been caused by any misuse on my part.',
          _ => null,
        };
  return [
    'Dear ${lease.landlordName},',
    '',
    'This is a formal request for a repair at ${lease.flatLabel}, ${lease.propertyAddress}.',
    '',
    'Date/time: ${_stamp(at)}',
    'Ticket ref: ${ticket.shortRef}',
    'Issue: ${ticket.category.label} - ${ticket.title}',
    if (ticket.description.isNotEmpty) 'Details: ${ticket.description}',
    'First reported: ${_istDay(ticket.reportedAt)}',
    if (photoSha256 != null && photoSha256.isNotEmpty)
      'Evidence: timestamped photo, SHA-256 ${_prefix16(photoSha256)}',
    if (causeLine != null) ...['', causeLine],
    '',
    'I request you to kindly arrange the repair by ${_istDay(ticket.dueBy)}. '
        'Please confirm a convenient date and time for the visit.',
    '',
    'Regards,',
    lease.tenantName,
    'Tenant, ${lease.flatLabel}',
  ].join('\n');
}

/// Reminder for a ticket that is past (or nearing) its [MaintenanceTicket.dueBy].
/// Throws [StateError] for a resolved or rejected ticket, which is not "still pending".
String buildRepairFollowUpMessage(MaintenanceTicket ticket, LeaseTerms lease, {DateTime? now}) {
  if (ticket.status.isClosed) {
    throw StateError('Ticket ${ticket.shortRef} is ${ticket.status.name}; reopen it before sending a reminder.');
  }
  final at = now ?? DateTime.now();
  // Started days count as late days: 2 hours past the deadline reads "1 day".
  final lateDays = (at.toUtc().difference(ticket.dueBy).inMinutes / 1440).ceil();
  final notified = ticket.history.where((e) => e.status == TicketStatus.notified).firstOrNull;
  return [
    'Dear ${lease.landlordName},',
    '',
    'Reminder regarding repair ticket ${ticket.shortRef} at ${lease.flatLabel}: '
        '${ticket.category.label} - ${ticket.title}.',
    '',
    'Date/time: ${_stamp(at)}',
    'First reported: ${_istDay(ticket.reportedAt)}',
    if (notified != null) 'Notice sent: ${_istDay(notified.at)}',
    'Repair requested by: ${_istDay(ticket.dueBy)}',
    ticket.isOverdue(at)
        ? 'Status: still pending, ${max(1, lateDays)} day(s) past the requested date.'
        : 'Status: still pending.',
    '',
    'Kindly arrange the repair within 48 hours or share a firm date. If it is not attended to, '
        'I may have it repaired and seek reimbursement as permitted by our agreement and applicable law.',
    '',
    'Regards,',
    lease.tenantName,
    'Tenant, ${lease.flatLabel}',
  ].join('\n');
}

String _prefix16(String hex) => hex.length <= 16 ? hex : hex.substring(0, 16);

// ---------------------------------------------------------------------------
// PDF building blocks shared with the Exit stage
// ---------------------------------------------------------------------------

/// Decodes [bytes] (any format package:image reads), applies EXIF orientation,
/// downscales so neither side exceeds [maxPx] and re-encodes as JPEG.
/// Returns null when the bytes cannot be decoded.
Uint8List? downscaleJpeg(Uint8List bytes, {int maxPx = 600, int quality = 75}) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    return null; // corrupt data in a recognised container throws instead of returning null
  }
  if (decoded == null) return null;
  // copyResize applies the EXIF orientation itself, so no full-resolution rotated
  // copy is made first (bakeOrientation always copies, doubling peak memory).
  final orientation = decoded.exif.imageIfd.orientation ?? 1;
  final quarterTurn = orientation >= 5 && orientation <= 8;
  final w = quarterTurn ? decoded.height : decoded.width;
  final h = quarterTurn ? decoded.width : decoded.height;
  final out = w <= maxPx && h <= maxPx
      ? img.bakeOrientation(decoded)
      : (w >= h ? img.copyResize(decoded, width: maxPx) : img.copyResize(decoded, height: maxPx));
  return img.encodeJpg(out, quality: quality);
}

/// A PDF photo thumbnail, or a grey placeholder when [photoBytes] are missing or
/// undecodable. Limitation: decodes on the calling isolate (~0.5 s per 12 MP photo);
/// run the PDF build in an isolate for large vaults.
pw.Widget evidenceThumbnail(Uint8List? photoBytes, {double width = 160, double height = 120}) {
  final jpeg = photoBytes == null ? null : downscaleJpeg(photoBytes);
  return pw.Container(
    width: width,
    height: height,
    alignment: pw.Alignment.center,
    decoration: pw.BoxDecoration(
      color: jpeg == null ? PdfColors.grey200 : null,
      border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
    ),
    child: jpeg != null
        ? pw.Image(pw.MemoryImage(jpeg), fit: pw.BoxFit.contain)
        : pw.Text(
            pdfSafe(photoBytes == null ? 'Photo not available' : 'Photo could not be decoded'),
            textAlign: pw.TextAlign.center,
            style: const pw.TextStyle(fontSize: 8, color: PdfBrand.grey),
          ),
  );
}

/// Clips free text for one PDF table cell or photo card to [max] characters,
/// ending clipped text with "...".
///
/// Limitation: package:pdf cannot split a single table row or card across pages (a
/// row taller than a page hangs the layout; a card throws), so user text there is
/// clipped. Print full notes as separate paragraphs if users need them verbatim.
String pdfClip(String text, [int max = 500]) => text.length <= max ? text : '${text.substring(0, max - 3)}...';

/// [pdfTable] with fixed relative column widths ([flex], one per column).
///
/// pdfTable sizes columns by their unwrapped text width, so one long note squeezes
/// every other column to a letter's width; use this for tables with free text.
pw.Widget pdfFlexTable(List<String> headers, List<List<String>> rows, List<double> flex) =>
    pw.TableHelper.fromTextArray(
      headers: headers.map(pdfSafe).toList(),
      data: [for (final r in rows) r.map(pdfSafe).toList()],
      columnWidths: {for (var i = 0; i < flex.length; i++) i: pw.FlexColumnWidth(flex[i])},
      headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
      headerDecoration: const pw.BoxDecoration(color: PdfBrand.primary),
      cellStyle: const pw.TextStyle(fontSize: 8.5),
      cellAlignment: pw.Alignment.centerLeft,
      border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
    );

/// Hex digest split into 16-character groups so it wraps in narrow PDF cells.
String groupedHex(String hex) =>
    [for (var i = 0; i < hex.length; i += 16) hex.substring(i, min(i + 16, hex.length))].join(' ');

/// One-line integrity status for a record, used in PDF captions.
String integrityLabel(EvidenceRecord r, Uint8List? photoBytes) {
  final v = const EvidenceService().verify(r, photoBytes: photoBytes);
  if (!v.digestOk) return 'RECORD DIGEST MISMATCH';
  return switch (v.photoOk) {
    null => r.photoSha256 == null ? 'Record digest verified' : 'Photo file unavailable - hash retained',
    true => 'Photo and record verified',
    false => 'PHOTO HASH MISMATCH',
  };
}

// ---------------------------------------------------------------------------
// Day-1 Condition Report
// ---------------------------------------------------------------------------

const _payloadSpec = 'v1|kind|room|title|capturedAtUtc|lat,lng|photoSha256|meterType|meterValue';

/// Builds the Day-1 Move-In Condition Report as PDF bytes.
///
/// Rooms follow [checklists] order, then any extra rooms found in [records].
/// Photos are looked up in [photoBytesById] by [EvidenceRecord.photoBlobId].
Future<Uint8List> buildDay1ConditionReportPdf({
  required LeaseTerms lease,
  required List<RoomChecklist> checklists,
  required List<EvidenceRecord> records,
  required Map<String, Uint8List> photoBytesById,
  DateTime? generatedAt,
}) {
  const service = EvidenceService();
  final checklistByRoom = {for (final c in checklists) c.room: c};
  final rooms = <String>{for (final c in checklists) c.room, for (final r in records) r.room};
  final meters = records.where((r) => r.kind == EvidenceKind.meterReading).toList();
  Uint8List? bytesOf(EvidenceRecord r) => r.photoBlobId == null ? null : photoBytesById[r.photoBlobId];

  final body = <pw.Widget>[
    pdfSection('Lease summary'),
    pdfKeyValues([
      MapEntry('Flat', lease.flatLabel),
      MapEntry('Address', lease.propertyAddress),
      MapEntry('Tenant', lease.tenantName),
      MapEntry('Landlord', lease.landlordName),
      MapEntry('State preset', lease.stateCode),
      MapEntry('Possession date', fmtDate(lease.possessionDate)),
      MapEntry('Lease term', '${lease.leaseMonths} months (ends ${fmtDate(lease.endDate)})'),
      MapEntry('Monthly rent', inr(lease.monthlyRent)),
      if (lease.monthlyMaintenance > 0) MapEntry('Monthly maintenance', inr(lease.monthlyMaintenance)),
      MapEntry('Security deposit', inr(lease.securityDeposit)),
      MapEntry('Agreement registered', lease.registered ? 'Yes' : 'No'),
    ]),
    _para('This report records the condition of the premises and the meter readings at the time '
        'of possession. Every photo is sealed with a SHA-256 hash and a timestamped, GPS-tagged '
        'record digest (see the integrity appendix).'),
    for (final room in rooms) ...[
      pdfSection(pdfClip(room, 120)),
      if (checklistByRoom[room] case final c? when c.items.isNotEmpty)
        pdfFlexTable(['Item', 'Condition', 'Note'], [
          for (final e in c.items.entries) [pdfClip(e.key, 120), e.value.condition.label, pdfClip(e.value.note)],
        ], const [3, 1.5, 6]),
      ..._inPairs([
        for (final r in records)
          if (r.room == room && (r.photoBlobId != null || r.photoSha256 != null)) _photoCard(r, bytesOf(r)),
      ]),
    ],
    if (meters.isNotEmpty) ...[
      pdfSection('Meter readings at possession'),
      pdfTable(['Meter', 'Reading', 'Captured', 'Photo SHA-256 (prefix)'], [
        for (final m in meters)
          [
            pdfClip(m.meterType ?? m.title, 120),
            m.meterValue == null ? '-' : _meterFmt.format(m.meterValue),
            fmtDateTimeUtc(m.capturedAtUtc),
            m.photoSha256 == null ? '-' : _prefix16(m.photoSha256!),
          ],
      ]),
    ],
    pdfSection('Integrity appendix'),
    _para('Each record is sealed with a SHA-256 digest of its canonical payload:\n$_payloadSpec\n'
        'capturedAtUtc is ISO-8601 UTC with milliseconds and a trailing Z; lat and lng carry 6 decimals; '
        'meterValue carries 3 decimals; absent values are empty; a backslash or "|" inside text is '
        'escaped with a backslash. To verify, recompute SHA-256 of the canonical payload printed for each '
        'record below and compare it with the record digest, and recompute SHA-256 of the original photo '
        'file and compare it with the photo hash (line breaks and the spaces inside hashes are only for '
        'readability; characters this PDF font cannot show appear as "?"). Any change to the photo, time, '
        'location, room, angle or meter reading changes the digest.'),
    // One full-width column, so ids and hashes are not wrapped mid-token.
    if (records.isNotEmpty)
      pdfTable(['Record: canonical payload and hashes (SHA-256)'], [
        for (final r in records)
          [
            '${pdfClip('${r.room} - ${r.title}', 120)} - ${integrityLabel(r, bytesOf(r))}\n'
                'Id: ${r.id}\n'
                // Generous cap: only absurdly long room/title text is ever clipped here.
                'Payload: ${pdfClip(service.canonicalPayload(r), 1500)}\n'
                'Digest: ${groupedHex(r.recordDigest)}'
                '${r.photoSha256 == null ? '' : '\nPhoto: ${groupedHex(r.photoSha256!)}'}',
          ],
      ]),
    pdfSection('Acknowledgement'),
    pdfSignatureBlocks(
      ['Tenant', 'Landlord'],
      note: 'The tenant and landlord confirm that this report, including its photographs and meter '
          'readings, reflects the condition of the premises at the time of possession on '
          '${fmtDate(lease.possessionDate)}. Defects, damage and wear recorded here are pre-existing '
          'and shall not be deducted from the security deposit at move-out.',
    ),
  ];

  return buildReportPdf(
    title: 'Day-1 Move-In Condition Report',
    subtitle: '${lease.flatLabel}, ${lease.propertyAddress}',
    body: body,
    generatedAt: generatedAt ?? DateTime.now(),
  );
}

final _meterFmt = NumberFormat('0.###', 'en_US');

pw.Widget _para(String text) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 4),
      child: pw.Text(pdfSafe(text), style: const pw.TextStyle(fontSize: 9)),
    );

pw.Widget _caption(String text, {double size = 7, PdfColor color = PdfColors.black}) =>
    pw.Text(pdfSafe(text), style: pw.TextStyle(fontSize: size, color: color));

pw.Widget _photoCard(EvidenceRecord r, Uint8List? bytes) {
  final status = integrityLabel(r, bytes);
  return pw.Container(
    width: 255,
    padding: const pw.EdgeInsets.all(4),
    decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400, width: 0.5)),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        evidenceThumbnail(bytes, width: 247, height: 165),
        pw.SizedBox(height: 3),
        _caption(pdfClip(r.title, 120), size: 8),
        if (r.condition != null) _caption('Condition: ${r.condition!.label}'),
        if (r.note.isNotEmpty) _caption('Note: ${pdfClip(r.note)}'),
        _caption('Captured: ${fmtDateTimeUtc(r.capturedAtUtc)}'),
        _caption('GPS: ${r.geo?.label ?? 'not recorded'}'),
        _caption('Photo SHA-256: ${r.photoSha256 == null ? '-' : groupedHex(r.photoSha256!)}', size: 6),
        _caption(status, color: status.contains('MISMATCH') ? PdfBrand.red : PdfBrand.green),
      ],
    ),
  );
}

/// Lays cards out two per row; each row is its own widget so pages break between rows.
List<pw.Widget> _inPairs(List<pw.Widget> cards) => [
      for (var i = 0; i < cards.length; i += 2)
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              cards[i],
              if (i + 1 < cards.length) ...[pw.SizedBox(width: 8), cards[i + 1]],
            ],
          ),
        ),
    ];
