// State-aware tenancy rules loaded from assets/data/state_tenancy_rules.json.
// Pure Dart: callers pass the JSON string (rootBundle in app, File in tests).
import 'dart:convert';

enum RegistrationRuleKind { always, withinDays, above11Months, none }

class StateRule {
  const StateRule({
    required this.code,
    required this.name,
    required this.framework,
    required this.frameworkShort,
    required this.mtaAdopted,
    required this.depositCapMonths,
    required this.registrationMandatory,
    required this.registrationRule,
    required this.registrationDeadlineDays,
    required this.registrationSection,
    required this.registrationAuthority,
    required this.registrationConsequence,
    required this.rentRevisionNoticeDays,
    required this.depositRefundDays,
    required this.depositRefundText,
    required this.entryNoticeHours,
    required this.essentialServicesProtected,
    required this.essentialServicesText,
    required this.disputeForum,
    required this.demandCitation,
    required this.notes,
  });

  final String code;
  final String name;
  final String framework;
  final String frameworkShort;
  final bool mtaAdopted;

  /// null = no statutory cap.
  final double? depositCapMonths;
  final bool registrationMandatory;
  final RegistrationRuleKind registrationRule;

  /// Days after execution by which registration/intimation is due (0 = at execution).
  final int? registrationDeadlineDays;
  final String registrationSection;
  final String registrationAuthority;
  final String registrationConsequence;
  final int? rentRevisionNoticeDays;

  /// Days after vacant possession for deposit refund (0 = on handover, null = not statutory).
  final int? depositRefundDays;
  final String depositRefundText;
  final int? entryNoticeHours;
  final bool essentialServicesProtected;
  final String essentialServicesText;
  final String disputeForum;
  final String demandCitation;
  final List<String> notes;

  bool get isIndia => code != 'GENERIC';

  factory StateRule.fromJson(Map<String, dynamic> j) {
    final reg = (j['registration'] as Map?)?.cast<String, dynamic>() ?? const {};
    final refund = (j['depositRefund'] as Map?)?.cast<String, dynamic>() ?? const {};
    return StateRule(
      code: j['code'] as String,
      name: j['name'] as String,
      framework: j['framework'] as String? ?? '',
      frameworkShort: j['frameworkShort'] as String? ?? '',
      mtaAdopted: j['mtaAdopted'] as bool? ?? false,
      depositCapMonths: (j['depositCapMonths'] as num?)?.toDouble(),
      registrationMandatory: reg['mandatory'] as bool? ?? false,
      registrationRule: RegistrationRuleKind.values.firstWhere(
        (e) => e.name == reg['rule'],
        orElse: () => RegistrationRuleKind.none,
      ),
      registrationDeadlineDays: reg['deadlineDays'] as int?,
      registrationSection: reg['section'] as String? ?? '',
      registrationAuthority: reg['authority'] as String? ?? '',
      registrationConsequence: reg['consequence'] as String? ?? '',
      rentRevisionNoticeDays: j['rentRevisionNoticeDays'] as int?,
      depositRefundDays: refund['days'] as int?,
      depositRefundText: refund['text'] as String? ?? '',
      entryNoticeHours: j['entryNoticeHours'] as int?,
      essentialServicesProtected: j['essentialServicesProtected'] as bool? ?? false,
      essentialServicesText: j['essentialServicesText'] as String? ?? '',
      disputeForum: j['disputeForum'] as String? ?? '',
      demandCitation: j['demandCitation'] as String? ?? 'the tenancy agreement',
      notes: [for (final n in (j['notes'] as List? ?? const [])) n as String],
    );
  }
}

class DepositCheck {
  const DepositCheck({
    required this.capMonths,
    required this.maxAllowed,
    required this.excess,
    required this.depositMonths,
    required this.message,
  });
  final double? capMonths;
  final double? maxAllowed;
  final double excess;
  final double depositMonths;
  final String message;
  bool get compliant => excess <= 0;
}

class RegistrationCheck {
  const RegistrationCheck({
    required this.required,
    required this.deadline,
    required this.overdue,
    required this.message,
  });
  final bool required;
  final DateTime? deadline;
  final bool overdue;
  final String message;
}

class StateRuleEngine {
  StateRuleEngine(this.rules, {this.version = ''});

  final List<StateRule> rules;
  final String version;

  factory StateRuleEngine.fromJsonString(String source) {
    final j = jsonDecode(source) as Map<String, dynamic>;
    return StateRuleEngine(
      [for (final s in j['states'] as List) StateRule.fromJson((s as Map).cast<String, dynamic>())],
      version: j['version'] as String? ?? '',
    );
  }

  /// Falls back to the GENERIC preset (or the first rule) for unknown codes.
  StateRule byCode(String code) =>
      rules.where((r) => r.code == code).firstOrNull ??
      rules.where((r) => r.code == 'GENERIC').firstOrNull ??
      rules.first;

  DepositCheck depositCheck(StateRule rule, {required double monthlyRent, required double deposit}) {
    final months = monthlyRent <= 0 ? 0.0 : deposit / monthlyRent;
    final cap = rule.depositCapMonths;
    if (cap == null) {
      return DepositCheck(
        capMonths: null,
        maxAllowed: null,
        excess: 0,
        depositMonths: months,
        message: '${rule.name}: no statutory deposit cap. Your deposit is '
            '${months.toStringAsFixed(1)} months of rent.',
      );
    }
    final max = cap * monthlyRent;
    final excess = deposit - max;
    return DepositCheck(
      capMonths: cap,
      maxAllowed: max,
      excess: excess > 0 ? excess : 0,
      depositMonths: months,
      message: excess > 0
          ? '${rule.frameworkShort} caps residential deposit at ${_n(cap)} months. '
              'You are being asked ${months.toStringAsFixed(1)} months - '
              '${excess.round()} above the cap.'
          : 'Deposit of ${months.toStringAsFixed(1)} months is within the '
              '${_n(cap)}-month cap (${rule.frameworkShort}).',
    );
  }

  RegistrationCheck registrationCheck(
    StateRule rule, {
    required int leaseMonths,
    required DateTime executionDate,
    required bool registered,
    DateTime? today,
  }) {
    final now = today ?? DateTime.now();
    final required = switch (rule.registrationRule) {
      RegistrationRuleKind.always || RegistrationRuleKind.withinDays => true,
      RegistrationRuleKind.above11Months => leaseMonths > 11,
      RegistrationRuleKind.none => false,
    };
    if (!required) {
      return RegistrationCheck(
        required: false,
        deadline: null,
        overdue: false,
        message: rule.registrationRule == RegistrationRuleKind.above11Months
            ? 'Registration optional for $leaseMonths-month lease (${rule.registrationSection}). '
                'Notarised agreement on correct stamp paper is still recommended.'
            : rule.registrationConsequence,
      );
    }
    final deadline = executionDate.add(Duration(days: rule.registrationDeadlineDays ?? 0));
    final overdue = !registered && now.isAfter(deadline);
    final when = (rule.registrationDeadlineDays ?? 0) == 0
        ? 'at execution'
        : 'within ${rule.registrationDeadlineDays} days of execution';
    return RegistrationCheck(
      required: true,
      deadline: deadline,
      overdue: overdue,
      message: registered
          ? 'Registered as required by ${rule.registrationSection}.'
          : 'Registration REQUIRED $when (${rule.registrationSection}, ${rule.registrationAuthority}). '
              '${rule.registrationConsequence}',
    );
  }

  static String _n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}
