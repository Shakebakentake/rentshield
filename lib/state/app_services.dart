// Service container built once at startup (or with fakes in tests).
import 'package:flutter/services.dart';

import '../core/rules/state_rule_engine.dart';
import '../data/local_store.dart';
import '../services/entitlement_service.dart';
import '../services/media_service.dart';
import '../services/ocr_service.dart';
import '../services/sensor_service.dart';
import '../services/share_service.dart';

class AppServices {
  AppServices({
    required this.store,
    required this.sensors,
    required this.ocr,
    required this.media,
    required this.share,
    required this.entitlements,
    required this.rules,
    required this.trapsJson,
  });

  final LocalStore store;
  final SensorService sensors;
  final OcrService ocr;
  final MediaService media;
  final ShareService share;
  final EntitlementService entitlements;
  final StateRuleEngine rules;

  /// Raw assets/data/agreement_traps.json (parsed by the Sign feature's scanner).
  final String trapsJson;

  static Future<AppServices> boot() async {
    LocalStore store;
    try {
      store = await HiveLocalStore.open();
    } catch (_) {
      // e.g. IndexedDB blocked in private browsing: keep working in memory for this session.
      store = MemoryLocalStore();
    }
    final rulesJson = await rootBundle.loadString('assets/data/state_tenancy_rules.json');
    final trapsJson = await rootBundle.loadString('assets/data/agreement_traps.json');
    return AppServices(
      store: store,
      sensors: createSensorService(),
      ocr: createOcrService(),
      media: MediaService(),
      share: ShareService(),
      entitlements: EntitlementService(store),
      rules: StateRuleEngine.fromJsonString(rulesJson),
      trapsJson: trapsJson,
    );
  }

  /// Fully in-memory services with fakes - for widget tests.
  factory AppServices.fake({
    required String rulesJson,
    required String trapsJson,
    ShareService? share,
    String ocrText = '',
  }) {
    final store = MemoryLocalStore();
    return AppServices(
      store: store,
      sensors: FakeSensorService(),
      ocr: FakeOcrService(ocrText),
      media: FakeMediaService(),
      share: share ?? RecordingShareService(),
      entitlements: EntitlementService(store),
      rules: StateRuleEngine.fromJsonString(rulesJson),
      trapsJson: trapsJson,
    );
  }
}
