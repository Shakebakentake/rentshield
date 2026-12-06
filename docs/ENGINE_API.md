# RentShield core engine API


## hunt

import 'package:rentshield/core/hunt/flat_scorer.dart';

COST
- CostInputs({required double baseRent, double maintenance=0, double brokerage=0, int leaseMonths=11, double securityDeposit=0, double annualYieldPct=7, double monthlyCommute=0}).
  - Not const. Throws ArgumentError if leaseMonths <= 0, including through copyWith and fromJson.
  - Has copyWith, toJson and factory CostInputs.fromJson(Map<String,dynamic>). Missing keys fall back to the defaults (baseRent 0).
- CommuteEstimate.monthly({required double oneWayKm, int workDaysPerMonth=22, required double costPerKm}) -> double. Static. Computes oneWayKm*2*workDays*costPerKm.
- TrueMonthlyCost: const constructor, plus factory TrueMonthlyCost.of(CostInputs).
  - Fields (unrounded rupees): rent, maintenance, brokerageAmortized (brokerage/leaseMonths), depositOpportunityCost (deposit*yield/100/12), commute, upfrontCash (deposit+brokerage+baseRent).
  - Getter: double total, the sum of the monthly parts.
  - No JSON; it is derived.

ENUMS (every label is a String)
- NoiseVerdict {quiet, moderate, loud}. Has .label ('Quiet', 'Moderate', 'Loud') and static NoiseVerdict.of(double db).
  - Bands: <50 quiet; 50 to 65 moderate, both ends included; >65 loud.
- NetworkVerdict {excellent, good, fair, poor}. Has .label and static NetworkVerdict.of(double score).
  - Bands: >=80 excellent, >=60 good, >=40 fair, else poor.
- Direction8 {n, ne, e, se, s, sw, w, nw}. Has .label ('North', 'North-East', 'East', 'South-East', 'South', 'South-West', 'West', 'North-West').
  - static Direction8 fromDegrees(double): any finite angle is wrapped into 0-360. Sectors are half-open: N is [337.5, 22.5), so 22.5 is NE, 337.5 is N, 360 is N and -22.5 is N.
  - Getter Direction8 mirrored: swaps N and S, NE and SE, NW and SW. E and W stay the same.
- InspectionItem {waterPressure, noSeepageOrDampness, geyserWorking, exhaustFans, liftWorking, powerBackup, mobileSignal, guestPolicyFriendly, doorWindowLocks, electricalSafety, noPestSigns, parkingAvailable}.
  - .label is a topic phrase: 'Water pressure', 'Seepage/dampness', 'Geyser', 'Exhaust fans', 'Lift', 'Power backup', 'Mobile signal', 'Guest policy', 'Door/window locks', 'Electrical safety', 'Pest signs', 'Parking'.
  - int .weight: 3,3,1,1,2,2,1,1,3,3,2,1 (sum 23).
- CheckState {pass, fail, unknown}.
- Enums serialise by .name.

MODELS
- PhotoNote({required String id, required String note, String? blobId, required DateTime takenAt}).
  - Const. Has copyWith, toJson and factory PhotoNote.fromJson. takenAt is an ISO-8601 string.
- FlatCandidate({required String id, required String label, String address='', required CostInputs costInputs, double? noiseDb, double? latencyMs, double? downlinkMbps, double? facingDegrees, Map<InspectionItem,CheckState> checklist=const {}, List<PhotoNote> photoNotes=const [], String notes='', DateTime? createdAt}).
  - createdAt defaults to DateTime.now().
  - checklist and photoNotes are stored as unmodifiable copies.
  - A reading that is null, NaN or infinite counts as not measured.
  - CheckState stateOf(InspectionItem) returns unknown when the item is missing.
  - copyWith(...): passing null keeps the current value, so a reading cannot be cleared this way; build a new FlatCandidate instead.
  - toJson writes the checklist as {itemName: stateName}. factory FlatCandidate.fromJson(Map<String,dynamic>) accepts nested Map<dynamic,dynamic>, which is what Hive returns, and skips item or state names it does not recognise.
- ScoreWeights({double noise=15, double network=10, double sunlight=10, double inspection=35, double cost=30}).
  - Const. Only the ratios matter: weights are renormalised over the sub-scores that have data.
  - Has toJson and factory ScoreWeights.fromJson (missing keys fall back to the defaults).

RESULTS
- FlatScore (const) fields:
  - int total (0-100; 0 when no sub-score has data).
  - double? noise, network, sunlight, inspection, cost (0-100; null when there is no data).
  - TrueMonthlyCost trueCost.
  - NoiseVerdict? noiseVerdict, NetworkVerdict? networkVerdict.
  - Direction8? facing (the actual facing, not mirrored), String? sunlightReason.
  - List<InspectionItem> failedItems (unmodifiable, in enum order).
  - List<String> flags (unmodifiable).
- RankedFlat({required FlatCandidate candidate, required FlatScore score}).
- FlatRanking({required List<RankedFlat> flats, required String? bestValueId}).
  - flats is unmodifiable and sorted cheapest true cost first.
  - bestValueId is the id with the highest total; on a tie the cheaper flat wins; null when the input is empty.

SCORER (abstract final class FlatScorer, static members only)
- const Map<Direction8,(int,String)> sunPreference: E 100, NE 95, SE 85, N 80, NW 65, S 60, SW 45, W 40, each with a plain-English reason. W is 'Harsh afternoon heat; ...'.
- double noiseScore(double db): 100 at <=40, 0 at >=75, linear between.
- double? networkScore({double? latencyMs, double? downlinkMbps}): averages the parts that are present; null if both are missing.
  - Latency: 100 at <=30 ms, 0 at >=300 ms, linear.
  - Downlink: 100 at >=100 Mbps, 0 at <=2 Mbps, linear in log(Mbps), so 10 Mbps scores about 41.14.
- double sunlightScore(double facingDegrees, {bool southernHemisphere=false}). In the southern hemisphere the table is looked up with the mirrored direction.
- double? inspectionScore(Map<InspectionItem,CheckState>): weighted credit % where pass=1, unknown or missing=0.5, fail=0. Returns null if no item is marked pass or fail.
- double budgetCostScore(double monthlyTotal, double budget): 100 at <=0.8x budget, 0 at >=1.3x budget, linear. Throws ArgumentError if budget <= 0.
- FlatScore score(FlatCandidate, {double? budget, ScoreWeights weights=const ScoreWeights(), bool southernHemisphere=false}).
  - Without a budget the cost sub-score is null.
  - Throws ArgumentError if budget <= 0.
- FlatRanking rank(List<FlatCandidate>, {double? budget, ScoreWeights weights=const ScoreWeights(), bool southernHemisphere=false}).
  - Without a budget, cost is scored within the set: cheapest 100, most expensive 40, linear between. A single flat, or a set where every total is equal, gets 100.
  - Flats with equal costs keep their input order.

FLAG STRINGS, in this order:
- 'Loud street noise (72 dB)' when the noise verdict is loud.
- 'Poor network (320 ms latency, 1.5 Mbps)' when the network verdict is poor; only the parts that were measured are listed.
- '<Direction label>-facing: <reason>' when the sunlight score is below 50.
- 'Failed: <label lowercased>' for each failed item, e.g. 'Failed: seepage/dampness'.
- 'Over budget by Rs. 5,000/month' only when a budget is given and the overshoot is at least Rs. 1 after rounding to whole rupees.


## passport

import 'package:rentshield/core/passport/passport_watermark_service.dart';
Pure Dart and web-safe (checked with dart2js). Everything is top-level; there is no service class.

ENUM
- enum IdDocumentType { aadhaar, pan, officeId, passport, drivingLicence, other }
  - Each value has `final String label`: 'Aadhaar card', 'PAN card', 'Office ID card', 'Passport', 'Driving licence', 'Other ID document'.
  - Serialize by .name; read back with IdDocumentType.values.byName(name).

MODELS
- class RenterProfile
  - const RenterProfile({required String fullName, required String phone, required String email, required String employer, required String designation, required String currentAddress, String? permanentAddress, String? monthlyIncomeBand, String? emergencyContactName, String? emergencyContactPhone})
  - factory RenterProfile.fromJson(Map<String,dynamic>); Map<String,dynamic> toJson()
  - No copyWith.
- class PassportPurpose
  - const PassportPurpose({required String flatLabel, required String recipient, required DateTime validUntil})
  - fromJson / toJson; validUntil is stored as an ISO-8601 string.
  - Only the date part of validUntil is used, and that day itself counts as valid.
- class MaskRegion
  - factory MaskRegion({required double left, required double top, required double width, required double height}): fractions 0..1 of the displayed (EXIF-oriented) image.
  - left and top are clamped to 0..1. width and height are clamped to 0..(1-left) and 0..(1-top); a negative size becomes 0, an empty region that does nothing.
  - NaN or infinity throws ArgumentError.
  - Fields: left, top, width, height.
  - static const aadhaarNumberDefault = (0.2, 0.68, 0.6, 0.18)
  - static const aadhaarFirst8Default = (0.2, 0.68, 0.6*2/3, 0.18): hides the first 8 digits and leaves the last 4 visible.
  - fromJson (clamps) / toJson {'left','top','width','height'}; value ==, hashCode, toString.
- class IdDocumentInput (not persisted, so no JSON)
  - const IdDocumentInput({required IdDocumentType type, required String label, required Uint8List bytes, List<MaskRegion> maskRegions = const [], bool maskAadhaar = true})
  - bool get masksAadhaarNumber: maskAadhaar && type == aadhaar.
  - List<MaskRegion> get effectiveMaskRegions: the custom regions, plus aadhaarFirst8Default when masksAadhaarNumber is true.

TEXT HELPERS
- String watermarkText(PassportPurpose p): exactly 'FOR FLAT VERIFICATION ONLY — {flatLabel.trim()} — VALID UNTIL {dd MMM yyyy} — DO NOT REUSE' (em dashes; pdfSafe turns each into ' - ').
- String maskAadhaarNumber(String): '2341 2341 2346' -> 'XXXX XXXX 2346'.
  - Spaces and dashes are allowed.
  - Throws ArgumentError unless there are exactly 12 digits; does not check the checksum.
- bool isValidAadhaar(String): 12 digits (spaces/dashes allowed), first digit 2-9, valid Verhoeff checksum.
- int verhoeffCheckDigit(String digits): the check digit (0-9) to append. Throws ArgumentError on an empty or non-digit string.
- bool isValidPan(String): ^[A-Z]{5}[0-9]{4}[A-Z]$ after trim() and toUpperCase().
- String maskPan(String): 'ABCDE1234F' -> 'XXXXX1234X' (hides the letters, keeps the 4 digits). Throws ArgumentError if the PAN is invalid.

PIXEL OPERATIONS (synchronous, burned into the pixels)
- Uint8List redact(Uint8List imageBytes, List<MaskRegion> regions, {String? label})
  - Returns an opaque RGB PNG at the displayed size, with solid black boxes rounded outward to whole pixels (every pixel a region touches is blacked out).
  - The optional white label (e.g. 'MASKED') is drawn only in boxes big enough to hold it.
- Uint8List burnWatermark(Uint8List imageBytes, String text, {double opacity = 0.35})
  - Returns a JPEG (quality 85) with dark-ink, white-halo text repeated diagonally at -30 degrees over the whole image.
  - Images over 1600 px on the long edge are first scaled to exactly 1600 px.
  - text goes through pdfSafe.
  - Throws ArgumentError if opacity is outside (0, 1] or the text is blank.
- Both functions:
  - apply EXIF orientation and keep only the first frame;
  - composite any transparency onto white;
  - strip EXIF/GPS, the ICC profile and PNG text metadata.
- Bytes that cannot be decoded throw FormatException('Unsupported or corrupt image').

PDF
- Future<Uint8List> buildKycPack({required RenterProfile profile, required PassportPurpose purpose, required List<IdDocumentInput> documents, DateTime? generatedAt}): an A4 PDF built in memory.
  - Page 1, "Verified Renter Card":
    - statement 'Shared only for verification of {flat}; any other use is unauthorised.'
    - renter fields
    - purpose, recipient and validity
    - documents table
    - SHA-256 of each embedded JPEG, in groups of 8 hex characters
  - Then one page per document: cleaned as above, scaled to 1600 px or less, redacted with effectiveMaskRegions (labelled 'MASKED'), watermark burned in at 0.35, JPEG quality 85. Only these processed JPEGs are embedded, never the original bytes.
  - Every page has a vector diagonal watermark overlay (pw.Opacity, pw.Stack and rotated text, 9 copies, drawn as the page foreground) and a footer repeating the watermark text, plus pdfFooter.
  - An empty documents list is allowed.
  - Throws (as a Future error) ArgumentError for a blank flatLabel, a blank recipient, or a validUntil earlier than the generatedAt date.
  - An undecodable document throws FormatException('Unsupported or corrupt image', doc.label).


## sign

IMPORT: package:rentshield/core/sign/verification_and_clause_engine.dart (pure Dart, imports core/rules/state_rule_engine.dart for StateRule and pdf_kit's inr) and package:rentshield/core/common/pdf_text_extractor.dart. Public signatures are unchanged by the review; only behaviour changed (see fixes).

=== pdf_text_extractor.dart ===
String extractPdfText(Uint8List bytes)  // never throws; '' when nothing extractable -> fall back to OCR/paste; lines joined by '\n'

=== Shared ===
enum RiskLevel { green, amber, red }  // index increases with severity
RiskLevel worstLevel(Iterable<RiskLevel> levels)  // green if empty
const String kPleaseConfirm = '[please confirm]'

=== A) Ownership Cross-Checker ===
enum DocKind { ownerId, utilityBill, agreement, eStamp, other }
enum MatchLevel { match, partial, mismatch }
MatchLevel matchLevelFor(double score)  // match >= 0.85, partial >= 0.6, else mismatch
String normalizeName(String raw)
double jaroWinkler(String a, String b)
double nameSimilarity(String a, String b)  // 0..1. Given names must match exactly or by initial; Jaro-Winkler fuzzy only on surname pairs. A dropped first given name counts in full ('Sharma' vs 'Rajesh Sharma' = partial).
List<String> extractCandidateNames(String text, DocKind kind)  // best first, display strings as found
class FlatIdentifiers { const FlatIdentifiers({String? flat, String? tower, String? pin}); final String? flat /*'A1203'*/, tower /*'B'*/, pin /*'400076'*/; bool get isEmpty; toJson(); factory fromJson(Map) }
String normalizeFlatId(String raw); String normalizeTowerId(String raw)
FlatIdentifiers extractFlatIdentifiers(String text)
class CheckItem { const CheckItem({required String id, required String title, required RiskLevel level, required String detail}); toJson(); fromJson() }
class CrossCheckReport { const CrossCheckReport({required List<CheckItem> items, required Map<DocKind,String> ownerNamesFound, String? ownerName}); RiskLevel get overall; toJson(); fromJson() }
abstract final class OwnershipCrossCheck { static CrossCheckReport run({String? ownerIdText, String? utilityBillText, String? agreementText, String? eStampText, String? ownerNameOverride, String? expectedFlat, String? expectedTower, String? payeeAccountName}) }
  CheckItem ids: doc_missing_<kind>, name_unreadable_<kind>, name_<kindA>_vs_<kindB> (DocKind order), flat_missing_utilityBill, flat_missing_agreement, flat_consistency, flat_expected, tower_missing_agreement, tower_consistency, pin_consistency, payee_account. Red payee title: "Third-party payee: insist on paying the owner's own account".

=== B) WhatsApp Deal-Breaker Auditor ===
const String kUnknownSender = 'Unknown'
class ChatMessage { const ChatMessage({DateTime? at, required String sender, required String text}); toJson(); fromJson() }
List<ChatMessage> parseChat(String raw)  // Android, iOS, plain text -> one Unknown message; blank -> []
class DealTerms { const DealTerms({double? rent, double? deposit, double? depositMonths, double? token, double? brokerage, double? brokerageMonths, String? brokerageTrigger, double? maintenance, bool? maintenanceIncluded, String? possessionDate, int? lockInMonths, int? noticeMonths}); copyWith(...same named params); toJson(); fromJson() }
double? parseInrAmount(String text)  // '45k', '1.2L', '1.2 lakh', '₹45,000', 'Rs. 1,20,000', '1 crore'; rounded to the paisa
DealTerms extractDealTerms(List<ChatMessage> messages)
abstract final class DealFlagIds { tokenNoRefundTerms='token_no_refund_terms', tokenNonRefundable='token_non_refundable', possessionDateMissing='possession_date_missing', verbalPromise='verbal_promise', brokerageTriggerAmbiguous='brokerage_trigger_ambiguous', cashOrThirdParty='cash_or_third_party_payment', pressureTactic='pressure_tactic', maintenanceUnclear='maintenance_unclear', depositRefundTimingMissing='deposit_refund_timing_missing' }
class DealBreakerFlag { const DealBreakerFlag({required String id, required RiskLevel severity, required String title, required String explanation, required String evidence}); toJson(); fromJson() }
List<DealBreakerFlag> audit(List<ChatMessage> messages)  // red first; [] for empty chat
String buildConfirmationMessage(DealTerms terms, List<DealBreakerFlag> flags, {String? tenantName, String? counterpartyName, String? flatLabel, int tokenRefundDays = 7})  // send via whatsAppLink(msg, phoneDigits: ...)

=== C) Agreement Trap Scanner ===
enum TrapMode { present, absent, computed }
class AgreementTrap { const AgreementTrap({required String id, required String title, required String category, required RiskLevel severity, required TrapMode mode, required List<RegExp> patterns, List<RegExp> requireAll = const [], List<RegExp> unless = const [], String? computed, List<String> states = const ['*'], required String explanation, required String amendment, String? greenTitle, String? stateNote}); bool appliesTo(String stateCode); factory fromJson(Map) /*FormatException*/; toJson() }
class AgreementTerms { const AgreementTerms({double? rent, double? deposit, int? tenantNoticeDays, int? landlordNoticeDays, int? lockInMonths, double? escalationPct, int? leaseMonths, int? depositRefundDays, int? rentRevisionNoticeDays}); toJson(); fromJson() }
class TrapFinding { const TrapFinding({required String trapId, required String title, required RiskLevel severity, required String category, required String explanation, required String amendment, required String snippet, String? stateNote}); toJson(); fromJson() }
class ScanReport { const ScanReport({required List<TrapFinding> findings, required AgreementTerms terms, required String stateCode, required DateTime scannedAt, String trapsVersion = ''}); int get redCount, amberCount, greenCount, score /*min(100, clamp(100-15r-6a,0,100)+2g)*/; toJson() /*includes counts+score*/; fromJson() }
String normalizeAgreementText(String raw)  // also maps 'INR'/'Rupees' before a figure to 'Rs'
AgreementTerms extractAgreementTerms(String text)
class AgreementTrapScanner { AgreementTrapScanner(List<AgreementTrap> traps, {String version = ''}); factory AgreementTrapScanner.fromJsonString(String source) /*FormatException on duplicate id, bad regex, unknown mode/computed/stateNote*/; final List<AgreementTrap> traps; final String version; ScanReport scan(String text, StateRule rule, {DateTime? now}); static String buildAmendmentMessage(TrapFinding finding, {String? landlordName}) /*ArgumentError for green*/; static String buildNegotiationMessage(ScanReport report, {String? landlordName, String? tenantName, String? flatLabel, bool includeAmber = true}) }
Trap ids (44): asymmetric_lock_in, asymmetric_notice, painting_deduction_fixed, cleaning_charges_fixed, deposit_refund_timeline_missing, refund_after_new_tenant, deposit_forfeiture_entire, non_refundable_deposit_portion, rent_hike_discretion, escalation_above_10, auto_renewal_with_hike, utility_disconnection, entry_without_notice, duplicate_keys_retained, deductions_sole_discretion, unilateral_term_change, structural_repairs_tenant, property_tax_on_tenant, society_fees_on_tenant, early_exit_full_lockin_rent, late_interest_high, late_fee_per_day, overstay_penalty, far_jurisdiction, landlord_appointed_arbitrator, eviction_without_cause, unlimited_indemnity, as_is_no_inventory, wear_and_tear_missing, electricity_rate_arbitrary, water_flat_rate, cash_only_no_receipt, brokerage_on_renewal, stamp_registration_cost_tenant, guest_ban, police_verification_missing, registration_missing, deposit_above_cap, rent_revision_notice_short, deposit_refund_late, complaint_restriction, subletting_ban, replacement_new_for_old, maintenance_hike_tenant.
Load with: AgreementTrapScanner.fromJsonString(await rootBundle.loadString('assets/data/agreement_traps.json')).


## vault

=== lib/core/vault/evidence_service.dart (import 'package:rentshield/core/vault/evidence_service.dart') ===
String newRecordId()  // 32 lowercase hex chars from Random.secure (128-bit)

class GeoPoint { const GeoPoint({required double lat, required double lng, double? accuracyM}); String get label /* "19.076000, 72.877700 (+/-5 m)"; a non-finite accuracy is left out */; toJson(); factory fromJson(Map) }
enum EvidenceKind { moveIn, moveOut, meterReading, repair, other }
enum ItemCondition { good, fair, damaged, missing, notApplicable }  // .label: 'Good','Fair','Damaged','Missing','N/A'
class InspectionRoom { const InspectionRoom({required String name, required List<String> items}); }
const List<InspectionRoom> kInspectionRooms  // in order: Living Room, Kitchen, Bedroom 1, Bedroom 2, Bathroom 1, Bathroom 2, Balcony, Utility Meters (items 'Electricity meter','Water meter','Piped gas meter','DG / power backup meter'); 4-7 items each

class EvidenceRecord {
  EvidenceRecord({required String id, required EvidenceKind kind, required String room, required String title, String note = '', required DateTime capturedAtUtc /* stored .toUtc() */, GeoPoint? geo, String? photoBlobId, String? photoSha256, String? meterType, double? meterValue, ItemCondition? condition, String? pairedWithId, required String recordDigest});
  // all fields are final, with the same names
  EvidenceRecord copyWith({String? note, ItemCondition? condition, String? pairedWithId, String? photoBlobId}); // only the unsealed annotations, so the digest stays valid
  Map<String,dynamic> toJson(); factory EvidenceRecord.fromJson(Map<String,dynamic>);
}
Sealed fields: kind, room, title, capturedAtUtc (ms), geo lat/lng (6dp), photoSha256, meterType, meterValue (3dp). Not sealed: id, note, condition, pairedWithId, photoBlobId, geo.accuracyM.

class VerificationResult { const VerificationResult({required bool? photoOk, required bool digestOk}); final bool? photoOk /* null = no photo bytes supplied */; final bool digestOk; bool get ok /* digestOk && photoOk != false */; }

class EvidenceService { const EvidenceService();
  String sha256Hex(Uint8List bytes);
  EvidenceRecord createRecord({required EvidenceKind kind, required String room, required String title, Uint8List? photoBytes, String? photoBlobId, GeoPoint? geo, DateTime? now, String note = '', String? meterType, double? meterValue, ItemCondition? condition, String? pairedWithId, String? id});
    // throws ArgumentError for a non-finite meterValue, or a geo fix outside lat -90..90 / lng -180..180, or with a negative or non-finite accuracyM
  String canonicalPayload(EvidenceRecord r); // "v1|kind|room|title|capturedAtUtcISO(ms,Z)|lat,lng(6dp)|photoSha256|meterType|meterValue(3dp)"; nulls are empty; in room, title, photoSha256 and meterType, '\' becomes '\\' and '|' becomes '\|'
  VerificationResult verify(EvidenceRecord record, {Uint8List? photoBytes});
}

class ItemCheck { const ItemCheck({required ItemCondition condition, String note = ''}); toJson(); fromJson(); }
class RoomChecklist { RoomChecklist({required String room, Map<String, ItemCheck> items = const {}}); final Map<String,ItemCheck> items /* unmodifiable, insertion-ordered */; RoomChecklist withItem(String item, ItemCheck check); toJson(); fromJson(); }

enum TicketCategory { plumbing, electrical, appliance, structural, pest, internet, other }  // .label, e.g. 'Leak / plumbing'
enum TicketStatus { open, notified, acknowledged, inProgress, resolved, rejected }  // .label; bool get isClosed (resolved|rejected)
Allowed transitions: open->{notified, acknowledged, inProgress, resolved, rejected}; notified->{acknowledged, inProgress, resolved, rejected}; acknowledged->{inProgress, resolved, rejected}; inProgress->{resolved, rejected}; resolved->{open}; rejected->{open}.
class TicketEvent { TicketEvent({required DateTime at, required TicketStatus status, String note = ''}); toJson(); fromJson(); }
class MaintenanceTicket {
  MaintenanceTicket({required String id, required String title, required TicketCategory category, String description = '', required DateTime reportedAt, TicketStatus status = TicketStatus.open, List<String> evidenceIds = const [], List<TicketEvent> history = const [], int slaDays = 7});
  factory MaintenanceTicket.report({required String title, required TicketCategory category, String description = '', List<String> evidenceIds = const [], int slaDays = 7, String? id, DateTime? now}); // status open plus one 'Reported' event
  String get shortRef /* '#' + first 8 chars of id */; DateTime get dueBy /* reportedAt + slaDays (UTC) */; Set<TicketStatus> get allowedNext; DateTime? get closedAt;
  int daysOpen([DateTime? now]); bool isOverdue([DateTime? now]);
  MaintenanceTicket transition(TicketStatus newStatus, {String note = '', DateTime? now}); // throws StateError if the move is not allowed
  MaintenanceTicket copyWith({String? title, TicketCategory? category, String? description, List<String>? evidenceIds, int? slaDays});
  toJson(); fromJson();
}
String buildRepairNoticeMessage(MaintenanceTicket ticket, LeaseTerms lease, {String? photoSha256, bool preExisting = false, DateTime? now});
  // stamp format: "Date/time: 28 Nov 2026, 10:00 AM IST (28 Nov 2026, 04:30 UTC)"; dates use the IST calendar day; formatting is pinned to en_US
String buildRepairFollowUpMessage(MaintenanceTicket ticket, LeaseTerms lease, {DateTime? now}); // throws StateError for a resolved or rejected ticket
  // both return plain text; send with whatsAppLink(text, phoneDigits: lease.landlordPhone)
Future<Uint8List> buildDay1ConditionReportPdf({required LeaseTerms lease, required List<RoomChecklist> checklists, required List<EvidenceRecord> records, required Map<String, Uint8List> photoBytesById /* keyed by photoBlobId */, DateTime? generatedAt});
  // the integrity appendix prints each record's full canonical payload, id, digest and photo hash
Shared PDF helpers (also used by the Exit engine):
  Uint8List? downscaleJpeg(Uint8List bytes, {int maxPx = 600, int quality = 75}); // null if undecodable; applies EXIF orientation without a full-size copy
  pw.Widget evidenceThumbnail(Uint8List? photoBytes, {double width = 160, double height = 120}); // the image, or placeholder text
  String pdfClip(String text, [int max = 500]); // clips free text for one table cell or card, ending with "..."
  pw.Widget pdfFlexTable(List<String> headers, List<List<String>> rows, List<double> flex); // pdfTable styling with fixed relative column widths; applies pdfSafe
  String groupedHex(String hex); // groups of 16 chars separated by spaces
  String integrityLabel(EvidenceRecord r, Uint8List? photoBytes); // 'Photo and record verified' | 'PHOTO HASH MISMATCH' | 'RECORD DIGEST MISMATCH' | 'Photo file unavailable - hash retained' | 'Record digest verified'

=== lib/core/exit/deposit_refund_engine.dart ===
const int kRequestedRefundDays = 30;
enum DeductionCategory { unpaidRent, unpaidUtility, agreedDamage, disputed }  // .label
class DeductionItem { DeductionItem({required String id, required String label, required double amount, required DeductionCategory category, List<String> evidenceIds = const [], String note = ''}); copyWith({label, amount, category, evidenceIds, note}); toJson(); fromJson(); }
class RefundComputation {
  factory RefundComputation.compute({required double deposit, required List<DeductionItem> items, required DateTime handoverDate, required StateRule rule, double delayInterestPctPa = 0}); // throws ArgumentError for negative or non-finite amounts
  final double deposit, unpaidRent, unpaidUtilities, agreedDeductions, disputedTotal, netRefundable, tenantOwes, delayInterestPctPa, interestPerDayAfterDue;
  final List<DeductionItem> items; final DateTime handoverDate; final DateTime dueDate /* date-only: handover + rule.depositRefundDays, or +30 when null; a UTC handover stays UTC */; final bool dueDateIsStatutory;
  String get dueDateLabel /* 'statutory'|'requested' */; double get acceptedDeductions; List<DeductionItem> get disputedItems;
  toJson(); factory fromJson(); // the full constructor RefundComputation({...all fields}) is also public
}
  Rounding: every amount, the deposit included, is rounded to the paisa. Output shows whole rupees as "Rs. 1,00,000" and keeps paise otherwise ("Rs. 3,000.50"), so printed lines add up. The per-day interest is always shown with paise.
enum ComparisonVerdict { unchanged, normalWearAndTear, damage, improved }  // .label
class MoveOutComparison { const MoveOutComparison({required String moveInRecordId, String? moveOutRecordId, required String room, required String title, required ComparisonVerdict verdict, String note = ''}); toJson(); fromJson(); }
class MeterClosing { const MeterClosing({required String meterType, required double openingValue, required double closingValue}); double get unitsConsumed; toJson(); fromJson(); }
List<String> refundLegalBasis(LeaseTerms lease, StateRule rule, RefundComputation c, {DateTime? now}); // state-tailored paragraphs, also used in the PDF; "falls"/"fell due" is decided by calendar day; an unregistered MH lease cites "the leave and licence agreement read with Section 55 ..." instead of rule.demandCitation
Future<Uint8List> buildMoveOutDemandPdf({required LeaseTerms lease, required StateRule rule, required RefundComputation computation, required List<MoveOutComparison> comparisons, required Map<String, EvidenceRecord> recordsById, required Map<String, Uint8List> photoBytesById, List<MeterClosing> meters = const [], String? refundAccountDetails, DateTime? generatedAt});
  // the forum is invoked for recovery only when netRefundable > 0; with no money demanded but disputed claims, the letter says "If you pursue the rejected claims, I shall contest them before the <forum>."
String buildRefundDemandWhatsApp(LeaseTerms lease, RefundComputation c, StateRule rule);


## shared

import 'package:rentshield/core/shared_flat/handover_ledger.dart';  (pure Dart, web + VM; no flutter/dart:io imports)

CONVENTIONS: A flatmate occupies every day from moveIn (inclusive) up to the day BEFORE moveOut. On a handover date the outgoing person has already left and the incoming person occupies that day. Time of day is ignored. Money is double rupees, but the maths runs in integer paise. Each part is rounded to the paisa and the LAST participant (in input order) absorbs the remainder, so the parts sum exactly to the total. For bills of a few paise, where the remainder would go negative, the excess is taken back from the earlier parts that were rounded up the most (ties: later participant first), so no share ever has the opposite sign of its bill. Every output amount is already rounded to the paisa. A NaN or infinite money input throws ArgumentError; in lenient DepositChain mode it gives a warning instead.

== Flatmates ==
class Flatmate (immutable, non-const constructor; throws ArgumentError if roomWeight <= 0, NaN or infinite, or if moveOut is before moveIn)
  Flatmate({required String id, required String name, String roomLabel = '', double roomWeight = 1.0, required DateTime moveIn, DateTime? moveOut, String? phone})
  int occupiedDaysIn(DateTime month)   // days of that calendar month in [moveIn, moveOut); handles leap years; 0 if moveIn is after the month or moveOut is on or before the 1st
  Flatmate copyWith({String? name, String? roomLabel, double? roomWeight, DateTime? moveIn, DateTime? moveOut, String? phone})   // id is fixed; cannot clear moveOut or phone back to null (build a new Flatmate for that)
  Map<String,dynamic> toJson(); factory Flatmate.fromJson(Map<String,dynamic>)

== Monthly split ==
enum BillCategory { rent, cook, maid, wifi, electricity, gas, water, maintenance, other }
enum SplitMode { weighted, equal, custom }
  weighted = amount*(w_i*d_i)/sum(w*d); equal = amount*d_i/sum(d); custom = customShares used as relative weights, occupancy ignored, people missing from the map pay 0.
class SharedBill (const)
  SharedBill({required String id, required String label, required BillCategory category, required double amount /* may be negative for a credit */, required SplitMode splitMode, Map<String,double>? customShares, String? payerId})
  payerId = the flatmate who paid the whole bill; null means each person paid their own share, so the bill creates no debts.
  toJson / fromJson
class MonthlySplit (const)
  fields: DateTime month (1st of month), int daysInMonth, Map<String,int> occupiedDays, Map<String,double> perFlatmate (every flatmate passed in, zeros included), Map<String, Map<String,double>> perBill (participants with a non-zero weight; each bill sums exactly to its amount), Map<String,String> payers (billId -> payerId)
  toJson / fromJson
MonthlySplit computeMonthlySplit(List<SharedBill> bills, List<Flatmate> flatmates, DateTime month)
  Throws ArgumentError for: duplicate flatmate or bill ids; a NaN or infinite amount; a payer or custom-share id that is not a flatmate; a negative or non-finite custom share; a bill with nobody to share it (no occupancy that month, or all custom shares 0).

== Ledger ==
enum LedgerEntryKind { billPayment, reimbursement, depositToLandlord, depositBuyIn, depositRefund }, each with `final bool affectsBalances` (true only for billPayment and reimbursement)
class LedgerEntry (const)
  LedgerEntry({required String id, required DateTime date, required String fromId, required String toId, required double amount, String note = '', required LedgerEntryKind kind})
  toJson / fromJson
class Transfer (const): Transfer({required String fromId, required String toId, required double amount})   // fromId pays toId; toString()
Map<String,double> computeBalances(List<MonthlySplit> splits, List<LedgerEntry> entries)
  Positive = is owed. Each bill share is owed to that bill's payer. billPayment and reimbursement entries credit fromId and debit toId. Deposit kinds are ignored. Result sums to exactly 0. Throws ArgumentError for a NaN or infinite entry amount.
List<Transfer> settleUp(Map<String,double> balances)
  Balances are first rounded to the paisa, so floating-point noise is ignored. Greedy: the largest debtor pays the largest creditor; ties go to the earlier map key. At most n-1 transfers, each amount > 0 and rounded to the paisa. Throws ArgumentError if balances do not sum to 0 within Rs. 0.01, or a balance is NaN or infinite. A tolerated 1-paisa drift stays with one flatmate.

== Deposit chain ==
enum DepositEventKind { paidToLandlord, buyIn, refundFromLandlord, adjustment }, each with `final String label` ('Paid to landlord', 'Stake buy-in', 'Refund from landlord', 'Adjustment')
class DepositChainEvent (const named constructors)
  DepositChainEvent.paidToLandlord({required String id, required DateTime date, required String flatmateId, required double amount, String? note})
  DepositChainEvent.buyIn({required String id, required DateTime date, required String buyerId, required String sellerId, required double amount, String? note})
  DepositChainEvent.refundFromLandlord({required String id, required DateTime date, required String flatmateId, required double amount, String? note})
  DepositChainEvent.adjustment({required String id, required DateTime date, required String flatmateId, required double amount /* signed: + top-up, - deduction */, required String note})
  fields: String id, DateTime date, DepositEventKind kind, String flatmateId (holds the buyer for buyIn), String? sellerId (non-null only for buyIn), double amount, String? note
  toJson / fromJson
class DepositLink (const): String fromId, String toId, double amount, DateTime date, DepositEventKind kind
  A link records money moving fromId -> toId: paidToLandlord is flatmate -> landlord; buyIn is buyer -> seller; refund is landlord -> flatmate; adjustment is flatmate -> landlord with a signed amount (negative for a deduction). amount is what was actually applied after clamping.
class DepositChainState (const): Map<String,double> stakes (everyone who appeared, zeros included, never negative), double totalWithLandlord, List<DepositLink> links (chronological), List<String> warnings. Invariant: sum of stakes == totalWithLandlord, for any event order.
abstract final class DepositChain
  static const String landlordId = 'landlord'
  static DepositChainState compute(List<DepositChainEvent> events, {bool strict = false})
  Events are applied in date order (full DateTime comparison); equal instants keep list order. In lenient mode these cases add a warning and the event is clamped or skipped; in strict mode they throw ArgumentError: a buy-in larger than the seller's stake (clamped to the stake); a refund larger than the stake (clamped); a deduction that would go below 0 (clamped to 0); a NaN or infinite amount (skipped); a non-adjustment amount that is not positive (skipped); buyer == seller (skipped).

== Depreciation ==
class SharedAsset (non-const constructor; throws ArgumentError if price < 0 or non-finite; life outside 6-120; salvage outside 0-50; any owner share < 0 or NaN, or shares summing to more than 1)
  SharedAsset({required String id, required String name, required double purchasePrice, required DateTime purchaseDate, int usefulLifeMonths = 60, double salvagePct = 10, Map<String,double> ownerShares = const {}})
  static const int minUsefulLifeMonths = 6, maxUsefulLifeMonths = 120; static const double maxSalvagePct = 50.0
  double get salvageValue   // purchasePrice * salvagePct / 100
  int monthsUsed(DateTime asOf)   // whole elapsed months. A month completes on the same day of the month, or on the month's last day if that day does not exist. Time of day is ignored. 0 on or before purchase, including a purchase after asOf.
  double currentValue(DateTime asOf)   // price - (price - salvage)*min(monthsUsed/life, 1); never below salvage; full price before the purchase date; not rounded
  double buyOutValue(String ownerId, DateTime asOf)   // currentValue * owner share, rounded to the paisa; 0 for a non-owner
  SharedAsset copyWith({String? name, double? purchasePrice, DateTime? purchaseDate, int? usefulLifeMonths, double? salvagePct, Map<String,double>? ownerShares}); toJson / fromJson

== Handover ==
class AssetBuyOut (const): SharedAsset asset, int monthsUsed, double currentValue (paisa-rounded), double outgoingShare, double fractionTaken, double amount (= currentValue*outgoingShare*fractionTaken, paisa-rounded); toJson / fromJson
class SettlementLine (const): SettlementLine({required String label, required double amount, required String payerId, required String payeeId}); toJson / fromJson
class HandoverResult (const): String outgoingId, String incomingId, DateTime handoverDate, int daysInMonth, int outgoingDays, int incomingDays, double monthlyRentShare, bool outgoingPrepaidMonth, double rentProRataOutgoing, double rentProRataIncoming, Map<String,double> utilitiesOutgoing, Map<String,double> utilitiesIncoming, double reimbursementIncomingToOutgoing, double depositBuyIn, List<AssetBuyOut> assetBuyOuts, double netIncomingPaysOutgoing, List<SettlementLine> lines; toJson / fromJson
abstract final class HandoverSettlement
  static HandoverResult compute({required Flatmate outgoing, required Flatmate incoming, required DateTime handoverDate, required double monthlyRentShare, Map<String,double> utilityShares = const {} /* label -> the room's full-month share */, required bool outgoingPrepaidMonth, required double outgoingDepositStake, bool incomingBuysDeposit = true, List<SharedAsset> assets = const [], Map<String,double> buyOutFractions = const {} /* assetId -> 0..1, default 1.0 */})
  Day counts: outgoingDays = handoverDate.day - 1; incomingDays = the rest of the month (leap February gives 29). The outgoing portion is rounded to the paisa and the incoming portion absorbs the remainder.
  Reimbursement = the incoming person's pro-rata rent + utilities, only when outgoingPrepaidMonth; otherwise 0, though the pro-rata amounts are still returned.
  Assets the outgoing person owns none of, or with a zero buy-out, are skipped.
  lines = only non-zero items, all paid by incoming to outgoing; net = sum of lines.
  Throws ArgumentError if: outgoing and incoming are the same person; handoverDate is before outgoing.moveIn; any amount is negative or non-finite; a buy-out fraction is outside 0..1.

== Outputs ==
Future<Uint8List> buildFlatmateExitSettlementPdf({required HandoverResult result, required Flatmate outgoing, required Flatmate incoming, required List<Flatmate> remaining, required DepositChainState chain, String? flatLabel, DateTime? generatedAt})
  "Flatmate Exit & Settlement" PDF built in memory. Every string goes through pdfSafe.
String buildSettlementWhatsApp(HandoverResult result, Flatmate outgoing, Flatmate incoming)   // plain text ending with kLegalDisclaimerShort; the UI passes it to whatsAppLink(text, phoneDigits: outgoing.phone)


## tax

=== lib/core/tax/rent_tds_engine.dart ===
(re-exports LandlordResidency {resident, nri} and LeaseTerms from common/lease_terms.dart)

enum PaymentMode { upi, neft, imps, cheque, cash, other }  // .label: 'UPI','NEFT','IMPS','Cheque','Cash','Other'; JSON uses .name
class RentPayment  // immutable
  RentPayment({required String id, required DateTime month /*normalised to the 1st*/, required double amount, required DateTime paidOn, required PaymentMode mode, String? reference /*UTR/cheque no*/, String? note})
  copyWith({...same fields}), Map<String,dynamic> toJson(), factory RentPayment.fromJson(Map<String,dynamic>)
class TaxYear
  const TaxYear(int startYear); factory TaxYear.forDate(DateTime)
  int startYear; DateTime start (1 Apr); DateTime end (31 Mar of next year, date only); String label ('2026-27'); List<DateTime> months (Apr..Mar, 1st of month); bool contains(DateTime); ==/hashCode by startYear

enum TdsBasis { monthsAboveThreshold /*default*/, entirePeriodOnceTriggered /*conservative toggle*/ }
class LandlordShare
  const LandlordShare({required String name, String? pan, double share = 1.0, LandlordResidency residency = resident}); bool get hasPan; toJson/fromJson
class TdsProfile
  const TdsProfile({LandlordResidency landlordResidency = resident, bool landlordPanAvailable = true, bool form121Submitted = false /*honoured only for an owner WITH PAN*/, List<LandlordShare> owners = const [] /*empty = one 100% owner named 'Landlord' described by the two landlord* fields; explicit owners use their own residency and pan*/, double tenantShare = 1.0, TdsBasis basis = monthsAboveThreshold, double? lowerDeductionCertificateRatePct /*NRI only, needs PAN*/, double nriSurchargePct = 0 /*0/10/15/25*/})
  copyWith(...), toJson(), fromJson()
class TdsActuals
  const TdsActuals({DateTime? deductedOn /*its month sets the Form 141 due date*/, DateTime? depositedOn /*deposit with null deductedOn = deducted on time*/, DateTime? certificateIssuedOn, double? amountDeducted}); toJson/fromJson

enum TdsRegime { notApplicable, resident393_1, nri393_2, exemptForm121 }
enum TdsStatus { notRequired, upcoming, deductThisMonth, depositDue, overdue, completed }
enum TdsSeverity { info, warning, critical }   // critical = red: any NRI owner, or overdue
class OwnerTds { LandlordShare owner; TdsRegime regime; double ratePct; double base; double tds /*whole rupees*/; bool capped; List<DateTime> triggerMonths; }
class InterestEstimate { double nonDeduction; double lateDeposit; int nonDeductionMonths; int lateDepositMonths; double get total; int get monthsLate /*max of the two*/; static const none; }
class NriMonthTds { DateTime month; double rent; double tds; DateTime depositDue /*7th of next month; March -> 30 April*/; }
class TdsResult {
  TdsRegime regime; bool get applicable (resident393_1 || nri393_2); double ratePct (highest payee rate, 0 if none);
  List<OwnerTds> perOwner; double totalTds;
  DateTime? deductionMonth, deductionDueDate, form141DueDate /*30 days after the end of the month the deduction is made: deductionMonth, or the month of actuals.deductedOn*/, form132DueDate /*form141DueDate + 15 days*/;  // non-null only when a resident payee owes TDS
  InterestEstimate interest (resident part only); TdsStatus status; TdsSeverity severity; int? daysToForm141 (negative when overdue; null when n/a or completed);
  String bannerTitle, bannerDetail; List<String> warnings; List<String> form141Checklist (8 steps, empty unless 393(1) applies); List<NriMonthTds> nriMonthly }

abstract final class RentTdsEngine
  static const double threshold = 50000, residentRatePct = 2, noPanRatePct = 20, nriBaseRatePct = 30, cessPct = 4, nonDeductionInterestPct = 1, lateDepositInterestPct = 1.5
  static TdsResult compute({required Map<DateTime,double> monthlyRent /*month -> rent for that month or the prorated rent of a part month*/, required DateTime tenancyStart, required DateTime tenancyEnd, required TdsProfile profile, required TaxYear taxYear, TdsActuals? actuals, DateTime? asOf})
    // The threshold is tested on the monthly rent RATE: a part month at either edge of the tenancy is tested at max(own rent, adjacent full month's rent), or at the tenancy's average monthly rent when no full month is next to it. The base uses the actual amounts.
    // throws ArgumentError: tenantShare or owner share outside (0,1], negative/NaN rent, tenancyEnd before tenancyStart, surcharge < 0, certificate rate outside 0-100

int monthsOrPart(DateTime from, DateTime to)   // 31 Mar->30 Apr = 1, 31 Mar->15 May = 2, 31 Mar->15 Jun = 3; 0 if to <= from
Map<DateTime,double> rentScheduleFromLease(LeaseTerms lease, {Map<DateTime,double> hikes = const {}})  // keyed by the calendar month each lease month starts in; escalation compounds every 12 months; a hike sets rent from that month onward

=== lib/core/tax/hra_receipt_pdf.dart ===
enum ReceiptPeriod { monthly, quarterly }
const double kHraLandlordPanLimit = 100000; const double kRevenueStampLimit = 5000;
class HraReceipt  // built only by buildHraReceipts
  DateTime periodStart; DateTime get periodEnd; ReceiptPeriod period; List<RentPayment> payments (sorted); TaxYear get taxYear; int get quarter (1 = Apr-Jun .. 4 = Jan-Mar);
  String get receiptNo ('HRA/2026-27/M01'..'M12' or 'HRA/2026-27/Q1'..'Q4'); String get periodLabel ('April 2026' / 'Q1 FY 2026-27 (Apr 2026 - Jun 2026)');
  double get amount, cashAmount; bool get needsRevenueStamp (cash > 5000); String get amountInWords
List<HraReceipt> buildHraReceipts(List<RentPayment> payments, {ReceiptPeriod period = monthly})
List<String> hraReceiptWarnings({String? landlordPan, required List<RentPayment> payments})  // one warning per tax year with rent > Rs 1,00,000 and no PAN
String numberToIndianWords(int n)   // 0 -> 'Zero', 100000 -> 'One Lakh', 1234567 -> 'Twelve Lakh Thirty Four Thousand Five Hundred Sixty Seven'; ArgumentError if negative
String rupeesInWords(double amount) // 'Rupees Fifty Two Thousand Five Hundred Only'; 1001.5 -> 'Rupees One Thousand One and Fifty Paise Only'
Future<Uint8List> buildHraReceiptsPdf({required String tenantName, required String landlordName, String? landlordPan, required String propertyAddress, required List<RentPayment> payments, ReceiptPeriod period = monthly, DateTime? generatedAt})  // the Future fails with ArgumentError if payments is empty
