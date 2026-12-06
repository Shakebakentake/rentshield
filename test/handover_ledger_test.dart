import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/core/common/pdf_kit.dart';
import 'package:rentshield/core/shared_flat/handover_ledger.dart';

Flatmate fm(String id, {double weight = 1.0, DateTime? moveIn, DateTime? moveOut}) => Flatmate(
      id: id,
      name: 'Name $id',
      roomLabel: 'Room $id',
      roomWeight: weight,
      moveIn: moveIn ?? DateTime(2025, 1, 1),
      moveOut: moveOut,
    );

int paise(num rupees) => (rupees * 100).round();
int sumPaise(Iterable<double> values) => values.fold(0, (a, b) => a + paise(b));

/// Round-trips through a JSON string, like the app persisting to Hive and reading back.
Map<String, dynamic> viaJson(Map<String, dynamic> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

final nov = DateTime(2026, 11); // 30 days
final dec = DateTime(2026, 12); // 31 days

void main() {
  group('Flatmate occupancy', () {
    test('full month and open-ended stay', () {
      expect(fm('a').occupiedDaysIn(nov), 30);
      expect(fm('a').occupiedDaysIn(dec), 31);
    });

    test('outgoing occupies up to the day before moveOut, incoming from moveIn', () {
      expect(fm('out', moveOut: DateTime(2026, 11, 16)).occupiedDaysIn(nov), 15);
      expect(fm('in', moveIn: DateTime(2026, 11, 16)).occupiedDaysIn(nov), 15);
      expect(fm('out', moveOut: DateTime(2026, 12, 16)).occupiedDaysIn(dec), 15);
      expect(fm('in', moveIn: DateTime(2026, 12, 16)).occupiedDaysIn(dec), 16);
    });

    test('boundaries: moveOut on the 1st, future moveIn, stay inside one month', () {
      final leftOnFirst = fm('a', moveOut: DateTime(2026, 11, 1));
      expect(leftOnFirst.occupiedDaysIn(nov), 0);
      expect(leftOnFirst.occupiedDaysIn(DateTime(2026, 10)), 31);
      expect(fm('b', moveIn: DateTime(2026, 12, 5)).occupiedDaysIn(nov), 0);
      expect(fm('c', moveIn: DateTime(2026, 11, 10), moveOut: DateTime(2026, 11, 20)).occupiedDaysIn(nov), 10);
    });

    test('time of day is ignored', () {
      expect(fm('a', moveIn: DateTime(2026, 11, 16, 23, 59)).occupiedDaysIn(DateTime(2026, 11, 30, 8)), 15);
    });

    test('leap-year February, last-day and year-boundary stays', () {
      expect(fm('a').occupiedDaysIn(DateTime(2028, 2)), 29);
      expect(fm('a').occupiedDaysIn(DateTime(2027, 2)), 28);
      expect(fm('b', moveOut: DateTime(2028, 2, 29)).occupiedDaysIn(DateTime(2028, 2)), 28);
      expect(fm('c', moveIn: DateTime(2028, 2, 29)).occupiedDaysIn(DateTime(2028, 2)), 1);
      expect(fm('c', moveIn: DateTime(2028, 2, 29)).occupiedDaysIn(DateTime(2028, 3)), 31);
      final newYear = fm('d', moveIn: DateTime(2026, 12, 20), moveOut: DateTime(2027, 1, 10));
      expect(newYear.occupiedDaysIn(dec), 12);
      expect(newYear.occupiedDaysIn(DateTime(2027, 1)), 9);
      expect(fm('e', moveIn: DateTime(2026, 11, 10), moveOut: DateTime(2026, 11, 10)).occupiedDaysIn(nov), 0,
          reason: 'moving out on the move-in day occupies nothing');
    });

    test('validation', () {
      expect(() => fm('a', weight: 0), throwsArgumentError);
      expect(() => fm('a', weight: -1), throwsArgumentError);
      expect(() => fm('a', weight: double.nan), throwsArgumentError);
      expect(() => fm('a', moveIn: DateTime(2026, 5, 2), moveOut: DateTime(2026, 5, 1)), throwsArgumentError);
    });

    test('JSON round-trip and copyWith', () {
      final a = Flatmate(
          id: 'a',
          name: 'Asha',
          roomLabel: 'Master',
          roomWeight: 1.5,
          moveIn: DateTime(2025, 3, 1),
          moveOut: DateTime(2026, 11, 16),
          phone: '919812345678');
      final b = Flatmate.fromJson(viaJson(a.toJson()));
      expect(b.toJson(), a.toJson());
      final left = fm('x').copyWith(moveOut: DateTime(2026, 11, 16));
      expect(left.id, 'x');
      expect(left.occupiedDaysIn(nov), 15);
    });
  });

  group('computeMonthlySplit', () {
    SharedBill rent(double amount, {String? payerId}) => SharedBill(
        id: 'rent',
        label: 'Rent',
        category: BillCategory.rent,
        amount: amount,
        splitMode: SplitMode.weighted,
        payerId: payerId);

    test('weighted rooms 1.5 / 1.0 / 1.0 on 30000', () {
      final split = computeMonthlySplit([rent(30000)], [fm('a', weight: 1.5), fm('b'), fm('c')], nov);
      expect(split.perFlatmate, {'a': 12857.14, 'b': 8571.43, 'c': 8571.43});
      expect(split.perBill['rent'], {'a': 12857.14, 'b': 8571.43, 'c': 8571.43});
      expect(sumPaise(split.perFlatmate.values), paise(30000));
      expect(split.daysInMonth, 30);
      expect(split.occupiedDays, {'a': 30, 'b': 30, 'c': 30});
      expect(split.month, DateTime(2026, 11));
    });

    test('weighted with a mid-month replacement: last flatmate absorbs rounding', () {
      final flatmates = [
        fm('a', weight: 1.5),
        fm('b', moveOut: DateTime(2026, 11, 16)),
        fm('c', moveIn: DateTime(2026, 11, 16)),
        fm('d'),
      ];
      final split = computeMonthlySplit([rent(30000)], flatmates, nov);
      // weights 45 / 15 / 15 / 30 of 105
      expect(split.perFlatmate, {'a': 12857.14, 'b': 4285.71, 'c': 4285.71, 'd': 8571.44});
      expect(sumPaise(split.perFlatmate.values), paise(30000));
    });

    test('rounding is exact for awkward amounts', () {
      final flatmates = [fm('a', weight: 1.5), fm('b', moveIn: DateTime(2026, 11, 9)), fm('c', weight: 1.2)];
      for (final amount in [0.01, 0.05, 999.99, 1234.57, 10000.03, 33333.33, 98765.43]) {
        final bills = [
          for (final mode in SplitMode.values)
            SharedBill(
                id: mode.name,
                label: mode.name,
                category: BillCategory.other,
                amount: amount,
                splitMode: mode,
                customShares: const {'a': 1, 'b': 1, 'c': 1}),
        ];
        final split = computeMonthlySplit(bills, flatmates, nov);
        for (final shares in split.perBill.values) {
          expect(sumPaise(shares.values), paise(amount), reason: '$amount');
          for (final s in shares.values) {
            expect(paise(s) / 100, s, reason: 'shares are whole paise');
          }
        }
        expect(sumPaise(split.perFlatmate.values), paise(amount) * 3);
      }
    });

    test('regression: earlier round-ups never push the last share below zero', () {
      // Fair shares 1.6 / 1.6 / 1.6 / 0.2 paise: rounding the first three up to 2 each
      // used to leave the last participant with -1 paisa.
      const tiny = SharedBill(
          id: 't',
          label: 'Tiny',
          category: BillCategory.other,
          amount: 0.05,
          splitMode: SplitMode.custom,
          customShares: {'a': 1.6, 'b': 1.6, 'c': 1.6, 'd': 0.2});
      final four = [fm('a'), fm('b'), fm('c'), fm('d')];
      expect(computeMonthlySplit([tiny], four, nov).perBill['t'], {'a': 0.02, 'b': 0.02, 'c': 0.01, 'd': 0.0});

      // Same fair shares from occupancy: 8 / 8 / 8 / 1 days.
      final shortStays = [
        for (final id in ['a', 'b', 'c']) fm(id, moveIn: DateTime(2026, 11, 1), moveOut: DateTime(2026, 11, 9)),
        fm('d', moveIn: DateTime(2026, 11, 30)),
      ];
      const equal = SharedBill(
          id: 'e', label: 'Equal', category: BillCategory.other, amount: 0.05, splitMode: SplitMode.equal);
      expect(computeMonthlySplit([equal], shortStays, nov).perBill['e'], {'a': 0.02, 'b': 0.02, 'c': 0.01, 'd': 0.0});

      // A credit (negative bill) is rounded symmetrically.
      const credit = SharedBill(
          id: 'cr',
          label: 'Credit',
          category: BillCategory.other,
          amount: -0.05,
          splitMode: SplitMode.custom,
          customShares: {'a': 1.6, 'b': 1.6, 'c': 1.6, 'd': 0.2});
      expect(computeMonthlySplit([credit], four, nov).perBill['cr'], {'a': -0.02, 'b': -0.02, 'c': -0.01, 'd': 0.0});
    });

    test('property: shares keep the bill sign and sum exactly, for every tiny amount', () {
      final flatmates = [for (final id in ['a', 'b', 'c', 'd', 'e']) fm(id)];
      const weightSets = [
        {'a': 1.0, 'b': 1.0, 'c': 1.0, 'd': 1.0, 'e': 0.01},
        {'a': 3.0, 'b': 3.0, 'c': 3.0, 'd': 0.1},
        {'a': 0.7, 'b': 0.7, 'c': 0.7, 'd': 0.7, 'e': 0.2},
      ];
      for (final weights in weightSets) {
        for (var p = 0; p <= 300; p++) {
          final bill = SharedBill(
              id: 'x', label: 'X', category: BillCategory.other, amount: p / 100, splitMode: SplitMode.custom,
              customShares: weights);
          final shares = computeMonthlySplit([bill], flatmates, nov).perBill['x']!;
          expect(sumPaise(shares.values), p, reason: '$weights @ $p paise');
          expect(shares.values.every((s) => s >= 0), isTrue, reason: '$weights @ $p paise: $shares');
        }
      }
    });

    test('regression: non-finite amounts are rejected with ArgumentError', () {
      for (final bad in [double.nan, double.infinity, double.negativeInfinity]) {
        final bill = SharedBill(
            id: 'b', label: 'B', category: BillCategory.other, amount: bad, splitMode: SplitMode.equal);
        expect(() => computeMonthlySplit([bill], [fm('a')], nov), throwsArgumentError, reason: '$bad');
      }
    });

    test('leap-year February splits over 29 days', () {
      final feb = DateTime(2028, 2);
      final split = computeMonthlySplit([rent(29000)], [fm('a', moveOut: DateTime(2028, 2, 15)), fm('b')], feb);
      expect(split.daysInMonth, 29);
      expect(split.occupiedDays, {'a': 14, 'b': 29});
      // weights 14 / 29 of 43
      expect(split.perBill['rent'], {'a': 9441.86, 'b': 19558.14});
    });

    test('equal split: three ways and pro-rated by occupied days', () {
      const maid = SharedBill(
          id: 'maid', label: 'Maid', category: BillCategory.maid, amount: 1000, splitMode: SplitMode.equal);
      expect(computeMonthlySplit([maid], [fm('a'), fm('b'), fm('c')], nov).perBill['maid'],
          {'a': 333.33, 'b': 333.33, 'c': 333.34});

      const cook = SharedBill(
          id: 'cook', label: 'Cook', category: BillCategory.cook, amount: 900, splitMode: SplitMode.equal);
      final split = computeMonthlySplit(
          [cook], [fm('a', weight: 1.5), fm('b', moveOut: DateTime(2026, 11, 16))], nov);
      expect(split.perBill['cook'], {'a': 600.0, 'b': 300.0}, reason: 'equal ignores room weight');
    });

    test('custom shares are relative weights and ignore occupancy', () {
      const wifi = SharedBill(
          id: 'wifi',
          label: 'Wi-Fi',
          category: BillCategory.wifi,
          amount: 900,
          splitMode: SplitMode.custom,
          customShares: {'a': 2, 'b': 1});
      final split = computeMonthlySplit([wifi], [fm('a'), fm('b', moveOut: DateTime(2026, 11, 2)), fm('c')], nov);
      expect(split.perBill['wifi'], {'a': 600.0, 'b': 300.0});
      expect(split.perFlatmate, {'a': 600.0, 'b': 300.0, 'c': 0.0});
    });

    test('aggregates several bills and records payers', () {
      final split = computeMonthlySplit([
        rent(30000, payerId: 'a'),
        const SharedBill(
            id: 'elec',
            label: 'Electricity',
            category: BillCategory.electricity,
            amount: 3000,
            splitMode: SplitMode.equal),
      ], [fm('a', weight: 1.5), fm('b'), fm('c')], nov);
      expect(split.perFlatmate, {'a': 13857.14, 'b': 9571.43, 'c': 9571.43});
      expect(split.payers, {'rent': 'a'});
    });

    test('flatmates absent for the whole month get nothing', () {
      final split = computeMonthlySplit(
          [rent(20000)], [fm('a'), fm('gone', moveOut: DateTime(2026, 10, 1)), fm('b')], nov);
      expect(split.perBill['rent'], {'a': 10000.0, 'b': 10000.0});
      expect(split.perFlatmate['gone'], 0);
      expect(split.occupiedDays['gone'], 0);
    });

    test('invalid input throws', () {
      final flatmates = [fm('a'), fm('b')];
      expect(() => computeMonthlySplit([rent(100)], [fm('a'), fm('a')], nov), throwsArgumentError);
      expect(() => computeMonthlySplit([rent(100), rent(200)], flatmates, nov), throwsArgumentError);
      expect(() => computeMonthlySplit([rent(100, payerId: 'zz')], flatmates, nov), throwsArgumentError);
      expect(() => computeMonthlySplit([rent(100)], [fm('x', moveIn: DateTime(2027, 1, 1))], nov),
          throwsArgumentError);
      SharedBill custom(Map<String, double> shares) => SharedBill(
          id: 'c', label: 'C', category: BillCategory.other, amount: 100, splitMode: SplitMode.custom, customShares: shares);
      expect(() => computeMonthlySplit([custom({'zz': 1})], flatmates, nov), throwsArgumentError);
      expect(() => computeMonthlySplit([custom({'a': -1, 'b': 2})], flatmates, nov), throwsArgumentError);
      expect(() => computeMonthlySplit([custom({'a': 0})], flatmates, nov), throwsArgumentError);
    });

    test('JSON round-trip of bills and splits', () {
      const bill = SharedBill(
          id: 'w',
          label: 'Wi-Fi',
          category: BillCategory.wifi,
          amount: 999,
          splitMode: SplitMode.custom,
          customShares: {'a': 0.5, 'b': 0.5},
          payerId: 'a');
      expect(SharedBill.fromJson(viaJson(bill.toJson())).toJson(), bill.toJson());
      final split = computeMonthlySplit([bill, rent(30000)], [fm('a'), fm('b')], nov);
      expect(MonthlySplit.fromJson(viaJson(split.toJson())).toJson(), split.toJson());
    });
  });

  group('ledger and settle-up', () {
    final flatmates = [fm('a'), fm('b'), fm('c')];
    const elec = SharedBill(
        id: 'e', label: 'Electricity', category: BillCategory.electricity, amount: 3000,
        splitMode: SplitMode.equal, payerId: 'a');

    LedgerEntry entry(String from, String to, double amount, LedgerEntryKind kind) => LedgerEntry(
        id: '$from-$to-${kind.name}', date: DateTime(2026, 11, 20), fromId: from, toId: to, amount: amount, kind: kind);

    test('bill payer is owed the other shares; reimbursements settle; deposits ignored', () {
      final split = computeMonthlySplit([elec], flatmates, nov);
      expect(computeBalances([split], []), {'a': 2000.0, 'b': -1000.0, 'c': -1000.0});

      final balances = computeBalances([split], [
        entry('b', 'a', 1000, LedgerEntryKind.reimbursement),
        entry('a', DepositChain.landlordId, 60000, LedgerEntryKind.depositToLandlord),
        entry('c', 'b', 60000, LedgerEntryKind.depositBuyIn),
        entry(DepositChain.landlordId, 'a', 60000, LedgerEntryKind.depositRefund),
      ]);
      expect(balances, {'a': 1000.0, 'b': 0.0, 'c': -1000.0});
      final transfers = settleUp(balances);
      expect(transfers, hasLength(1));
      expect((transfers.single.fromId, transfers.single.toId, transfers.single.amount), ('c', 'a', 1000.0));
    });

    test('billPayment on someone else\'s behalf credits the payer', () {
      expect(computeBalances([], [entry('a', 'b', 450.5, LedgerEntryKind.billPayment)]), {'a': 450.5, 'b': -450.5});
    });

    test('bills without a payer create no debts', () {
      const own = SharedBill(
          id: 'r', label: 'Rent', category: BillCategory.rent, amount: 30000, splitMode: SplitMode.weighted);
      expect(computeBalances([computeMonthlySplit([own], flatmates, nov)], []), {'a': 0.0, 'b': 0.0, 'c': 0.0});
    });

    test('balances over many months sum to exactly zero', () {
      const rent = SharedBill(
          id: 'r', label: 'Rent', category: BillCategory.rent, amount: 33333.33, splitMode: SplitMode.weighted, payerId: 'b');
      final weighted = [fm('a', weight: 1.5), fm('b'), fm('c', weight: 1.1)];
      final splits = [for (var m = 1; m <= 12; m++) computeMonthlySplit([rent, elec], weighted, DateTime(2026, m))];
      final balances = computeBalances(splits, [entry('c', 'b', 1234.56, LedgerEntryKind.reimbursement)]);
      expect(sumPaise(balances.values), 0);
    });

    void expectSettles(Map<String, double> balances, List<Transfer> transfers) {
      final after = {for (final e in balances.entries) e.key: paise(e.value)};
      for (final t in transfers) {
        expect(t.amount, greaterThan(0));
        after[t.fromId] = after[t.fromId]! + paise(t.amount);
        after[t.toId] = after[t.toId]! - paise(t.amount);
      }
      expect(after.values.every((v) => v.abs() <= 1), isTrue, reason: '$after');
    }

    test('minimal transfers for simple cases', () {
      final oneCreditor = {'a': 100.0, 'b': -50.0, 'c': -50.0};
      final t1 = settleUp(oneCreditor);
      expect(t1, hasLength(2));
      expect(t1.every((t) => t.toId == 'a'), isTrue);
      expectSettles(oneCreditor, t1);

      final twoPairs = {'a': 100.0, 'b': -100.0, 'c': 50.0, 'd': -50.0};
      final t2 = settleUp(twoPairs);
      expect(t2, hasLength(2));
      expectSettles(twoPairs, t2);

      expect(settleUp({'a': 0.0, 'b': 0.0}), isEmpty);
      expect(settleUp({}), isEmpty);
    });

    test('larger groups settle in at most n-1 transfers', () {
      final balances = {'a': 1200.55, 'b': -300.25, 'c': -450.1, 'd': 75.0, 'e': -525.2};
      final transfers = settleUp(balances);
      expect(transfers.length, lessThanOrEqualTo(4));
      expectSettles(balances, transfers);
    });

    test('tolerates one paisa of drift but rejects unbalanced input', () {
      expectSettles({'a': 10.01, 'b': -10.0}, settleUp({'a': 10.01, 'b': -10.0}));
      expect(() => settleUp({'a': 10.0, 'b': -5.0}), throwsArgumentError);
    });

    test('floating-point noise in balances settles to whole paise', () {
      final noisy = {'a': 0.1 + 0.2, 'b': -0.3};
      final t = settleUp(noisy);
      expect([for (final x in t) (x.fromId, x.toId, x.amount)], [('b', 'a', 0.3)]);

      final thirds = {'a': 200 / 3, 'b': -100 / 3, 'c': -100 / 3};
      final t3 = settleUp(thirds);
      expect(t3, hasLength(2));
      expect([for (final x in t3) x.amount], [33.33, 33.33]);
      expectSettles(thirds, t3);
    });

    test('regression: non-finite amounts are rejected with ArgumentError', () {
      expect(() => computeBalances([], [entry('a', 'b', double.nan, LedgerEntryKind.reimbursement)]), throwsArgumentError);
      expect(() => settleUp({'a': double.infinity, 'b': -1}), throwsArgumentError);
      expect(() => settleUp({'a': double.nan}), throwsArgumentError);
    });

    test('LedgerEntry JSON round-trip', () {
      final e = LedgerEntry(
          id: 'x', date: DateTime(2026, 11, 2), fromId: 'a', toId: 'b', amount: 12.5, note: 'milk', kind: LedgerEntryKind.billPayment);
      expect(LedgerEntry.fromJson(viaJson(e.toJson())).toJson(), e.toJson());
    });
  });

  group('DepositChain', () {
    final d0 = DateTime(2025, 1, 1);

    test('A and B pay, C buys B out, A refunded', () {
      final state = DepositChain.compute([
        DepositChainEvent.paidToLandlord(id: '1', date: d0, flatmateId: 'A', amount: 60000),
        DepositChainEvent.paidToLandlord(id: '2', date: d0, flatmateId: 'B', amount: 60000),
        DepositChainEvent.buyIn(id: '3', date: DateTime(2026, 6, 1), buyerId: 'C', sellerId: 'B', amount: 60000),
        DepositChainEvent.refundFromLandlord(id: '4', date: DateTime(2026, 11, 30), flatmateId: 'A', amount: 60000),
      ]);
      expect(state.stakes, {'A': 0.0, 'B': 0.0, 'C': 60000.0});
      expect(state.totalWithLandlord, 60000);
      expect(state.warnings, isEmpty);
      expect([for (final l in state.links) (l.fromId, l.toId, l.amount, l.kind)], [
        ('A', DepositChain.landlordId, 60000.0, DepositEventKind.paidToLandlord),
        ('B', DepositChain.landlordId, 60000.0, DepositEventKind.paidToLandlord),
        ('C', 'B', 60000.0, DepositEventKind.buyIn),
        (DepositChain.landlordId, 'A', 60000.0, DepositEventKind.refundFromLandlord),
      ]);
    });

    test('buy-in above the seller stake warns and moves only the stake; strict throws', () {
      final events = [
        DepositChainEvent.paidToLandlord(id: '1', date: d0, flatmateId: 'B', amount: 60000),
        DepositChainEvent.buyIn(id: '2', date: DateTime(2026, 1, 1), buyerId: 'C', sellerId: 'B', amount: 80000),
      ];
      final state = DepositChain.compute(events);
      expect(state.warnings, hasLength(1));
      expect(state.warnings.single, contains('only holds'));
      expect(state.stakes, {'B': 0.0, 'C': 60000.0});
      expect(state.totalWithLandlord, 60000);
      expect(state.links.last.amount, 60000);
      expect(() => DepositChain.compute(events, strict: true), throwsArgumentError);
    });

    test('refund above the stake warns and is clamped; strict throws', () {
      final events = [
        DepositChainEvent.paidToLandlord(id: '1', date: d0, flatmateId: 'A', amount: 50000),
        DepositChainEvent.paidToLandlord(id: '2', date: d0, flatmateId: 'B', amount: 50000),
        DepositChainEvent.refundFromLandlord(id: '3', date: DateTime(2026, 1, 1), flatmateId: 'A', amount: 70000),
      ];
      final state = DepositChain.compute(events);
      expect(state.warnings.single, contains('exceeds'));
      expect(state.stakes, {'A': 0.0, 'B': 50000.0});
      expect(state.totalWithLandlord, 50000);
      expect(() => DepositChain.compute(events, strict: true), throwsArgumentError);
    });

    test('adjustments: deduction, top-up and over-deduction clamp', () {
      final state = DepositChain.compute([
        DepositChainEvent.paidToLandlord(id: '1', date: d0, flatmateId: 'A', amount: 40000),
        DepositChainEvent.adjustment(id: '2', date: DateTime(2026, 2, 1), flatmateId: 'A', amount: -5000, note: 'Broken geyser'),
        DepositChainEvent.adjustment(id: '3', date: DateTime(2026, 3, 1), flatmateId: 'B', amount: 2000, note: 'Top-up'),
        DepositChainEvent.adjustment(id: '4', date: DateTime(2026, 4, 1), flatmateId: 'B', amount: -9000, note: 'Paint'),
      ]);
      expect(state.stakes, {'A': 35000.0, 'B': 0.0});
      expect(state.totalWithLandlord, 35000);
      expect(state.warnings, hasLength(1));
      expect([for (final l in state.links) l.amount], [40000.0, -5000.0, 2000.0, -2000.0]);
    });

    test('invalid events are skipped with a warning', () {
      final state = DepositChain.compute([
        DepositChainEvent.paidToLandlord(id: '1', date: d0, flatmateId: 'A', amount: 0),
        DepositChainEvent.paidToLandlord(id: '2', date: d0, flatmateId: 'A', amount: 10000),
        DepositChainEvent.buyIn(id: '3', date: d0, buyerId: 'A', sellerId: 'A', amount: 10000),
      ]);
      expect(state.warnings, hasLength(2));
      expect(state.stakes, {'A': 10000.0});
      expect(state.links, hasLength(1));
    });

    test('regression: a non-finite amount warns and is skipped instead of crashing', () {
      final events = [
        DepositChainEvent.paidToLandlord(id: '1', date: d0, flatmateId: 'A', amount: 10000),
        DepositChainEvent.paidToLandlord(id: '2', date: d0, flatmateId: 'A', amount: double.nan),
        DepositChainEvent.adjustment(id: '3', date: d0, flatmateId: 'A', amount: double.negativeInfinity, note: 'x'),
        DepositChainEvent.refundFromLandlord(id: '4', date: d0, flatmateId: 'A', amount: double.infinity),
      ];
      final state = DepositChain.compute(events);
      expect(state.warnings, hasLength(3));
      expect(state.warnings.every((w) => w.contains('finite')), isTrue, reason: '${state.warnings}');
      expect(state.stakes, {'A': 10000.0});
      expect(state.totalWithLandlord, 10000);
      expect(state.links, hasLength(1));
      expect(() => DepositChain.compute(events, strict: true), throwsArgumentError);
    });

    test('any order of the same events: invariants hold and distinct dates give one answer', () {
      List<List<T>> permutations<T>(List<T> items) => items.length <= 1
          ? [items]
          : [
              for (var i = 0; i < items.length; i++)
                for (final rest in permutations([...items.sublist(0, i), ...items.sublist(i + 1)]))
                  [items[i], ...rest],
            ];
      void expectInvariants(DepositChainState s) {
        expect(sumPaise(s.stakes.values), paise(s.totalWithLandlord));
        expect(s.stakes.values.every((v) => v >= 0), isTrue, reason: '${s.stakes}');
        expect(s.totalWithLandlord, greaterThanOrEqualTo(0));
      }

      final dated = [
        DepositChainEvent.paidToLandlord(id: '1', date: DateTime(2025, 1, 1), flatmateId: 'A', amount: 50000),
        DepositChainEvent.paidToLandlord(id: '2', date: DateTime(2025, 1, 2), flatmateId: 'B', amount: 50000),
        DepositChainEvent.buyIn(id: '3', date: DateTime(2025, 6, 1), buyerId: 'C', sellerId: 'B', amount: 50000),
        DepositChainEvent.adjustment(id: '4', date: DateTime(2026, 1, 1), flatmateId: 'C', amount: -2500.5, note: 'Paint'),
        DepositChainEvent.refundFromLandlord(id: '5', date: DateTime(2026, 2, 1), flatmateId: 'A', amount: 50000),
      ];
      final expected = DepositChain.compute(dated);
      expect(expected.stakes, {'A': 0.0, 'B': 0.0, 'C': 47499.5});
      for (final order in permutations(dated)) {
        final s = DepositChain.compute(order);
        expectInvariants(s);
        expect(s.stakes, expected.stakes);
        expect(s.totalWithLandlord, expected.totalWithLandlord);
        expect(s.warnings, isEmpty);
      }

      // Same-day events depend on list order (ties keep list order) but never break invariants.
      final sameDay = [for (final e in dated) DepositChainEvent.fromJson({...e.toJson(), 'date': d0.toIso8601String()})];
      for (final order in permutations(sameDay)) {
        expectInvariants(DepositChain.compute(order));
      }
    });

    test('events are applied in date order regardless of list order', () {
      final state = DepositChain.compute([
        DepositChainEvent.buyIn(id: '2', date: DateTime(2026, 5, 1), buyerId: 'C', sellerId: 'B', amount: 30000),
        DepositChainEvent.paidToLandlord(id: '1', date: d0, flatmateId: 'B', amount: 30000),
      ]);
      expect(state.warnings, isEmpty);
      expect(state.stakes['C'], 30000);
    });

    test('sum of stakes always equals the total with the landlord', () {
      final state = DepositChain.compute([
        DepositChainEvent.paidToLandlord(id: '1', date: d0, flatmateId: 'A', amount: 33333.33),
        DepositChainEvent.paidToLandlord(id: '2', date: d0, flatmateId: 'B', amount: 33333.33),
        DepositChainEvent.paidToLandlord(id: '3', date: d0, flatmateId: 'C', amount: 33333.34),
        DepositChainEvent.buyIn(id: '4', date: DateTime(2026), buyerId: 'D', sellerId: 'A', amount: 20000.01),
        DepositChainEvent.buyIn(id: '5', date: DateTime(2026, 2), buyerId: 'E', sellerId: 'C', amount: 50000),
        DepositChainEvent.refundFromLandlord(id: '6', date: DateTime(2026, 3), flatmateId: 'B', amount: 33333.33),
        DepositChainEvent.adjustment(id: '7', date: DateTime(2026, 4), flatmateId: 'D', amount: -1500.5, note: 'Cleaning'),
      ]);
      expect(sumPaise(state.stakes.values), paise(state.totalWithLandlord));
      expect(state.totalWithLandlord, closeTo(100000 - 33333.33 - 1500.5, 1e-9));
      expect(state.warnings, hasLength(1), reason: "E over-pays for C's stake");
    });

    test('event JSON round-trip keeps kind and roles', () {
      final events = [
        DepositChainEvent.paidToLandlord(id: '1', date: d0, flatmateId: 'A', amount: 1),
        DepositChainEvent.buyIn(id: '2', date: d0, buyerId: 'C', sellerId: 'B', amount: 2, note: 'UPI'),
        DepositChainEvent.refundFromLandlord(id: '3', date: d0, flatmateId: 'A', amount: 3),
        DepositChainEvent.adjustment(id: '4', date: d0, flatmateId: 'A', amount: -4, note: 'x'),
      ];
      for (final e in events) {
        final back = DepositChainEvent.fromJson(viaJson(e.toJson()));
        expect(back.toJson(), e.toJson());
      }
      expect(events[1].flatmateId, 'C');
      expect(events[1].sellerId, 'B');
    });
  });

  group('SharedAsset depreciation', () {
    final fridge = SharedAsset(
        id: 'fridge', name: 'Fridge', purchasePrice: 30000, purchaseDate: DateTime(2024, 1, 15), ownerShares: const {'a': 0.5, 'b': 0.5});

    test('defaults are 60 months and 10% salvage', () {
      expect(fridge.usefulLifeMonths, 60);
      expect(fridge.salvagePct, 10);
      expect(fridge.salvageValue, 3000);
    });

    test('straight line: 24 months -> 19200, 70 months -> salvage 3000', () {
      expect(fridge.monthsUsed(DateTime(2026, 1, 15)), 24);
      expect(fridge.currentValue(DateTime(2026, 1, 15)), closeTo(19200, 1e-9));
      expect(fridge.monthsUsed(DateTime(2029, 11, 15)), 70);
      expect(fridge.currentValue(DateTime(2029, 11, 15)), 3000);
      expect(fridge.currentValue(DateTime(2040)), 3000, reason: 'never below salvage');
    });

    test('only whole elapsed months count', () {
      expect(fridge.monthsUsed(DateTime(2026, 1, 14)), 23);
      expect(fridge.currentValue(DateTime(2026, 1, 14)), closeTo(19650, 1e-9));
      expect(fridge.monthsUsed(DateTime(2024, 1, 15)), 0);
      expect(fridge.currentValue(DateTime(2023, 6, 1)), 30000, reason: 'before purchase');
      final monthEnd = SharedAsset(id: 'm', name: 'M', purchasePrice: 1000, purchaseDate: DateTime(2024, 1, 31));
      expect(monthEnd.monthsUsed(DateTime(2024, 2, 28)), 0);
      expect(monthEnd.monthsUsed(DateTime(2024, 2, 29)), 1);
      expect(monthEnd.monthsUsed(DateTime(2024, 3, 30)), 1);
      expect(monthEnd.monthsUsed(DateTime(2024, 3, 31)), 2);
    });

    test('month counting across a year boundary, leap day and time of day', () {
      final december = SharedAsset(id: 'd', name: 'D', purchasePrice: 6000, purchaseDate: DateTime(2024, 12, 15, 18));
      expect(december.monthsUsed(DateTime(2025, 1, 14, 23, 59)), 0);
      expect(december.monthsUsed(DateTime(2025, 1, 15, 9)), 1, reason: 'time of day is ignored');
      expect(december.monthsUsed(DateTime(2025, 12, 15)), 12);
      final leapDay = SharedAsset(id: 'l', name: 'L', purchasePrice: 6000, purchaseDate: DateTime(2024, 2, 29));
      expect(leapDay.monthsUsed(DateTime(2025, 2, 28)), 12, reason: 'Feb 2025 has no 29th, so its last day completes the year');
      expect(leapDay.monthsUsed(DateTime(2025, 2, 27)), 11);
    });

    test('purchase after the valuation date: no depreciation, owner buy-out at full value', () {
      final future = SharedAsset(
          id: 'f', name: 'F', purchasePrice: 12000, purchaseDate: DateTime(2027, 3, 10), ownerShares: const {'a': 0.25});
      expect(future.monthsUsed(DateTime(2026, 11, 16)), 0);
      expect(future.currentValue(DateTime(2026, 11, 16)), 12000);
      expect(future.buyOutValue('a', DateTime(2026, 11, 16)), 3000);
    });

    test('zero salvage depreciates to nothing; 50% salvage floors at half', () {
      final noSalvage = SharedAsset(
          id: 'n', name: 'N', purchasePrice: 12000, purchaseDate: DateTime(2025), usefulLifeMonths: 12, salvagePct: 0);
      expect(noSalvage.currentValue(DateTime(2025, 7)), 6000);
      expect(noSalvage.currentValue(DateTime(2026)), 0);
      final halfSalvage = noSalvage.copyWith(salvagePct: 50);
      expect(halfSalvage.currentValue(DateTime(2025, 7)), 9000);
      expect(halfSalvage.currentValue(DateTime(2030)), 6000);
    });

    test('buy-out value is the owner share rounded to the paisa', () {
      expect(fridge.buyOutValue('a', DateTime(2026, 1, 15)), 9600);
      expect(fridge.buyOutValue('zz', DateTime(2026, 1, 15)), 0);
      final third = SharedAsset(
          id: 't', name: 'T', purchasePrice: 10000, purchaseDate: DateTime(2026), salvagePct: 0, ownerShares: const {'a': 1 / 3});
      expect(third.buyOutValue('a', DateTime(2026)), 3333.33);
    });

    test('slider bounds and share validation', () {
      SharedAsset make({int life = 60, double salvage = 10, Map<String, double> shares = const {}, double price = 1}) =>
          SharedAsset(
              id: 'x', name: 'X', purchasePrice: price, purchaseDate: DateTime(2026), usefulLifeMonths: life,
              salvagePct: salvage, ownerShares: shares);
      expect(make(life: 6).usefulLifeMonths, 6);
      expect(make(life: 120).usefulLifeMonths, 120);
      expect(make(salvage: 0).salvageValue, 0);
      expect(make(salvage: 50).salvagePct, 50);
      expect(() => make(life: 5), throwsArgumentError);
      expect(() => make(life: 121), throwsArgumentError);
      expect(() => make(salvage: 50.5), throwsArgumentError);
      expect(() => make(salvage: -1), throwsArgumentError);
      expect(() => make(price: -1), throwsArgumentError);
      expect(() => make(shares: {'a': 0.7, 'b': 0.4}), throwsArgumentError);
      expect(() => make(shares: {'a': -0.1}), throwsArgumentError);
      expect(make(shares: {'a': 1 / 3, 'b': 1 / 3, 'c': 1 / 3}).ownerShares, hasLength(3));
    });

    test('JSON round-trip and copyWith', () {
      expect(SharedAsset.fromJson(viaJson(fridge.toJson())).toJson(), fridge.toJson());
      final moved = fridge.copyWith(ownerShares: {'c': 0.5, 'b': 0.5});
      expect(moved.id, 'fridge');
      expect(moved.ownerShares, {'c': 0.5, 'b': 0.5});
    });
  });

  group('HandoverSettlement', () {
    final out = fm('out', moveIn: DateTime(2024, 6, 1));
    final inc = fm('in', moveIn: DateTime(2026, 11, 16));

    HandoverResult handover(DateTime date, {double rent = 10000, bool prepaid = true, double stake = 0}) =>
        HandoverSettlement.compute(
            outgoing: out,
            incoming: inc,
            handoverDate: date,
            monthlyRentShare: rent,
            outgoingPrepaidMonth: prepaid,
            outgoingDepositStake: stake);

    test('30-day month, handover on the 16th -> 15 / 15 days', () {
      final r = handover(DateTime(2026, 11, 16));
      expect((r.daysInMonth, r.outgoingDays, r.incomingDays), (30, 15, 15));
      expect((r.rentProRataOutgoing, r.rentProRataIncoming), (5000.0, 5000.0));
      expect(r.reimbursementIncomingToOutgoing, 5000);
      expect(r.netIncomingPaysOutgoing, 5000);
    });

    test('31-day month, handover on the 16th -> 15 / 16 days with exact rounding', () {
      final r = handover(DateTime(2026, 12, 16));
      expect((r.daysInMonth, r.outgoingDays, r.incomingDays), (31, 15, 16));
      expect(r.rentProRataOutgoing, 4838.71);
      expect(r.rentProRataIncoming, 5161.29);
      expect(paise(r.rentProRataOutgoing) + paise(r.rentProRataIncoming), paise(10000));
    });

    test('handover on the 1st gives the incoming the whole month', () {
      final r = handover(DateTime(2026, 12, 1));
      expect((r.outgoingDays, r.incomingDays), (0, 31));
      expect(r.rentProRataIncoming, 10000);
    });

    test('handover on the last day of the month leaves the incoming one day', () {
      final r = handover(DateTime(2026, 12, 31));
      expect((r.daysInMonth, r.outgoingDays, r.incomingDays), (31, 30, 1));
      expect((r.rentProRataOutgoing, r.rentProRataIncoming), (9677.42, 322.58));
    });

    test('leap-year and ordinary February', () {
      final leap = handover(DateTime(2028, 2, 15));
      expect((leap.daysInMonth, leap.outgoingDays, leap.incomingDays), (29, 14, 15));
      expect((leap.rentProRataOutgoing, leap.rentProRataIncoming), (4827.59, 5172.41));
      final leapDay = handover(DateTime(2028, 2, 29));
      expect((leapDay.outgoingDays, leapDay.incomingDays), (28, 1));
      expect((leapDay.rentProRataOutgoing, leapDay.rentProRataIncoming), (9655.17, 344.83));
      final ordinary = handover(DateTime(2027, 2, 15));
      expect((ordinary.daysInMonth, ordinary.outgoingDays, ordinary.incomingDays), (28, 14, 14));
      expect(ordinary.reimbursementIncomingToOutgoing, 5000);
    });

    test('handover splits match computeMonthlySplit occupancy for the same dates', () {
      final date = DateTime(2026, 12, 16);
      final r = handover(date);
      final left = out.copyWith(moveOut: date);
      final arrived = fm('in', moveIn: date);
      expect((left.occupiedDaysIn(date), arrived.occupiedDaysIn(date)), (r.outgoingDays, r.incomingDays));
    });

    test('no prepaid month means no reimbursement', () {
      final r = handover(DateTime(2026, 11, 16), prepaid: false, stake: 40000);
      expect(r.reimbursementIncomingToOutgoing, 0);
      expect(r.rentProRataIncoming, 5000, reason: 'still reported for the pro-rata table');
      expect([for (final l in r.lines) l.amount], [40000.0]);
      expect(r.netIncomingPaysOutgoing, 40000);
    });

    test('full settlement: utilities, deposit and depreciated asset buy-outs', () {
      final date = DateTime(2026, 11, 16);
      final r = HandoverSettlement.compute(
        outgoing: out,
        incoming: inc,
        handoverDate: date,
        monthlyRentShare: 12000,
        utilityShares: const {'Wi-Fi': 600, 'Maid': 1000},
        outgoingPrepaidMonth: true,
        outgoingDepositStake: 60000,
        assets: [
          SharedAsset(
              id: 'fridge', name: 'Fridge', purchasePrice: 30000, purchaseDate: DateTime(2024, 11, 16),
              ownerShares: const {'out': 0.5, 'b': 0.5}),
          SharedAsset(
              id: 'wm', name: 'Washing machine', purchasePrice: 24000, purchaseDate: DateTime(2025, 11, 16),
              usefulLifeMonths: 48, ownerShares: const {'out': 1 / 3, 'b': 1 / 3, 'c': 1 / 3}),
          SharedAsset(
              id: 'router', name: 'Router', purchasePrice: 2000, purchaseDate: DateTime(2025), ownerShares: const {'b': 1}),
        ],
        buyOutFractions: const {'wm': 0.5},
      );
      expect(r.utilitiesOutgoing, {'Wi-Fi': 300.0, 'Maid': 500.0});
      expect(r.utilitiesIncoming, {'Wi-Fi': 300.0, 'Maid': 500.0});
      expect(r.reimbursementIncomingToOutgoing, 6800);
      expect(r.depositBuyIn, 60000);
      expect(r.assetBuyOuts, hasLength(2), reason: 'router is not owned by the outgoing flatmate');
      final fridge = r.assetBuyOuts.first;
      expect((fridge.monthsUsed, fridge.currentValue, fridge.outgoingShare, fridge.fractionTaken, fridge.amount),
          (24, 19200.0, 0.5, 1.0, 9600.0));
      final wm = r.assetBuyOuts.last;
      expect((wm.monthsUsed, wm.currentValue, wm.amount), (12, 18600.0, 3100.0));
      expect(r.netIncomingPaysOutgoing, 79500);
      expect(sumPaise(r.lines.map((l) => l.amount)), paise(r.netIncomingPaysOutgoing));
      expect(r.lines.every((l) => l.payerId == 'in' && l.payeeId == 'out'), isTrue);
      expect(r.lines, hasLength(6));
    });

    test('incoming not buying the deposit', () {
      final r = HandoverSettlement.compute(
          outgoing: out,
          incoming: inc,
          handoverDate: DateTime(2026, 11, 16),
          monthlyRentShare: 0,
          outgoingPrepaidMonth: true,
          outgoingDepositStake: 60000,
          incomingBuysDeposit: false);
      expect(r.depositBuyIn, 0);
      expect(r.lines, isEmpty);
      expect(r.netIncomingPaysOutgoing, 0);
    });

    test('invalid input throws', () {
      expect(() => HandoverSettlement.compute(
          outgoing: out, incoming: out, handoverDate: DateTime(2026, 11, 16), monthlyRentShare: 1,
          outgoingPrepaidMonth: true, outgoingDepositStake: 0), throwsArgumentError);
      expect(() => handover(DateTime(2024, 5, 31)), throwsArgumentError);
      expect(() => handover(DateTime(2026, 11, 16), rent: -1), throwsArgumentError);
      expect(() => handover(DateTime(2026, 11, 16), stake: -1), throwsArgumentError);
      expect(() => HandoverSettlement.compute(
          outgoing: out, incoming: inc, handoverDate: DateTime(2026, 11, 16), monthlyRentShare: 1,
          outgoingPrepaidMonth: true, outgoingDepositStake: 0,
          assets: [SharedAsset(id: 'f', name: 'F', purchasePrice: 1, purchaseDate: DateTime(2025), ownerShares: const {'out': 1})],
          buyOutFractions: const {'f': 1.5}), throwsArgumentError);
    });

    test('HandoverResult JSON round-trip', () {
      final r = HandoverSettlement.compute(
        outgoing: out,
        incoming: inc,
        handoverDate: DateTime(2026, 11, 16),
        monthlyRentShare: 12000,
        utilityShares: const {'Wi-Fi': 600},
        outgoingPrepaidMonth: true,
        outgoingDepositStake: 60000,
        assets: [SharedAsset(id: 'f', name: 'Fridge', purchasePrice: 30000, purchaseDate: DateTime(2024, 11, 16), ownerShares: const {'out': 1})],
      );
      expect(HandoverResult.fromJson(viaJson(r.toJson())).toJson(), r.toJson());
    });
  });

  group('PDF and WhatsApp', () {
    final out = Flatmate(id: 'out', name: 'Rahul', roomLabel: 'Master', roomWeight: 1.5, moveIn: DateTime(2024, 6, 1));
    final inc = Flatmate(id: 'in', name: 'Zoë प्रिया', moveIn: DateTime(2026, 11, 16));
    final chain = DepositChain.compute([
      DepositChainEvent.paidToLandlord(id: '1', date: DateTime(2024, 6, 1), flatmateId: 'out', amount: 60000),
      DepositChainEvent.paidToLandlord(id: '2', date: DateTime(2024, 6, 1), flatmateId: 'b', amount: 40000),
      DepositChainEvent.buyIn(id: '3', date: DateTime(2026, 11, 16), buyerId: 'in', sellerId: 'out', amount: 70000),
    ]);
    final result = HandoverSettlement.compute(
      outgoing: out,
      incoming: inc,
      handoverDate: DateTime(2026, 11, 16),
      monthlyRentShare: 12857.14,
      utilityShares: const {'Wi‑Fi ₹ plan': 600},
      outgoingPrepaidMonth: true,
      outgoingDepositStake: 60000,
      assets: [SharedAsset(id: 'f', name: 'Fridge “LG”', purchasePrice: 30000, purchaseDate: DateTime(2024, 11, 16), ownerShares: const {'out': 0.5, 'b': 0.5})],
    );

    test('exit settlement PDF is valid with non-Latin text and warnings', () async {
      expect(chain.warnings, isNotEmpty);
      final bytes = await buildFlatmateExitSettlementPdf(
        result: result,
        outgoing: out,
        incoming: inc,
        remaining: [fm('b'), fm('c'), fm('d'), fm('e')],
        chain: chain,
        flatLabel: 'B-702, Lake View',
        generatedAt: DateTime.utc(2026, 11, 16, 10),
      );
      expect(isValidPdf(bytes), isTrue);
    });

    test('PDF is valid for the minimal case (no assets, nobody remaining, nothing owed)', () async {
      final minimal = HandoverSettlement.compute(
          outgoing: out, incoming: inc, handoverDate: DateTime(2026, 11, 16), monthlyRentShare: 10000,
          outgoingPrepaidMonth: false, outgoingDepositStake: 0);
      final bytes = await buildFlatmateExitSettlementPdf(
          result: minimal, outgoing: out, incoming: inc, remaining: const [],
          chain: DepositChain.compute(const []), generatedAt: DateTime.utc(2026));
      expect(isValidPdf(bytes), isTrue);
    });

    test('PDF survives long unbroken text, many parties and a long multi-page chain', () async {
      final longWord = 'X' * 200;
      final crowd = [for (var i = 0; i < 25; i++) fm('r$i')];
      final busyChain = DepositChain.compute([
        for (var i = 0; i < 25; i++)
          DepositChainEvent.paidToLandlord(id: 'p$i', date: DateTime(2025, 1, i + 1), flatmateId: 'r$i', amount: 4000),
        for (var i = 0; i < 25; i++)
          DepositChainEvent.adjustment(id: 'a$i', date: DateTime(2025, 6, i + 1), flatmateId: 'r$i', amount: -150.25, note: 'n'),
        DepositChainEvent.refundFromLandlord(id: 'z', date: DateTime(2026), flatmateId: 'r0', amount: 99999),
      ]);
      expect(busyChain.warnings, isNotEmpty);
      final big = HandoverSettlement.compute(
        outgoing: out,
        incoming: inc,
        handoverDate: DateTime(2026, 11, 16),
        monthlyRentShare: 12857.14,
        utilityShares: {'Utility $longWord': 100, for (var i = 0; i < 8; i++) 'Utility $i': 100.0 + i},
        outgoingPrepaidMonth: true,
        outgoingDepositStake: 60000,
        assets: [
          for (var i = 0; i < 12; i++)
            SharedAsset(
                id: 'asset$i', name: i == 0 ? 'Asset $longWord 🧊' : 'Asset $i 🧊', purchasePrice: 1000.0 * (i + 1),
                purchaseDate: DateTime(2024, i + 1, 31), ownerShares: const {'out': 0.4, 'r0': 0.6}),
        ],
      );
      expect(big.assetBuyOuts, hasLength(12));
      final bytes = await buildFlatmateExitSettlementPdf(
        result: big,
        outgoing: out,
        incoming: inc,
        remaining: crowd,
        chain: busyChain,
        flatLabel: 'Flat $longWord ₹ — “quoted”',
        generatedAt: DateTime.utc(2026, 11, 16),
      );
      expect(isValidPdf(bytes), isTrue);
    });

    test('WhatsApp text lists lines and the net payable', () {
      final text = buildSettlementWhatsApp(result, out, inc);
      expect(text, contains('Rahul -> Zoë प्रिया'));
      expect(text, contains('15 days'));
      expect(text, contains('Deposit stake buy-in'));
      expect(text, contains(inrPaise(result.netIncomingPaysOutgoing)));
      expect(text, contains('Informational tool'));
      final none = HandoverSettlement.compute(
          outgoing: out, incoming: inc, handoverDate: DateTime(2026, 11, 16), monthlyRentShare: 10000,
          outgoingPrepaidMonth: false, outgoingDepositStake: 0);
      expect(buildSettlementWhatsApp(none, out, inc), contains('Nothing to pay'));
    });
  });
}
