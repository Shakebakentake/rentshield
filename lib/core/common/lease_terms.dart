// Finalized lease terms locked by the Sign stage "Activate Lease" CTA and consumed by
// Live (TDS/HRA, evidence) and Exit (deposit refund) engines. Pure Dart.

enum LandlordResidency { resident, nri }

class LeaseTerms {
  const LeaseTerms({
    required this.flatLabel,
    required this.propertyAddress,
    required this.tenantName,
    required this.landlordName,
    this.landlordPan,
    this.landlordResidency = LandlordResidency.resident,
    required this.stateCode,
    required this.monthlyRent,
    required this.securityDeposit,
    this.monthlyMaintenance = 0,
    this.leaseMonths = 11,
    this.lockInMonths = 0,
    this.tenantNoticeDays = 30,
    this.landlordNoticeDays = 30,
    required this.possessionDate,
    this.annualEscalationPct = 0,
    this.registered = false,
    this.landlordPhone,
  });

  /// e.g. "A-1203, Tower A".
  final String flatLabel;
  final String propertyAddress;
  final String tenantName;
  final String landlordName;
  final String? landlordPan;
  final LandlordResidency landlordResidency;

  /// Key into state_tenancy_rules.json (e.g. "MH", "KA", "GENERIC").
  final String stateCode;
  final double monthlyRent;
  final double securityDeposit;
  final double monthlyMaintenance;
  final int leaseMonths;
  final int lockInMonths;
  final int tenantNoticeDays;
  final int landlordNoticeDays;
  final DateTime possessionDate;
  final double annualEscalationPct;
  final bool registered;

  /// Digits only with country code, e.g. "919812345678" (used for wa.me links).
  final String? landlordPhone;

  DateTime get endDate => DateTime(
        possessionDate.year,
        possessionDate.month + leaseMonths,
        possessionDate.day,
      ).subtract(const Duration(days: 1));

  bool get isNri => landlordResidency == LandlordResidency.nri;

  LeaseTerms copyWith({
    String? flatLabel,
    String? propertyAddress,
    String? tenantName,
    String? landlordName,
    String? landlordPan,
    LandlordResidency? landlordResidency,
    String? stateCode,
    double? monthlyRent,
    double? securityDeposit,
    double? monthlyMaintenance,
    int? leaseMonths,
    int? lockInMonths,
    int? tenantNoticeDays,
    int? landlordNoticeDays,
    DateTime? possessionDate,
    double? annualEscalationPct,
    bool? registered,
    String? landlordPhone,
  }) =>
      LeaseTerms(
        flatLabel: flatLabel ?? this.flatLabel,
        propertyAddress: propertyAddress ?? this.propertyAddress,
        tenantName: tenantName ?? this.tenantName,
        landlordName: landlordName ?? this.landlordName,
        landlordPan: landlordPan ?? this.landlordPan,
        landlordResidency: landlordResidency ?? this.landlordResidency,
        stateCode: stateCode ?? this.stateCode,
        monthlyRent: monthlyRent ?? this.monthlyRent,
        securityDeposit: securityDeposit ?? this.securityDeposit,
        monthlyMaintenance: monthlyMaintenance ?? this.monthlyMaintenance,
        leaseMonths: leaseMonths ?? this.leaseMonths,
        lockInMonths: lockInMonths ?? this.lockInMonths,
        tenantNoticeDays: tenantNoticeDays ?? this.tenantNoticeDays,
        landlordNoticeDays: landlordNoticeDays ?? this.landlordNoticeDays,
        possessionDate: possessionDate ?? this.possessionDate,
        annualEscalationPct: annualEscalationPct ?? this.annualEscalationPct,
        registered: registered ?? this.registered,
        landlordPhone: landlordPhone ?? this.landlordPhone,
      );

  Map<String, dynamic> toJson() => {
        'flatLabel': flatLabel,
        'propertyAddress': propertyAddress,
        'tenantName': tenantName,
        'landlordName': landlordName,
        'landlordPan': landlordPan,
        'landlordResidency': landlordResidency.name,
        'stateCode': stateCode,
        'monthlyRent': monthlyRent,
        'securityDeposit': securityDeposit,
        'monthlyMaintenance': monthlyMaintenance,
        'leaseMonths': leaseMonths,
        'lockInMonths': lockInMonths,
        'tenantNoticeDays': tenantNoticeDays,
        'landlordNoticeDays': landlordNoticeDays,
        'possessionDate': possessionDate.toIso8601String(),
        'annualEscalationPct': annualEscalationPct,
        'registered': registered,
        'landlordPhone': landlordPhone,
      };

  factory LeaseTerms.fromJson(Map<String, dynamic> j) => LeaseTerms(
        flatLabel: j['flatLabel'] as String? ?? '',
        propertyAddress: j['propertyAddress'] as String? ?? '',
        tenantName: j['tenantName'] as String? ?? '',
        landlordName: j['landlordName'] as String? ?? '',
        landlordPan: j['landlordPan'] as String?,
        landlordResidency: LandlordResidency.values.firstWhere(
          (e) => e.name == j['landlordResidency'],
          orElse: () => LandlordResidency.resident,
        ),
        stateCode: j['stateCode'] as String? ?? 'GENERIC',
        monthlyRent: (j['monthlyRent'] as num? ?? 0).toDouble(),
        securityDeposit: (j['securityDeposit'] as num? ?? 0).toDouble(),
        monthlyMaintenance: (j['monthlyMaintenance'] as num? ?? 0).toDouble(),
        leaseMonths: j['leaseMonths'] as int? ?? 11,
        lockInMonths: j['lockInMonths'] as int? ?? 0,
        tenantNoticeDays: j['tenantNoticeDays'] as int? ?? 30,
        landlordNoticeDays: j['landlordNoticeDays'] as int? ?? 30,
        possessionDate: DateTime.parse(j['possessionDate'] as String),
        annualEscalationPct: (j['annualEscalationPct'] as num? ?? 0).toDouble(),
        registered: j['registered'] as bool? ?? false,
        landlordPhone: j['landlordPhone'] as String?,
      );
}
