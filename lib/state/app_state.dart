// Root of all app state. Feature controllers are plain ChangeNotifiers; widgets listen
// with ListenableBuilder. Everything persists locally through AppServices.store.
import 'package:flutter/material.dart';

import 'app_services.dart';
import 'evidence_controller.dart';
import 'exit_controller.dart';
import 'feature_controller.dart';
import 'hunt_controller.dart';
import 'ledger_controller.dart';
import 'shell_navigation.dart';
import 'sign_controller.dart';
import 'tax_controller.dart';
import 'tenancy_controller.dart';

class AppState {
  AppState(this.services) : tenancy = TenancyController(services);

  final AppServices services;
  final nav = ShellNavigation();
  final themeMode = ValueNotifier(ThemeMode.system);
  final TenancyController tenancy;
  late final HuntController hunt = HuntController(services, tenancy);
  late final SignController sign = SignController(services, tenancy);
  late final EvidenceController evidence = EvidenceController(services, tenancy);
  late final LedgerController ledger = LedgerController(services, tenancy);
  late final TaxController tax = TaxController(services, tenancy);
  late final ExitController exit = ExitController(services, tenancy, evidence, ledger);

  /// Every persisted slice. Order matters for demo loading (tenancy first, evidence
  /// before exit).
  late final List<FeatureController> controllers = [tenancy, hunt, sign, evidence, ledger, tax, exit];

  static const _prefsKey = 'prefs';

  void loadAll() {
    for (final c in controllers) {
      c.load();
    }
    final p = services.store.readJson(_prefsKey);
    themeMode.value = ThemeMode.values.firstWhere((m) => m.name == p?['theme'], orElse: () => ThemeMode.system);
  }

  Future<void> setThemeMode(ThemeMode m) async {
    themeMode.value = m;
    await services.store.writeJson(_prefsKey, {'theme': m.name});
  }

  /// "Load Demo Metro Tenancy": fills every module so all flows can be tried in seconds.
  /// Also turns on the developer unlock so premium exports are testable.
  Future<void> loadDemo() async {
    for (final c in controllers) {
      await c.loadDemo();
    }
    await services.entitlements.setDevUnlock(true);
    nav.go(AppTab.home);
  }

  /// Erases everything on this device.
  Future<void> resetAll() async {
    for (final c in controllers) {
      await c.reset();
    }
    await services.store.clearAll();
    await services.entitlements.setDevUnlock(false);
    nav.go(AppTab.home);
  }

  /// All dashboard alerts, most severe and soonest first.
  List<AppAlert> alerts([DateTime? now]) {
    final at = now ?? DateTime.now();
    final all = [for (final c in controllers) ...c.alerts(at)];
    all.sort((a, b) {
      final s = b.severity.index.compareTo(a.severity.index);
      if (s != 0) return s;
      return (a.dueDate ?? DateTime(9999)).compareTo(b.dueDate ?? DateTime(9999));
    });
    return all;
  }

  Listenable get listenable => Listenable.merge([...controllers, services.entitlements]);
}
