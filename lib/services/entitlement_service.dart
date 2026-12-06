// Monetization boundary. All feature gating goes through [EntitlementService.can].
// Purchases are stubbed behind [PurchaseGateway]: Google Play Billing on Android/iOS,
// Razorpay/Stripe checkout on Web. Nothing is charged until a real gateway is wired in.
import 'package:flutter/foundation.dart';

import '../data/local_store.dart';

enum Plan { free, tenantShieldPass, annualTaxShield }

enum Feature {
  unlimitedFlatCompare,
  kycPackPdf,
  amendmentKit,
  day1ReportPdf,
  exitDemandKit,
  flatmateSettlementPdf,
  hraReceiptPack,
  tdsFilingAssistant,
}

class PlanInfo {
  const PlanInfo(this.plan, this.title, this.price, this.blurb, this.features);
  final Plan plan;
  final String title;
  final String price;
  final String blurb;
  final Set<Feature> features;
}

const kPlans = [
  PlanInfo(Plan.free, 'Free', '₹0', 'All safety checks, calculators, scanners and logs on-screen.', {}),
  PlanInfo(Plan.tenantShieldPass, 'Tenant Shield Pass', '₹499 / lease',
      'Every PDF export & negotiation kit for one lease: KYC pack, amendments, Day-1 report, exit demand, flatmate settlement.', {
    Feature.unlimitedFlatCompare,
    Feature.kycPackPdf,
    Feature.amendmentKit,
    Feature.day1ReportPdf,
    Feature.exitDemandKit,
    Feature.flatmateSettlementPdf,
  }),
  PlanInfo(Plan.annualTaxShield, 'Annual Tax Shield', '₹299 / year',
      'HRA receipt packs and the Rent-TDS Form 141 / Form 132 filing assistant.', {
    Feature.hraReceiptPack,
    Feature.tdsFilingAssistant,
  }),
];

/// Free tier limit for the comparison matrix.
const kFreeFlatLimit = 3;

class PurchaseResult {
  const PurchaseResult(this.success, this.message);
  final bool success;
  final String message;
}

abstract class PurchaseGateway {
  String get name;
  Future<PurchaseResult> buy(Plan plan, {String? leaseKey});
  Future<Set<Plan>> restore();
}

/// Stub for Google Play Billing / StoreKit (add `in_app_purchase` and product IDs to enable).
class PlayBillingGateway implements PurchaseGateway {
  @override
  String get name => 'Google Play Billing';
  @override
  Future<PurchaseResult> buy(Plan plan, {String? leaseKey}) async =>
      const PurchaseResult(false, 'Store billing is not configured in this build. Use the developer unlock in Settings.');
  @override
  Future<Set<Plan>> restore() async => {};
}

/// Stub for Razorpay (India) / Stripe (international) web checkout.
class WebCheckoutGateway implements PurchaseGateway {
  @override
  String get name => 'Razorpay / Stripe Checkout';
  @override
  Future<PurchaseResult> buy(Plan plan, {String? leaseKey}) async =>
      const PurchaseResult(false, 'Web checkout is not configured in this build. Use the developer unlock in Settings.');
  @override
  Future<Set<Plan>> restore() async => {};
}

class EntitlementService extends ChangeNotifier {
  EntitlementService(this._store, {PurchaseGateway? gateway})
      : gateway = gateway ?? (kIsWeb ? WebCheckoutGateway() : PlayBillingGateway()) {
    final j = _store.readJson(_key);
    if (j != null) {
      _devUnlock = j['devUnlock'] as bool? ?? false;
      _passLeaseKey = j['passLeaseKey'] as String?;
      _taxShieldUntil = j['taxShieldUntil'] == null ? null : DateTime.parse(j['taxShieldUntil'] as String);
    }
  }

  static const _key = 'entitlements';
  final LocalStore _store;
  final PurchaseGateway gateway;

  bool _devUnlock = false;
  String? _passLeaseKey;
  DateTime? _taxShieldUntil;

  bool get devUnlock => _devUnlock;
  String? get passLeaseKey => _passLeaseKey;
  DateTime? get taxShieldUntil => _taxShieldUntil;

  /// [leaseKey] identifies the active lease (Tenant Shield Pass is per-lease).
  bool can(Feature f, {String? leaseKey, DateTime? now}) {
    if (_devUnlock) return true;
    final pass = kPlans[1].features.contains(f);
    if (pass) return _passLeaseKey != null && (leaseKey == null || leaseKey == _passLeaseKey);
    final tax = kPlans[2].features.contains(f);
    if (tax) return _taxShieldUntil != null && (now ?? DateTime.now()).isBefore(_taxShieldUntil!);
    return true;
  }

  bool owns(Plan p, {DateTime? now}) => switch (p) {
        Plan.free => true,
        Plan.tenantShieldPass => _devUnlock || _passLeaseKey != null,
        Plan.annualTaxShield =>
          _devUnlock || (_taxShieldUntil != null && (now ?? DateTime.now()).isBefore(_taxShieldUntil!)),
      };

  Future<PurchaseResult> purchase(Plan plan, {String? leaseKey}) async {
    final r = await gateway.buy(plan, leaseKey: leaseKey);
    if (r.success) {
      if (plan == Plan.tenantShieldPass) _passLeaseKey = leaseKey ?? 'any';
      if (plan == Plan.annualTaxShield) _taxShieldUntil = DateTime.now().add(const Duration(days: 365));
      await _save();
    }
    return r;
  }

  Future<void> setDevUnlock(bool value) async {
    _devUnlock = value;
    await _save();
  }

  Future<void> _save() async {
    await _store.writeJson(_key, {
      'devUnlock': _devUnlock,
      'passLeaseKey': _passLeaseKey,
      'taxShieldUntil': _taxShieldUntil?.toIso8601String(),
    });
    notifyListeners();
  }
}
