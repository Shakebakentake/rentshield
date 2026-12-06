import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/core/rules/state_rule_engine.dart';
import 'package:rentshield/core/sign/verification_and_clause_engine.dart';

import 'support/fixtures.dart';

// ---------------------------------------------------------------------------
// Sample documents (OCR-like text)
// ---------------------------------------------------------------------------

const panCard = '''
INCOME TAX DEPARTMENT
GOVT. OF INDIA
RAJESH KUMAR SHARMA
MOHAN LAL SHARMA
15/08/1975
Permanent Account Number
ABCPS1234K
''';

const aadhaar = '''
Government of India
Rajesh Kumar Sharma
DOB: 15/08/1975
Male
1234 5678 9012
''';

const bill = '''
MAHARASHTRA STATE ELECTRICITY DISTRIBUTION CO. LTD.
Consumer No: 000123456789
Name of Consumer: SHRI R K SHARMA
Address: Flat No. A-1203, Tower A, Sunshine Heights, Powai, Mumbai - 400076
Units consumed: 245
Amount payable: Rs. 2,340
''';

const agreementDraft = '''
LEAVE AND LICENCE AGREEMENT
This Agreement is made at Mumbai on 1st March 2026 BETWEEN Mr. Rajesh Kumar Sharma, aged 52 years,
residing at Powai, hereinafter called the LICENSOR (which expression shall include his heirs and assigns)
AND Ms. Priya Nair, aged 29 years, hereinafter called the LICENSEE.
The Licensor grants a licence for Flat No. A-1203, Tower A, Sunshine Heights, Powai, Mumbai 400076.
''';

const eStamp = '''
INDIA NON JUDICIAL
Government of Maharashtra
e-Stamp
Certificate No. : IN-MH12345678901234X
Purchased by : PRIYA NAIR
First Party : RAJESH KUMAR SHARMA
Second Party : PRIYA NAIR
''';

// ---------------------------------------------------------------------------
// Sample agreements
// ---------------------------------------------------------------------------

const nastyAgreement = '''
LEAVE AND LICENCE AGREEMENT
This Agreement is made at Mumbai on 1st March 2026 BETWEEN Mr. Rajesh Kumar Sharma, hereinafter called the LICENSOR,
AND Ms. Priya Nair, hereinafter called the LICENSEE.
1. The Licensor grants the Licensee a licence to use Flat No. A-1203, Tower A for a period of eleven (11) months
commencing from 1st March 2026.
2. The Licensee shall pay a monthly licence fee of Rs. 40,000/- (Rupees Forty Thousand only) on or before the 5th of
every month, only in cash. No receipts shall be issued.
3. The Licensee has paid an interest free security deposit of Rs. 1,60,000/- out of which Rs. 20,000 is non-refundable.
4. There shall be a lock-in period of 11 months for the Licensee. If the Licensee vacates during the lock-in period,
the Licensee shall pay the licence fee for the remaining lock-in period.
5. The Licensee may terminate this agreement by giving three months' written notice to the Licensor. The Licensor may
terminate this agreement by giving 15 days notice to the Licensee. The Licensor may also terminate this agreement at
any time without assigning any reason.
6. The Licensor may increase the licence fee at any time during the term at his discretion. The licence fee shall be
increased by 15% every year.
7. On expiry the agreement shall be automatically renewed for a further period of 11 months with an increase of 15%
in the licence fee.
8. At the time of vacating, one month's rent shall be deducted towards painting charges and Rs. 5,000 towards deep
cleaning charges shall be deducted.
9. The security deposit shall be refunded only after a new licensee occupies the premises. Deductions shall be made
at the sole discretion of the Licensor and the decision of the Licensor shall be final.
10. In case of any default, the entire security deposit shall stand forfeited.
11. The Licensor shall be entitled to disconnect electricity and water supply in case of delay in payment.
12. The Licensor or his agents may enter the premises at any time without prior notice for inspection. The Licensor
shall retain a duplicate set of keys.
13. All repairs of whatever nature, including structural repairs, shall be carried out by the Licensee at his own cost.
14. Property tax and society non-occupancy charges shall be paid by the Licensee.
15. Interest at 24% per annum shall be charged on delayed payment of the licence fee.
16. Electricity shall be charged at Rs. 12 per unit. Water charges fixed at Rs. 1,000 per month.
17. The premises are given on an as is where is basis.
18. The Licensor may change the terms and conditions of this agreement at any time.
19. Brokerage equal to one month's rent shall be payable on every renewal.
20. Stamp duty and registration charges shall be borne entirely by the Licensee.
21. No guests are allowed to stay overnight.
22. The Licensee shall not approach the police or any authority with any complaint regarding the premises.
23. The Licensee shall indemnify the Licensor against all losses, claims and damages of whatsoever nature.
24. The courts at Delhi alone shall have exclusive jurisdiction.
25. The Licensee shall not sub-let the premises.
''';

const fairClauses = [
  'LEAVE AND LICENCE AGREEMENT',
  'This Agreement is made BETWEEN Mr. Rajesh Kumar Sharma, hereinafter called the Licensor, AND Ms. Priya Nair, '
      'hereinafter called the Licensee.',
  '1. The licence is for a period of eleven (11) months from 1st March 2026 for Flat No. A-1203, Tower A.',
  "2. The monthly licence fee is Rs. 40,000/- payable by bank transfer to the Licensor's own bank account on or "
      'before the 5th of each month, and the Licensor shall issue a receipt for every payment.',
  "3. The Licensee has paid a refundable security deposit of Rs. 80,000/- (two months' licence fee).",
  '4. The security deposit shall be refunded in full on the day the Licensee hands over vacant possession, after '
      'deducting only unpaid dues and the actual cost of damage beyond normal wear and tear, supported by bills.',
  '5. Both parties agree to a mutual lock-in period of 6 months during which neither party shall terminate this '
      'agreement.',
  "6. After the lock-in period, either party may terminate this agreement by giving one month's written notice to "
      'the other.',
  "7. The licence fee shall be increased by 5% only on renewal, by mutual written agreement, with 90 days' written "
      'notice.',
  "8. The Licensor may enter the premises for inspection with 24 hours' prior written notice.",
  '9. Structural repairs shall be the responsibility of the Licensor. The Licensee shall carry out minor day-to-day '
      'repairs.',
  '10. Property tax and society charges for non-occupancy shall be paid by the Licensor.',
  '11. The premises and the fixtures listed in the inventory annexure are handed over in good condition.',
  '12. This Agreement shall be registered under Section 55 of the Maharashtra Rent Control Act, 1999 and the stamp '
      'duty and registration charges shall be shared equally by both parties.',
  '13. The Licensor shall complete police verification of the Licensee.',
  '14. Electricity charges shall be paid as per the actual meter reading and bill of the distribution company.',
  '15. Disputes shall be subject to the courts where the premises are situated.',
];

String fairAgreement({bool withRegistration = true}) =>
    fairClauses.where((c) => withRegistration || !c.startsWith('12.')).join('\n');

void main() {
  final rules = loadStateRules();
  final scanner = AgreementTrapScanner.fromJsonString(readAsset('assets/data/agreement_traps.json'));
  final now = DateTime(2026, 11, 28, 10);

  // -------------------------------------------------------------------------
  group('names', () {
    test('normalizeName strips honorifics, relation markers and punctuation', () {
      expect(normalizeName('Shri R.K. Sharma S/o Late Mohan Lal Sharma'), 'r k sharma');
      expect(normalizeName('SMT. SUNITA DEVI W/O RAMESH'), 'sunita devi');
      expect(normalizeName('Dr. (Mrs.) Kumari   Anjali  Rao'), 'anjali rao');
      expect(normalizeName('Mr Amit Verma, c/o Hotel Grand'), 'amit verma');
      expect(normalizeName('  '), '');
    });

    test('jaroWinkler basics', () {
      expect(jaroWinkler('martha', 'marhta'), closeTo(0.961, 0.001));
      expect(jaroWinkler('sharma', 'sharma'), 1);
      expect(jaroWinkler('', 'x'), 0);
      expect(jaroWinkler('abc', 'xyz'), 0);
    });

    test('initials, honorifics, reordering and dropped middle names match', () {
      expect(matchLevelFor(nameSimilarity('R. K. Sharma', 'Rajesh Kumar Sharma')), MatchLevel.match);
      expect(matchLevelFor(nameSimilarity('SHRI R K SHARMA', 'Mr. Rajesh Kumar Sharma')), MatchLevel.match);
      expect(nameSimilarity('Sharma Rajesh Kumar', 'Rajesh Kumar Sharma'), closeTo(1, 1e-9));
      expect(matchLevelFor(nameSimilarity('Rajesh Sharma', 'Rajesh Kumar Sharma')), MatchLevel.match);
      expect(matchLevelFor(nameSimilarity('Rajesh Kumar Sharrna', 'Rajesh Kumar Sharma')), MatchLevel.match,
          reason: 'OCR m->rn typo tolerated');
    });

    test('relatives are partial, different people are mismatches', () {
      expect(matchLevelFor(nameSimilarity('Priya Sharma', 'Rajesh Sharma')), MatchLevel.partial);
      expect(matchLevelFor(nameSimilarity('Rajesh', 'Rajesh Kumar Sharma')), MatchLevel.partial);
      expect(matchLevelFor(nameSimilarity('Rajesh Kumar Verma', 'Rajesh Kumar Sharma')), MatchLevel.mismatch);
      expect(matchLevelFor(nameSimilarity('Anil Kumar', 'Sunita Devi')), MatchLevel.mismatch);
      expect(nameSimilarity('', 'Rajesh'), 0);
    });

    test('matchLevelFor boundaries', () {
      expect(matchLevelFor(0.85), MatchLevel.match);
      expect(matchLevelFor(0.8499), MatchLevel.partial);
      expect(matchLevelFor(0.6), MatchLevel.partial);
      expect(matchLevelFor(0.5999), MatchLevel.mismatch);
    });

    test('extractCandidateNames handles PAN, Aadhaar, bill, agreement and e-stamp layouts', () {
      expect(extractCandidateNames(panCard, DocKind.ownerId).first, 'RAJESH KUMAR SHARMA');
      expect(extractCandidateNames(aadhaar, DocKind.ownerId).first, 'Rajesh Kumar Sharma');
      expect(extractCandidateNames(bill, DocKind.utilityBill).first, 'SHRI R K SHARMA');
      expect(extractCandidateNames(agreementDraft, DocKind.agreement).first, 'Mr. Rajesh Kumar Sharma');
      expect(extractCandidateNames(eStamp, DocKind.eStamp).first, 'RAJESH KUMAR SHARMA');
    });

    test('labelled values, label-on-own-line and licensee-first agreements', () {
      expect(extractCandidateNames('Owner/Licensor: Anita Desai\nTenant: Ravi', DocKind.agreement), ['Anita Desai']);
      expect(extractCandidateNames('Name / नाम\nAMIT VERMA\nFather\'s Name\nRAM VERMA', DocKind.ownerId)
          .first, 'AMIT VERMA');
      const swapped = 'This agreement is made BETWEEN Ms. Priya Nair, aged 29, hereinafter called the Licensee '
          '(which expression shall include her heirs and assigns) AND Mr. Rajesh Kumar Sharma, aged 52, hereinafter '
          'called the Licensor.';
      expect(extractCandidateNames(swapped, DocKind.agreement).first, 'Mr. Rajesh Kumar Sharma');
      expect(extractCandidateNames('random text without names 12345', DocKind.other), isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  group('flat identifiers', () {
    test('flat, tower and PIN formats are normalized', () {
      expect(extractFlatIdentifiers('Flat No. A-1203, Tower B').toJson(), {'flat': 'A1203', 'tower': 'B', 'pin': null});
      expect(extractFlatIdentifiers('Flat 1203, C Wing').tower, 'C');
      expect(extractFlatIdentifiers('Unit 12-03 Block 4').toJson(), {'flat': '1203', 'tower': '4', 'pin': null});
      expect(extractFlatIdentifiers('Apartment 304, Wing C, Pune - 411001').toJson(),
          {'flat': '304', 'tower': 'C', 'pin': '411001'});
      expect(extractFlatIdentifiers('PIN Code: 560 034').pin, '560034');
      expect(extractFlatIdentifiers('Electricity Rs 12 per unit, flat rate, block letters').isEmpty, isTrue);
      expect(extractFlatIdentifiers('Amount Rs 400076 due').pin, isNull);
    });

    test('normalizeFlatId / normalizeTowerId strip label words', () {
      expect(normalizeFlatId('Flat No. A-1203'), 'A1203');
      expect(normalizeFlatId('b/402'), 'B402');
      expect(normalizeTowerId('Tower B'), 'B');
      expect(normalizeTowerId('c-wing'), 'C');
    });
  });

  // -------------------------------------------------------------------------
  group('OwnershipCrossCheck', () {
    test('consistent documents and owner payee are all green', () {
      final r = OwnershipCrossCheck.run(
        ownerIdText: panCard,
        utilityBillText: bill,
        agreementText: agreementDraft,
        eStampText: eStamp,
        expectedFlat: 'A-1203',
        expectedTower: 'Tower A',
        payeeAccountName: 'RAJESH K SHARMA',
      );
      expect(r.items.where((i) => i.level != RiskLevel.green).map((i) => '${i.id}: ${i.detail}'), isEmpty);
      expect(r.overall, RiskLevel.green);
      expect(r.ownerNamesFound.keys, containsAll(DocKind.values.take(4)));
      expect(r.items.where((i) => i.id.startsWith('name_')).length, 6, reason: '4 documents -> 6 pairs');
      expect(r.items.map((i) => i.id), containsAll(['flat_consistency', 'flat_expected', 'tower_consistency',
          'pin_consistency', 'payee_account']));
    });

    test('agreement signed by a different person is red; bill mismatch only amber', () {
      final r = OwnershipCrossCheck.run(
        ownerIdText: aadhaar,
        utilityBillText: bill.replaceAll('SHRI R K SHARMA', 'MOHAN LAL GUPTA'),
        agreementText: agreementDraft.replaceAll('Mr. Rajesh Kumar Sharma', 'Mr. Suresh Verma'),
      );
      final byId = {for (final i in r.items) i.id: i};
      expect(byId['name_ownerId_vs_agreement']!.level, RiskLevel.red);
      expect(byId['name_ownerId_vs_utilityBill']!.level, RiskLevel.amber);
      expect(byId['name_utilityBill_vs_agreement']!.level, RiskLevel.amber);
      expect(r.overall, RiskLevel.red);
      expect(r.items.where((i) => i.id.contains('eStamp')), isEmpty, reason: 'e-stamp not supplied');
    });

    test('third-party payee is red with the exact advice', () {
      final r = OwnershipCrossCheck.run(
          ownerIdText: panCard, utilityBillText: bill, agreementText: agreementDraft, payeeAccountName: 'Amit Gupta');
      final payee = r.items.singleWhere((i) => i.id == 'payee_account');
      expect(payee.level, RiskLevel.red);
      expect(payee.title, "Third-party payee: insist on paying the owner's own account");
      expect(r.ownerName, 'RAJESH KUMAR SHARMA');
    });

    test('a relative as payee is amber', () {
      final r = OwnershipCrossCheck.run(ownerIdText: panCard, payeeAccountName: 'Priya Sharma');
      expect(r.items.singleWhere((i) => i.id == 'payee_account').level, RiskLevel.amber);
    });

    test('flat, tower and PIN mismatches are red', () {
      final r = OwnershipCrossCheck.run(
        ownerIdText: panCard,
        utilityBillText: bill.replaceAll('A-1203, Tower A', 'B-1204, Tower B').replaceAll('400076', '400072'),
        agreementText: agreementDraft,
        expectedFlat: 'A1203',
      );
      final byId = {for (final i in r.items) i.id: i};
      expect(byId['flat_consistency']!.level, RiskLevel.red);
      expect(byId['flat_consistency']!.title, 'Flat number mismatch');
      expect(byId['flat_expected']!.level, RiskLevel.red);
      expect(byId['flat_expected']!.detail, contains('B1204'));
      expect(byId['tower_consistency']!.level, RiskLevel.red);
      expect(byId['pin_consistency']!.level, RiskLevel.red);
    });

    test('tower letter on one document only still counts as the same flat', () {
      final r = OwnershipCrossCheck.run(
        ownerIdText: panCard,
        utilityBillText: bill.replaceAll('Flat No. A-1203, Tower A', 'Flat 1203, A Wing'),
        agreementText: agreementDraft,
      );
      final byId = {for (final i in r.items) i.id: i};
      expect(byId['flat_consistency']!.level, RiskLevel.green);
      expect(byId['tower_consistency']!.level, RiskLevel.green);
    });

    test('missing documents and unreadable data are amber "not provided"', () {
      final r = OwnershipCrossCheck.run(ownerIdText: '  ', agreementText: 'Flat 12 at some place', eStampText: '');
      final byId = {for (final i in r.items) i.id: i};
      for (final k in ['doc_missing_ownerId', 'doc_missing_utilityBill', 'doc_missing_eStamp']) {
        expect(byId[k]!.level, RiskLevel.amber, reason: k);
        expect(byId[k]!.title, endsWith('not provided'));
      }
      expect(byId['name_unreadable_agreement']!.level, RiskLevel.amber);
      expect(byId['tower_missing_agreement'], isNull, reason: 'no tower anywhere: independent house');
      expect(byId['pin_consistency']!.level, RiskLevel.amber);
      expect(r.overall, RiskLevel.amber);
    });

    test('owner name override replaces the OCR name; report round-trips through JSON', () {
      final r = OwnershipCrossCheck.run(
          ownerIdText: 'blurry', ownerNameOverride: 'Rajesh Kumar Sharma', agreementText: agreementDraft);
      expect(r.ownerNamesFound[DocKind.ownerId], 'Rajesh Kumar Sharma');
      expect(r.items.any((i) => i.id == 'name_unreadable_ownerId'), isFalse);
      expect(r.items.singleWhere((i) => i.id == 'name_ownerId_vs_agreement').level, RiskLevel.green);
      final back = CrossCheckReport.fromJson(jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>);
      expect(back.toJson(), r.toJson());
    });
  });

  // -------------------------------------------------------------------------
  group('parseChat', () {
    test('Android export with multi-line message and system line', () {
      const raw = '12/03/26, 10:14 pm - Messages and calls are end-to-end encrypted. Tap to learn more.\n'
          '12/03/26, 10:15 pm - Ramesh Broker: Hi, flat available.\n'
          'Second line of the same message\n'
          '13/03/26, 9:05 am - Priya: Ok: noted';
      final msgs = parseChat(raw);
      expect(msgs.length, 2);
      expect(msgs[0].sender, 'Ramesh Broker');
      expect(msgs[0].text, 'Hi, flat available.\nSecond line of the same message');
      expect(msgs[0].at, DateTime(2026, 3, 12, 22, 15));
      expect(msgs[1].at, DateTime(2026, 3, 13, 9, 5));
      expect(msgs[1].text, 'Ok: noted');
    });

    test('iOS export with seconds, LRM marks and 12 AM', () {
      const raw = '‎[12/03/26, 10:15:22 AM] Ramesh Broker: Rent ₹45,000\n'
          '[12/03/2026, 12:01:05 AM] Priya: Ok';
      final msgs = parseChat(raw);
      expect(msgs.map((m) => m.sender), ['Ramesh Broker', 'Priya']);
      expect(msgs[0].at, DateTime(2026, 3, 12, 10, 15, 22));
      expect(msgs[1].at, DateTime(2026, 3, 12, 0, 1, 5));
    });

    test('24-hour clock, US day order fallback and invalid dates', () {
      final msgs = parseChat('03/25/26, 18:40 - Owner: hello\n31/02/26, 10:00 - Owner: bad date');
      expect(msgs[0].at, DateTime(2026, 3, 25, 18, 40));
      expect(msgs[1].at, isNull);
      expect(msgs[1].text, 'bad date');
    });

    test('plain pasted text becomes one message from an unknown sender', () {
      final msgs = parseChat('Rent 45k\nDeposit 2 months');
      expect(msgs.single.sender, kUnknownSender);
      expect(msgs.single.at, isNull);
      expect(msgs.single.text, 'Rent 45k\nDeposit 2 months');
      expect(parseChat('   \n '), isEmpty);
      final m = ChatMessage.fromJson(jsonDecode(jsonEncode(msgs.single.toJson())) as Map<String, dynamic>);
      expect(m.text, msgs.single.text);
    });
  });

  // -------------------------------------------------------------------------
  group('amounts and deal terms', () {
    test('parseInrAmount handles Indian notations', () {
      expect(parseInrAmount('45k'), 45000);
      expect(parseInrAmount('45,000'), 45000);
      expect(parseInrAmount('Rs 45000'), 45000);
      expect(parseInrAmount('Rs. 1,20,000/-'), 120000);
      expect(parseInrAmount('₹45,000'), 45000);
      expect(parseInrAmount('1.2L'), 120000);
      expect(parseInrAmount('1.2 lakh'), closeTo(120000, 1e-6));
      expect(parseInrAmount('2 lakhs'), 200000);
      expect(parseInrAmount('INR 2.5 lac'), 250000);
      expect(parseInrAmount('45 thousand'), 45000);
      expect(parseInrAmount('1 crore'), 10000000);
      expect(parseInrAmount('no amount here'), isNull);
    });

    test('keywords bind to the nearest amount in either order', () {
      ChatMessage m(String t) => ChatMessage(sender: 'A', text: t);
      final t1 = extractDealTerms([m('Rent 45k, deposit 1.2L, maintenance 3,000 extra. Token ₹10,000')]);
      expect(t1.rent, 45000);
      expect(t1.deposit, closeTo(120000, 1e-6));
      expect(t1.maintenance, 3000);
      expect(t1.maintenanceIncluded, isFalse);
      expect(t1.token, 10000);
      final t2 = extractDealTerms([m('45k rent and 2L deposit for flat 1203, call me at 9876543210')]);
      expect(t2.rent, 45000);
      expect(t2.deposit, 200000);
      final t3 = extractDealTerms([m('rent is 45,000 per month including maintenance')]);
      expect(t3.rent, 45000);
      expect(t3.maintenanceIncluded, isTrue);
    });

    test('months-based deposit and brokerage multiply by rent; later messages override', () {
      final terms = extractDealTerms([
        const ChatMessage(sender: 'B', text: 'Rent 40k. Deposit 3 months. Brokerage one month rent.'),
        const ChatMessage(sender: 'B', text: 'Ok final rent 42k. Lock-in 6 months, 1 month notice.'),
        const ChatMessage(sender: 'B', text: 'Possession from 1st April 2026. Brokerage after agreement signing.'),
      ]);
      expect(terms.rent, 42000);
      expect(terms.depositMonths, 3);
      expect(terms.deposit, 126000);
      expect(terms.brokerageMonths, 1);
      expect(terms.brokerage, 42000);
      expect(terms.brokerageTrigger, 'after agreement signing');
      expect(terms.lockInMonths, 6);
      expect(terms.noticeMonths, 1);
      expect(terms.possessionDate, '1st April 2026');
      final back = DealTerms.fromJson(jsonDecode(jsonEncode(terms.toJson())) as Map<String, dynamic>);
      expect(back.toJson(), terms.toJson());
    });

    test('dates, years, days and flat numbers are not taken as money', () {
      final t = extractDealTerms([
        const ChatMessage(sender: 'A', text: 'Rent from 1 March 2026 for flat no 1203. Notice 30 days.'),
      ]);
      expect(t.rent, isNull);
      expect(t.noticeMonths, 1);
      expect(t.copyWith(rent: 5).rent, 5);
    });
  });

  // -------------------------------------------------------------------------
  group('audit', () {
    const scamChat = '12/03/26, 10:15 pm - Ramesh Broker: Hi, flat A-1203 available. Rent 45k, deposit 2 months.\n'
        "12/03/26, 10:16 pm - Ramesh Broker: Many people interested, pay token today itself otherwise I'll give it to "
        'someone else.\n'
        '12/03/26, 10:17 pm - Priya: How much token?\n'
        "12/03/26, 10:18 pm - Ramesh Broker: Token 10k. Pay in cash or to my brother's account.\n"
        "Owner will paint the flat before you move in, don't worry.\n"
        '12/03/26, 10:20 pm - Ramesh Broker: Brokerage one month rent. AC will be serviced.';

    test('scam chat triggers every expected flag, red first', () {
      final flags = audit(parseChat(scamChat));
      final ids = flags.map((f) => f.id).toSet();
      expect(
          ids,
          containsAll([
            DealFlagIds.tokenNoRefundTerms,
            DealFlagIds.cashOrThirdParty,
            DealFlagIds.possessionDateMissing,
            DealFlagIds.verbalPromise,
            DealFlagIds.brokerageTriggerAmbiguous,
            DealFlagIds.pressureTactic,
            DealFlagIds.maintenanceUnclear,
            DealFlagIds.depositRefundTimingMissing,
          ]));
      expect(flags.first.severity, RiskLevel.red);
      expect(flags.map((f) => f.severity.index).toList(),
          orderedEquals([...flags.map((f) => f.severity.index)]..sort((a, b) => b - a)));
      final promises = flags.where((f) => f.id == DealFlagIds.verbalPromise).map((f) => f.evidence).toList();
      expect(promises, ["Owner will paint the flat before you move in, don't worry.", 'AC will be serviced.']);
      expect(flags.singleWhere((f) => f.id == DealFlagIds.cashOrThirdParty).evidence, contains('cash'));
      expect(flags.singleWhere((f) => f.id == DealFlagIds.pressureTactic).severity, RiskLevel.amber);
      final back = DealBreakerFlag.fromJson(jsonDecode(jsonEncode(flags.first.toJson())) as Map<String, dynamic>);
      expect(back.toJson(), flags.first.toJson());
    });

    test('"non-refundable" token is red', () {
      final flags = audit(parseChat('Token amount Rs 25,000. It is non-refundable.'));
      expect(flags.map((f) => f.id), contains(DealFlagIds.tokenNonRefundable));
      expect(flags.map((f) => f.id), isNot(contains(DealFlagIds.tokenNoRefundTerms)));
      expect(flags.first.severity, RiskLevel.red);
    });

    test('pay-to-someone-else variants are caught; refusing cash is not', () {
      for (final t in ['Transfer the advance to my manager on UPI', 'Send to another account please',
          'Pay the broker\'s UPI number']) {
        expect(audit(parseChat(t)).map((f) => f.id), contains(DealFlagIds.cashOrThirdParty), reason: t);
      }
      expect(audit(parseChat('I will pay by bank transfer, not in cash.')).map((f) => f.id),
          isNot(contains(DealFlagIds.cashOrThirdParty)));
    });

    test('clean chat has no red flags and no pressure/promise flags', () {
      const clean = '12/03/26, 10:15 pm - Owner Rajesh: Rent is 45,000 per month including maintenance. '
          'Security deposit ₹90,000, refundable within 7 days of vacating.\n'
          '12/03/26, 10:16 pm - Owner Rajesh: Token ₹10,000, fully refundable if the agreement is not signed. '
          'Possession from 1st April 2026.\n'
          "12/03/26, 10:17 pm - Priya: Brokerage 22,500 payable after agreement signing? I'll pay by bank transfer "
          'to your account.\n'
          '12/03/26, 10:18 pm - Owner Rajesh: Yes, brokerage after agreement signing.';
      final flags = audit(parseChat(clean));
      expect(flags.where((f) => f.severity == RiskLevel.red), isEmpty);
      expect(flags, isEmpty, reason: flags.map((f) => f.id).join(', '));
      final terms = extractDealTerms(parseChat(clean));
      expect(terms.rent, 45000);
      expect(terms.deposit, 90000);
      expect(terms.token, 10000);
      expect(terms.brokerage, 22500);
      expect(terms.possessionDate, '1st April 2026');
    });

    test('empty chat yields no flags', () {
      expect(audit(const []), isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  group('buildConfirmationMessage', () {
    test('locks every known term and restates promises', () {
      final msgs = parseChat('Rent 45k, maintenance 3k extra. Deposit 2 months. Token 10k. '
          'Possession from 1st March. Brokerage 45k after possession. Lock in 6 months. 2 months notice. '
          'Will get the kitchen tiles fixed before you move.');
      final terms = extractDealTerms(msgs);
      final text = buildConfirmationMessage(terms, audit(msgs),
          tenantName: 'Priya', counterpartyName: 'Rajesh ji', flatLabel: 'A-1203, Tower A', tokenRefundDays: 5);
      expect(text, startsWith('Hi Rajesh ji,'));
      for (final s in [
        'A-1203, Tower A',
        '1. Monthly rent: ₹45,000',
        'Maintenance: ₹3,000 per month, payable separately (not included in the rent)',
        'Security deposit: ₹90,000',
        'Token amount: ₹10,000, fully refundable within 5 days if the agreement is not executed',
        'Possession / move-in date: 1st March',
        'Lock-in period: 6 months',
        'Notice period: 2 month(s)',
        'Brokerage: ₹45,000, payable after possession',
        "owner's own bank account",
        'Before move-in (by 1st March): "Will get the kitchen tiles fixed before you move."',
        'reply "Confirmed"',
      ]) {
        expect(text, contains(s));
      }
      expect(text, endsWith('Priya'));
      expect(text, isNot(contains(kPleaseConfirm)));
      expect(RegExp(r'^\d+\. ', multiLine: true).allMatches(text).length, 10);
    });

    test('unknown values become placeholders', () {
      final text = buildConfirmationMessage(const DealTerms(depositMonths: 2), const []);
      expect(text, startsWith('Hi there,'));
      expect(text, contains('the flat'));
      expect(text, contains('Monthly rent: $kPleaseConfirm'));
      expect(text, contains("Security deposit: 2 months' rent ($kPleaseConfirm amount)"));
      expect(text, contains('Token amount: $kPleaseConfirm, fully refundable within 7 days'));
      expect(text, contains('Possession / move-in date: $kPleaseConfirm'));
      expect(text, contains('Maintenance: $kPleaseConfirm (included in the rent or extra?)'));
      expect(text, contains('Brokerage: $kPleaseConfirm, payable $kPleaseConfirm'));
      expect(text, contains('Lock-in period: $kPleaseConfirm'));
    });
  });

  // -------------------------------------------------------------------------
  group('trap catalogue', () {
    test('JSON has >= 36 traps, unique ids, compiling regexes and documented schema', () {
      final raw = jsonDecode(readAsset('assets/data/agreement_traps.json')) as Map<String, dynamic>;
      expect(raw['version'], '2026.11');
      expect(raw['_schema'], isA<String>());
      final traps = raw['traps'] as List;
      expect(traps.length, greaterThanOrEqualTo(36));
      final ids = traps.map((t) => (t as Map)['id']).toList();
      expect(ids.toSet().length, ids.length);
      for (final t in traps.cast<Map<String, dynamic>>()) {
        for (final key in ['patterns', 'requireAll', 'unless']) {
          for (final p in (t[key] as List? ?? const [])) {
            expect(() => RegExp(p as String, caseSensitive: false), returnsNormally, reason: '${t['id']} $p');
          }
        }
        expect(t['explanation'], isNotEmpty, reason: t['id'] as String);
        expect(t['amendment'], isNotEmpty, reason: t['id'] as String);
        if (t['mode'] != 'computed') expect(t['patterns'], isNotEmpty, reason: t['id'] as String);
      }
      expect(scanner.traps.length, traps.length);
      expect(scanner.version, '2026.11');
      expect(AgreementTrap.fromJson(scanner.traps.first.toJson()).toJson(), scanner.traps.first.toJson());
    });

    test('catalogue validation rejects duplicates and unknown computed checks', () {
      Map<String, dynamic> trap(String id, {String mode = 'present', String? computed}) =>
          {'id': id, 'title': 't', 'severity': 'red', 'mode': mode, 'computed': computed, 'patterns': ['x']};
      expect(() => AgreementTrapScanner.fromJsonString(jsonEncode({'traps': [trap('a'), trap('a')]})),
          throwsFormatException);
      expect(() => AgreementTrapScanner.fromJsonString(jsonEncode({'traps': [trap('a', mode: 'computed', computed: 'nope')]})),
          throwsFormatException);
      expect(() => AgreementTrapScanner.fromJsonString(jsonEncode({'traps': [{...trap('a'), 'severity': 'green'}]})),
          throwsFormatException);
    });
  });

  // -------------------------------------------------------------------------
  group('AgreementTrapScanner', () {
    test('nasty agreement triggers the expected traps (MH)', () {
      final r = scanner.scan(nastyAgreement, rules.byCode('MH'), now: now);
      final ids = r.findings.where((f) => f.severity != RiskLevel.green).map((f) => f.trapId).toSet();
      const expected = [
        'asymmetric_lock_in', 'asymmetric_notice', 'painting_deduction_fixed', 'cleaning_charges_fixed',
        'deposit_refund_timeline_missing', 'refund_after_new_tenant', 'deposit_forfeiture_entire',
        'non_refundable_deposit_portion', 'rent_hike_discretion', 'escalation_above_10', 'auto_renewal_with_hike',
        'utility_disconnection', 'entry_without_notice', 'duplicate_keys_retained', 'deductions_sole_discretion',
        'unilateral_term_change', 'structural_repairs_tenant', 'property_tax_on_tenant', 'society_fees_on_tenant',
        'early_exit_full_lockin_rent', 'late_interest_high', 'far_jurisdiction', 'eviction_without_cause',
        'unlimited_indemnity', 'as_is_no_inventory', 'wear_and_tear_missing', 'electricity_rate_arbitrary',
        'water_flat_rate', 'cash_only_no_receipt', 'brokerage_on_renewal', 'stamp_registration_cost_tenant',
        'guest_ban', 'police_verification_missing', 'registration_missing', 'complaint_restriction', 'subletting_ban',
      ];
      expect(ids, containsAll(expected), reason: 'missing: ${expected.where((e) => !ids.contains(e))}');
      expect(r.findings.where((f) => f.severity == RiskLevel.green), isEmpty);
      expect(r.score, 0);
      expect(r.redCount, greaterThanOrEqualTo(10));
      expect(r.terms.toJson(), {
        'rent': 40000.0,
        'deposit': 160000.0,
        'tenantNoticeDays': 90,
        'landlordNoticeDays': 15,
        'lockInMonths': 11,
        'escalationPct': 15.0,
        'leaseMonths': 11,
        'depositRefundDays': null,
        'rentRevisionNoticeDays': null,
      });
      final utility = r.findings.singleWhere((f) => f.trapId == 'utility_disconnection');
      expect(utility.stateNote, contains('Sec 29, MRCA 1999'));
      expect(utility.snippet, contains('disconnect electricity'));
      expect(utility.snippet.length, lessThanOrEqualTo(80 * 2 + 40 + 6));
      final notice = r.findings.singleWhere((f) => f.trapId == 'asymmetric_notice');
      expect(notice.explanation, contains('90 days'));
      expect(notice.explanation, contains('15 days'));
      expect(r.findings.first.severity, RiskLevel.red);
      expect(r.findings.last.severity, RiskLevel.amber);
    });

    test('fair agreement produces greens and no reds', () {
      for (final code in ['MH', 'UP']) {
        final r = scanner.scan(fairAgreement(), rules.byCode(code), now: now);
        final bad = r.findings.where((f) => f.severity != RiskLevel.green).map((f) => '${f.trapId}: ${f.snippet}');
        expect(r.redCount, 0, reason: '$code: $bad');
        expect(r.amberCount, 0, reason: '$code: $bad');
        final greens = r.findings.where((f) => f.severity == RiskLevel.green).map((f) => f.trapId).toSet();
        expect(
            greens,
            containsAll(['deposit_refund_timeline_missing', 'wear_and_tear_missing', 'police_verification_missing',
                'registration_missing', 'asymmetric_lock_in', 'asymmetric_notice', 'escalation_above_10']),
            reason: code);
        expect(r.score, 100);
        expect(r.findings.every((f) => f.amendment.isEmpty), isTrue);
        expect(r.findings.singleWhere((f) => f.trapId == 'wear_and_tear_missing').title,
            'Normal wear and tear is protected');
        if (code == 'UP') {
          expect(greens, containsAll(['deposit_above_cap', 'rent_revision_notice_short', 'deposit_refund_late']));
        }
      }
    });

    test('registration: MH red cites Section 55, MTA states cite Rent Authority, KA 11 months not required', () {
      final text = fairAgreement(withRegistration: false);
      final mh = scanner.scan(text, rules.byCode('MH'), now: now).findings.singleWhere((f) => f.trapId == 'registration_missing');
      expect(mh.severity, RiskLevel.red);
      expect(mh.stateNote, contains('Section 55'));
      for (final code in ['UP', 'TN']) {
        final f = scanner.scan(text, rules.byCode(code), now: now).findings.singleWhere((f) => f.trapId == 'registration_missing');
        expect(f.severity, RiskLevel.red, reason: code);
        expect(f.stateNote, isNot(contains('Section 55')), reason: code);
        expect(f.explanation, contains('Rent Authority'), reason: code);
      }
      final ka = scanner.scan(text, rules.byCode('KA'), now: now);
      expect(ka.findings.where((f) => f.trapId == 'registration_missing'), isEmpty);
      final kaLong = scanner.scan(text.replaceAll('eleven (11) months', 'twenty-four (24) months'), rules.byCode('KA'), now: now);
      expect(kaLong.findings.singleWhere((f) => f.trapId == 'registration_missing').stateNote, contains('Section 17'));
      expect(scanner.scan(text, rules.byCode('MH'), now: now).score, lessThan(100));
    });

    test('deposit 3x rent: red cap breach in UP/TN, nothing in MH', () {
      const text = 'The monthly rent is Rs. 30,000. The Licensee has paid a security deposit of Rs. 90,000.';
      for (final code in ['UP', 'TN']) {
        final f = scanner.scan(text, rules.byCode(code), now: now).findings.singleWhere((f) => f.trapId == 'deposit_above_cap');
        expect(f.severity, RiskLevel.red, reason: code);
        expect(f.stateNote, contains(rules.byCode(code).frameworkShort), reason: code);
        expect(f.explanation, contains('₹60,000'), reason: code);
      }
      final mh = scanner.scan(text, rules.byCode('MH'), now: now);
      expect(mh.findings.where((f) => f.trapId == 'deposit_above_cap'), isEmpty);
      expect(mh.terms.deposit, 90000);
      final monthsText = scanner.scan("The monthly rent is Rs 30,000. Deposit equal to three months' rent.", rules.byCode('UP'), now: now);
      expect(monthsText.terms.deposit, 90000);
      expect(monthsText.findings.singleWhere((f) => f.trapId == 'deposit_above_cap').severity, RiskLevel.red);
    });

    test('state timelines: late refund and short revision notice in MTA states', () {
      const text = 'The monthly rent is Rs 30,000 and the security deposit of Rs 60,000 shall be refunded within '
          "45 days of vacating. The rent may be revised on renewal with 30 days' written notice.";
      final up = scanner.scan(text, rules.byCode('UP'), now: now);
      expect(up.terms.depositRefundDays, 45);
      expect(up.terms.rentRevisionNoticeDays, 30);
      expect(up.findings.singleWhere((f) => f.trapId == 'deposit_refund_late').severity, RiskLevel.red);
      expect(up.findings.singleWhere((f) => f.trapId == 'rent_revision_notice_short').explanation, contains('90 days'));
      final mh = scanner.scan(text, rules.byCode('MH'), now: now);
      expect(mh.findings.where((f) => f.trapId == 'deposit_refund_late' || f.trapId == 'rent_revision_notice_short'),
          isEmpty);
      final generic = scanner.scan(text, rules.byCode('GENERIC'), now: now);
      expect(generic.findings.singleWhere((f) => f.trapId == 'deposit_refund_late').severity, RiskLevel.amber);
    });

    test('unless clauses suppress protective wording', () {
      final r = scanner.scan(
          'The Licensor shall not cut off or withhold water or electricity. Painting charges shall be deducted at '
          'actual cost only if walls are damaged beyond normal wear and tear.',
          rules.byCode('MH'),
          now: now);
      final ids = r.findings.map((f) => f.trapId);
      expect(ids, isNot(contains('utility_disconnection')));
      expect(ids, isNot(contains('painting_deduction_fixed')));
      List<String> cashIds(String t) =>
          scanner.scan(t, rules.byCode('MH'), now: now).findings.map((f) => f.trapId).toList();
      expect(cashIds('Rent shall be paid by bank transfer and not in cash.'), isNot(contains('cash_only_no_receipt')));
      expect(cashIds('The monthly rent shall be paid in cash.'), contains('cash_only_no_receipt'));
    });

    test('blank text gives an empty report; report round-trips through JSON', () {
      final empty = scanner.scan('   ', rules.byCode('MH'), now: now);
      expect(empty.findings, isEmpty);
      expect(empty.scannedAt, now);
      final r = scanner.scan(nastyAgreement, rules.byCode('UP'), now: now);
      final back = ScanReport.fromJson(jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>);
      expect(back.toJson(), r.toJson());
      expect(r.toJson()['score'], r.score);
    });

    test('score formula: clamp then +2 per green', () {
      TrapFinding f(RiskLevel l) => TrapFinding(
          trapId: 'x', title: 't', severity: l, category: 'c', explanation: 'e', amendment: 'a', snippet: '');
      ScanReport report(int red, int amber, int green) => ScanReport(
            findings: [
              for (var i = 0; i < red; i++) f(RiskLevel.red),
              for (var i = 0; i < amber; i++) f(RiskLevel.amber),
              for (var i = 0; i < green; i++) f(RiskLevel.green),
            ],
            terms: const AgreementTerms(),
            stateCode: 'MH',
            scannedAt: now,
          );
      expect(report(0, 0, 0).score, 100);
      expect(report(1, 1, 0).score, 79);
      expect(report(1, 1, 3).score, 85);
      expect(report(0, 0, 5).score, 100);
      expect(report(7, 0, 2).score, 4);
      expect(report(10, 10, 0).score, 0);
    });

    test('amendment and negotiation messages', () {
      final r = scanner.scan(nastyAgreement, rules.byCode('MH'), now: now);
      final utility = r.findings.singleWhere((f) => f.trapId == 'utility_disconnection');
      final msg = AgreementTrapScanner.buildAmendmentMessage(utility, landlordName: 'Rajesh ji');
      expect(msg, startsWith('Hi Rajesh ji,'));
      expect(msg, contains('"${utility.title}"'));
      expect(msg, contains(utility.amendment));
      expect(msg, contains('Sec 29, MRCA 1999'));
      expect(AgreementTrapScanner.buildAmendmentMessage(utility), startsWith('Hi Sir/Madam,'));

      final negotiation = AgreementTrapScanner.buildNegotiationMessage(r,
          landlordName: 'Rajesh ji', tenantName: 'Priya', flatLabel: 'A-1203');
      final asks = r.findings.where((f) => f.severity != RiskLevel.green).toList();
      expect(RegExp(r'^\d+\. ', multiLine: true).allMatches(negotiation).length, asks.length);
      expect(negotiation, contains('1. ${asks.first.title}'));
      expect(negotiation, contains('for A-1203'));
      expect(negotiation, endsWith('Priya'));
      final redOnly = AgreementTrapScanner.buildNegotiationMessage(r, includeAmber: false);
      expect(RegExp(r'^\d+\. ', multiLine: true).allMatches(redOnly).length, r.redCount);

      final fair = scanner.scan(fairAgreement(), rules.byCode('MH'), now: now);
      expect(AgreementTrapScanner.buildNegotiationMessage(fair), contains('looks fair'));
      final green = fair.findings.first;
      expect(() => AgreementTrapScanner.buildAmendmentMessage(green), throwsArgumentError);
    });

    test('extractAgreementTerms reads raw text with the Rupee sign', () {
      final t = extractAgreementTerms('Monthly rent of ₹45,000. Security deposit of ₹1,35,000 refundable at the time '
          "of vacating. Lock-in period of six (6) months. Either party may terminate with one month's notice. "
          'Rent shall increase by 7.5% on renewal. Term of 2 years.');
      expect(t.rent, 45000);
      expect(t.deposit, 135000);
      expect(t.depositRefundDays, 0);
      expect(t.lockInMonths, 6);
      expect(t.tenantNoticeDays, 30);
      expect(t.landlordNoticeDays, 30);
      expect(t.escalationPct, 7.5);
      expect(t.leaseMonths, 24);
    });
  });

  test('worstLevel', () {
    expect(worstLevel(const []), RiskLevel.green);
    expect(worstLevel([RiskLevel.amber, RiskLevel.green]), RiskLevel.amber);
    expect(worstLevel([RiskLevel.amber, RiskLevel.red, RiskLevel.green]), RiskLevel.red);
  });

  test('StateRule fixtures used above exist', () {
    expect(rules.byCode('MH').registrationSection, contains('Section 55'));
    expect(rules.byCode('UP').depositCapMonths, 2);
    expect(rules.byCode('KA').registrationRule, RegistrationRuleKind.above11Months);
  });

  // -------------------------------------------------------------------------
  // Regressions found in adversarial review.
  group('review regressions', () {
    test('rhyming sibling given names with the same surname are not a match', () {
      for (final (a, b) in [
        ('Rakesh Kumar', 'Rajesh Kumar'),
        ('Rakesh Kumar Sharma', 'Rajesh Kumar Sharma'),
        ('Ramesh Sharma', 'Rajesh Sharma'),
        ('Sunil Gupta', 'Sushil Gupta'),
      ]) {
        expect(matchLevelFor(nameSimilarity(a, b)), MatchLevel.partial, reason: '$a vs $b');
      }
      // Spelling variants of a surname are still the same person.
      expect(matchLevelFor(nameSimilarity('Rajesh Choudhary', 'Rajesh Chaudhary')), MatchLevel.match);
    });

    test('a bare surname is only a partial match for the full name', () {
      expect(matchLevelFor(nameSimilarity('Sharma', 'Rajesh Sharma')), MatchLevel.partial);
      expect(matchLevelFor(nameSimilarity('Kumar Sharma', 'Rajesh Kumar Sharma')), MatchLevel.partial);
      final r = OwnershipCrossCheck.run(ownerIdText: panCard, payeeAccountName: 'SHARMA');
      expect(r.items.singleWhere((i) => i.id == 'payee_account').level, RiskLevel.amber);
    });

    test('lakh/crore amounts are exact to the paisa', () {
      expect(parseInrAmount('2.3L'), 230000);
      expect(parseInrAmount('1.15 lakh'), 115000);
      expect(parseInrAmount('1.2 lakh'), 120000);
      expect(extractDealTerms([const ChatMessage(sender: 'A', text: 'Deposit 1.2L, rent 60k')]).deposit, 120000);
    });

    test('agreement amounts written "Rs X as deposit", INR and Rupees are read', () {
      final t = extractAgreementTerms('The Licensee has paid a sum of Rs. 80,000/- (Rupees Eighty Thousand only) to '
          'the Licensor as interest free refundable security deposit. The Licensee shall pay Rs. 40,000/- per month '
          'as licence fee.');
      expect(t.rent, 40000);
      expect(t.deposit, 80000);
      final inr = extractAgreementTerms('The monthly rent shall be INR 40,000. The security deposit shall be '
          'Rupees 1,20,000.');
      expect(inr.rent, 40000);
      expect(inr.deposit, 120000);
    });

    test('stamp paper value is not read as rent', () {
      final t = extractAgreementTerms('This Rent Agreement is executed on a stamp paper of Rs. 100. The monthly '
          'rent is Rs. 25,000 and deposit Rs. 50,000.');
      expect(t.rent, 25000);
      expect(t.deposit, 50000);
    });

    test('notice is attributed to the party giving it, not the recipient', () {
      final a = extractAgreementTerms("The Licensor shall give the Licensee two months' notice. The Licensee shall "
          "give one month's notice to the Licensor.");
      expect(a.landlordNoticeDays, 60);
      expect(a.tenantNoticeDays, 30);
      final b = extractAgreementTerms("One month's notice shall be given to the Licensee by the Licensor. The "
          'Licensee may vacate by giving three months notice.');
      expect(b.landlordNoticeDays, 30);
      expect(b.tenantNoticeDays, 90);
      final c = extractAgreementTerms('The Licensor may ask the Licensee to vacate by giving 15 days notice. The '
          'Licensee shall give 2 months notice.');
      expect(c.landlordNoticeDays, 15);
      expect(c.tenantNoticeDays, 60);
    });

    List<String> nonGreen(String text, [String code = 'MH']) => scanner
        .scan(text, rules.byCode(code), now: now)
        .findings
        .where((f) => f.severity != RiskLevel.green)
        .map((f) => f.trapId)
        .toList();

    test('lock-in binding the landlord in a separate clause is mutual', () {
      final r = scanner.scan(
          'There shall be a lock-in period of 6 months. The Licensee shall not vacate during the lock-in period. '
          'The Licensor shall not terminate this agreement during the lock-in period.',
          rules.byCode('MH'),
          now: now);
      expect(r.findings.singleWhere((f) => f.trapId == 'asymmetric_lock_in').severity, RiskLevel.green);
    });

    test('a protective sentence elsewhere does not hide a trap (unless is per clause)', () {
      expect(
          nonGreen('The Licensor shall not be responsible for stoppage of water supply by the municipality. '
              'The Licensor may disconnect electricity if rent is unpaid.'),
          contains('utility_disconnection'));
      expect(
          nonGreen('Painting at actual cost for damage. In addition, one month\'s rent shall be deducted towards '
              'painting.'),
          contains('painting_deduction_fixed'));
      expect(
          nonGreen('Stamp duty and registration charges shall be borne entirely by the Licensee. This agreement '
              'is signed by both parties.'),
          contains('stamp_registration_cost_tenant'));
      // A document-level inventory still suppresses "as is where is".
      expect(nonGreen('The premises are given on an as is where is basis. The inventory is in Annexure A.'),
          isNot(contains('as_is_no_inventory')));
      expect(nonGreen('The premises are given on an as is where is basis.'), contains('as_is_no_inventory'));
    });

    test('negated wording does not trigger traps', () {
      for (final (text, trap) in [
        ('The entire security deposit shall not be forfeited under any circumstances.', 'deposit_forfeiture_entire'),
        ('The Licensor may not increase the licence fee during the term.', 'rent_hike_discretion'),
        ('The Licensor is not liable for power cuts or water shortage caused by the authorities.',
            'utility_disconnection'),
        ('The Licensor may enter the premises at all reasonable times with prior notice to the Licensee.',
            'entry_without_notice'),
      ]) {
        expect(nonGreen(text), isNot(contains(trap)), reason: text);
      }
    });

    test('the catalogue amendments themselves raise no red trap', () {
      final amended = scanner.traps.map((t) => t.amendment).join(' ');
      for (final code in ['MH', 'UP']) {
        final r = scanner.scan(amended, rules.byCode(code), now: now);
        final bad = r.findings
            .where((f) => f.severity != RiskLevel.green)
            .where((f) => scanner.traps.firstWhere((t) => t.id == f.trapId).mode == TrapMode.present)
            .map((f) => f.trapId)
            .toList();
        // Amber "info" traps restate lawful limits and stay visible by design.
        expect(bad.where((id) => id != 'overstay_penalty' && id != 'subletting_ban'), isEmpty, reason: code);
      }
    });

    test('"18% interest" with the rate first is caught; escalation of exactly 10% is green', () {
      expect(nonGreen('The Licensee shall pay 18% interest on delayed licence fee.'), contains('late_interest_high'));
      expect(nonGreen('The Licensee shall pay 12% interest on delayed licence fee.'), isNot(contains('late_interest_high')));
      final r = scanner.scan('The rent shall be increased by 10% on renewal.', rules.byCode('MH'), now: now);
      expect(r.findings.singleWhere((f) => f.trapId == 'escalation_above_10').severity, RiskLevel.green);
      final r2 = scanner.scan('The rent shall be increased by 10.5% on renewal.', rules.byCode('MH'), now: now);
      expect(r2.findings.singleWhere((f) => f.trapId == 'escalation_above_10').severity, RiskLevel.amber);
    });

    List<String> chatFlags(String raw) => audit(parseChat(raw)).map((f) => f.id).toList();

    test('token refund terms must be about the token, and a question is not a term', () {
      expect(chatFlags('Token 10k. Deposit refundable within 7 days of vacating.'),
          contains(DealFlagIds.tokenNoRefundTerms));
      expect(
          chatFlags('12/03/26, 10:15 pm - Priya: Is the token refundable?\n'
              '12/03/26, 10:16 pm - Owner: Token 10k only'),
          contains(DealFlagIds.tokenNoRefundTerms));
      expect(
          chatFlags('12/03/26, 10:15 pm - Owner: Token 10k\n12/03/26, 10:16 pm - Owner: It is non refundable'),
          allOf(contains(DealFlagIds.tokenNonRefundable), isNot(contains(DealFlagIds.tokenNoRefundTerms))));
      expect(chatFlags('Token 10k. It is fully refundable if the agreement is not signed.'),
          isNot(contains(DealFlagIds.tokenNoRefundTerms)));
    });

    test('"no brokerage" is not an ambiguous brokerage trigger', () {
      expect(chatFlags('Direct owner, no brokerage. Rent 30k all inclusive.'),
          isNot(contains(DealFlagIds.brokerageTriggerAmbiguous)));
    });

    test('"don\'t worry" alone is not a repair promise', () {
      expect(chatFlags("Don't worry, I'll pay on time."), isNot(contains(DealFlagIds.verbalPromise)));
      expect(chatFlags("Don't worry, the geyser will be fixed."), contains(DealFlagIds.verbalPromise));
    });

    test('"rent + 3k maintenance" means maintenance is extra', () {
      final t = extractDealTerms([const ChatMessage(sender: 'A', text: 'Rent 45k + 3k maintenance.')]);
      expect(t.maintenance, 3000);
      expect(t.maintenanceIncluded, isFalse);
    });

    test('percentages and articles are not flat or tower ids', () {
      expect(extractFlatIdentifiers('A flat 10% hike per annum. Flat No. 502, Tower C').toJson(),
          {'flat': '502', 'tower': 'C', 'pin': null});
      expect(extractFlatIdentifiers('In the building a lift is provided. Flat 12, Tower B').tower, 'B');
    });
  });
}
