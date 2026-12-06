import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/state/feature_controller.dart';
import 'package:rentshield/state/shell_navigation.dart';

import '../support/app_harness.dart';

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
  expectNoOverflow(tester);
}

void main() {
  for (final (name, size) in [('mobile', kMobile), ('desktop', kDesktop), ('narrow', const Size(320, 640))]) {
    testWidgets('dashboard + settings flow ($name)', (tester) async {
      final state = buildTestState();
      await pumpApp(tester, state, size: size);
      expectNoOverflow(tester);

      // Fresh install: welcome hero, empty alerts.
      expect(find.text('Welcome to RentShield'), findsOneWidget);
      expect(find.text('Start hunting'), findsOneWidget);
      expect(find.text('All clear'), findsOneWidget);

      // Settings -> Load demo.
      await _tap(tester, find.byTooltip('Settings'));
      expect(find.text('Plans'), findsOneWidget);
      final load = find.text('Load Demo Metro Tenancy');
      await tester.ensureVisible(load);
      await tester.pumpAndSettle();
      await tester.tap(load);
      await tester.pump();
      for (var i = 0; i < 20 && state.tenancy.lease == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pump();
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 800)));
      await tester.pumpAndSettle();
      expectNoOverflow(tester);

      // Back on the dashboard with demo alerts.
      expect(find.text('Settings'), findsNothing);
      expect(state.services.entitlements.devUnlock, isTrue);
      expect(find.text('Welcome to RentShield'), findsNothing);
      expect(find.text('Active lease'), findsOneWidget);
      expect(find.textContaining('Form 141'), findsWidgets);
      final balance = find.textContaining('Flatmates owe you');
      expect(balance, findsOneWidget);
      expect(find.textContaining('Repair overdue'), findsWidgets); // count grows as demo tickets age past their SLA

      // Tapping an alert deep-links to the right tab + sub-tab.
      await _tap(tester, balance);
      expect(state.nav.tab, AppTab.live);
      expect(state.nav.subTabOf(AppTab.live), 2);
      state.nav.go(AppTab.home);
      await tester.pumpAndSettle();
      expectNoOverflow(tester);

      // Lifecycle switcher.
      await _tap(tester, find.descendant(of: find.byType(SegmentedButton<LifecycleStage>), matching: find.text('Exit')));
      expect(state.tenancy.stage, LifecycleStage.exit);
      expect(find.text('Current stage: Exit'), findsOneWidget);

      // Quick action deep link.
      await _tap(tester, find.text('Scan agreement'));
      expect(state.nav.tab, AppTab.sign);
      expect(state.nav.subTabOf(AppTab.sign), 1);
      state.nav.go(AppTab.home);
      await tester.pumpAndSettle();

      // Erase all data (with confirmation) returns to the welcome hero.
      await _tap(tester, find.byTooltip('Settings'));
      await _tap(tester, find.text('Erase all data on this device'));
      expect(find.textContaining('cannot be undone'), findsOneWidget);
      await _tap(tester, find.text('Erase everything'));
      expect(find.text('Welcome to RentShield'), findsOneWidget);
      expect(state.tenancy.lease, isNull);
      expect(state.services.store.blobCount, 0);
    });
  }
}
