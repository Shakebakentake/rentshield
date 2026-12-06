import 'package:flutter/foundation.dart';

import 'feature_controller.dart';

enum AppTab { home, hunt, sign, live, exit }

extension AppTabX on AppTab {
  static AppTab forStage(LifecycleStage s) => AppTab.values[s.index + 1];
}

/// Which top-level tab (and which sub-section inside it) is showing.
class ShellNavigation extends ChangeNotifier {
  AppTab tab = AppTab.home;
  final _sub = <AppTab, int>{};

  int subTabOf(AppTab t) => _sub[t] ?? 0;

  void go(AppTab t, {int? subTab}) {
    tab = t;
    if (subTab != null) _sub[t] = subTab;
    notifyListeners();
  }

  void goStage(LifecycleStage s, {int subTab = 0}) => go(AppTabX.forStage(s), subTab: subTab);

  /// Called by the TabBar itself (no tab switch, just remember the section).
  void setSubTab(AppTab t, int i) => _sub[t] = i;
}
