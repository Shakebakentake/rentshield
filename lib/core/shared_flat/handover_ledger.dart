// Shared-flat engine: occupancy pro-rata bill splits, flatmate ledger + settle-up,
// deposit chain of custody, mid-month replacement handover, shared-asset depreciation
// and the "Flatmate Exit & Settlement" PDF. Pure Dart (web + VM).
//
// Conventions used by everything in this file:
// * Occupancy: a flatmate occupies every calendar day from `moveIn` (inclusive) up to
//   the day BEFORE `moveOut`. On a handover date the outgoing person has already left
//   and the incoming person occupies that day. Time-of-day is ignored.
// * Money: double rupees in and out, but arithmetic runs in integer paise. A
//   proportional split rounds each part to the paisa and the LAST participant (in
//   input order) absorbs the remainder, so the parts always add up to the total
//   exactly (in paise). No part ever takes the opposite sign of the total (see
//   `_allocate` for the tiny-amount case). NaN/infinite amounts throw ArgumentError.
import 'dart:math';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;

import '../common/disclaimer.dart';
import '../common/pdf_kit.dart';

// ------------------------------------------------------------------ flatmates

/// One person sharing the flat.
class Flatmate {
  /// Throws [ArgumentError] when [roomWeight] is not a positive finite number or
  /// [moveOut] is before [moveIn].
  Flatmate({
    required this.id,
    required this.name,
    this.roomLabel = '',
    this.roomWeight = 1.0,
    required this.moveIn,
    this.moveOut,
    this.phone,
  }) {
    if (!(roomWeight > 0 && roomWeight.isFinite)) {
      throw ArgumentError.value(roomWeight, 'roomWeight', 'must be a positive number');
    }
    final out = moveOut;
    if (out != null && _dateOnly(out).isBefore(_dateOnly(moveIn))) {
      throw ArgumentError.value(out, 'moveOut', 'must not be before moveIn');
    }
  }

  final String id;
  final String name;

  /// e.g. "Master bedroom".
  final String roomLabel;

  /// Relative room size used by [SplitMode.weighted]: 1.0 standard, 1.5 master, etc.
  final double roomWeight;

  /// First day of occupancy (inclusive).
  final DateTime moveIn;

  /// Day the flatmate leaves; their last occupied day is the day before. Null = still here.
  final DateTime? moveOut;

  /// Digits with country code, e.g. "919812345678" (for wa.me links).
  final String? phone;

  /// Calendar days of the month containing [month] that this flatmate occupies.
  int occupiedDaysIn(DateTime month) => _overlapDays(moveIn, moveOut, month);

  /// Copy with the given fields replaced (the id never changes).
  Flatmate copyWith({
    String? name,
    String? roomLabel,
    double? roomWeight,
    DateTime? moveIn,
    DateTime? moveOut,
    String? phone,
  }) =>
      Flatmate(
        id: id,
        name: name ?? this.name,
        roomLabel: roomLabel ?? this.roomLabel,
        roomWeight: roomWeight ?? this.roomWeight,
        moveIn: moveIn ?? this.moveIn,
        moveOut: moveOut ?? this.moveOut,
        phone: phone ?? this.phone,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'roomLabel': roomLabel,
        'roomWeight': roomWeight,
        'moveIn': moveIn.toIso8601String(),
        'moveOut': moveOut?.toIso8601String(),
        'phone': phone,
      };

  factory Flatmate.fromJson(Map<String, dynamic> json) => Flatmate(
        id: json['id'] as String,
        name: json['name'] as String,
        roomLabel: json['roomLabel'] as String? ?? '',
        roomWeight: (json['roomWeight'] as num?)?.toDouble() ?? 1.0,
        moveIn: DateTime.parse(json['moveIn'] as String),
        moveOut: _optDate(json['moveOut']),
        phone: json['phone'] as String?,
      );
}

// ------------------------------------------------------------- monthly split

enum BillCategory { rent, cook, maid, wifi, electricity, gas, water, maintenance, other }

enum SplitMode {
  /// amount * (roomWeight_i * days_i) / sum(roomWeight_j * days_j).
  weighted,

  /// amount * days_i / sum(days_j) - equal per head, pro-rated by occupancy.
  equal,

  /// [SharedBill.customShares] as relative weights; occupancy is ignored.
  custom,
}

/// A recurring or one-off household bill to split for a month.
class SharedBill {
  const SharedBill({
    required this.id,
    required this.label,
    required this.category,
    required this.amount,
    required this.splitMode,
    this.customShares,
    this.payerId,
  });

  final String id;
  final String label;
  final BillCategory category;

  /// Full bill for the month, in rupees (negative for a credit, split the same way).
  final double amount;
  final SplitMode splitMode;

  /// For [SplitMode.custom]: flatmateId -> relative weight (e.g. {a: 2, b: 1} or
  /// {a: 0.5, b: 0.25, c: 0.25}), normalised over the sum. Flatmates missing from
  /// the map pay nothing. Ignored for other modes.
  final Map<String, double>? customShares;

  /// Flatmate who paid the whole bill to the landlord/vendor. Null means every
  /// participant paid their own share directly, so the bill creates no debts.
  final String? payerId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'category': category.name,
        'amount': amount,
        'splitMode': splitMode.name,
        'customShares': customShares,
        'payerId': payerId,
      };

  factory SharedBill.fromJson(Map<String, dynamic> json) => SharedBill(
        id: json['id'] as String,
        label: json['label'] as String,
        category: BillCategory.values.byName(json['category'] as String),
        amount: (json['amount'] as num).toDouble(),
        splitMode: SplitMode.values.byName(json['splitMode'] as String),
        customShares: json['customShares'] == null ? null : _doubleMap(json['customShares']),
        payerId: json['payerId'] as String?,
      );
}

/// Result of [computeMonthlySplit]. All amounts are rupees rounded to the paisa.
class MonthlySplit {
  const MonthlySplit({
    required this.month,
    required this.daysInMonth,
    required this.occupiedDays,
    required this.perFlatmate,
    required this.perBill,
    required this.payers,
  });

  /// First day of the split month.
  final DateTime month;
  final int daysInMonth;

  /// flatmateId -> occupied days this month (every flatmate passed in, zeros included).
  final Map<String, int> occupiedDays;

  /// flatmateId -> total owed across all bills (every flatmate passed in, zeros included).
  final Map<String, double> perFlatmate;

  /// billId -> (flatmateId -> share). Only participants with a non-zero weight appear;
  /// each bill's shares sum exactly to its amount.
  final Map<String, Map<String, double>> perBill;

  /// billId -> payer flatmateId, for bills that had a [SharedBill.payerId].
  final Map<String, String> payers;

  Map<String, dynamic> toJson() => {
        'month': month.toIso8601String(),
        'daysInMonth': daysInMonth,
        'occupiedDays': occupiedDays,
        'perFlatmate': perFlatmate,
        'perBill': perBill,
        'payers': payers,
      };

  factory MonthlySplit.fromJson(Map<String, dynamic> json) => MonthlySplit(
        month: DateTime.parse(json['month'] as String),
        daysInMonth: json['daysInMonth'] as int,
        occupiedDays: {
          for (final MapEntry(:key, :value) in (json['occupiedDays'] as Map).entries)
            key as String: value as int,
        },
        perFlatmate: _doubleMap(json['perFlatmate']),
        perBill: {
          for (final MapEntry(:key, :value) in (json['perBill'] as Map).entries)
            key as String: _doubleMap(value),
        },
        payers: (json['payers'] as Map).cast<String, String>(),
      );
}

/// Splits [bills] for the calendar month containing [month] with occupancy pro-rata
/// (see [SplitMode]). Shares are rounded to the paisa and the last participant in
/// [flatmates] order absorbs the rounding, so every bill sums exactly to its amount.
/// For bills of a few paise, where that remainder would go negative, the excess is
/// taken back from the earlier shares that were rounded up, so no share ever has the
/// opposite sign of its bill.
///
/// Throws [ArgumentError] for duplicate flatmate/bill ids, a NaN or infinite amount,
/// a payer or custom-share id that is not in [flatmates], a negative custom share, or
/// a bill nobody can share (no occupied days in the month, or all custom shares zero).
MonthlySplit computeMonthlySplit(List<SharedBill> bills, List<Flatmate> flatmates, DateTime month) {
  final ids = {for (final f in flatmates) f.id};
  if (ids.length != flatmates.length) {
    throw ArgumentError.value(flatmates.map((f) => f.id).toList(), 'flatmates', 'duplicate flatmate id');
  }
  final days = {for (final f in flatmates) f.id: f.occupiedDaysIn(month)};
  final totals = {for (final f in flatmates) f.id: 0};
  final perBill = <String, Map<String, double>>{};
  final payers = <String, String>{};

  for (final bill in bills) {
    if (perBill.containsKey(bill.id)) {
      throw ArgumentError.value(bill.id, 'bills', 'duplicate bill id');
    }
    final payer = bill.payerId;
    if (payer != null) {
      if (!ids.contains(payer)) {
        throw ArgumentError.value(payer, 'payerId', 'payer of "${bill.label}" is not a flatmate');
      }
      payers[bill.id] = payer;
    }
    final weights = switch (bill.splitMode) {
      SplitMode.weighted => {for (final f in flatmates) f.id: f.roomWeight * days[f.id]!},
      SplitMode.equal => {for (final f in flatmates) f.id: days[f.id]!.toDouble()},
      SplitMode.custom => _customWeights(bill, flatmates, ids),
    };
    if (!weights.values.any((w) => w > 0)) {
      throw ArgumentError.value(bill.label, 'bills',
          'nobody to split this bill across in ${month.year}-${month.month} (no occupancy or zero custom shares)');
    }
    final parts = _allocate(_toPaise(bill.amount), weights);
    perBill[bill.id] = {for (final MapEntry(:key, :value) in parts.entries) key: _toRupees(value)};
    parts.forEach((id, paise) => totals[id] = totals[id]! + paise);
  }

  return MonthlySplit(
    month: DateTime(month.year, month.month),
    daysInMonth: _daysInMonth(month),
    occupiedDays: days,
    perFlatmate: {for (final MapEntry(:key, :value) in totals.entries) key: _toRupees(value)},
    perBill: perBill,
    payers: payers,
  );
}

Map<String, double> _customWeights(SharedBill bill, List<Flatmate> flatmates, Set<String> ids) {
  final custom = bill.customShares ?? const <String, double>{};
  for (final MapEntry(:key, :value) in custom.entries) {
    if (!ids.contains(key)) {
      throw ArgumentError.value(key, 'customShares', 'not a flatmate (bill "${bill.label}")');
    }
    if (!(value >= 0 && value.isFinite)) {
      throw ArgumentError.value(value, 'customShares', 'must be a non-negative number (bill "${bill.label}")');
    }
  }
  return {for (final f in flatmates) if (custom.containsKey(f.id)) f.id: custom[f.id]!};
}

// --------------------------------------------------------------------- ledger

/// What a [LedgerEntry] records. [affectsBalances] says whether [computeBalances]
/// counts it; deposit movements are capital tracked by [DepositChain] instead.
enum LedgerEntryKind {
  /// fromId covered an expense on toId's behalf outside the shared-bill splits.
  billPayment(true),

  /// Cash/UPI from one flatmate to another, e.g. settling up.
  reimbursement(true),
  depositToLandlord(false),
  depositBuyIn(false),
  depositRefund(false);

  const LedgerEntryKind(this.affectsBalances);
  final bool affectsBalances;
}

/// Money that moved from [fromId] to [toId] (flatmate ids, or [DepositChain.landlordId]).
class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.date,
    required this.fromId,
    required this.toId,
    required this.amount,
    this.note = '',
    required this.kind,
  });

  final String id;
  final DateTime date;
  final String fromId;
  final String toId;
  final double amount;
  final String note;
  final LedgerEntryKind kind;

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date.toIso8601String(),
        'fromId': fromId,
        'toId': toId,
        'amount': amount,
        'note': note,
        'kind': kind.name,
      };

  factory LedgerEntry.fromJson(Map<String, dynamic> json) => LedgerEntry(
        id: json['id'] as String,
        date: DateTime.parse(json['date'] as String),
        fromId: json['fromId'] as String,
        toId: json['toId'] as String,
        amount: (json['amount'] as num).toDouble(),
        note: json['note'] as String? ?? '',
        kind: LedgerEntryKind.values.byName(json['kind'] as String),
      );
}

/// A suggested payment produced by [settleUp]: [fromId] pays [toId] [amount] rupees.
class Transfer {
  const Transfer({required this.fromId, required this.toId, required this.amount});

  final String fromId;
  final String toId;
  final double amount;

  @override
  String toString() => 'Transfer($fromId -> $toId: $amount)';
}

/// Net position per flatmate in rupees (positive = is owed money, negative = owes).
///
/// Each bill share is owed to that bill's payer (bills without a payer net to zero).
/// [LedgerEntryKind.billPayment] and [LedgerEntryKind.reimbursement] entries credit
/// fromId and debit toId; deposit entries are ignored. Computed in paise, so the
/// result sums to exactly zero. Throws [ArgumentError] for a NaN or infinite amount.
Map<String, double> computeBalances(List<MonthlySplit> splits, List<LedgerEntry> entries) {
  final balance = <String, int>{};
  void add(String id, int paise) => balance[id] = (balance[id] ?? 0) + paise;

  for (final split in splits) {
    for (final MapEntry(key: billId, value: shares) in split.perBill.entries) {
      final payer = split.payers[billId];
      for (final MapEntry(key: id, value: share) in shares.entries) {
        final paise = payer == null ? 0 : _toPaise(share);
        add(id, -paise);
        if (payer != null) add(payer, paise);
      }
    }
  }
  for (final e in entries) {
    if (!e.kind.affectsBalances) continue;
    final paise = _toPaise(e.amount);
    add(e.fromId, paise);
    add(e.toId, -paise);
  }
  return {for (final MapEntry(:key, :value) in balance.entries) key: _toRupees(value)};
}

/// Greedy settle-up: repeatedly the largest debtor pays the largest creditor (ties go
/// to the earlier key in [balances]). Balances are first rounded to the paisa, so
/// floating-point noise is ignored. Yields at most n-1 transfers that zero every
/// balance (a tolerated 1-paisa drift stays with one flatmate).
///
/// Limitation: greedy is optimal for the usual 2-5 flatmate cases but not always the
/// global minimum (that is NP-hard); swap in subset matching if users report extra hops.
///
/// Throws [ArgumentError] when [balances] do not sum to zero within Rs. 0.01 or a
/// balance is NaN or infinite.
List<Transfer> settleUp(Map<String, double> balances) {
  final open = <String, int>{
    for (final MapEntry(:key, :value) in balances.entries)
      if (_toPaise(value) != 0) key: _toPaise(value),
  };
  final net = open.values.fold(0, (a, b) => a + b);
  if (net.abs() > 1) {
    throw ArgumentError.value(balances, 'balances', 'must sum to zero (off by ${_toRupees(net)})');
  }
  final transfers = <Transfer>[];
  while (true) {
    String? creditor;
    String? debtor;
    for (final MapEntry(:key, :value) in open.entries) {
      if (value > 0 && (creditor == null || value > open[creditor]!)) creditor = key;
      if (value < 0 && (debtor == null || value < open[debtor]!)) debtor = key;
    }
    if (creditor == null || debtor == null) break;
    final paise = min(open[creditor]!, -open[debtor]!);
    transfers.add(Transfer(fromId: debtor, toId: creditor, amount: _toRupees(paise)));
    open[creditor] = open[creditor]! - paise;
    open[debtor] = open[debtor]! + paise;
  }
  return transfers;
}

// -------------------------------------------------------------- deposit chain

enum DepositEventKind {
  paidToLandlord('Paid to landlord'),
  buyIn('Stake buy-in'),
  refundFromLandlord('Refund from landlord'),
  adjustment('Adjustment');

  const DepositEventKind(this.label);

  /// Human-readable label for lists and PDFs.
  final String label;
}

/// One movement in the chain of custody of the security deposit held by the landlord.
class DepositChainEvent {
  /// [flatmateId] paid [amount] (> 0) of deposit to the landlord.
  const DepositChainEvent.paidToLandlord({
    required this.id,
    required this.date,
    required this.flatmateId,
    required this.amount,
    this.note,
  })  : kind = DepositEventKind.paidToLandlord,
        sellerId = null;

  /// [buyerId] paid [sellerId] [amount] (> 0) to take over that much of the seller's stake.
  const DepositChainEvent.buyIn({
    required this.id,
    required this.date,
    required String buyerId,
    required String this.sellerId,
    required this.amount,
    this.note,
  })  : kind = DepositEventKind.buyIn,
        flatmateId = buyerId;

  /// The landlord refunded [amount] (> 0) of [flatmateId]'s stake.
  const DepositChainEvent.refundFromLandlord({
    required this.id,
    required this.date,
    required this.flatmateId,
    required this.amount,
    this.note,
  })  : kind = DepositEventKind.refundFromLandlord,
        sellerId = null;

  /// Signed change to [flatmateId]'s stake: positive top-up, negative deduction
  /// (e.g. damages kept by the landlord).
  const DepositChainEvent.adjustment({
    required this.id,
    required this.date,
    required this.flatmateId,
    required this.amount,
    required String this.note,
  })  : kind = DepositEventKind.adjustment,
        sellerId = null;

  const DepositChainEvent._({
    required this.id,
    required this.date,
    required this.kind,
    required this.flatmateId,
    required this.sellerId,
    required this.amount,
    required this.note,
  });

  final String id;
  final DateTime date;
  final DepositEventKind kind;

  /// Payer, buyer (for [DepositEventKind.buyIn]), refund recipient or adjusted flatmate.
  final String flatmateId;

  /// Seller of the stake; non-null only for [DepositEventKind.buyIn].
  final String? sellerId;
  final double amount;
  final String? note;

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date.toIso8601String(),
        'kind': kind.name,
        'flatmateId': flatmateId,
        'sellerId': sellerId,
        'amount': amount,
        'note': note,
      };

  factory DepositChainEvent.fromJson(Map<String, dynamic> json) => DepositChainEvent._(
        id: json['id'] as String,
        date: DateTime.parse(json['date'] as String),
        kind: DepositEventKind.values.byName(json['kind'] as String),
        flatmateId: json['flatmateId'] as String,
        sellerId: json['sellerId'] as String?,
        amount: (json['amount'] as num).toDouble(),
        note: json['note'] as String?,
      );
}

/// One edge for the deposit-chain visualizer: money moved from [fromId] to [toId]
/// ([DepositChain.landlordId] for the landlord). For a buy-in the buyer pays the
/// seller and the stake moves the other way. [amount] is what was actually applied
/// to the chain (after clamping); it is negative only for a deduction adjustment.
class DepositLink {
  const DepositLink({
    required this.fromId,
    required this.toId,
    required this.amount,
    required this.date,
    required this.kind,
  });

  final String fromId;
  final String toId;
  final double amount;
  final DateTime date;
  final DepositEventKind kind;
}

/// Who owns how much of the deposit currently with the landlord.
/// Invariant: the [stakes] values sum to [totalWithLandlord].
class DepositChainState {
  const DepositChainState({
    required this.stakes,
    required this.totalWithLandlord,
    required this.links,
    required this.warnings,
  });

  /// flatmateId -> stake in rupees; everyone who ever appeared in the chain, zeros included.
  final Map<String, double> stakes;
  final double totalWithLandlord;

  /// Applied events in chronological order.
  final List<DepositLink> links;

  /// Problems found in lenient mode (they reference flatmate ids, not names).
  final List<String> warnings;
}

/// Replays deposit events into a [DepositChainState].
abstract final class DepositChain {
  /// Pseudo-id for the landlord in [DepositLink]s and [LedgerEntry]s.
  static const landlordId = 'landlord';

  /// Applies [events] in date order (ties keep list order).
  ///
  /// Lenient mode (default) records a warning and clamps or skips the event when a
  /// buy-in exceeds the seller's stake, a refund exceeds the stake, an adjustment
  /// would make a stake negative, an amount is NaN or infinite, a non-adjustment
  /// amount is not positive, or a buyer buys from themselves. With [strict] the same
  /// cases throw [ArgumentError]. Stakes never go negative, whatever the event order.
  static DepositChainState compute(List<DepositChainEvent> events, {bool strict = false}) {
    final ordered = events.indexed.toList()
      ..sort((a, b) {
        final byDate = a.$2.date.compareTo(b.$2.date);
        return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
      });
    final stakes = <String, int>{};
    var total = 0;
    final links = <DepositLink>[];
    final warnings = <String>[];

    void problem(String message) {
      if (strict) throw ArgumentError(message);
      warnings.add(message);
    }

    void link(String from, String to, int paise, DepositChainEvent e) => links.add(
        DepositLink(fromId: from, toId: to, amount: _toRupees(paise), date: e.date, kind: e.kind));

    void apply(DepositChainEvent e) {
      final who = e.flatmateId;
      final have = stakes.putIfAbsent(who, () => 0);
      final tag = '${e.kind.label} "${e.id}" on ${fmtDate(e.date)}';
      if (!e.amount.isFinite) {
        return problem('$tag: amount must be a finite number; event skipped.');
      }
      final amount = _toPaise(e.amount);
      if (e.kind != DepositEventKind.adjustment && amount <= 0) {
        return problem('$tag: amount must be positive; event skipped.');
      }
      switch (e.kind) {
        case DepositEventKind.paidToLandlord:
          stakes[who] = have + amount;
          total += amount;
          link(who, landlordId, amount, e);
        case DepositEventKind.buyIn:
          final seller = e.sellerId;
          if (seller == null || seller == who) {
            return problem('$tag: buyer and seller must be two different flatmates; event skipped.');
          }
          final sellerStake = stakes.putIfAbsent(seller, () => 0);
          var moved = amount;
          if (amount > sellerStake) {
            problem('$tag: $who paid ${inrPaise(_toRupees(amount))} but $seller only holds '
                '${inrPaise(_toRupees(sellerStake))}; only that much was transferred.');
            moved = sellerStake;
          }
          stakes[seller] = sellerStake - moved;
          stakes[who] = have + moved;
          if (moved > 0) link(who, seller, moved, e);
        case DepositEventKind.refundFromLandlord:
          var refunded = amount;
          if (amount > have) {
            problem('$tag: refund of ${inrPaise(_toRupees(amount))} exceeds $who\'s stake of '
                '${inrPaise(_toRupees(have))}; only the stake was applied.');
            refunded = have;
          }
          stakes[who] = have - refunded;
          total -= refunded;
          if (refunded > 0) link(landlordId, who, refunded, e);
        case DepositEventKind.adjustment:
          var delta = amount;
          if (have + delta < 0) {
            problem('$tag: deduction of ${inrPaise(_toRupees(-amount))} exceeds $who\'s stake of '
                '${inrPaise(_toRupees(have))}; stake set to zero.');
            delta = -have;
          }
          stakes[who] = have + delta;
          total += delta;
          if (delta != 0) link(who, landlordId, delta, e);
      }
    }

    for (final (_, e) in ordered) {
      apply(e);
    }
    return DepositChainState(
      stakes: {for (final MapEntry(:key, :value) in stakes.entries) key: _toRupees(value)},
      totalWithLandlord: _toRupees(total),
      links: links,
      warnings: warnings,
    );
  }
}

// --------------------------------------------------------------- depreciation

/// Something the flatmates bought together (fridge, washing machine, Wi-Fi router).
class SharedAsset {
  /// Throws [ArgumentError] when a value is outside the allowed range or the owner
  /// shares are negative or sum to more than 1.
  SharedAsset({
    required this.id,
    required this.name,
    required this.purchasePrice,
    required this.purchaseDate,
    this.usefulLifeMonths = 60,
    this.salvagePct = 10,
    this.ownerShares = const {},
  }) {
    if (!(purchasePrice >= 0 && purchasePrice.isFinite)) {
      throw ArgumentError.value(purchasePrice, 'purchasePrice', 'must be a non-negative amount');
    }
    if (usefulLifeMonths < minUsefulLifeMonths || usefulLifeMonths > maxUsefulLifeMonths) {
      throw ArgumentError.value(
          usefulLifeMonths, 'usefulLifeMonths', 'must be $minUsefulLifeMonths-$maxUsefulLifeMonths');
    }
    if (!(salvagePct >= 0 && salvagePct <= maxSalvagePct)) {
      throw ArgumentError.value(salvagePct, 'salvagePct', 'must be 0-$maxSalvagePct');
    }
    if (ownerShares.values.any((s) => !(s >= 0)) ||
        ownerShares.values.fold<double>(0, (a, b) => a + b) > 1 + 1e-9) {
      throw ArgumentError.value(ownerShares, 'ownerShares', 'fractions must be >= 0 and sum to at most 1');
    }
  }

  /// Slider bounds for [usefulLifeMonths] and [salvagePct].
  static const minUsefulLifeMonths = 6;
  static const maxUsefulLifeMonths = 120;
  static const maxSalvagePct = 50.0;

  final String id;
  final String name;
  final double purchasePrice;
  final DateTime purchaseDate;
  final int usefulLifeMonths;

  /// Residual value as a percentage of [purchasePrice] once fully depreciated.
  final double salvagePct;

  /// flatmateId -> fraction owned (0..1).
  final Map<String, double> ownerShares;

  double get salvageValue => purchasePrice * salvagePct / 100;

  /// Whole months elapsed since [purchaseDate]: a month completes on the same
  /// day-of-month (or the month's last day when that day does not exist, so
  /// 31 Jan -> 29 Feb counts as one). Zero before the purchase date.
  int monthsUsed(DateTime asOf) {
    var months = (asOf.year - purchaseDate.year) * 12 + asOf.month - purchaseDate.month;
    if (asOf.day < min(purchaseDate.day, _daysInMonth(asOf))) months--;
    return max(months, 0);
  }

  /// Straight-line value: price - (price - salvage) * min(monthsUsed / life, 1).
  /// Never below [salvageValue]. Unrounded.
  double currentValue(DateTime asOf) {
    final usedFraction = min(monthsUsed(asOf) / usefulLifeMonths, 1.0);
    return purchasePrice - (purchasePrice - salvageValue) * usedFraction;
  }

  /// [ownerId]'s share of [currentValue], rounded to the paisa (0 for a non-owner).
  double buyOutValue(String ownerId, DateTime asOf) =>
      _toRupees(_toPaise(currentValue(asOf) * (ownerShares[ownerId] ?? 0)));

  /// Copy with the given fields replaced (the id never changes).
  SharedAsset copyWith({
    String? name,
    double? purchasePrice,
    DateTime? purchaseDate,
    int? usefulLifeMonths,
    double? salvagePct,
    Map<String, double>? ownerShares,
  }) =>
      SharedAsset(
        id: id,
        name: name ?? this.name,
        purchasePrice: purchasePrice ?? this.purchasePrice,
        purchaseDate: purchaseDate ?? this.purchaseDate,
        usefulLifeMonths: usefulLifeMonths ?? this.usefulLifeMonths,
        salvagePct: salvagePct ?? this.salvagePct,
        ownerShares: ownerShares ?? this.ownerShares,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'purchasePrice': purchasePrice,
        'purchaseDate': purchaseDate.toIso8601String(),
        'usefulLifeMonths': usefulLifeMonths,
        'salvagePct': salvagePct,
        'ownerShares': ownerShares,
      };

  factory SharedAsset.fromJson(Map<String, dynamic> json) => SharedAsset(
        id: json['id'] as String,
        name: json['name'] as String,
        purchasePrice: (json['purchasePrice'] as num).toDouble(),
        purchaseDate: DateTime.parse(json['purchaseDate'] as String),
        usefulLifeMonths: json['usefulLifeMonths'] as int? ?? 60,
        salvagePct: (json['salvagePct'] as num?)?.toDouble() ?? 10,
        ownerShares: _doubleMap(json['ownerShares']),
      );
}

// ------------------------------------------------------------------- handover

/// The incoming flatmate taking over part of the outgoing flatmate's share of an asset.
class AssetBuyOut {
  const AssetBuyOut({
    required this.asset,
    required this.monthsUsed,
    required this.currentValue,
    required this.outgoingShare,
    required this.fractionTaken,
    required this.amount,
  });

  /// The asset with its depreciation inputs as of the handover.
  final SharedAsset asset;
  final int monthsUsed;

  /// Depreciated value of the whole asset on the handover date, rounded to the paisa.
  final double currentValue;

  /// Fraction of the asset the outgoing flatmate owned.
  final double outgoingShare;

  /// Fraction of the outgoing share the incoming flatmate takes (0..1).
  final double fractionTaken;

  /// currentValue * outgoingShare * fractionTaken, rounded to the paisa.
  final double amount;

  Map<String, dynamic> toJson() => {
        'asset': asset.toJson(),
        'monthsUsed': monthsUsed,
        'currentValue': currentValue,
        'outgoingShare': outgoingShare,
        'fractionTaken': fractionTaken,
        'amount': amount,
      };

  factory AssetBuyOut.fromJson(Map<String, dynamic> json) => AssetBuyOut(
        asset: SharedAsset.fromJson(_map(json['asset'])),
        monthsUsed: json['monthsUsed'] as int,
        currentValue: (json['currentValue'] as num).toDouble(),
        outgoingShare: (json['outgoingShare'] as num).toDouble(),
        fractionTaken: (json['fractionTaken'] as num).toDouble(),
        amount: (json['amount'] as num).toDouble(),
      );
}

/// One payment in a handover settlement: [payerId] pays [payeeId] [amount] rupees.
class SettlementLine {
  const SettlementLine({
    required this.label,
    required this.amount,
    required this.payerId,
    required this.payeeId,
  });

  final String label;
  final double amount;
  final String payerId;
  final String payeeId;

  Map<String, dynamic> toJson() =>
      {'label': label, 'amount': amount, 'payerId': payerId, 'payeeId': payeeId};

  factory SettlementLine.fromJson(Map<String, dynamic> json) => SettlementLine(
        label: json['label'] as String,
        amount: (json['amount'] as num).toDouble(),
        payerId: json['payerId'] as String,
        payeeId: json['payeeId'] as String,
      );
}

/// Outcome of [HandoverSettlement.compute]. Amounts are rupees rounded to the paisa.
class HandoverResult {
  const HandoverResult({
    required this.outgoingId,
    required this.incomingId,
    required this.handoverDate,
    required this.daysInMonth,
    required this.outgoingDays,
    required this.incomingDays,
    required this.monthlyRentShare,
    required this.outgoingPrepaidMonth,
    required this.rentProRataOutgoing,
    required this.rentProRataIncoming,
    required this.utilitiesOutgoing,
    required this.utilitiesIncoming,
    required this.reimbursementIncomingToOutgoing,
    required this.depositBuyIn,
    required this.assetBuyOuts,
    required this.netIncomingPaysOutgoing,
    required this.lines,
  });

  final String outgoingId;
  final String incomingId;
  final DateTime handoverDate;
  final int daysInMonth;

  /// Days before the handover date (the outgoing flatmate's last day is the day before).
  final int outgoingDays;

  /// Handover date through month end.
  final int incomingDays;

  /// The room's full-month rent share being split.
  final double monthlyRentShare;
  final bool outgoingPrepaidMonth;
  final double rentProRataOutgoing;
  final double rentProRataIncoming;

  /// Utility label -> pro-rata portion; outgoing + incoming equals the full-month share.
  final Map<String, double> utilitiesOutgoing;
  final Map<String, double> utilitiesIncoming;

  /// Incoming's pro-rata rent + utilities when the outgoing prepaid the month, else 0.
  final double reimbursementIncomingToOutgoing;

  /// Outgoing's deposit stake bought by the incoming flatmate (0 when not bought).
  final double depositBuyIn;
  final List<AssetBuyOut> assetBuyOuts;

  /// Sum of [lines]: reimbursement + deposit buy-in + asset buy-outs.
  final double netIncomingPaysOutgoing;

  /// Non-zero payments, all from the incoming to the outgoing flatmate.
  final List<SettlementLine> lines;

  Map<String, dynamic> toJson() => {
        'outgoingId': outgoingId,
        'incomingId': incomingId,
        'handoverDate': handoverDate.toIso8601String(),
        'daysInMonth': daysInMonth,
        'outgoingDays': outgoingDays,
        'incomingDays': incomingDays,
        'monthlyRentShare': monthlyRentShare,
        'outgoingPrepaidMonth': outgoingPrepaidMonth,
        'rentProRataOutgoing': rentProRataOutgoing,
        'rentProRataIncoming': rentProRataIncoming,
        'utilitiesOutgoing': utilitiesOutgoing,
        'utilitiesIncoming': utilitiesIncoming,
        'reimbursementIncomingToOutgoing': reimbursementIncomingToOutgoing,
        'depositBuyIn': depositBuyIn,
        'assetBuyOuts': [for (final b in assetBuyOuts) b.toJson()],
        'netIncomingPaysOutgoing': netIncomingPaysOutgoing,
        'lines': [for (final l in lines) l.toJson()],
      };

  factory HandoverResult.fromJson(Map<String, dynamic> json) => HandoverResult(
        outgoingId: json['outgoingId'] as String,
        incomingId: json['incomingId'] as String,
        handoverDate: DateTime.parse(json['handoverDate'] as String),
        daysInMonth: json['daysInMonth'] as int,
        outgoingDays: json['outgoingDays'] as int,
        incomingDays: json['incomingDays'] as int,
        monthlyRentShare: (json['monthlyRentShare'] as num).toDouble(),
        outgoingPrepaidMonth: json['outgoingPrepaidMonth'] as bool,
        rentProRataOutgoing: (json['rentProRataOutgoing'] as num).toDouble(),
        rentProRataIncoming: (json['rentProRataIncoming'] as num).toDouble(),
        utilitiesOutgoing: _doubleMap(json['utilitiesOutgoing']),
        utilitiesIncoming: _doubleMap(json['utilitiesIncoming']),
        reimbursementIncomingToOutgoing: (json['reimbursementIncomingToOutgoing'] as num).toDouble(),
        depositBuyIn: (json['depositBuyIn'] as num).toDouble(),
        assetBuyOuts: [for (final b in json['assetBuyOuts'] as List) AssetBuyOut.fromJson(_map(b))],
        netIncomingPaysOutgoing: (json['netIncomingPaysOutgoing'] as num).toDouble(),
        lines: [for (final l in json['lines'] as List) SettlementLine.fromJson(_map(l))],
      );
}

/// Mid-month replacement: one flatmate leaves and another takes over the same room.
abstract final class HandoverSettlement {
  /// Splits the room's month at [handoverDate]: the outgoing flatmate gets the days
  /// before it, the incoming flatmate the rest (outgoing rounded to the paisa,
  /// incoming absorbs the remainder).
  ///
  /// * [monthlyRentShare] / [utilityShares] (label -> amount): the room's full-month
  ///   shares. When [outgoingPrepaidMonth] is true the incoming flatmate reimburses
  ///   their pro-rata portion; otherwise each pays their own portion through the
  ///   monthly split and nothing passes between them.
  /// * [outgoingDepositStake] is bought by the incoming flatmate when
  ///   [incomingBuysDeposit] (otherwise the outgoing claims it from the landlord).
  /// * For each of [assets] the outgoing partly owns, the incoming takes
  ///   `buyOutFractions[asset.id]` (default 1.0) of that share at its depreciated
  ///   value on the handover date.
  ///
  /// Throws [ArgumentError] when both flatmates are the same, [handoverDate] is
  /// before the outgoing flatmate moved in, an amount is negative, or a fraction is
  /// outside 0..1.
  static HandoverResult compute({
    required Flatmate outgoing,
    required Flatmate incoming,
    required DateTime handoverDate,
    required double monthlyRentShare,
    Map<String, double> utilityShares = const {},
    required bool outgoingPrepaidMonth,
    required double outgoingDepositStake,
    bool incomingBuysDeposit = true,
    List<SharedAsset> assets = const [],
    Map<String, double> buyOutFractions = const {},
  }) {
    if (outgoing.id == incoming.id) {
      throw ArgumentError.value(incoming.id, 'incoming', 'must differ from the outgoing flatmate');
    }
    if (_dateOnly(handoverDate).isBefore(_dateOnly(outgoing.moveIn))) {
      throw ArgumentError.value(handoverDate, 'handoverDate', 'is before the outgoing flatmate moved in');
    }
    _requireAmount(monthlyRentShare, 'monthlyRentShare');
    _requireAmount(outgoingDepositStake, 'outgoingDepositStake');
    utilityShares.forEach((label, v) => _requireAmount(v, 'utilityShares[$label]'));

    final daysInMonth = _daysInMonth(handoverDate);
    final outgoingDays = handoverDate.day - 1;
    final incomingDays = daysInMonth - outgoingDays;
    final dayWeights = {outgoing.id: outgoingDays.toDouble(), incoming.id: incomingDays.toDouble()};
    (int, int) prorate(double fullMonth) {
      final parts = _allocate(_toPaise(fullMonth), dayWeights);
      return (parts[outgoing.id] ?? 0, parts[incoming.id] ?? 0);
    }

    final (rentOut, rentIn) = prorate(monthlyRentShare);
    final utilOut = <String, int>{};
    final utilIn = <String, int>{};
    utilityShares.forEach((label, amount) {
      final (out, inc) = prorate(amount);
      utilOut[label] = out;
      utilIn[label] = inc;
    });

    final lines = <SettlementLine>[];
    var net = 0;
    void pay(String label, int paise) {
      if (paise <= 0) return;
      net += paise;
      lines.add(SettlementLine(
          label: label, amount: _toRupees(paise), payerId: incoming.id, payeeId: outgoing.id));
    }

    if (outgoingPrepaidMonth) {
      final span = 'incoming share for $incomingDays of $daysInMonth days, prepaid by outgoing';
      pay('Rent - $span', rentIn);
      utilIn.forEach((label, paise) => pay('$label - $span', paise));
    }
    final reimbursement = net;

    final deposit = incomingBuysDeposit ? _toPaise(outgoingDepositStake) : 0;
    pay("Deposit stake buy-in (outgoing's share held by landlord)", deposit);

    final buyOuts = <AssetBuyOut>[];
    for (final asset in assets) {
      final fraction = buyOutFractions[asset.id] ?? 1.0;
      if (!(fraction >= 0 && fraction <= 1)) {
        throw ArgumentError.value(fraction, 'buyOutFractions[${asset.id}]', 'must be 0-1');
      }
      final share = asset.ownerShares[outgoing.id] ?? 0;
      final value = asset.currentValue(handoverDate);
      final amount = _toPaise(value * share * fraction);
      if (amount <= 0) continue;
      buyOuts.add(AssetBuyOut(
        asset: asset,
        monthsUsed: asset.monthsUsed(handoverDate),
        currentValue: _toRupees(_toPaise(value)),
        outgoingShare: share,
        fractionTaken: fraction,
        amount: _toRupees(amount),
      ));
      pay("${asset.name} buy-out (${_pct(fraction)} of outgoing's ${_pct(share)} share)", amount);
    }

    Map<String, double> rupees(Map<String, int> m) =>
        {for (final MapEntry(:key, :value) in m.entries) key: _toRupees(value)};
    return HandoverResult(
      outgoingId: outgoing.id,
      incomingId: incoming.id,
      handoverDate: handoverDate,
      daysInMonth: daysInMonth,
      outgoingDays: outgoingDays,
      incomingDays: incomingDays,
      monthlyRentShare: _toRupees(_toPaise(monthlyRentShare)),
      outgoingPrepaidMonth: outgoingPrepaidMonth,
      rentProRataOutgoing: _toRupees(rentOut),
      rentProRataIncoming: _toRupees(rentIn),
      utilitiesOutgoing: rupees(utilOut),
      utilitiesIncoming: rupees(utilIn),
      reimbursementIncomingToOutgoing: _toRupees(reimbursement),
      depositBuyIn: _toRupees(deposit),
      assetBuyOuts: buyOuts,
      netIncomingPaysOutgoing: _toRupees(net),
      lines: lines,
    );
  }
}

// ------------------------------------------------------------ PDF + WhatsApp

/// "Flatmate Exit & Settlement" PDF built in memory: occupancy pro-rata table, rent
/// and utility portions, deposit chain, asset buy-outs with depreciation inputs,
/// settlement lines, the final net payable and signature blocks for the outgoing,
/// incoming and [remaining] flatmates. [chain] is shown as given (typically the state
/// after the buy-in has been recorded).
Future<Uint8List> buildFlatmateExitSettlementPdf({
  required HandoverResult result,
  required Flatmate outgoing,
  required Flatmate incoming,
  required List<Flatmate> remaining,
  required DepositChainState chain,
  String? flatLabel,
  DateTime? generatedAt,
}) {
  final names = {
    DepositChain.landlordId: 'Landlord',
    for (final f in [outgoing, incoming, ...remaining]) f.id: f.name,
  };
  String nameOf(String id) => names[id] ?? id;
  String person(Flatmate f) => f.roomLabel.isEmpty ? f.name : '${f.name} (${f.roomLabel})';
  const small = pw.TextStyle(fontSize: 8.5, color: PdfBrand.grey);
  pw.Widget note(String text, {pw.TextStyle style = small}) =>
      pw.Padding(padding: const pw.EdgeInsets.only(top: 4), child: pw.Text(pdfSafe(text), style: style));

  final month = DateFormat('MMMM yyyy').format(result.handoverDate);
  final net = result.netIncomingPaysOutgoing;
  final parties = [
    'Outgoing: ${outgoing.name}',
    'Incoming: ${incoming.name}',
    for (final f in remaining) 'Flatmate: ${f.name}',
  ];

  final body = <pw.Widget>[
    pdfSection('Parties'),
    pdfKeyValues([
      if (flatLabel != null) MapEntry('Flat', flatLabel),
      MapEntry('Outgoing flatmate', person(outgoing)),
      MapEntry('Incoming flatmate', person(incoming)),
      MapEntry('Remaining flatmates', remaining.isEmpty ? 'None' : remaining.map(person).join(', ')),
      MapEntry('Handover date', fmtDate(result.handoverDate)),
    ]),
    pdfSection('Occupancy pro-rata - $month (${result.daysInMonth} days)'),
    pdfTable([
      'Item',
      'Full month',
      '${outgoing.name} (${result.outgoingDays} days)',
      '${incoming.name} (${result.incomingDays} days)',
    ], [
      [
        'Rent share',
        inrPaise(result.monthlyRentShare),
        inrPaise(result.rentProRataOutgoing),
        inrPaise(result.rentProRataIncoming),
      ],
      for (final MapEntry(key: label, value: inc) in result.utilitiesIncoming.entries)
        [
          label,
          inrPaise((result.utilitiesOutgoing[label] ?? 0) + inc),
          inrPaise(result.utilitiesOutgoing[label] ?? 0),
          inrPaise(inc),
        ],
    ]),
    note('The outgoing flatmate occupies up to the day before the handover date; the incoming '
        'flatmate occupies from the handover date. Amounts are rounded to the paisa and the '
        'incoming portion absorbs the rounding.'),
    note(result.outgoingPrepaidMonth
        ? 'The outgoing flatmate prepaid the full month, so the incoming flatmate reimburses '
            'the incoming portion (${inrPaise(result.reimbursementIncomingToOutgoing)}).'
        : 'The outgoing flatmate did not prepay this month: each pays their own portion through '
            'the monthly split, so no rent or utility reimbursement passes between them.'),
    pdfSection('Deposit chain'),
    pdfKeyValues([
      MapEntry('Deposit currently with landlord', inrPaise(chain.totalWithLandlord)),
      MapEntry(
          'Stake bought by ${incoming.name}',
          result.depositBuyIn > 0
              ? inrPaise(result.depositBuyIn)
              : 'None - ${outgoing.name} claims their stake from the landlord'),
    ]),
    if (chain.stakes.isNotEmpty) ...[
      pw.SizedBox(height: 6),
      pdfTable(['Flatmate', 'Stake with landlord'],
          [for (final MapEntry(:key, :value) in chain.stakes.entries) [nameOf(key), inrPaise(value)]]),
    ],
    if (chain.links.isNotEmpty) ...[
      pw.SizedBox(height: 6),
      pdfTable(['Date', 'Event', 'From', 'To', 'Amount'], [
        for (final l in chain.links)
          [fmtDate(l.date), l.kind.label, nameOf(l.fromId), nameOf(l.toId), inrPaise(l.amount)],
      ]),
    ],
    for (final w in chain.warnings) note('Warning: $w', style: const pw.TextStyle(fontSize: 8.5, color: PdfBrand.red)),
    pdfSection('Shared asset buy-outs'),
    if (result.assetBuyOuts.isEmpty)
      note('No shared assets bought out.')
    else ...[
      pdfTable([
        'Asset',
        'Price',
        'Bought',
        'Life (mo)',
        'Salvage',
        'Used (mo)',
        'Value now',
        'Out. share',
        'Taken',
        'Buy-out',
      ], [
        for (final b in result.assetBuyOuts)
          [
            b.asset.name,
            inrPaise(b.asset.purchasePrice),
            fmtDate(b.asset.purchaseDate),
            '${b.asset.usefulLifeMonths}',
            _pct(b.asset.salvagePct / 100),
            '${b.monthsUsed}',
            inrPaise(b.currentValue),
            _pct(b.outgoingShare),
            _pct(b.fractionTaken),
            inrPaise(b.amount),
          ],
      ]),
      note('Straight-line depreciation over whole elapsed months: value = price - (price - salvage) '
          'x min(months used / life, 1), never below salvage.'),
    ],
    pdfSection('Settlement'),
    if (result.lines.isEmpty)
      note('No payments between the outgoing and incoming flatmates.')
    else
      pdfTable(['Item', 'Payer', 'Payee', 'Amount'], [
        for (final l in result.lines) [l.label, nameOf(l.payerId), nameOf(l.payeeId), inrPaise(l.amount)],
      ]),
    pw.SizedBox(height: 8),
    pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.all(10),
      decoration: const pw.BoxDecoration(color: PdfBrand.accent),
      child: pw.Text(
          pdfSafe(net > 0
              ? 'Net payable: ${incoming.name} pays ${outgoing.name} ${inrPaise(net)}'
              : 'Net payable: nothing between ${incoming.name} and ${outgoing.name}'),
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: PdfBrand.primary)),
    ),
    pdfSection('Acknowledgement'),
    pdfSignatureBlocks(parties.take(3).toList(),
        note: 'We confirm the occupancy, amounts and deposit transfer above.'),
    for (var i = 3; i < parties.length; i += 3) ...[
      pw.SizedBox(height: 8),
      pdfSignatureBlocks(parties.sublist(i, min(i + 3, parties.length))),
    ],
  ];

  return buildReportPdf(
    title: 'Flatmate Exit & Settlement',
    subtitle: [?flatLabel, '${outgoing.name} -> ${incoming.name}', fmtDate(result.handoverDate)].join(' | '),
    body: body,
    generatedAt: generatedAt,
  );
}

/// Plain-text settlement summary to pre-fill a WhatsApp message (see `whatsAppLink`).
String buildSettlementWhatsApp(HandoverResult result, Flatmate outgoing, Flatmate incoming) {
  final net = result.netIncomingPaysOutgoing;
  final text = StringBuffer()
    ..writeln('*Flatmate handover settlement* (RentShield)')
    ..writeln('${outgoing.name} -> ${incoming.name}, handover on ${fmtDate(result.handoverDate)}')
    ..writeln('This month: ${outgoing.name} ${result.outgoingDays} days, '
        '${incoming.name} ${result.incomingDays} days (of ${result.daysInMonth})')
    ..writeln();
  for (final l in result.lines) {
    text.writeln('- ${l.label}: ${inrPaise(l.amount)}');
  }
  text
    ..writeln(net > 0
        ? '*${incoming.name} pays ${outgoing.name} ${inrPaise(net)}*'
        : 'Nothing to pay between ${incoming.name} and ${outgoing.name}.')
    ..writeln()
    ..write(kLegalDisclaimerShort);
  return text.toString();
}

// -------------------------------------------------------------------- helpers

/// Rupees to integer paise (half a paisa rounds away from zero). Throws [ArgumentError]
/// for NaN or an infinity, so bad input never surfaces as an [UnsupportedError].
int _toPaise(num rupees) {
  if (!rupees.isFinite) throw ArgumentError.value(rupees, 'amount', 'must be a finite number');
  return (rupees * 100).round();
}
double _toRupees(int paise) => paise / 100;

DateTime _dateOnly(DateTime d) => DateTime.utc(d.year, d.month, d.day);
int _daysInMonth(DateTime d) => DateTime.utc(d.year, d.month + 1, 0).day;

/// Days of the month containing [month] inside [start, endExclusive) (null = open-ended).
int _overlapDays(DateTime start, DateTime? endExclusive, DateTime month) {
  final monthStart = DateTime.utc(month.year, month.month);
  final monthEnd = DateTime.utc(month.year, month.month + 1);
  final s = _dateOnly(start);
  final e = endExclusive == null ? monthEnd : _dateOnly(endExclusive);
  final days = (e.isBefore(monthEnd) ? e : monthEnd).difference(s.isAfter(monthStart) ? s : monthStart).inDays;
  return max(days, 0);
}

/// Splits [totalPaise] in proportion to [weights]. Only positive weights get a part;
/// each part is rounded and the last positive-weight key absorbs the remainder, so
/// the parts sum to [totalPaise] exactly.
///
/// Rounding several earlier parts up can exceed a tiny last share (a few paise over
/// 3+ people) and would leave the last part on the wrong side of zero. In that case
/// the excess paise are taken back, one each, from the parts rounded up the most
/// (later participants first on ties), so every part keeps the sign of the total.
/// A negative total is split as the mirror image of the positive one.
Map<String, int> _allocate(int totalPaise, Map<String, double> weights) {
  if (totalPaise < 0) {
    return {for (final MapEntry(:key, :value) in _allocate(-totalPaise, weights).entries) key: -value};
  }
  final positive = {for (final MapEntry(:key, :value) in weights.entries) if (value > 0) key: value};
  if (positive.isEmpty) return {};
  final sum = positive.values.fold<double>(0, (a, b) => a + b);
  double exact(String key) => totalPaise * positive[key]! / sum;
  final keys = positive.keys.toList();
  final parts = {for (final key in keys.take(keys.length - 1)) key: exact(key).round()};
  var rest = totalPaise - parts.values.fold<int>(0, (a, b) => a + b);
  if (rest < 0) {
    final roundedUpMost = parts.keys.indexed.toList()
      ..sort((a, b) {
        final byExcess = (parts[b.$2]! - exact(b.$2)).compareTo(parts[a.$2]! - exact(a.$2));
        return byExcess != 0 ? byExcess : b.$1.compareTo(a.$1);
      });
    for (final (_, key) in roundedUpMost.take(-rest)) {
      parts[key] = parts[key]! - 1;
    }
    rest = 0;
  }
  parts[keys.last] = rest;
  return parts;
}

void _requireAmount(double v, String name) {
  if (!(v >= 0 && v.isFinite)) throw ArgumentError.value(v, name, 'must be a non-negative amount');
}

/// 0.5 -> "50%", 0.125 -> "12.5%".
String _pct(double fraction) {
  final s = (fraction * 100).toStringAsFixed(1);
  return '${s.endsWith('.0') ? s.substring(0, s.length - 2) : s}%';
}

DateTime? _optDate(Object? v) => v == null ? null : DateTime.parse(v as String);

Map<String, dynamic> _map(Object? v) => Map<String, dynamic>.from(v as Map);

Map<String, double> _doubleMap(Object? v) => {
      for (final MapEntry(:key, :value) in ((v as Map?) ?? const {}).entries)
        key as String: (value as num).toDouble(),
    };
