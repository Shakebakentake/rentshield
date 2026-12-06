// Cross-stage tenancy context: current lifecycle stage, the active lease locked by
// "Activate Lease", and the flat carried from Hunt into Sign.
import '../core/common/lease_terms.dart';
import '../core/rules/state_rule_engine.dart';
import 'feature_controller.dart';

/// Flat chosen in the Hunt comparison matrix ("Select & Move to Sign Stage").
class SignPrefill {
  const SignPrefill({
    required this.flatId,
    required this.label,
    required this.address,
    required this.rent,
    required this.deposit,
    this.maintenance = 0,
    this.brokerage = 0,
  });

  final String flatId;
  final String label;
  final String address;
  final double rent;
  final double deposit;
  final double maintenance;
  final double brokerage;

  Map<String, dynamic> toJson() => {
        'flatId': flatId,
        'label': label,
        'address': address,
        'rent': rent,
        'deposit': deposit,
        'maintenance': maintenance,
        'brokerage': brokerage,
      };

  factory SignPrefill.fromJson(Map<String, dynamic> j) => SignPrefill(
        flatId: j['flatId'] as String,
        label: j['label'] as String,
        address: j['address'] as String? ?? '',
        rent: (j['rent'] as num).toDouble(),
        deposit: (j['deposit'] as num).toDouble(),
        maintenance: (j['maintenance'] as num? ?? 0).toDouble(),
        brokerage: (j['brokerage'] as num? ?? 0).toDouble(),
      );
}

class TenancyController extends FeatureController {
  TenancyController(super.services);

  @override
  String get storageKey => 'tenancy';

  LifecycleStage stage = LifecycleStage.hunt;
  LeaseTerms? lease;
  SignPrefill? prefill;
  DateTime? handoverDate;

  /// State preset used before a lease exists (Hunt/Sign scanning).
  String stateCode = 'MH';
  String tenantName = '';

  StateRule get stateRule => services.rules.byCode(lease?.stateCode ?? stateCode);

  /// Stable key binding the per-lease Tenant Shield Pass.
  String? get leaseKey =>
      lease == null ? null : '${lease!.flatLabel}|${lease!.possessionDate.toIso8601String().substring(0, 10)}';

  double get stageProgress => (stage.index + 1) / LifecycleStage.values.length;

  Future<void> setStage(LifecycleStage s) async {
    stage = s;
    await commit();
  }

  Future<void> setStateCode(String code) async {
    stateCode = code;
    await commit();
  }

  Future<void> moveToSign(SignPrefill p) async {
    prefill = p;
    stage = LifecycleStage.sign;
    await commit();
  }

  /// Locks finalized terms into Stage 3 (Live).
  Future<void> activateLease(LeaseTerms terms) async {
    lease = terms;
    stateCode = terms.stateCode;
    tenantName = terms.tenantName;
    stage = LifecycleStage.live;
    await commit();
  }

  Future<void> updateLease(LeaseTerms terms) async {
    lease = terms;
    await commit();
  }

  Future<void> startExit({DateTime? handover}) async {
    handoverDate = handover ?? DateTime.now();
    stage = LifecycleStage.exit;
    await commit();
  }

  @override
  List<AppAlert> alerts(DateTime now) {
    final l = lease;
    if (l == null) return const [];
    final out = <AppAlert>[];
    final daysLeft = l.endDate.difference(now).inDays;
    if (daysLeft <= 60 && daysLeft >= 0) {
      out.add(AppAlert(
        id: 'lease_renewal',
        title: 'Lease ends in $daysLeft days',
        detail: 'Decide on renewal or give ${l.tenantNoticeDays}-day notice by '
            '${_d(l.endDate.subtract(Duration(days: l.tenantNoticeDays)))}.',
        severity: daysLeft <= l.tenantNoticeDays ? AlertSeverity.critical : AlertSeverity.warning,
        stage: LifecycleStage.exit,
        dueDate: l.endDate,
      ));
    }
    final reg = services.rules.registrationCheck(stateRule,
        leaseMonths: l.leaseMonths, executionDate: l.possessionDate, registered: l.registered, today: now);
    if (reg.required && !l.registered) {
      out.add(AppAlert(
        id: 'registration',
        title: reg.overdue ? 'Agreement registration overdue' : 'Register your agreement',
        detail: reg.message,
        severity: reg.overdue ? AlertSeverity.critical : AlertSeverity.warning,
        stage: LifecycleStage.sign,
        dueDate: reg.deadline,
      ));
    }
    return out;
  }

  static String _d(DateTime d) => '${d.day}/${d.month}/${d.year}';

  @override
  Map<String, dynamic> toJson() => {
        'stage': stage.name,
        'lease': lease?.toJson(),
        'prefill': prefill?.toJson(),
        'handoverDate': handoverDate?.toIso8601String(),
        'stateCode': stateCode,
        'tenantName': tenantName,
      };

  @override
  void restore(Map<String, dynamic> j) {
    stage = LifecycleStage.values.firstWhere((e) => e.name == j['stage'], orElse: () => LifecycleStage.hunt);
    lease = j['lease'] == null ? null : LeaseTerms.fromJson((j['lease'] as Map).cast<String, dynamic>());
    prefill = j['prefill'] == null ? null : SignPrefill.fromJson((j['prefill'] as Map).cast<String, dynamic>());
    handoverDate = j['handoverDate'] == null ? null : DateTime.parse(j['handoverDate'] as String);
    stateCode = j['stateCode'] as String? ?? 'MH';
    tenantName = j['tenantName'] as String? ?? '';
  }

  /// Demo Metro Tenancy: a Mumbai 2BHK leased from a resident landlord, possession
  /// 1 May 2026, rent Rs 52,000 (crosses the Rs 50,000 TDS threshold).
  @override
  Future<void> loadDemo() async {
    stateCode = 'MH';
    tenantName = 'Aarav Mehta';
    prefill = null;
    lease = LeaseTerms(
      flatLabel: 'B-1104, Tower B, Lodha Amara',
      propertyAddress: 'Lodha Amara, Kolshet Road, Thane West, Maharashtra 400607',
      tenantName: 'Aarav Mehta',
      landlordName: 'Suresh Kulkarni',
      landlordPan: 'ABCPK1234F',
      stateCode: 'MH',
      monthlyRent: 52000,
      securityDeposit: 156000,
      monthlyMaintenance: 3500,
      leaseMonths: 11,
      lockInMonths: 6,
      tenantNoticeDays: 30,
      landlordNoticeDays: 30,
      possessionDate: DateTime(2026, 5, 1),
      annualEscalationPct: 5,
      registered: true,
      landlordPhone: '919820012345',
    );
    stage = LifecycleStage.live;
    handoverDate = null;
    await commit();
  }

  @override
  Future<void> reset() async {
    stage = LifecycleStage.hunt;
    lease = null;
    prefill = null;
    handoverDate = null;
    stateCode = 'MH';
    tenantName = '';
    await commit();
  }
}
