// Hunt stage: true effective monthly cost of a flat and a 0-100 score built from
// noise, network, sunlight, a 12-point physical inspection and cost efficiency.
// Pure Dart - no Flutter, no dart:io.
//
// Rounding: every amount and sub-score is kept at full double precision. Only
// [FlatScore.total] is rounded (to the nearest int) and flag text formats money
// with [inr] (nearest rupee). UIs should round for display the same way.
import 'dart:math' as math;

import '../common/pdf_kit.dart' show inr;

// ---------------------------------------------------------------------------
// True monthly cost
// ---------------------------------------------------------------------------

/// Everything a flat costs, as quoted by the landlord/broker plus your commute.
class CostInputs {
  /// Throws [ArgumentError] if [leaseMonths] is not positive (brokerage is
  /// amortised over it).
  CostInputs({
    required this.baseRent,
    this.maintenance = 0,
    this.brokerage = 0,
    this.leaseMonths = 11,
    this.securityDeposit = 0,
    this.annualYieldPct = 7,
    this.monthlyCommute = 0,
  }) {
    if (leaseMonths <= 0) {
      throw ArgumentError.value(leaseMonths, 'leaseMonths', 'must be > 0');
    }
  }

  /// Monthly rent in rupees.
  final double baseRent;

  /// Monthly society maintenance in rupees.
  final double maintenance;

  /// One-time brokerage in rupees.
  final double brokerage;

  /// Lease length the brokerage is spread over.
  final int leaseMonths;

  /// Refundable security deposit in rupees.
  final double securityDeposit;

  /// What the deposit would have earned elsewhere (e.g. an FD), % per year.
  final double annualYieldPct;

  /// Monthly commute cost in rupees (see [CommuteEstimate.monthly]).
  final double monthlyCommute;

  CostInputs copyWith({
    double? baseRent,
    double? maintenance,
    double? brokerage,
    int? leaseMonths,
    double? securityDeposit,
    double? annualYieldPct,
    double? monthlyCommute,
  }) =>
      CostInputs(
        baseRent: baseRent ?? this.baseRent,
        maintenance: maintenance ?? this.maintenance,
        brokerage: brokerage ?? this.brokerage,
        leaseMonths: leaseMonths ?? this.leaseMonths,
        securityDeposit: securityDeposit ?? this.securityDeposit,
        annualYieldPct: annualYieldPct ?? this.annualYieldPct,
        monthlyCommute: monthlyCommute ?? this.monthlyCommute,
      );

  Map<String, dynamic> toJson() => {
        'baseRent': baseRent,
        'maintenance': maintenance,
        'brokerage': brokerage,
        'leaseMonths': leaseMonths,
        'securityDeposit': securityDeposit,
        'annualYieldPct': annualYieldPct,
        'monthlyCommute': monthlyCommute,
      };

  /// Throws [ArgumentError] if the stored `leaseMonths` is not positive.
  factory CostInputs.fromJson(Map<String, dynamic> j) => CostInputs(
        baseRent: (j['baseRent'] as num? ?? 0).toDouble(),
        maintenance: (j['maintenance'] as num? ?? 0).toDouble(),
        brokerage: (j['brokerage'] as num? ?? 0).toDouble(),
        leaseMonths: j['leaseMonths'] as int? ?? 11,
        securityDeposit: (j['securityDeposit'] as num? ?? 0).toDouble(),
        annualYieldPct: (j['annualYieldPct'] as num? ?? 7).toDouble(),
        monthlyCommute: (j['monthlyCommute'] as num? ?? 0).toDouble(),
      );
}

/// Commute cost helper.
abstract final class CommuteEstimate {
  /// Round-trip cost per month: `oneWayKm * 2 * workDaysPerMonth * costPerKm`.
  static double monthly({
    required double oneWayKm,
    int workDaysPerMonth = 22,
    required double costPerKm,
  }) =>
      oneWayKm * 2 * workDaysPerMonth * costPerKm;
}

/// Monthly cost breakdown, unrounded rupees.
class TrueMonthlyCost {
  const TrueMonthlyCost({
    required this.rent,
    required this.maintenance,
    required this.brokerageAmortized,
    required this.depositOpportunityCost,
    required this.commute,
    required this.upfrontCash,
  });

  /// Breaks [inputs] down into what the flat really costs per month.
  factory TrueMonthlyCost.of(CostInputs inputs) => TrueMonthlyCost(
        rent: inputs.baseRent,
        maintenance: inputs.maintenance,
        brokerageAmortized: inputs.brokerage / inputs.leaseMonths,
        depositOpportunityCost:
            inputs.securityDeposit * inputs.annualYieldPct / 100 / 12,
        commute: inputs.monthlyCommute,
        upfrontCash:
            inputs.securityDeposit + inputs.brokerage + inputs.baseRent,
      );

  final double rent;
  final double maintenance;

  /// Brokerage spread evenly over the lease.
  final double brokerageAmortized;

  /// Interest the locked-up deposit would have earned per month.
  final double depositOpportunityCost;
  final double commute;

  /// Cash needed on move-in day: deposit + brokerage + first month's rent.
  final double upfrontCash;

  /// Sum of every monthly component.
  double get total =>
      rent + maintenance + brokerageAmortized + depositOpportunityCost + commute;
}

// ---------------------------------------------------------------------------
// Sub-score vocabularies
// ---------------------------------------------------------------------------

/// Ambient-noise band: quiet (< 50 dB), moderate (50-65 dB), loud (> 65 dB).
enum NoiseVerdict {
  quiet('Quiet'),
  moderate('Moderate'),
  loud('Loud');

  const NoiseVerdict(this.label);
  final String label;

  static NoiseVerdict of(double db) => db < 50
      ? quiet
      : db <= 65
          ? moderate
          : loud;
}

/// Network band from the network sub-score: excellent (>= 80), good (>= 60),
/// fair (>= 40), poor (< 40).
enum NetworkVerdict {
  excellent('Excellent'),
  good('Good'),
  fair('Fair'),
  poor('Poor');

  const NetworkVerdict(this.label);
  final String label;

  static NetworkVerdict of(double score) => score >= 80
      ? excellent
      : score >= 60
          ? good
          : score >= 40
              ? fair
              : poor;
}

/// Eight compass sectors, clockwise from north.
enum Direction8 {
  n('North'),
  ne('North-East'),
  e('East'),
  se('South-East'),
  s('South'),
  sw('South-West'),
  w('West'),
  nw('North-West');

  const Direction8(this.label);
  final String label;

  /// Compass bearing (0 = N, 90 = E; any value, wrapped to 0-360) to its 45-degree
  /// sector. Sectors are half-open: N is [337.5, 22.5), so exactly 22.5 is NE.
  static Direction8 fromDegrees(double degrees) {
    final d = degrees % 360; // Dart % is non-negative for a positive divisor.
    return values[((d + 22.5) ~/ 45) % 8];
  }

  /// Reflection across the east-west axis (N<->S, NE<->SE, NW<->SW).
  Direction8 get mirrored => values[(4 - index) % 8];
}

/// The 12-point physical inspection. [weight] is relative importance.
enum InspectionItem {
  waterPressure('Water pressure', 3),
  noSeepageOrDampness('Seepage/dampness', 3),
  geyserWorking('Geyser', 1),
  exhaustFans('Exhaust fans', 1),
  liftWorking('Lift', 2),
  powerBackup('Power backup', 2),
  mobileSignal('Mobile signal', 1),
  guestPolicyFriendly('Guest policy', 1),
  doorWindowLocks('Door/window locks', 3),
  electricalSafety('Electrical safety', 3),
  noPestSigns('Pest signs', 2),
  parkingAvailable('Parking', 1);

  const InspectionItem(this.label, this.weight);
  final String label;
  final int weight;
}

/// Result of one inspection item. [unknown] earns half credit.
enum CheckState { pass, fail, unknown }

// ---------------------------------------------------------------------------
// Models
// ---------------------------------------------------------------------------

/// A photo taken during a visit. [blobId] points at the image in the evidence store.
class PhotoNote {
  const PhotoNote({
    required this.id,
    required this.note,
    this.blobId,
    required this.takenAt,
  });

  final String id;
  final String note;
  final String? blobId;
  final DateTime takenAt;

  PhotoNote copyWith({String? id, String? note, String? blobId, DateTime? takenAt}) =>
      PhotoNote(
        id: id ?? this.id,
        note: note ?? this.note,
        blobId: blobId ?? this.blobId,
        takenAt: takenAt ?? this.takenAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'note': note,
        'blobId': blobId,
        'takenAt': takenAt.toIso8601String(),
      };

  factory PhotoNote.fromJson(Map<String, dynamic> j) => PhotoNote(
        id: j['id'] as String? ?? '',
        note: j['note'] as String? ?? '',
        blobId: j['blobId'] as String?,
        takenAt: DateTime.parse(j['takenAt'] as String),
      );
}

/// A flat being considered, with whatever was measured on the visit.
/// Null (or NaN/infinite) readings mean "not measured" and drop out of the score.
class FlatCandidate {
  /// [createdAt] defaults to now. [checklist] items left out count as
  /// [CheckState.unknown].
  FlatCandidate({
    required this.id,
    required this.label,
    this.address = '',
    required this.costInputs,
    this.noiseDb,
    this.latencyMs,
    this.downlinkMbps,
    this.facingDegrees,
    Map<InspectionItem, CheckState> checklist = const {},
    List<PhotoNote> photoNotes = const [],
    this.notes = '',
    DateTime? createdAt,
  })  : checklist = Map.unmodifiable(checklist),
        photoNotes = List.unmodifiable(photoNotes),
        createdAt = createdAt ?? DateTime.now();

  final String id;
  final String label;
  final String address;
  final CostInputs costInputs;

  /// Ambient noise in dB (A-weighted from the phone mic).
  final double? noiseDb;
  final double? latencyMs;
  final double? downlinkMbps;

  /// Compass bearing the main balcony/window faces (0 = N, 90 = E).
  final double? facingDegrees;
  final Map<InspectionItem, CheckState> checklist;
  final List<PhotoNote> photoNotes;
  final String notes;
  final DateTime createdAt;

  /// State of [item], [CheckState.unknown] if never checked.
  CheckState stateOf(InspectionItem item) => checklist[item] ?? CheckState.unknown;

  /// Nullable fields keep their current value when passed null.
  FlatCandidate copyWith({
    String? id,
    String? label,
    String? address,
    CostInputs? costInputs,
    double? noiseDb,
    double? latencyMs,
    double? downlinkMbps,
    double? facingDegrees,
    Map<InspectionItem, CheckState>? checklist,
    List<PhotoNote>? photoNotes,
    String? notes,
    DateTime? createdAt,
  }) =>
      FlatCandidate(
        id: id ?? this.id,
        label: label ?? this.label,
        address: address ?? this.address,
        costInputs: costInputs ?? this.costInputs,
        noiseDb: noiseDb ?? this.noiseDb,
        latencyMs: latencyMs ?? this.latencyMs,
        downlinkMbps: downlinkMbps ?? this.downlinkMbps,
        facingDegrees: facingDegrees ?? this.facingDegrees,
        checklist: checklist ?? this.checklist,
        photoNotes: photoNotes ?? this.photoNotes,
        notes: notes ?? this.notes,
        createdAt: createdAt ?? this.createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'address': address,
        'costInputs': costInputs.toJson(),
        'noiseDb': noiseDb,
        'latencyMs': latencyMs,
        'downlinkMbps': downlinkMbps,
        'facingDegrees': facingDegrees,
        'checklist': {for (final e in checklist.entries) e.key.name: e.value.name},
        'photoNotes': [for (final p in photoNotes) p.toJson()],
        'notes': notes,
        'createdAt': createdAt.toIso8601String(),
      };

  /// Unrecognised checklist item/state names are skipped.
  factory FlatCandidate.fromJson(Map<String, dynamic> j) {
    final items = InspectionItem.values.asNameMap();
    final states = CheckState.values.asNameMap();
    final rawChecklist = (j['checklist'] as Map?) ?? const {};
    return FlatCandidate(
      id: j['id'] as String? ?? '',
      label: j['label'] as String? ?? '',
      address: j['address'] as String? ?? '',
      costInputs: CostInputs.fromJson(
          Map<String, dynamic>.from(j['costInputs'] as Map? ?? const {})),
      noiseDb: (j['noiseDb'] as num?)?.toDouble(),
      latencyMs: (j['latencyMs'] as num?)?.toDouble(),
      downlinkMbps: (j['downlinkMbps'] as num?)?.toDouble(),
      facingDegrees: (j['facingDegrees'] as num?)?.toDouble(),
      checklist: {
        for (final e in rawChecklist.entries)
          if (items[e.key] != null && states[e.value] != null)
            items[e.key]!: states[e.value]!,
      },
      photoNotes: [
        for (final p in (j['photoNotes'] as List? ?? const []))
          PhotoNote.fromJson(Map<String, dynamic>.from(p as Map)),
      ],
      notes: j['notes'] as String? ?? '',
      createdAt: DateTime.parse(j['createdAt'] as String),
    );
  }
}

/// Relative importance of each sub-score. Only ratios matter: weights of the
/// sub-scores that have data are renormalised to sum to 1 at scoring time.
class ScoreWeights {
  const ScoreWeights({
    this.noise = 15,
    this.network = 10,
    this.sunlight = 10,
    this.inspection = 35,
    this.cost = 30,
  }) : assert(noise >= 0 &&
            network >= 0 &&
            sunlight >= 0 &&
            inspection >= 0 &&
            cost >= 0);

  final double noise;
  final double network;
  final double sunlight;
  final double inspection;
  final double cost;

  Map<String, dynamic> toJson() => {
        'noise': noise,
        'network': network,
        'sunlight': sunlight,
        'inspection': inspection,
        'cost': cost,
      };

  factory ScoreWeights.fromJson(Map<String, dynamic> j) => ScoreWeights(
        noise: (j['noise'] as num? ?? 15).toDouble(),
        network: (j['network'] as num? ?? 10).toDouble(),
        sunlight: (j['sunlight'] as num? ?? 10).toDouble(),
        inspection: (j['inspection'] as num? ?? 35).toDouble(),
        cost: (j['cost'] as num? ?? 30).toDouble(),
      );
}

/// Score of one flat. Sub-scores are 0-100, null when there was no data.
class FlatScore {
  const FlatScore({
    required this.total,
    required this.noise,
    required this.network,
    required this.sunlight,
    required this.inspection,
    required this.cost,
    required this.trueCost,
    required this.noiseVerdict,
    required this.networkVerdict,
    required this.facing,
    required this.sunlightReason,
    required this.failedItems,
    required this.flags,
  });

  /// Weighted average of the available sub-scores, rounded; 0 when none are available.
  final int total;
  final double? noise;
  final double? network;
  final double? sunlight;
  final double? inspection;
  final double? cost;
  final TrueMonthlyCost trueCost;
  final NoiseVerdict? noiseVerdict;
  final NetworkVerdict? networkVerdict;

  /// Actual facing of the flat (not hemisphere-mirrored).
  final Direction8? facing;

  /// Plain-English sunlight explanation for [facing].
  final String? sunlightReason;
  final List<InspectionItem> failedItems;

  /// Human-readable warnings, e.g. "Loud street noise (72 dB)".
  final List<String> flags;
}

/// One row of the comparison matrix.
class RankedFlat {
  const RankedFlat({required this.candidate, required this.score});
  final FlatCandidate candidate;
  final FlatScore score;
}

/// Output of [FlatScorer.rank].
class FlatRanking {
  const FlatRanking({required this.flats, required this.bestValueId});

  /// Sorted by true monthly cost, cheapest first.
  final List<RankedFlat> flats;

  /// Id of the flat with the highest total score (cheaper wins ties); null if empty.
  final String? bestValueId;
}

// ---------------------------------------------------------------------------
// Scoring
// ---------------------------------------------------------------------------

/// Pure scoring functions for the Hunt stage.
abstract final class FlatScorer {
  /// Northern-hemisphere (India) preference: score and reason per facing.
  /// Reasons avoid compass words so they stay correct when mirrored.
  /// Limitation: one table for all of India; ignores latitude, floor height and
  /// shading by neighbouring towers. Use a solar-path model if users ask why.
  static const Map<Direction8, (int, String)> sunPreference = {
    Direction8.e: (100, 'Gentle morning sun; rooms stay cool in the afternoon'),
    Direction8.ne: (95, 'Soft morning light with very little heat gain'),
    Direction8.se: (85, 'Bright morning sun with some midday warmth'),
    Direction8.n: (80, 'Steady indirect daylight all day with no direct heat'),
    Direction8.nw: (65, 'Mild light most of the day; some late-afternoon sun'),
    Direction8.s: (60, 'Strong sun for most of the day; warm in summer'),
    Direction8.sw: (45, 'Hot afternoon sun; rooms heat up by evening'),
    Direction8.w: (40, 'Harsh afternoon heat; rooms stay hot into the night'),
  };

  /// 100 at <= 40 dB, 0 at >= 75 dB, linear between.
  /// Limitation: one spot reading; a 7 am vs 7 pm visit can differ by 15 dB.
  /// Average several readings into [FlatCandidate.noiseDb] if that matters.
  static double noiseScore(double db) => _ramp(db, best: 40, worst: 75);

  /// Average of the available parts; null if both are missing.
  /// Latency: 100 at <= 30 ms, 0 at >= 300 ms, linear.
  /// Downlink: 100 at >= 100 Mbps, 0 at <= 2 Mbps, linear in log(Mbps) because
  /// each doubling of speed feels about equally better (10 Mbps scores ~41).
  static double? networkScore({double? latencyMs, double? downlinkMbps}) {
    final parts = [
      if (latencyMs != null) _ramp(latencyMs, best: 30, worst: 300),
      if (downlinkMbps != null)
        downlinkMbps <= 0
            ? 0.0
            : _ramp(math.log(downlinkMbps), best: math.log(100), worst: math.log(2)),
    ];
    return parts.isEmpty ? null : parts.reduce((a, b) => a + b) / parts.length;
  }

  /// Sunlight score for a facing; [southernHemisphere] swaps N and S preferences.
  static double sunlightScore(double facingDegrees, {bool southernHemisphere = false}) =>
      _sun(Direction8.fromDegrees(facingDegrees), southernHemisphere).$1.toDouble();

  /// Weighted credit %: pass = full, unknown (or missing) = half, fail = none.
  /// Null when nothing on the checklist has been marked pass or fail yet.
  static double? inspectionScore(Map<InspectionItem, CheckState> checklist) {
    if (!checklist.values.any((s) => s != CheckState.unknown)) return null;
    var earned = 0.0, possible = 0;
    for (final item in InspectionItem.values) {
      possible += item.weight;
      earned += item.weight *
          switch (checklist[item] ?? CheckState.unknown) {
            CheckState.pass => 1.0,
            CheckState.unknown => 0.5,
            CheckState.fail => 0.0,
          };
    }
    return earned / possible * 100;
  }

  /// 100 at <= 80% of [budget], 0 at >= 130%, linear between.
  /// Throws [ArgumentError] if [budget] is not positive.
  static double budgetCostScore(double monthlyTotal, double budget) {
    if (budget <= 0) throw ArgumentError.value(budget, 'budget', 'must be > 0');
    return _ramp(monthlyTotal, best: 0.8 * budget, worst: 1.3 * budget);
  }

  /// Scores one flat. Without a [budget] there is nothing to compare cost
  /// against, so the cost sub-score is null (use [rank] for relative cost).
  /// Throws [ArgumentError] if [budget] is not positive.
  static FlatScore score(
    FlatCandidate candidate, {
    double? budget,
    ScoreWeights weights = const ScoreWeights(),
    bool southernHemisphere = false,
  }) =>
      _score(candidate, TrueMonthlyCost.of(candidate.costInputs),
          budget: budget, weights: weights, southern: southernHemisphere);

  /// Scores every flat and orders them cheapest-first by true monthly cost.
  /// With a [budget] cost is scored against it; otherwise relative to the set
  /// (cheapest 100, most expensive 40, linear; 100 for all if totals are equal).
  /// Limitation: min-max scaling, so a Rs. 1 spread still swings cost 100 -> 40;
  /// pass a [budget] when the set's prices are close together.
  /// Throws [ArgumentError] if [budget] is not positive.
  static FlatRanking rank(
    List<FlatCandidate> candidates, {
    double? budget,
    ScoreWeights weights = const ScoreWeights(),
    bool southernHemisphere = false,
  }) {
    final costs = [for (final c in candidates) TrueMonthlyCost.of(c.costInputs)];
    final order = List.generate(candidates.length, (i) => i)
      ..sort((a, b) {
        final byCost = costs[a].total.compareTo(costs[b].total);
        return byCost != 0 ? byCost : a.compareTo(b);
      });
    final totals = costs.map((c) => c.total);
    final lo = totals.fold(double.infinity, math.min);
    final hi = totals.fold(double.negativeInfinity, math.max);

    final flats = [
      for (final i in order)
        RankedFlat(
          candidate: candidates[i],
          score: _score(
            candidates[i],
            costs[i],
            budget: budget,
            weights: weights,
            southern: southernHemisphere,
            relativeCost: hi == lo ? 100 : 40 + 0.6 * _ramp(costs[i].total, best: lo, worst: hi),
          ),
        ),
    ];

    RankedFlat? best;
    for (final f in flats) {
      if (best == null || f.score.total > best.score.total) best = f;
    }
    return FlatRanking(flats: List.unmodifiable(flats), bestValueId: best?.candidate.id);
  }

  static FlatScore _score(
    FlatCandidate c,
    TrueMonthlyCost cost, {
    required double? budget,
    required ScoreWeights weights,
    required bool southern,
    double? relativeCost,
  }) {
    // NaN/Infinity (silent mic, uncalibrated compass) would crash rounding or
    // sector lookup, so such readings count as not measured.
    double? finite(double? v) => v != null && v.isFinite ? v : null;
    final noiseDb = finite(c.noiseDb);
    final latencyMs = finite(c.latencyMs);
    final downlinkMbps = finite(c.downlinkMbps);
    final facingDegrees = finite(c.facingDegrees);
    final noise = noiseDb == null ? null : noiseScore(noiseDb);
    final network = networkScore(latencyMs: latencyMs, downlinkMbps: downlinkMbps);
    final facing = facingDegrees == null ? null : Direction8.fromDegrees(facingDegrees);
    final sun = facing == null ? null : _sun(facing, southern);
    final inspection = inspectionScore(c.checklist);
    final costScore = budget != null ? budgetCostScore(cost.total, budget) : relativeCost;

    final weighted = [
      (noise, weights.noise),
      (network, weights.network),
      (sun?.$1.toDouble(), weights.sunlight),
      (inspection, weights.inspection),
      (costScore, weights.cost),
    ].where((p) => p.$1 != null);
    final weightSum = weighted.fold(0.0, (s, p) => s + p.$2);
    final total = weightSum <= 0
        ? 0
        : (weighted.fold(0.0, (s, p) => s + p.$1! * p.$2) / weightSum).round().clamp(0, 100);

    final failed = [
      for (final item in InspectionItem.values)
        if (c.checklist[item] == CheckState.fail) item,
    ];
    final noiseVerdict = noiseDb == null ? null : NoiseVerdict.of(noiseDb);
    final networkVerdict = network == null ? null : NetworkVerdict.of(network);
    // Whole rupees, so a few paise over never reads "Over budget by Rs. 0".
    final overBudget = budget == null ? 0 : (cost.total - budget).round();

    final flags = [
      if (noiseVerdict == NoiseVerdict.loud) 'Loud street noise (${noiseDb!.round()} dB)',
      if (networkVerdict == NetworkVerdict.poor)
        'Poor network (${[
          if (latencyMs != null) '${latencyMs.round()} ms latency',
          if (downlinkMbps != null) '${downlinkMbps.toStringAsFixed(1)} Mbps',
        ].join(', ')})',
      if (sun != null && sun.$1 < 50) '${facing!.label}-facing: ${sun.$2}',
      for (final item in failed) 'Failed: ${item.label.toLowerCase()}',
      if (overBudget > 0) 'Over budget by ${inr(overBudget)}/month',
    ];

    return FlatScore(
      total: total,
      noise: noise,
      network: network,
      sunlight: sun?.$1.toDouble(),
      inspection: inspection,
      cost: costScore,
      trueCost: cost,
      noiseVerdict: noiseVerdict,
      networkVerdict: networkVerdict,
      facing: facing,
      sunlightReason: sun?.$2,
      failedItems: List.unmodifiable(failed),
      flags: List.unmodifiable(flags),
    );
  }

  static (int, String) _sun(Direction8 facing, bool southern) =>
      sunPreference[southern ? facing.mirrored : facing]!;

  /// 100 at [best], 0 at [worst], linear between and clamped outside; works for
  /// either direction (best < worst or best > worst).
  static double _ramp(double x, {required double best, required double worst}) =>
      ((x - worst) / (best - worst)).clamp(0.0, 1.0) * 100;
}
