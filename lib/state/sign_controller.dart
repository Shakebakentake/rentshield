// Stage 2 (Sign): pre-token ownership cross-check, WhatsApp deal audit, agreement trap
// scanner, and the lease draft that "Activate Lease" locks into the tenancy.
import '../core/common/lease_terms.dart';
import '../core/passport/passport_watermark_service.dart' show isValidPan;
import '../core/sign/verification_and_clause_engine.dart';
import '../services/media_service.dart';
import 'feature_controller.dart';
import 'tenancy_controller.dart';

/// Sign stage state. Engine results are computed on read from the stored texts.
class SignController extends FeatureController {
  SignController(super.services, this.tenancy);

  final TenancyController tenancy;

  @override
  String get storageKey => 'sign';

  /// The 4 document kinds the cross-check reads.
  static const docKinds = [DocKind.ownerId, DocKind.utilityBill, DocKind.agreement, DocKind.eStamp];

  late final AgreementTrapScanner scanner = AgreementTrapScanner.fromJsonString(services.trapsJson);

  Map<DocKind, String> _docTexts = {};
  String ownerNameOverride = '';
  String payeeAccountName = '';
  String? _expectedFlat;
  String? _expectedTower;
  String chatRaw = '';

  /// Red/amber trap ids the user marked as amended/resolved.
  Set<String> resolvedTrapIds = {};
  LeaseTerms? _draft;

  // ---- Pre-token check ----

  String docText(DocKind kind) => _docTexts[kind] ?? '';

  Future<void> setDocText(DocKind kind, String text) async {
    _docTexts = {..._docTexts, kind: text};
    await commit();
  }

  /// Reads text from a picked PDF/photo into [kind]. Returns null on success, or a
  /// message for the UI asking the user to paste the text instead.
  Future<String?> importDocument(DocKind kind, PickedMedia media) async {
    String text;
    if (media.isPdf) {
      text = await services.ocr.extractPdfText(media.bytes);
      if (text.trim().isEmpty) {
        return 'This PDF has no text layer (probably a scan). Paste the text from it instead.';
      }
    } else {
      if (!services.ocr.supportsImageOcr) {
        return 'Reading text from photos is not available here. Upload a digital PDF or paste the text instead.';
      }
      text = await services.ocr.recognizeImage(bytes: media.bytes, filePath: media.path);
      if (text.trim().isEmpty) return 'No text could be read from this photo. Retake it clearly or paste the text.';
    }
    await setDocText(kind, text);
    return null;
  }

  /// Hunt labels start with the flat id ("B-1104, Tower B, ..."), so read them as "Flat <label>".
  FlatIdentifiers? get _prefillIds {
    final p = tenancy.prefill;
    return p == null ? null : extractFlatIdentifiers('Flat ${p.label}');
  }

  String? get expectedFlat => _expectedFlat ?? _prefillIds?.flat;
  String? get expectedTower => _expectedTower ?? _prefillIds?.tower;

  /// Blank values fall back to the flat carried over from Hunt.
  Future<void> setExpectedFlat({String? flat, String? tower}) async {
    _expectedFlat = (flat?.trim().isEmpty ?? true) ? null : flat!.trim();
    _expectedTower = (tower?.trim().isEmpty ?? true) ? null : tower!.trim();
    await commit();
  }

  Future<void> setOwnerNameOverride(String v) async {
    ownerNameOverride = v;
    await commit();
  }

  Future<void> setPayeeAccountName(String v) async {
    payeeAccountName = v;
    await commit();
  }

  /// The e-stamp is optional: it is only checked once provided.
  CrossCheckReport get crossCheck => OwnershipCrossCheck.run(
        ownerIdText: docText(DocKind.ownerId),
        utilityBillText: docText(DocKind.utilityBill),
        agreementText: docText(DocKind.agreement),
        eStampText: _blankToNull(docText(DocKind.eStamp)),
        ownerNameOverride: _blankToNull(ownerNameOverride),
        expectedFlat: expectedFlat,
        expectedTower: expectedTower,
        payeeAccountName: _blankToNull(payeeAccountName),
      );

  // ---- WhatsApp deal audit ----

  Future<void> setChat(String raw) async {
    chatRaw = raw;
    await commit();
  }

  List<ChatMessage> get chatMessages => parseChat(chatRaw);
  List<DealBreakerFlag> get chatFlags => audit(chatMessages);
  DealTerms get dealTerms => extractDealTerms(chatMessages);

  /// "Please confirm in writing" message for the broker/owner.
  String get confirmationMessage {
    final msgs = chatMessages;
    final counterparty = msgs
        .map((m) => m.sender)
        .where((s) => s != kUnknownSender && s != tenancy.tenantName && s != draft.tenantName)
        .firstOrNull;
    return buildConfirmationMessage(dealTerms, audit(msgs),
        tenantName: _blankToNull(draft.tenantName),
        counterpartyName: counterparty,
        flatLabel: _blankToNull(draft.flatLabel));
  }

  // ---- Trap scanner ----

  String get stateCode => tenancy.stateCode;

  /// Changes the state preset used for scanning (and the lease draft).
  Future<void> setStateCode(String code) async {
    await tenancy.setStateCode(code);
    notifyListeners();
  }

  /// Null until agreement text is provided.
  ScanReport? get trapReport {
    final text = docText(DocKind.agreement);
    if (text.trim().isEmpty) return null;
    return scanner.scan(text, services.rules.byCode(stateCode));
  }

  /// Red findings not yet marked resolved.
  List<TrapFinding> get unresolvedRedFindings => [
        for (final f in trapReport?.findings ?? const <TrapFinding>[])
          if (f.severity == RiskLevel.red && !resolvedTrapIds.contains(f.trapId)) f,
      ];

  Future<void> setTrapResolved(String trapId, bool resolved) async {
    resolvedTrapIds = resolved ? {...resolvedTrapIds, trapId} : ({...resolvedTrapIds}..remove(trapId));
    await commit();
  }

  String amendmentMessage(TrapFinding f) =>
      AgreementTrapScanner.buildAmendmentMessage(f, landlordName: _blankToNull(draft.landlordName));

  String? get negotiationMessage {
    final r = trapReport;
    if (r == null) return null;
    return AgreementTrapScanner.buildNegotiationMessage(r,
        landlordName: _blankToNull(draft.landlordName),
        tenantName: _blankToNull(draft.tenantName),
        flatLabel: _blankToNull(draft.flatLabel));
  }

  // ---- Lease draft / Activate ----

  /// Editable draft: the user's saved edits, else prefilled from the Hunt flat, the
  /// agreement text and the chat. Always carries the current [stateCode].
  LeaseTerms get draft {
    final d = _draft ?? _prefilledDraft();
    return d.stateCode == stateCode ? d : d.copyWith(stateCode: stateCode);
  }

  bool get draftEdited => _draft != null;

  Future<void> updateDraft(LeaseTerms terms) async {
    _draft = terms;
    await commit();
  }

  /// Discards edits and goes back to the prefilled draft.
  Future<void> resetDraft() async {
    _draft = null;
    await commit();
  }

  LeaseTerms _prefilledDraft() {
    final p = tenancy.prefill;
    final chat = dealTerms;
    final agreement = trapReport?.terms;
    final today = DateTime.now();
    final noticeDays = chat.noticeMonths == null ? 30 : chat.noticeMonths! * 30;
    return LeaseTerms(
      flatLabel: p?.label ?? '',
      propertyAddress: p?.address ?? '',
      tenantName: tenancy.tenantName,
      landlordName: crossCheck.ownerName ?? '',
      stateCode: stateCode,
      monthlyRent: p?.rent ?? agreement?.rent ?? chat.rent ?? 0,
      securityDeposit: p?.deposit ?? agreement?.deposit ?? chat.deposit ?? 0,
      monthlyMaintenance: p?.maintenance ?? chat.maintenance ?? 0,
      leaseMonths: agreement?.leaseMonths ?? 11,
      lockInMonths: agreement?.lockInMonths ?? chat.lockInMonths ?? 0,
      tenantNoticeDays: agreement?.tenantNoticeDays ?? noticeDays,
      landlordNoticeDays: agreement?.landlordNoticeDays ?? noticeDays,
      possessionDate: DateTime(today.year, today.month, today.day),
      annualEscalationPct: agreement?.escalationPct ?? 0,
    );
  }

  /// Problems that block activation (empty = ready).
  List<String> get draftErrors {
    final d = draft;
    final pan = d.landlordPan?.trim() ?? '';
    final phone = d.landlordPhone?.replaceAll(RegExp(r'\D'), '') ?? '';
    return [
      if (d.flatLabel.trim().isEmpty) 'Enter the flat (e.g. B-1104, Tower B).',
      if (d.propertyAddress.trim().isEmpty) 'Enter the property address.',
      if (d.tenantName.trim().isEmpty) 'Enter the tenant name.',
      if (d.landlordName.trim().isEmpty) 'Enter the landlord name.',
      if (!(d.monthlyRent > 0)) 'Monthly rent must be more than zero.',
      if (!(d.securityDeposit >= 0)) 'Security deposit cannot be negative.',
      if (d.monthlyMaintenance < 0) 'Maintenance cannot be negative.',
      if (d.leaseMonths <= 0) 'Lease period must be at least 1 month.',
      if (d.lockInMonths < 0 || d.lockInMonths > d.leaseMonths) 'Lock-in must be between 0 and the lease period.',
      if (d.tenantNoticeDays < 0 || d.landlordNoticeDays < 0) 'Notice periods cannot be negative.',
      if (d.annualEscalationPct < 0) 'Escalation cannot be negative.',
      if (pan.isNotEmpty && !isValidPan(pan)) 'Landlord PAN looks invalid (format ABCDE1234F).',
      if (phone.isNotEmpty && (phone.length < 10 || phone.length > 15)) 'Landlord phone should have 10-15 digits.',
    ];
  }

  /// Locks the draft into the tenancy (stage -> Live). Returns the validation errors;
  /// empty means the lease was activated.
  Future<List<String>> activateLease() async {
    final errors = draftErrors;
    if (errors.isNotEmpty) return errors;
    final d = draft;
    _draft = d;
    await tenancy.activateLease(d);
    await commit();
    return const [];
  }

  // ---- alerts ----

  @override
  List<AppAlert> alerts(DateTime now) {
    if (tenancy.stage != LifecycleStage.sign) return const [];
    final reds = unresolvedRedFindings;
    final crossRed = crossCheck.items.where((i) => i.level == RiskLevel.red).toList();
    return [
      if (crossRed.isNotEmpty)
        AppAlert(
          id: 'sign_red_crosscheck',
          title: crossRed.length == 1 ? crossRed.first.title : '${crossRed.length} ownership checks failed',
          detail: 'Do not pay any token until the owner documents and payee account match.',
          severity: AlertSeverity.critical,
          stage: LifecycleStage.sign,
        ),
      if (reds.isNotEmpty)
        AppAlert(
          id: 'sign_red_clauses',
          title: '${reds.length} red-flag clause${reds.length == 1 ? '' : 's'} in the agreement',
          detail: 'Get ${reds.map((f) => f.title).take(2).join('; ')}${reds.length > 2 ? '…' : ''} amended before signing.',
          severity: AlertSeverity.critical,
          stage: LifecycleStage.sign,
          subTab: 1,
        ),
    ];
  }

  // ---- persistence ----

  @override
  Map<String, dynamic> toJson() => {
        'docTexts': {for (final e in _docTexts.entries) e.key.name: e.value},
        'ownerNameOverride': ownerNameOverride,
        'payeeAccountName': payeeAccountName,
        'expectedFlat': _expectedFlat,
        'expectedTower': _expectedTower,
        'chatRaw': chatRaw,
        'resolvedTrapIds': resolvedTrapIds.toList(),
        'draft': _draft?.toJson(),
      };

  @override
  void restore(Map<String, dynamic> j) {
    final texts = (j['docTexts'] as Map?) ?? const {};
    _docTexts = {
      for (final e in texts.entries)
        ?DocKind.values.asNameMap()[e.key]: e.value as String,
    };
    ownerNameOverride = j['ownerNameOverride'] as String? ?? '';
    payeeAccountName = j['payeeAccountName'] as String? ?? '';
    _expectedFlat = j['expectedFlat'] as String?;
    _expectedTower = j['expectedTower'] as String?;
    chatRaw = j['chatRaw'] as String? ?? '';
    resolvedTrapIds = {for (final id in (j['resolvedTrapIds'] as List? ?? const [])) id as String};
    _draft = j['draft'] == null ? null : LeaseTerms.fromJson((j['draft'] as Map).cast<String, dynamic>());
  }

  void _clear() {
    _docTexts = {};
    ownerNameOverride = '';
    payeeAccountName = '';
    _expectedFlat = null;
    _expectedTower = null;
    chatRaw = '';
    resolvedTrapIds = {};
    _draft = null;
  }

  @override
  Future<void> reset() async {
    _clear();
    await commit();
  }

  @override
  Future<void> loadDemo() async {
    _clear();
    _docTexts = {
      DocKind.ownerId: _demoOwnerId,
      DocKind.utilityBill: _demoBill,
      DocKind.agreement: _demoAgreement,
      DocKind.eStamp: _demoEStamp,
    };
    payeeAccountName = 'SURESH KULKARNI';
    _expectedFlat = 'B-1104';
    _expectedTower = 'B';
    chatRaw = _demoChat;
    // The demo tenancy is already active: the draft is the signed lease.
    _draft = tenancy.lease;
    await commit();
  }
}

String? _blankToNull(String s) => s.trim().isEmpty ? null : s;

const _demoOwnerId = '''
INCOME TAX DEPARTMENT
GOVT. OF INDIA
SURESH KULKARNI
VASANT GOVIND KULKARNI
12/06/1968
Permanent Account Number
ABCPK1234F
''';

const _demoBill = '''
MAHARASHTRA STATE ELECTRICITY DISTRIBUTION CO. LTD.
Consumer No: 000211457890
Name of Consumer: SHRI SURESH KULKARNI
Address: Flat No. B-1104, Tower B, Lodha Amara, Kolshet Road, Thane West - 400607
Bill Month: MAR-2026
Units consumed: 312
Amount payable: Rs. 2,960
''';

const _demoAgreement = '''
LEAVE AND LICENCE AGREEMENT
This Agreement is made at Thane on 25th April 2026 BETWEEN Mr. Suresh Kulkarni, hereinafter called the LICENSOR,
AND Mr. Aarav Mehta, hereinafter called the LICENSEE.
1. The Licensor grants the Licensee a licence to use Flat No. B-1104, Tower B, Lodha Amara, Kolshet Road,
Thane West 400607 for a period of eleven (11) months commencing from 1st May 2026.
2. The monthly licence fee is Rs. 52,000/- payable on or before the 5th of every month by bank transfer to the
Licensor's own bank account.
3. The Licensee has paid an interest free refundable security deposit of Rs. 1,56,000/-.
4. There shall be a lock-in period of 6 months for the Licensee.
5. The Licensee may terminate this agreement by giving one month's written notice to the Licensor. The Licensor may
terminate this agreement by giving 15 days notice to the Licensee.
6. At the time of vacating, one month's rent shall be deducted towards painting charges.
7. The security deposit shall be refunded only after a new licensee occupies the premises.
8. The Licensor or his agents may enter the premises at any time without prior notice for inspection.
9. Interest at 24% per annum shall be charged on delayed payment of the licence fee.
10. The licence fee shall be increased by 5% on renewal, by mutual written agreement.
11. This Agreement shall be registered under Section 55 of the Maharashtra Rent Control Act, 1999 and the stamp
duty and registration charges shall be shared equally by both parties.
12. Electricity charges shall be paid as per the actual meter reading and bill of the distribution company.
13. Disputes shall be subject to the courts at Thane where the premises are situated.
''';

const _demoEStamp = '''
INDIA NON JUDICIAL
Government of Maharashtra
e-Stamp
Certificate No. : IN-MH40217789123456Q
Purchased by : AARAV MEHTA
First Party : SURESH KULKARNI
Second Party : AARAV MEHTA
Stamp Duty Amount(Rs.) : 1,560
''';

const _demoChat = '20/04/26, 6:40 pm - Messages and calls are end-to-end encrypted. Tap to learn more.\n'
    '20/04/26, 6:42 pm - Vikram Broker: Hi Aarav, B-1104 Lodha Amara is available. Rent 52k, deposit 3 months.\n'
    '20/04/26, 6:44 pm - Aarav Mehta: Is maintenance included?\n'
    '20/04/26, 6:45 pm - Vikram Broker: Maintenance 3,500 extra, paid to the society.\n'
    '20/04/26, 6:47 pm - Vikram Broker: Send token 25k to block it.\n'
    'Owner will paint the flat before you move in.\n'
    '20/04/26, 6:50 pm - Aarav Mehta: Ok. Possession from 1st May 2026?\n'
    '20/04/26, 6:51 pm - Vikram Broker: Yes, 1st May 2026. Brokerage one month rent.';
