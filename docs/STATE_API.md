# RentShield state layer API (lib/state/*_controller.dart)

AppState fields: `tenancy`, `hunt`, `sign`, `evidence`, `ledger`, `tax`, `exit` (order of `controllers`).
Every mutation is async and calls `commit()`. Engine results are computed getters. Blobs: hunt photos `hunt_<id>`,
ID scans `id_<id>`, evidence photos `ev_<id>`. Cross-controller getters only notify their own controller — use
`AppState.listenable` (or `Listenable.merge`) on screens that combine controllers. Read the source for details.

## HuntController(services, tenancy) — 'hunt'
- Fields: `flats` List<FlatCandidate>, `budget` double?, `weights` ScoreWeights, `profile` RenterProfile?, `purpose` PassportPurpose?, `idDocs` List<StoredIdDoc>.
- Getters: `ranking` FlatRanking, `canAddFlat`, `flatById(id)`, `photoBytes(blobId)`.
- Methods: `Future<bool> saveFlat(FlatCandidate)` (false = blocked by free limit), `removeFlat(id)`, `Future<PhotoNote> addPhotoNote(flatId, bytes, note)`, `removePhotoNote(flatId, noteId)`, `setBudget(double?)`, `setWeights`, `selectForSign(flatId)` (-> tenancy.moveToSign), `setProfile`, `setPurpose`, `Future<StoredIdDoc> addIdDoc({type, label, bytes, maskRegions, maskAadhaar})`, `updateIdDoc`, `removeIdDoc`, `Future<Uint8List> buildKycPdf()` (StateError without profile/purpose).
- `StoredIdDoc{id, type, label, blobId, maskRegions, maskAadhaar}` + copyWith.

## SignController(services, tenancy) — 'sign'
- `static docKinds = [DocKind.ownerId, utilityBill, agreement, eStamp]`; `scanner`.
- Pre-Token: `docText(kind)`, `setDocText(kind, text)`, `Future<String?> importDocument(kind, PickedMedia)` (null = success, else "paste instead" message), `ownerNameOverride`/`setOwnerNameOverride`, `payeeAccountName`/`setPayeeAccountName`, `expectedFlat`/`expectedTower`/`setExpectedFlat({flat, tower})`, `crossCheck` CrossCheckReport.
- Chat: `chatRaw`/`setChat(raw)`, `chatMessages`, `chatFlags`, `dealTerms`, `confirmationMessage`.
- Trap Scanner: `stateCode`/`setStateCode(code)` (via tenancy), `ScanReport? trapReport`, `unresolvedRedFindings`, `resolvedTrapIds`, `setTrapResolved(trapId, bool)`, `amendmentMessage(TrapFinding)`, `String? negotiationMessage`.
- Activate Lease: `LeaseTerms draft`, `draftEdited`, `updateDraft(LeaseTerms)`, `resetDraft()`, `List<String> draftErrors`, `Future<List<String>> activateLease()` (empty = activated, stage -> live).
- Alerts (Sign stage, critical): `sign_red_crosscheck` (subTab 0), `sign_red_clauses` (subTab 1).

## EvidenceController(services, tenancy) — 'evidence'
- Fields: `records`, `checklists` Map<String, RoomChecklist>, `tickets`.
- Getters: `recordById`, `recordsOf(kind, {room})`, `day1Records`, `meterReadings`, `checklistFor(room)`, `roomsMissingDay1`, `photoBytes(blobId)`, `photosOf(records)`, `ticketById`, `openTickets`.
- Records: `Future<EvidenceRecord> capturePhoto({kind, room, title, bytes, note, condition, pairedWithId, meterType, meterValue})` (GPS when available), `addMeterReading({meterType, value, bytes?})`, `annotate(id, {note, condition})`, `deleteRecord(id)`, `VerificationResult verify(id)`, `setChecklistItem(room, item, condition, {note})`, `Future<Uint8List> day1Pdf()` (StateError without lease).
- Tickets: `addTicket({title, category, description, evidenceIds, slaDays})`, `updateTicket`, `removeTicket`, `transitionTicket(id, status, {note})` (StateError on invalid), `String? repairNoticeMessage(id, {preExisting})`, `String? followUpMessage(id)`.
- Alerts: `ticket_overdue_<id>` (warning, subTab 1), `tickets_open` (info, subTab 1), `day1_incomplete` (warning, subTab 0).
- Helpers: `demoMoveInRecordId(room)`, `demoMoveOutRecordId(room)`.

## LedgerController(services, tenancy) — 'ledger'
- Fields: `flatmates`, `meId`, `bills` Map<DateTime(1st of month), List<SharedBill>>, `entries`, `depositEvents`, `assets`, `HandoverPlan? handoverPlan`.
- Getters: `flatmateById`, `me`, `billMonths`, `billsFor(month)`, `MonthlySplit? splitFor(month)`, `splits`, `balances` (positive = is owed), `myBalance`, `settleUpTransfers`, `depositChain`, `HandoverResult? handoverResult`, `String? settlementWhatsApp`.
- Methods: `saveFlatmate`, `removeFlatmate`, `setMe`, `saveBill(month, bill)` (ArgumentError if unsplittable), `removeBill(month, id)`, `saveEntry`/`removeEntry`, `saveDepositEvent`/`removeDepositEvent`, `saveAsset`/`removeAsset`, `setHandoverPlan(HandoverPlan?)`, `Future<Uint8List> settlementPdf()` (StateError without plan).
- `HandoverPlan{outgoingId, incomingId, date, outgoingPrepaidMonth=true, incomingBuysDeposit=true, buyOutFractions}`.
- Alert: `flatmate_balance` (warning, subTab 2).

## TaxController(services, tenancy) — 'tax'
- Fields: `payments`, `profileOverride` TdsProfile?, `actuals` TdsActuals?, `conservative` bool, `hikes` Map<DateTime,double>.
- Getters: `profile` TdsProfile, `rentSchedule`, `hraWarnings`, `TdsResult? tdsResult(DateTime now)`.
- Methods: `savePayment`, `removePayment`, `setProfileOverride(p?)`, `setActuals(a?)`, `setConservative(bool)`, `setHike(month, rent?)`, `Future<Uint8List> hraPdf({period})` (StateError without lease).
- Alerts (subTab 3): `tds_nri` (critical), `tds_status`.

## ExitController(services, tenancy, evidence, ledger) — 'exit'
- `handoverDate` (explicit, else tenancy.handoverDate, else today) / `setHandoverDate(d)`; `keysReturned`/`setKeysReturned`; `comparisons`, `comparisonFor(moveInRecordId)`; `deductions`; `meterClosings`; `meterOpenings` Map<String,double>; `refundAccountDetails`/`setRefundAccountDetails`; `RefundComputation? refundComputation`; `String? refundWhatsApp`.
- Methods: `Future<MoveOutComparison> addMoveOutPhoto(moveInRecordId, bytes, {note})`, `setVerdict(moveInRecordId, verdict, {note})`, `removeComparison(id)`, `saveDeduction(d)`, `removeDeduction(id)`, `setMeterClosing(type, closing, {opening})`, `removeMeterClosing(type)`, `Future<Uint8List> demandPdf()` (StateError without lease).
- When UI starts exit (`tenancy.startExit`), also call `exit.setHandoverDate`.
- Alert: `refund_due` (subTab 1, Exit stage).

## Demo highlights
Hunt: 3 flats (B-1104 best value 52,000; A-702 loud/west/seepage; C-1502 bans guests), Aadhaar+PAN scans.
Sign: cross-check green, trap scan 6 red/3 amber, chat token without refund terms (red). Evidence: Day-1 photos
for all 8 rooms, meters 4521.3/812.0/1290.5, 3 tickets (one overdue). Ledger: Aarav owed ₹4,472; Rohan -> Ishaan
16 Dec 2026. Tax: 7 UPI payments, 2% = ₹11,440, Form 141 due 30 Apr 2027. Exit: handover 31 Mar 2027,
net refundable ₹1,53,040 (₹52,000 painting disputed).
