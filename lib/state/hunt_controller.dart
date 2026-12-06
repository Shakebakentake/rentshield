// Stage 1 (Hunt): flats being compared, the scoring budget/weights, and the renter
// passport (profile, purpose and ID scans) used for the watermarked KYC pack.
import 'dart:typed_data';

import '../core/hunt/flat_scorer.dart';
import '../core/passport/passport_watermark_service.dart';
import '../core/vault/evidence_service.dart' show newRecordId;
import '../services/entitlement_service.dart';
import '../services/media_service.dart' show demoPhoto;
import 'feature_controller.dart';
import 'tenancy_controller.dart';

/// An ID scan kept on device. The image lives in the blob store under [blobId].
class StoredIdDoc {
  const StoredIdDoc({
    required this.id,
    required this.type,
    required this.label,
    required this.blobId,
    this.maskRegions = const [],
    this.maskAadhaar = true,
  });

  final String id;
  final IdDocumentType type;
  final String label;
  final String blobId;
  final List<MaskRegion> maskRegions;
  final bool maskAadhaar;

  StoredIdDoc copyWith({IdDocumentType? type, String? label, List<MaskRegion>? maskRegions, bool? maskAadhaar}) =>
      StoredIdDoc(
        id: id,
        type: type ?? this.type,
        label: label ?? this.label,
        blobId: blobId,
        maskRegions: maskRegions ?? this.maskRegions,
        maskAadhaar: maskAadhaar ?? this.maskAadhaar,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'label': label,
        'blobId': blobId,
        'maskRegions': [for (final r in maskRegions) r.toJson()],
        'maskAadhaar': maskAadhaar,
      };

  factory StoredIdDoc.fromJson(Map<String, dynamic> j) => StoredIdDoc(
        id: j['id'] as String,
        type: IdDocumentType.values.byName(j['type'] as String),
        label: j['label'] as String? ?? '',
        blobId: j['blobId'] as String,
        maskRegions: _list(j['maskRegions'], MaskRegion.fromJson),
        maskAadhaar: j['maskAadhaar'] as bool? ?? true,
      );
}

/// Hunt stage state: comparison matrix + Passport.
class HuntController extends FeatureController {
  HuntController(super.services, this.tenancy);

  final TenancyController tenancy;

  @override
  String get storageKey => 'hunt';

  List<FlatCandidate> flats = [];

  /// Monthly all-in budget for the cost sub-score; null scores cost within the set.
  double? budget;
  ScoreWeights weights = const ScoreWeights();

  RenterProfile? profile;
  PassportPurpose? purpose;
  List<StoredIdDoc> idDocs = [];

  FlatRanking get ranking => FlatScorer.rank(flats, budget: budget, weights: weights);

  FlatCandidate? flatById(String id) => flats.where((f) => f.id == id).firstOrNull;

  /// Free plan compares up to [kFreeFlatLimit] flats.
  bool get canAddFlat =>
      flats.length < kFreeFlatLimit || services.entitlements.can(Feature.unlimitedFlatCompare);

  /// Adds or replaces a flat (matched by id). Returns false when a NEW flat is blocked
  /// by the free limit.
  Future<bool> saveFlat(FlatCandidate flat) async {
    final i = flats.indexWhere((f) => f.id == flat.id);
    if (i < 0 && !canAddFlat) return false;
    flats = i < 0 ? [...flats, flat] : [for (final f in flats) f.id == flat.id ? flat : f];
    await commit();
    return true;
  }

  Future<void> removeFlat(String id) async {
    final f = flatById(id);
    if (f == null) return;
    for (final p in f.photoNotes) {
      if (p.blobId != null) await services.store.deleteBlob(p.blobId!);
    }
    flats = flats.where((x) => x.id != id).toList();
    await commit();
  }

  Future<PhotoNote> addPhotoNote(String flatId, Uint8List bytes, String note) async {
    final f = flatById(flatId);
    if (f == null) throw ArgumentError.value(flatId, 'flatId', 'Unknown flat');
    final id = newRecordId();
    final p = PhotoNote(id: id, note: note, blobId: 'hunt_$id', takenAt: DateTime.now());
    await services.store.writeBlob(p.blobId!, bytes);
    await saveFlat(f.copyWith(photoNotes: [...f.photoNotes, p]));
    return p;
  }

  Future<void> removePhotoNote(String flatId, String noteId) async {
    final f = flatById(flatId);
    final p = f?.photoNotes.where((n) => n.id == noteId).firstOrNull;
    if (f == null || p == null) return;
    if (p.blobId != null) await services.store.deleteBlob(p.blobId!);
    await saveFlat(f.copyWith(photoNotes: f.photoNotes.where((n) => n.id != noteId).toList()));
  }

  Uint8List? photoBytes(String blobId) => services.store.readBlob(blobId);

  /// A budget <= 0 clears it.
  Future<void> setBudget(double? value) async {
    budget = value == null || value <= 0 ? null : value;
    await commit();
  }

  Future<void> setWeights(ScoreWeights w) async {
    weights = w;
    await commit();
  }

  /// "Select & Move to Sign Stage".
  Future<void> selectForSign(String flatId) async {
    final f = flatById(flatId);
    if (f == null) throw ArgumentError.value(flatId, 'flatId', 'Unknown flat');
    final c = f.costInputs;
    await tenancy.moveToSign(SignPrefill(
      flatId: f.id,
      label: f.label,
      address: f.address,
      rent: c.baseRent,
      deposit: c.securityDeposit,
      maintenance: c.maintenance,
      brokerage: c.brokerage,
    ));
  }

  // ---- Passport ----

  Future<void> setProfile(RenterProfile? p) async {
    profile = p;
    await commit();
  }

  Future<void> setPurpose(PassportPurpose? p) async {
    purpose = p;
    await commit();
  }

  /// Adds a scanned ID document; the image goes to the blob store.
  Future<StoredIdDoc> addIdDoc({
    required IdDocumentType type,
    required String label,
    required Uint8List bytes,
    List<MaskRegion> maskRegions = const [],
    bool maskAadhaar = true,
  }) async {
    final id = newRecordId();
    final doc = StoredIdDoc(
        id: id, type: type, label: label, blobId: 'id_$id', maskRegions: maskRegions, maskAadhaar: maskAadhaar);
    await services.store.writeBlob(doc.blobId, bytes);
    idDocs = [...idDocs, doc];
    await commit();
    return doc;
  }

  /// Replaces metadata (label, masks) of an existing document.
  Future<void> updateIdDoc(StoredIdDoc doc) async {
    idDocs = [for (final d in idDocs) d.id == doc.id ? doc : d];
    await commit();
  }

  Future<void> removeIdDoc(String id) async {
    final d = idDocs.where((x) => x.id == id).firstOrNull;
    if (d == null) return;
    await services.store.deleteBlob(d.blobId);
    idDocs = idDocs.where((x) => x.id != id).toList();
    await commit();
  }

  /// Watermarked, masked KYC pack. Throws [StateError] without a profile or purpose;
  /// the engine throws ArgumentError for an expired purpose.
  Future<Uint8List> buildKycPdf() {
    final p = profile, pu = purpose;
    if (p == null || pu == null) throw StateError('Add your renter profile and the sharing purpose first.');
    return buildKycPack(profile: p, purpose: pu, documents: [
      for (final d in idDocs)
        if (services.store.readBlob(d.blobId) case final bytes?)
          IdDocumentInput(
              type: d.type, label: d.label, bytes: bytes, maskRegions: d.maskRegions, maskAadhaar: d.maskAadhaar),
    ]);
  }

  // ---- persistence ----

  @override
  Map<String, dynamic> toJson() => {
        'flats': [for (final f in flats) f.toJson()],
        'budget': budget,
        'weights': weights.toJson(),
        'profile': profile?.toJson(),
        'purpose': purpose?.toJson(),
        'idDocs': [for (final d in idDocs) d.toJson()],
      };

  @override
  void restore(Map<String, dynamic> j) {
    flats = _list(j['flats'], FlatCandidate.fromJson);
    budget = (j['budget'] as num?)?.toDouble();
    weights = j['weights'] == null ? const ScoreWeights() : ScoreWeights.fromJson(_map(j['weights']));
    profile = j['profile'] == null ? null : RenterProfile.fromJson(_map(j['profile']));
    purpose = j['purpose'] == null ? null : PassportPurpose.fromJson(_map(j['purpose']));
    idDocs = _list(j['idDocs'], StoredIdDoc.fromJson);
  }

  Future<void> _clear() async {
    for (final f in flats) {
      for (final p in f.photoNotes) {
        if (p.blobId != null) await services.store.deleteBlob(p.blobId!);
      }
    }
    for (final d in idDocs) {
      await services.store.deleteBlob(d.blobId);
    }
    flats = [];
    budget = null;
    weights = const ScoreWeights();
    profile = null;
    purpose = null;
    idDocs = [];
  }

  @override
  Future<void> reset() async {
    await _clear();
    await commit();
  }

  @override
  Future<void> loadDemo() async {
    await _clear();
    final visit = DateTime(2026, 4, 18, 11);
    Map<InspectionItem, CheckState> checks(Set<InspectionItem> failed, {Set<InspectionItem> unknown = const {}}) => {
          for (final i in InspectionItem.values)
            if (!unknown.contains(i)) i: failed.contains(i) ? CheckState.fail : CheckState.pass,
        };
    final notes = <PhotoNote>[
      PhotoNote(id: 'demo_pn_1', note: 'East-facing living room, morning sun', blobId: 'hunt_demo_pn_1', takenAt: visit),
      PhotoNote(
          id: 'demo_pn_2',
          note: 'Seepage patch on bedroom ceiling',
          blobId: 'hunt_demo_pn_2',
          takenAt: visit.add(const Duration(days: 1))),
    ];
    await services.store.writeBlob('hunt_demo_pn_1', demoPhoto(1));
    await services.store.writeBlob('hunt_demo_pn_2', demoPhoto(2));
    flats = [
      FlatCandidate(
        id: 'demo_flat_b1104',
        label: 'B-1104, Tower B, Lodha Amara',
        address: 'Lodha Amara, Kolshet Road, Thane West, Maharashtra 400607',
        costInputs: CostInputs(
            baseRent: 52000, maintenance: 3500, brokerage: 52000, securityDeposit: 156000, monthlyCommute: 3200),
        noiseDb: 47,
        latencyMs: 38,
        downlinkMbps: 120,
        facingDegrees: 92,
        checklist: checks({}, unknown: {InspectionItem.parkingAvailable}),
        photoNotes: [notes[0]],
        notes: '2BHK, 11th floor, 8 min walk to Kolshet bus stop. Owner Suresh Kulkarni.',
        createdAt: visit,
      ),
      FlatCandidate(
        id: 'demo_flat_a702',
        label: 'A-702, Hiranandani Estate',
        address: 'Hiranandani Estate, Ghodbunder Road, Thane West 400607',
        costInputs: CostInputs(
            baseRent: 47000, maintenance: 4200, brokerage: 47000, securityDeposit: 188000, monthlyCommute: 5200),
        noiseDb: 69,
        latencyMs: 85,
        downlinkMbps: 35,
        facingDegrees: 268,
        checklist: checks({InspectionItem.noSeepageOrDampness, InspectionItem.powerBackup}),
        photoNotes: [notes[1]],
        notes: 'Faces Ghodbunder Road flyover; west sun in the afternoon.',
        createdAt: visit.add(const Duration(days: 1)),
      ),
      FlatCandidate(
        id: 'demo_flat_c1502',
        label: 'C-1502, Rustomjee Urbania',
        address: 'Rustomjee Urbania, Majiwada, Thane West 400601',
        costInputs: CostInputs(
            baseRent: 56000, maintenance: 3000, brokerage: 56000, securityDeposit: 224000, monthlyCommute: 2400),
        noiseDb: 52,
        latencyMs: 45,
        downlinkMbps: 60,
        facingDegrees: 40,
        checklist: checks({InspectionItem.guestPolicyFriendly}, unknown: {InspectionItem.mobileSignal}),
        notes: 'Society bans overnight guests; closest to the office.',
        createdAt: visit.add(const Duration(days: 2)),
      ),
    ];
    budget = 65000;
    profile = const RenterProfile(
      fullName: 'Aarav Mehta',
      phone: '+91 98200 54321',
      email: 'aarav.mehta@example.com',
      employer: 'Northwind Analytics Pvt Ltd',
      designation: 'Senior Data Engineer',
      currentAddress: 'Flat 12, Shanti Kunj, Vile Parle East, Mumbai 400057',
      permanentAddress: '24 Navrangpura Society, Ahmedabad 380009',
      monthlyIncomeBand: 'Rs 2-3 lakh',
      emergencyContactName: 'Neha Mehta',
      emergencyContactPhone: '+91 98250 11223',
    );
    final today = DateTime.now();
    purpose = PassportPurpose(
      flatLabel: 'B-1104, Tower B, Lodha Amara',
      recipient: 'Suresh Kulkarni (owner)',
      // Relative to today so the demo KYC pack can always be generated.
      validUntil: DateTime(today.year, today.month, today.day + 30),
    );
    idDocs = const [
      StoredIdDoc(id: 'demo_id_aadhaar', type: IdDocumentType.aadhaar, label: 'Aadhaar card (front)', blobId: 'id_demo_aadhaar'),
      StoredIdDoc(
          id: 'demo_id_pan', type: IdDocumentType.pan, label: 'PAN card', blobId: 'id_demo_pan', maskAadhaar: false),
    ];
    await services.store.writeBlob('id_demo_aadhaar', demoPhoto(101));
    await services.store.writeBlob('id_demo_pan', demoPhoto(102));
    await commit();
  }
}

Map<String, dynamic> _map(Object? o) => (o as Map).cast<String, dynamic>();

List<T> _list<T>(Object? raw, T Function(Map<String, dynamic>) f) =>
    [for (final e in (raw as List? ?? const [])) f(_map(e))];
