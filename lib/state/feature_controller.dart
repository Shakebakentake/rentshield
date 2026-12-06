// Base class for every feature's state slice. Each slice persists itself as one JSON
// document in the LocalStore and contributes alerts to the Dashboard.
import 'package:flutter/foundation.dart';

import 'app_services.dart';

enum LifecycleStage { hunt, sign, live, exit }

extension LifecycleStageLabel on LifecycleStage {
  String get label => switch (this) {
        LifecycleStage.hunt => 'Hunt',
        LifecycleStage.sign => 'Sign',
        LifecycleStage.live => 'Live',
        LifecycleStage.exit => 'Exit',
      };
}

enum AlertSeverity { info, warning, critical }

/// Dashboard alert. [stage] + [subTab] tell the shell where the quick action goes.
class AppAlert {
  const AppAlert({
    required this.id,
    required this.title,
    required this.detail,
    required this.severity,
    required this.stage,
    this.subTab = 0,
    this.dueDate,
  });

  final String id;
  final String title;
  final String detail;
  final AlertSeverity severity;
  final LifecycleStage stage;
  final int subTab;
  final DateTime? dueDate;
}

abstract class FeatureController extends ChangeNotifier {
  FeatureController(this.services);

  final AppServices services;

  /// Key of this slice's JSON document in the LocalStore.
  String get storageKey;

  Map<String, dynamic> toJson();

  /// Rebuild in-memory state from a stored document.
  void restore(Map<String, dynamic> json);

  /// Populate realistic "Demo Metro Tenancy" data.
  Future<void> loadDemo();

  /// Clear this slice back to empty.
  Future<void> reset();

  /// Alerts for the Dashboard (renewals, deadlines, pending work).
  List<AppAlert> alerts(DateTime now) => const [];

  void load() {
    final j = services.store.readJson(storageKey);
    if (j != null) restore(j);
  }

  /// Persist + notify. Call after every mutation.
  Future<void> commit() async {
    notifyListeners();
    await services.store.writeJson(storageKey, toJson());
  }
}
