import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/core/hunt/flat_scorer.dart';

final _t0 = DateTime.utc(2026, 11, 1, 10);

FlatCandidate flat(
  String id, {
  double rent = 30000,
  double? noiseDb,
  double? latencyMs,
  double? downlinkMbps,
  double? facingDegrees,
  Map<InspectionItem, CheckState> checklist = const {},
}) =>
    FlatCandidate(
      id: id,
      label: 'Flat $id',
      costInputs: CostInputs(baseRent: rent),
      noiseDb: noiseDb,
      latencyMs: latencyMs,
      downlinkMbps: downlinkMbps,
      facingDegrees: facingDegrees,
      checklist: checklist,
      createdAt: _t0,
    );

Map<InspectionItem, CheckState> allAs(CheckState s) =>
    {for (final i in InspectionItem.values) i: s};

void main() {
  group('true monthly cost', () {
    test('amortises brokerage and charges deposit opportunity cost', () {
      final c = TrueMonthlyCost.of(CostInputs(
        baseRent: 40000,
        maintenance: 3000,
        brokerage: 40000,
        leaseMonths: 11,
        securityDeposit: 200000,
        annualYieldPct: 7,
        monthlyCommute: 2500,
      ));
      expect(c.rent, 40000);
      expect(c.maintenance, 3000);
      expect(c.brokerageAmortized, closeTo(3636.36, 0.01));
      expect(c.depositOpportunityCost, closeTo(1166.67, 0.01));
      expect(c.commute, 2500);
      expect(c.total, closeTo(50303.03, 0.01));
      expect(c.upfrontCash, 280000);
    });

    test('defaults: 7% yield, no extras', () {
      final c = TrueMonthlyCost.of(CostInputs(baseRent: 20000, securityDeposit: 120000));
      expect(c.depositOpportunityCost, closeTo(700, 1e-9));
      expect(c.brokerageAmortized, 0);
      expect(c.total, closeTo(20700, 1e-9));
      expect(c.upfrontCash, 140000);
    });

    test('commute estimate is a round trip per work day', () {
      expect(CommuteEstimate.monthly(oneWayKm: 10, costPerKm: 5), 2200);
      expect(CommuteEstimate.monthly(oneWayKm: 10, costPerKm: 5, workDaysPerMonth: 20), 2000);
      expect(CommuteEstimate.monthly(oneWayKm: 0, costPerKm: 5), 0);
    });

    test('leaseMonths must be positive', () {
      expect(() => CostInputs(baseRent: 1, leaseMonths: 0), throwsArgumentError);
      expect(() => CostInputs(baseRent: 1, leaseMonths: -3), throwsArgumentError);
      expect(() => CostInputs(baseRent: 1).copyWith(leaseMonths: 0), throwsArgumentError);
      expect(() => CostInputs.fromJson({'baseRent': 1, 'leaseMonths': 0}), throwsArgumentError);
      expect(CostInputs(baseRent: 1, leaseMonths: 1).leaseMonths, 1);
    });
  });

  group('noise', () {
    test('score boundaries', () {
      expect(FlatScorer.noiseScore(30), 100);
      expect(FlatScorer.noiseScore(40), 100);
      expect(FlatScorer.noiseScore(57.5), closeTo(50, 1e-9));
      expect(FlatScorer.noiseScore(75), 0);
      expect(FlatScorer.noiseScore(90), 0);
    });

    test('verdict bands', () {
      expect(NoiseVerdict.of(49.9), NoiseVerdict.quiet);
      expect(NoiseVerdict.of(50), NoiseVerdict.moderate);
      expect(NoiseVerdict.of(65), NoiseVerdict.moderate);
      expect(NoiseVerdict.of(65.1), NoiseVerdict.loud);
      expect(NoiseVerdict.loud.label, 'Loud');
    });
  });

  group('network', () {
    test('latency boundaries', () {
      expect(FlatScorer.networkScore(latencyMs: 10), 100);
      expect(FlatScorer.networkScore(latencyMs: 30), 100);
      expect(FlatScorer.networkScore(latencyMs: 165), closeTo(50, 1e-9));
      expect(FlatScorer.networkScore(latencyMs: 300), 0);
      expect(FlatScorer.networkScore(latencyMs: 500), 0);
    });

    test('downlink is log-scaled between 2 and 100 Mbps', () {
      expect(FlatScorer.networkScore(downlinkMbps: 100), 100);
      expect(FlatScorer.networkScore(downlinkMbps: 500), 100);
      expect(FlatScorer.networkScore(downlinkMbps: 2), 0);
      expect(FlatScorer.networkScore(downlinkMbps: 0), 0);
      // Geometric midpoint of 2 and 100 scores exactly half.
      expect(FlatScorer.networkScore(downlinkMbps: math.sqrt(200)), closeTo(50, 1e-9));
      expect(FlatScorer.networkScore(downlinkMbps: 10), closeTo(41.14, 0.01));
    });

    test('averages available parts, null when none', () {
      expect(FlatScorer.networkScore(latencyMs: 30, downlinkMbps: 2), 50);
      expect(FlatScorer.networkScore(), isNull);
    });

    test('verdict bands', () {
      expect(NetworkVerdict.of(80), NetworkVerdict.excellent);
      expect(NetworkVerdict.of(79.9), NetworkVerdict.good);
      expect(NetworkVerdict.of(60), NetworkVerdict.good);
      expect(NetworkVerdict.of(59.9), NetworkVerdict.fair);
      expect(NetworkVerdict.of(40), NetworkVerdict.fair);
      expect(NetworkVerdict.of(39.9), NetworkVerdict.poor);
    });
  });

  group('sunlight', () {
    test('degrees to 8 sectors, half-open at +/-22.5', () {
      expect(Direction8.fromDegrees(0), Direction8.n);
      expect(Direction8.fromDegrees(22.4), Direction8.n);
      expect(Direction8.fromDegrees(22.5), Direction8.ne);
      expect(Direction8.fromDegrees(90), Direction8.e);
      expect(Direction8.fromDegrees(135), Direction8.se);
      expect(Direction8.fromDegrees(180), Direction8.s);
      expect(Direction8.fromDegrees(225), Direction8.sw);
      expect(Direction8.fromDegrees(270), Direction8.w);
      expect(Direction8.fromDegrees(315), Direction8.nw);
      expect(Direction8.fromDegrees(337.4), Direction8.nw);
      expect(Direction8.fromDegrees(337.5), Direction8.n);
      expect(Direction8.fromDegrees(360), Direction8.n);
      expect(Direction8.fromDegrees(-90), Direction8.w);
      expect(Direction8.fromDegrees(-22.5), Direction8.n);
      expect(Direction8.fromDegrees(-22.6), Direction8.nw);
      expect(Direction8.fromDegrees(-0.001), Direction8.n);
      expect(Direction8.fromDegrees(382.5), Direction8.ne);
      expect(Direction8.fromDegrees(450), Direction8.e);
    });

    test('India preference table', () {
      const expected = {0: 80, 45: 95, 90: 100, 135: 85, 180: 60, 225: 45, 270: 40, 315: 65};
      expected.forEach((deg, score) {
        expect(FlatScorer.sunlightScore(deg.toDouble()), score, reason: '$deg');
      });
      for (final d in Direction8.values) {
        expect(FlatScorer.sunPreference[d]!.$2, isNotEmpty);
      }
    });

    test('southern hemisphere mirrors N<->S', () {
      expect(Direction8.n.mirrored, Direction8.s);
      expect(Direction8.ne.mirrored, Direction8.se);
      expect(Direction8.nw.mirrored, Direction8.sw);
      expect(Direction8.e.mirrored, Direction8.e);
      expect(Direction8.w.mirrored, Direction8.w);
      expect(FlatScorer.sunlightScore(180, southernHemisphere: true), 80);
      expect(FlatScorer.sunlightScore(0, southernHemisphere: true), 60);
      expect(FlatScorer.sunlightScore(135, southernHemisphere: true), 95);
      expect(FlatScorer.sunlightScore(90, southernHemisphere: true), 100);
    });
  });

  group('inspection', () {
    final totalWeight = InspectionItem.values.fold(0, (s, i) => s + i.weight);

    test('has 12 weighted, labelled items', () {
      expect(InspectionItem.values, hasLength(12));
      for (final i in InspectionItem.values) {
        expect(i.weight, greaterThan(0));
        expect(i.label, isNotEmpty);
      }
    });

    test('null until something is pass/fail', () {
      expect(FlatScorer.inspectionScore({}), isNull);
      expect(FlatScorer.inspectionScore(allAs(CheckState.unknown)), isNull);
    });

    test('pass full, unknown half, fail none', () {
      expect(FlatScorer.inspectionScore(allAs(CheckState.pass)), 100);
      expect(FlatScorer.inspectionScore(allAs(CheckState.fail)), 0);
      final w = InspectionItem.waterPressure.weight;
      expect(
        FlatScorer.inspectionScore({InspectionItem.waterPressure: CheckState.pass}),
        closeTo((w + (totalWeight - w) * 0.5) / totalWeight * 100, 1e-9),
      );
      final d = InspectionItem.noSeepageOrDampness.weight;
      expect(
        FlatScorer.inspectionScore({
          ...allAs(CheckState.pass),
          InspectionItem.noSeepageOrDampness: CheckState.fail,
        }),
        closeTo((totalWeight - d) / totalWeight * 100, 1e-9),
      );
    });

    test('failed items are listed and flagged in enum order', () {
      final s = FlatScorer.score(flat('a', checklist: {
        InspectionItem.liftWorking: CheckState.fail,
        InspectionItem.noSeepageOrDampness: CheckState.fail,
        InspectionItem.waterPressure: CheckState.pass,
      }));
      expect(s.failedItems, [InspectionItem.noSeepageOrDampness, InspectionItem.liftWorking]);
      expect(s.flags, containsAllInOrder(['Failed: seepage/dampness', 'Failed: lift']));
    });
  });

  group('cost efficiency', () {
    test('budget boundaries', () {
      expect(FlatScorer.budgetCostScore(70000, 100000), 100);
      expect(FlatScorer.budgetCostScore(80000, 100000), 100);
      expect(FlatScorer.budgetCostScore(105000, 100000), closeTo(50, 1e-9));
      expect(FlatScorer.budgetCostScore(130000, 100000), 0);
      expect(FlatScorer.budgetCostScore(150000, 100000), 0);
    });

    test('non-positive budget is rejected', () {
      expect(() => FlatScorer.budgetCostScore(1, 0), throwsArgumentError);
      expect(() => FlatScorer.score(flat('a'), budget: -1), throwsArgumentError);
      expect(() => FlatScorer.rank([flat('a')], budget: 0), throwsArgumentError);
    });

    test('single score without budget has no cost sub-score', () {
      expect(FlatScorer.score(flat('a')).cost, isNull);
    });

    test('over-budget flag shows the monthly overshoot', () {
      final s = FlatScorer.score(flat('a', rent: 35000), budget: 30000);
      expect(s.flags, contains('Over budget by Rs. 5,000/month'));
      expect(FlatScorer.score(flat('a', rent: 30000), budget: 30000).flags, isEmpty);
    });

    test('over-budget flag ignores an overshoot that rounds to Rs. 0', () {
      expect(FlatScorer.score(flat('a', rent: 30000.4), budget: 30000).flags, isEmpty);
      expect(FlatScorer.score(flat('a', rent: 30000.6), budget: 30000).flags,
          ['Over budget by Rs. 1/month']);
    });
  });

  group('total score', () {
    test('missing sub-scores drop out and weights renormalise', () {
      // noise 100 (w15) + inspection 0 (w35) => 1500 / 50 = 30.
      final s = FlatScorer.score(flat('a', noiseDb: 40, checklist: allAs(CheckState.fail)));
      expect(s.noise, 100);
      expect(s.inspection, 0);
      expect(s.network, isNull);
      expect(s.sunlight, isNull);
      expect(s.cost, isNull);
      expect(s.total, 30);
    });

    test('all five sub-scores with default weights', () {
      final s = FlatScorer.score(
        flat('a', rent: 24000, noiseDb: 40, latencyMs: 300, facingDegrees: 90,
            checklist: allAs(CheckState.pass)),
        budget: 30000, // 24000 = 0.8 * budget => cost 100
      );
      // (15*100 + 10*0 + 10*100 + 35*100 + 30*100) / 100 = 90.
      expect(s.total, 90);
      expect(s.networkVerdict, NetworkVerdict.poor);
      expect(s.facing, Direction8.e);
      expect(s.sunlightReason, FlatScorer.sunPreference[Direction8.e]!.$2);
    });

    test('custom weights change the balance', () {
      final c = flat('a', noiseDb: 40, latencyMs: 300);
      expect(FlatScorer.score(c).total, 60); // 15*100 / 25
      expect(FlatScorer.score(c, weights: const ScoreWeights(noise: 0)).total, 0);
      expect(FlatScorer.score(c, weights: const ScoreWeights(network: 0)).total, 100);
    });

    test('no data at all scores 0 with null sub-scores', () {
      final s = FlatScorer.score(flat('a'));
      expect(s.total, 0);
      expect([s.noise, s.network, s.sunlight, s.inspection, s.cost], everyElement(isNull));
      expect(s.noiseVerdict, isNull);
      expect(s.networkVerdict, isNull);
      expect(s.facing, isNull);
      expect(s.flags, isEmpty);
      expect(s.trueCost.total, closeTo(30000 + 0, 1e-9));
    });

    test('flags for loud noise, poor network and harsh facing', () {
      final s = FlatScorer.score(
          flat('a', noiseDb: 72.4, latencyMs: 320, downlinkMbps: 1.5, facingDegrees: 270));
      expect(s.noiseVerdict, NoiseVerdict.loud);
      expect(s.flags, [
        'Loud street noise (72 dB)',
        'Poor network (320 ms latency, 1.5 Mbps)',
        'West-facing: ${FlatScorer.sunPreference[Direction8.w]!.$2}',
      ]);
    });

    test('non-finite sensor readings count as not measured', () {
      final s = FlatScorer.score(flat('a',
          noiseDb: double.nan,
          latencyMs: double.nan,
          downlinkMbps: 100,
          facingDegrees: double.infinity,
          checklist: allAs(CheckState.pass)));
      expect(s.noise, isNull);
      expect(s.noiseVerdict, isNull);
      expect(s.network, 100);
      expect(s.sunlight, isNull);
      expect(s.facing, isNull);
      expect(s.total, 100);
      expect(s.flags, isEmpty);
      final loud = FlatScorer.score(flat('b', noiseDb: double.infinity, latencyMs: double.negativeInfinity));
      expect([loud.noise, loud.network], everyElement(isNull));
      expect(loud.flags, isEmpty);
    });

    test('southern hemisphere flag on the sunlight score', () {
      final c = flat('a', facingDegrees: 180);
      expect(FlatScorer.score(c).sunlight, 60);
      expect(FlatScorer.score(c, southernHemisphere: true).sunlight, 80);
      expect(FlatScorer.score(c, southernHemisphere: true).facing, Direction8.s);
    });
  });

  group('rank', () {
    test('orders by true monthly cost and scores cost relative to the set', () {
      final r = FlatScorer.rank([
        flat('mid', rent: 30000),
        flat('dear', rent: 40000),
        flat('cheap', rent: 20000),
      ]);
      expect(r.flats.map((f) => f.candidate.id), ['cheap', 'mid', 'dear']);
      expect(r.flats.map((f) => f.score.cost), [100, closeTo(70, 1e-9), 40]);
      expect(r.bestValueId, 'cheap');
    });

    test('best value is the highest total score, not the cheapest', () {
      final r = FlatScorer.rank([
        flat('cheap', rent: 20000, checklist: allAs(CheckState.fail)),
        flat('good', rent: 25000, checklist: allAs(CheckState.pass)),
      ]);
      expect(r.flats.first.candidate.id, 'cheap');
      expect(r.bestValueId, 'good');
    });

    test('equal costs: all get 100 and input order breaks ties', () {
      final r = FlatScorer.rank([flat('x'), flat('y'), flat('z')]);
      expect(r.flats.map((f) => f.candidate.id), ['x', 'y', 'z']);
      expect(r.flats.map((f) => f.score.cost), everyElement(100));
      expect(r.bestValueId, 'x');
    });

    test('with a budget, cost is scored against it', () {
      final r = FlatScorer.rank([flat('a', rent: 26250), flat('b', rent: 20000)], budget: 25000);
      expect(r.flats.map((f) => f.candidate.id), ['b', 'a']);
      expect(r.flats[0].score.cost, 100);
      expect(r.flats[1].score.cost, closeTo(50, 1e-9));
    });

    test('a single flat is the cheapest of its set', () {
      final r = FlatScorer.rank([flat('solo', rent: 50000)]);
      expect(r.flats.single.score.cost, 100);
      expect(r.flats.single.score.total, 100);
      expect(r.bestValueId, 'solo');
    });

    test('result list is immutable', () {
      final r = FlatScorer.rank([flat('a')]);
      expect(() => r.flats.add(r.flats.first), throwsUnsupportedError);
    });

    test('empty input', () {
      final r = FlatScorer.rank([]);
      expect(r.flats, isEmpty);
      expect(r.bestValueId, isNull);
    });
  });

  group('models', () {
    final full = FlatCandidate(
      id: 'f1',
      label: 'A-1203, Tower A',
      address: 'Baner, Pune',
      costInputs: CostInputs(
        baseRent: 40000,
        maintenance: 3000,
        brokerage: 40000,
        leaseMonths: 11,
        securityDeposit: 200000,
        annualYieldPct: 6.5,
        monthlyCommute: 2500,
      ),
      noiseDb: 58.5,
      latencyMs: 42,
      downlinkMbps: 75.5,
      facingDegrees: 95,
      checklist: {
        InspectionItem.waterPressure: CheckState.pass,
        InspectionItem.noSeepageOrDampness: CheckState.fail,
        InspectionItem.liftWorking: CheckState.unknown,
      },
      photoNotes: [
        PhotoNote(id: 'p1', note: 'Damp patch in bedroom', blobId: 'b1', takenAt: _t0),
        PhotoNote(id: 'p2', note: 'Meter reading', takenAt: _t0),
      ],
      notes: 'Landlord flexible on deposit',
      createdAt: _t0,
    );

    test('JSON round-trip survives jsonEncode', () {
      final back = FlatCandidate.fromJson(
          jsonDecode(jsonEncode(full.toJson())) as Map<String, dynamic>);
      expect(back.toJson(), full.toJson());
      expect(back.checklist[InspectionItem.noSeepageOrDampness], CheckState.fail);
      expect(back.photoNotes[0].blobId, 'b1');
      expect(back.photoNotes[1].blobId, isNull);
      expect(back.createdAt, _t0);
      expect(back.costInputs.annualYieldPct, 6.5);
    });

    test('every inspection item and check state survives a round-trip', () {
      for (final state in CheckState.values) {
        final c = flat('r', checklist: allAs(state));
        final back = FlatCandidate.fromJson(
            jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
        expect(back.checklist, allAs(state), reason: state.name);
      }
    });

    test('nullable readings round-trip as null; unknown checklist names are skipped', () {
      final j = flat('n').toJson()
        ..['checklist'] = {'teleporter': 'pass', 'geyserWorking': 'broken', 'exhaustFans': 'fail'};
      final back = FlatCandidate.fromJson(j);
      expect(back.noiseDb, isNull);
      expect(back.facingDegrees, isNull);
      expect(back.checklist, {InspectionItem.exhaustFans: CheckState.fail});
    });

    test('collections are immutable; missing checklist items are unknown', () {
      expect(() => full.checklist[InspectionItem.parkingAvailable] = CheckState.pass,
          throwsUnsupportedError);
      expect(() => full.photoNotes.add(full.photoNotes.first), throwsUnsupportedError);
      expect(full.stateOf(InspectionItem.parkingAvailable), CheckState.unknown);
    });

    test('createdAt defaults to now', () {
      final before = DateTime.now();
      final c = FlatCandidate(id: 'x', label: 'x', costInputs: CostInputs(baseRent: 1));
      expect(c.createdAt.isBefore(before), isFalse);
    });

    test('copyWith replaces only what is given', () {
      final c = full.copyWith(noiseDb: 45, notes: 'Re-measured at night');
      expect(c.noiseDb, 45);
      expect(c.notes, 'Re-measured at night');
      expect(c.latencyMs, full.latencyMs);
      expect(c.checklist, full.checklist);
      expect(c.createdAt, full.createdAt);
      expect(full.photoNotes.first.copyWith(note: 'x').blobId, 'b1');
      expect(full.costInputs.copyWith(baseRent: 1).brokerage, 40000);
    });

    test('ScoreWeights JSON round-trip and defaults', () {
      const w = ScoreWeights(noise: 5, cost: 50);
      final back = ScoreWeights.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, dynamic>);
      expect(back.toJson(), w.toJson());
      expect(ScoreWeights.fromJson({}).toJson(), const ScoreWeights().toJson());
    });
  });
}
