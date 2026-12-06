// Responsive shell: bottom NavigationBar below 840px, NavigationRail at >= 840px (web/desktop/tablet).
import 'package:flutter/material.dart';

import '../features/dashboard/dashboard_page.dart';
import '../features/exit/exit_page.dart';
import '../features/hunt/hunt_page.dart';
import '../features/live/live_page.dart';
import '../features/settings/settings_page.dart';
import '../features/sign/sign_page.dart';
import '../state/app_scope.dart';
import '../state/feature_controller.dart';
import '../state/shell_navigation.dart';
import 'theme.dart';

class _Dest {
  const _Dest(this.tab, this.label, this.icon, this.selectedIcon);
  final AppTab tab;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

const _dests = [
  _Dest(AppTab.home, 'Home', Icons.shield_outlined, Icons.shield),
  _Dest(AppTab.hunt, 'Hunt', Icons.travel_explore_outlined, Icons.travel_explore),
  _Dest(AppTab.sign, 'Sign', Icons.draw_outlined, Icons.draw),
  _Dest(AppTab.live, 'Live', Icons.home_work_outlined, Icons.home_work),
  _Dest(AppTab.exit, 'Exit', Icons.logout_outlined, Icons.logout),
];

class AppShell extends StatelessWidget {
  const AppShell({super.key});

  static Widget pageFor(AppTab tab) => switch (tab) {
        AppTab.home => const DashboardPage(),
        AppTab.hunt => const HuntPage(),
        AppTab.sign => const SignPage(),
        AppTab.live => const LivePage(),
        AppTab.exit => const ExitPage(),
      };

  void _openSettings(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsPage()));

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.nav, app.tenancy]),
      builder: (context, _) {
        final tab = app.nav.tab;
        final index = _dests.indexWhere((d) => d.tab == tab);
        final wide = MediaQuery.sizeOf(context).width >= kDesktopBreakpoint;
        final title = Row(children: [
          Flexible(child: Text(tab == AppTab.home ? 'RentShield' : _dests[index].label, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 8),
          _StageBadge(stage: app.tenancy.stage),
        ]);
        final settingsButton = IconButton(
          tooltip: 'Settings',
          icon: const Icon(Icons.settings_outlined),
          onPressed: () => _openSettings(context),
        );
        final page = KeyedSubtree(key: ValueKey(tab), child: pageFor(tab));

        if (!wide) {
          return Scaffold(
            appBar: AppBar(title: title, actions: [settingsButton]),
            body: SafeArea(top: false, child: page),
            bottomNavigationBar: NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (i) => app.nav.go(_dests[i].tab),
              destinations: [
                for (final d in _dests)
                  NavigationDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon), label: d.label),
              ],
            ),
          );
        }
        final extended = MediaQuery.sizeOf(context).width >= 1200;
        return Scaffold(
          body: SafeArea(
            child: Row(children: [
              NavigationRail(
                extended: extended,
                selectedIndex: index,
                onDestinationSelected: (i) => app.nav.go(_dests[i].tab),
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Icon(Icons.shield, size: 32, color: Theme.of(context).colorScheme.primary),
                ),
                trailing: Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(padding: const EdgeInsets.only(bottom: 12), child: settingsButton),
                  ),
                ),
                labelType: extended ? NavigationRailLabelType.none : NavigationRailLabelType.all,
                destinations: [
                  for (final d in _dests)
                    NavigationRailDestination(
                        icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon), label: Text(d.label)),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: Column(children: [
                  AppBar(title: title, automaticallyImplyLeading: false),
                  Expanded(child: page),
                ]),
              ),
            ]),
          ),
        );
      },
    );
  }
}

class _StageBadge extends StatelessWidget {
  const _StageBadge({required this.stage});
  final LifecycleStage stage;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: c.primaryContainer, borderRadius: BorderRadius.circular(99)),
      child: Text('Stage: ${stage.label}', style: TextStyle(fontSize: 12, color: c.onPrimaryContainer)),
    );
  }
}
