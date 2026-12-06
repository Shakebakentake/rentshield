// Stage 3 (Live): shared-flat ledger - flatmates, monthly bills, reimbursements, the
// deposit chain, shared assets and a flatmate handover plan.
import 'dart:typed_data';

import '../core/shared_flat/handover_ledger.dart';
import 'feature_controller.dart';
import 'tenancy_controller.dart';

/// A planned flatmate swap (outgoing -> incoming) to settle with [HandoverSettlement].
class HandoverPlan {
  const HandoverPlan({
    required this.outgoingId,
    required this.incomingId,
    required this.date,
    this.outgoingPrepaidMonth = true,
    this.incomingBuysDeposit = true,
    this.buyOutFractions = const {},
  });

  final String outgoingId;
  final String incomingId;
  final DateTime date;
  final bool outgoingPrepaidMonth;
  final bool incomingBuysDeposit;

  /// assetId -> fraction (0..1) of the outgoing person's share the incoming buys; default 1.
  final Map<String, double> buyOutFractions;

  Map<String, dynamic> toJson() => {
        'outgoingId': outgoingId,
        'incomingId': incomingId,
        'date': date.toIso8601String(),
        'outgoingPrepaidMonth': outgoingPrepaidMonth,
        'incomingBuysDeposit': incomingBuysDeposit,
        'buyOutFractions': buyOutFractions,
      };

  factory HandoverPlan.fromJson(Map<String, dynamic> j) => HandoverPlan(
        outgoingId: j['outgoingId'] as String,
        incomingId: j['incomingId'] as String,
        date: DateTime.parse(j['date'] as String),
        outgoingPrepaidMonth: j['outgoingPrepaidMonth'] as bool? ?? true,
        incomingBuysDeposit: j['incomingBuysDeposit'] as bool? ?? true,
        buyOutFractions: {
          for (final e in ((j['buyOutFractions'] as Map?) ?? const {}).entries)
            e.key as String: (e.value as num).toDouble(),
        },
      );
}

/// Flatmates tab state. Money maths is delegated to the shared_flat engine.
class LedgerController extends FeatureController {
  LedgerController(super.services, this.tenancy);

  final TenancyController tenancy;

  @override
  String get storageKey => 'ledger';

  List<Flatmate> flatmates = [];

  /// The flatmate who is this device's user.
  String? meId;

  /// Bills per calendar month (key = 1st of the month).
  Map<DateTime, List<SharedBill>> bills = {};
  List<LedgerEntry> entries = [];
  List<DepositChainEvent> depositEvents = [];
  List<SharedAsset> assets = [];
  HandoverPlan? handoverPlan;

  Flatmate? flatmateById(String id) => flatmates.where((f) => f.id == id).firstOrNull;
  Flatmate? get me => meId == null ? null : flatmateById(meId!);

  List<DateTime> get billMonths => bills.keys.toList()..sort();
  List<SharedBill> billsFor(DateTime month) => bills[_month(month)] ?? const [];

  // ---- mutations ----

  Future<void> saveFlatmate(Flatmate f) async {
    flatmates = _upsert(flatmates, f, (x) => x.id);
    meId ??= f.id;
    await commit();
  }

  Future<void> removeFlatmate(String id) async {
    flatmates = flatmates.where((f) => f.id != id).toList();
    if (meId == id) meId = flatmates.firstOrNull?.id;
    await commit();
  }

  Future<void> setMe(String id) async {
    meId = id;
    await commit();
  }

  /// Adds/replaces a bill in [month]. Throws ArgumentError (engine message) when the
  /// month would no longer split, e.g. a payer who is not a flatmate.
  Future<void> saveBill(DateTime month, SharedBill bill) async {
    final m = _month(month);
    final next = _upsert(billsFor(m), bill, (b) => b.id);
    computeMonthlySplit(next, flatmates, m);
    bills = {...bills, m: next};
    await commit();
  }

  Future<void> removeBill(DateTime month, String billId) async {
    final m = _month(month);
    final next = billsFor(m).where((b) => b.id != billId).toList();
    bills = {...bills}..remove(m);
    if (next.isNotEmpty) bills[m] = next;
    await commit();
  }

  /// Bill payments / reimbursements between flatmates (deposit kinds do not affect balances).
  Future<void> saveEntry(LedgerEntry e) async {
    entries = _upsert(entries, e, (x) => x.id);
    await commit();
  }

  Future<void> removeEntry(String id) async {
    entries = entries.where((e) => e.id != id).toList();
    await commit();
  }

  Future<void> saveDepositEvent(DepositChainEvent e) async {
    depositEvents = _upsert(depositEvents, e, (x) => x.id);
    await commit();
  }

  Future<void> removeDepositEvent(String id) async {
    depositEvents = depositEvents.where((e) => e.id != id).toList();
    await commit();
  }

  Future<void> saveAsset(SharedAsset a) async {
    assets = _upsert(assets, a, (x) => x.id);
    await commit();
  }

  Future<void> removeAsset(String id) async {
    assets = assets.where((a) => a.id != id).toList();
    await commit();
  }

  Future<void> setHandoverPlan(HandoverPlan? plan) async {
    handoverPlan = plan;
    await commit();
  }

  // ---- computed ----

  /// Null when the month has no bills or cannot be split (e.g. a payer was removed).
  MonthlySplit? splitFor(DateTime month) {
    final b = billsFor(month);
    if (b.isEmpty) return null;
    try {
      return computeMonthlySplit(b, flatmates, _month(month));
    } on ArgumentError {
      return null;
    }
  }

  List<MonthlySplit> get splits => [for (final m in billMonths) ?splitFor(m)];

  /// Positive = is owed money.
  Map<String, double> get balances => computeBalances(splits, entries);

  double get myBalance => meId == null ? 0 : balances[meId] ?? 0;

  List<Transfer> get settleUpTransfers => settleUp(balances);

  DepositChainState get depositChain => DepositChain.compute(depositEvents);

  /// Null without a (valid) plan.
  HandoverResult? get handoverResult {
    final p = handoverPlan;
    final out = p == null ? null : flatmateById(p.outgoingId);
    final inc = p == null ? null : flatmateById(p.incomingId);
    if (p == null || out == null || inc == null) return null;
    final month = _month(p.date);
    // Full-month shares as if the outgoing flatmate stayed the whole month and the
    // incoming one never came, using the latest bills on or before that month.
    final template = billMonths.where((m) => !m.isAfter(month)).lastOrNull;
    var rentShare = 0.0;
    final utilityShares = <String, double>{};
    if (template != null) {
      final stay = [
        for (final f in flatmates)
          if (f.id == out.id)
            Flatmate(id: f.id, name: f.name, roomLabel: f.roomLabel, roomWeight: f.roomWeight, moveIn: f.moveIn)
          else if (f.id != inc.id && f.occupiedDaysIn(month) > 0)
            f,
      ];
      try {
        final split = computeMonthlySplit(bills[template]!, stay, month);
        for (final b in bills[template]!) {
          final share = split.perBill[b.id]?[out.id] ?? 0;
          if (b.category == BillCategory.rent) {
            rentShare += share;
          } else if (share > 0) {
            utilityShares[b.label] = (utilityShares[b.label] ?? 0) + share;
          }
        }
      } on ArgumentError {
        return null;
      }
    }
    try {
      return HandoverSettlement.compute(
        outgoing: out,
        incoming: inc,
        handoverDate: p.date,
        monthlyRentShare: rentShare,
        utilityShares: utilityShares,
        outgoingPrepaidMonth: p.outgoingPrepaidMonth,
        outgoingDepositStake: depositChain.stakes[out.id] ?? 0,
        incomingBuysDeposit: p.incomingBuysDeposit,
        assets: assets,
        buyOutFractions: p.buyOutFractions,
      );
    } on ArgumentError {
      return null;
    }
  }

  /// "Flatmate Exit & Settlement" PDF. Throws [StateError] without a valid plan.
  Future<Uint8List> settlementPdf() {
    final r = handoverResult;
    if (r == null) throw StateError('Set up a valid handover first.');
    return buildFlatmateExitSettlementPdf(
      result: r,
      outgoing: flatmateById(r.outgoingId)!,
      incoming: flatmateById(r.incomingId)!,
      remaining: [for (final f in flatmates) if (f.id != r.outgoingId && f.id != r.incomingId) f],
      chain: depositChain,
      flatLabel: tenancy.lease?.flatLabel,
    );
  }

  /// WhatsApp settlement text for the outgoing flatmate; null without a valid plan.
  String? get settlementWhatsApp {
    final r = handoverResult;
    return r == null ? null : buildSettlementWhatsApp(r, flatmateById(r.outgoingId)!, flatmateById(r.incomingId)!);
  }

  // ---- alerts ----

  @override
  List<AppAlert> alerts(DateTime now) {
    final b = myBalance;
    if (b.abs() <= 500) return const [];
    final amount = 'Rs ${b.abs().round()}';
    return [
      AppAlert(
        id: 'flatmate_balance',
        title: b > 0 ? 'Flatmates owe you $amount' : 'You owe flatmates $amount',
        detail: 'Settle up in ${settleUpTransfers.length} transfer${settleUpTransfers.length == 1 ? '' : 's'}.',
        severity: AlertSeverity.warning,
        stage: LifecycleStage.live,
        subTab: 2,
      ),
    ];
  }

  // ---- persistence ----

  @override
  Map<String, dynamic> toJson() => {
        'flatmates': [for (final f in flatmates) f.toJson()],
        'meId': meId,
        'bills': {
          for (final e in bills.entries) e.key.toIso8601String(): [for (final b in e.value) b.toJson()],
        },
        'entries': [for (final e in entries) e.toJson()],
        'depositEvents': [for (final e in depositEvents) e.toJson()],
        'assets': [for (final a in assets) a.toJson()],
        'handoverPlan': handoverPlan?.toJson(),
      };

  @override
  void restore(Map<String, dynamic> j) {
    flatmates = _list(j['flatmates'], Flatmate.fromJson);
    meId = j['meId'] as String?;
    bills = {
      for (final e in ((j['bills'] as Map?) ?? const {}).entries)
        DateTime.parse(e.key as String): _list(e.value, SharedBill.fromJson),
    };
    entries = _list(j['entries'], LedgerEntry.fromJson);
    depositEvents = _list(j['depositEvents'], DepositChainEvent.fromJson);
    assets = _list(j['assets'], SharedAsset.fromJson);
    handoverPlan =
        j['handoverPlan'] == null ? null : HandoverPlan.fromJson((j['handoverPlan'] as Map).cast<String, dynamic>());
  }

  void _clear() {
    flatmates = [];
    meId = null;
    bills = {};
    entries = [];
    depositEvents = [];
    assets = [];
    handoverPlan = null;
  }

  @override
  Future<void> reset() async {
    _clear();
    await commit();
  }

  /// Aarav (master bedroom, weight 1.5) with Rohan and Kabir; Rohan hands over to
  /// Ishaan on 16 Dec 2026.
  @override
  Future<void> loadDemo() async {
    _clear();
    final may1 = DateTime(2026, 5, 1), handover = DateTime(2026, 12, 16);
    flatmates = [
      Flatmate(
          id: 'aarav', name: 'Aarav Mehta', roomLabel: 'Master bedroom', roomWeight: 1.5, moveIn: may1, phone: '919820054321'),
      Flatmate(
          id: 'rohan',
          name: 'Rohan Desai',
          roomLabel: 'Bedroom 2 (shared)',
          moveIn: may1,
          moveOut: handover,
          phone: '919833012345'),
      Flatmate(id: 'kabir', name: 'Kabir Shah', roomLabel: 'Bedroom 2 (shared)', moveIn: may1, phone: '919867045678'),
      Flatmate(id: 'ishaan', name: 'Ishaan Rao', roomLabel: 'Bedroom 2 (shared)', moveIn: handover, phone: '919920067890'),
    ];
    meId = 'aarav';
    bills = {
      DateTime(2026, 11): const [
        SharedBill(
            id: 'nov_rent', label: 'Rent', category: BillCategory.rent, amount: 52000, splitMode: SplitMode.weighted, payerId: 'aarav'),
        SharedBill(id: 'nov_cook', label: 'Cook', category: BillCategory.cook, amount: 6000, splitMode: SplitMode.equal, payerId: 'rohan'),
        SharedBill(id: 'nov_maid', label: 'Maid', category: BillCategory.maid, amount: 3000, splitMode: SplitMode.equal, payerId: 'kabir'),
        SharedBill(id: 'nov_wifi', label: 'Wi-Fi', category: BillCategory.wifi, amount: 1180, splitMode: SplitMode.equal, payerId: 'aarav'),
        SharedBill(
            id: 'nov_power',
            label: 'Electricity',
            category: BillCategory.electricity,
            amount: 2400,
            splitMode: SplitMode.weighted,
            payerId: 'rohan'),
      ],
    };
    entries = [
      LedgerEntry(
          id: 'demo_reimb_rohan',
          date: DateTime(2026, 11, 6),
          fromId: 'rohan',
          toId: 'aarav',
          amount: 10000,
          note: 'Towards Nov rent',
          kind: LedgerEntryKind.reimbursement),
      LedgerEntry(
          id: 'demo_reimb_kabir',
          date: DateTime(2026, 11, 7),
          fromId: 'kabir',
          toId: 'aarav',
          amount: 12000,
          note: 'Towards Nov rent',
          kind: LedgerEntryKind.reimbursement),
      LedgerEntry(
          id: 'demo_reimb_kabir_cook',
          date: DateTime(2026, 11, 12),
          fromId: 'kabir',
          toId: 'rohan',
          amount: 2000,
          note: 'Cook share',
          kind: LedgerEntryKind.reimbursement),
    ];
    final paid = DateTime(2026, 4, 25);
    depositEvents = [
      DepositChainEvent.paidToLandlord(id: 'demo_dep_aarav', date: paid, flatmateId: 'aarav', amount: 78000),
      DepositChainEvent.paidToLandlord(id: 'demo_dep_rohan', date: paid, flatmateId: 'rohan', amount: 39000),
      DepositChainEvent.paidToLandlord(id: 'demo_dep_kabir', date: paid, flatmateId: 'kabir', amount: 39000),
    ];
    assets = [
      SharedAsset(
          id: 'fridge',
          name: 'Refrigerator (double door)',
          purchasePrice: 28000,
          purchaseDate: DateTime(2025, 6, 10),
          ownerShares: const {'aarav': 0.5, 'rohan': 0.5}),
      SharedAsset(
          id: 'washer',
          name: 'Washing machine',
          purchasePrice: 22000,
          purchaseDate: DateTime(2026, 5, 3),
          ownerShares: const {'aarav': 0.34, 'rohan': 0.33, 'kabir': 0.33}),
      SharedAsset(
          id: 'router',
          name: 'Wi-Fi router',
          purchasePrice: 2500,
          purchaseDate: DateTime(2026, 5, 3),
          usefulLifeMonths: 36,
          ownerShares: const {'rohan': 1.0}),
    ];
    handoverPlan = HandoverPlan(
      outgoingId: 'rohan',
      incomingId: 'ishaan',
      date: handover,
      buyOutFractions: const {'fridge': 1.0, 'washer': 1.0, 'router': 1.0},
    );
    await commit();
  }
}

DateTime _month(DateTime d) => DateTime(d.year, d.month);

List<T> _upsert<T>(List<T> list, T item, String Function(T) id) => list.any((x) => id(x) == id(item))
    ? [for (final x in list) id(x) == id(item) ? item : x]
    : [...list, item];

List<T> _list<T>(Object? raw, T Function(Map<String, dynamic>) f) =>
    [for (final e in (raw as List? ?? const [])) f((e as Map).cast<String, dynamic>())];
