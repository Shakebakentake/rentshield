// End-to-end lifecycle flow (Home -> Hunt -> Sign -> Live -> Exit) driven only through
// the real navigation widgets, on a phone (NavigationBar) and a desktop (NavigationRail).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/state/app_state.dart';
import 'package:rentshield/state/feature_controller.dart';
import 'package:rentshield/state/shell_navigation.dart';
import 'package:rentshield/ui/widgets.dart';

import 'support/app_harness.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  expectNoOverflow(tester);
}

Future<void> _tap(WidgetTester tester, Finder f, {bool warnIfMissed = true}) async {
  await tester.ensureVisible(f);
  await _settle(tester);
  await tester.tap(f, warnIfMissed: warnIfMissed);
  await _settle(tester);
}

/// Taps a top-level destination in whichever nav widget this viewport uses.
Future<void> _navTo(WidgetTester tester, Type navType, String label) =>
    _tap(tester, find.descendant(of: find.byType(navType), matching: find.text(label)));

/// Opens a sub-section through its TabBar tab (labels don't take hits; the InkWell does).
Future<void> _section(WidgetTester tester, String label) =>
    _tap(tester, find.widgetWithText(Tab, label), warnIfMissed: false);

Future<void> _loadDemoFromSettings(WidgetTester tester, AppState state) async {
  await _tap(tester, find.byTooltip('Settings'));
  final load = find.text('Load Demo Metro Tenancy');
  await tester.ensureVisible(load);
  await _settle(tester);
  await tester.tap(load);
  await tester.pump();
  for (var i = 0; i < 20 && state.tenancy.lease == null; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
  }
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 800)));
  await _settle(tester);
  await tester.pump(const Duration(seconds: 5)); // let the "Demo loaded" SnackBar go
  await _settle(tester);
}

void main() {
  for (final (name, size, navType, otherNav) in [
    ('mobile', kMobile, NavigationBar, NavigationRail),
    ('desktop', kDesktop, NavigationRail, NavigationBar),
  ]) {
    testWidgets('full lifecycle flow ($name)', (tester) async {
      final state = buildTestState();
      await pumpApp(tester, state, size: size);
      expectNoOverflow(tester);
      expect(find.byType(navType), findsOneWidget);
      expect(find.byType(otherNav), findsNothing);

      // ---- Home: fresh install, then the demo tenancy from Settings ----
      expect(find.text('Welcome to RentShield'), findsOneWidget);
      await _loadDemoFromSettings(tester, state);
      expect(find.text('Plans'), findsNothing); // Settings closed itself
      expect(state.nav.tab, AppTab.home);
      expect(find.text('Welcome to RentShield'), findsNothing);
      expect(find.textContaining('Form 141'), findsWidgets);
      expect(find.textContaining('Flatmates owe you'), findsOneWidget);
      expect(find.textContaining('Repair overdue'), findsWidgets); // count grows as demo tickets age past their SLA
      expect(find.text('Current stage: Live'), findsOneWidget);
      expect(find.text('Step 3 of 4'), findsOneWidget);
      await _tap(tester, find.text('Flatmate handover'));
      expect(state.nav.tab, AppTab.exit);
      expect(state.nav.subTabOf(AppTab.exit), 2);
      await _navTo(tester, navType, 'Home');
      expect(find.byType(navType), findsOneWidget);

      // ---- Hunt ----
      await _navTo(tester, navType, 'Hunt');
      expect(state.nav.tab, AppTab.hunt);
      await _section(tester, 'Flat Audit');
      expect(find.text('Ambient noise'), findsOneWidget);
      await _section(tester, 'Passport');
      expect(find.text('Aadhaar card (front)'), findsOneWidget);
      await _section(tester, 'Compare');
      expect(find.text('Best value'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('select_demo_flat_b1104')));
      expect(state.tenancy.stage, LifecycleStage.sign);
      expect(state.nav.tab, AppTab.sign);
      expect(find.widgetWithText(Tab, 'Pre-Token Check'), findsOneWidget);

      // ---- Sign ----
      await _section(tester, 'Pre-Token Check');
      expect(find.text('Owner documents'), findsOneWidget);
      await _section(tester, 'Trap Scanner');
      expect(find.text('${state.sign.trapReport!.redCount} red'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is SeverityChip && w.level == TrafficLight.red), findsWidgets);
      await _section(tester, 'Activate Lease');
      expect(state.sign.draftErrors, isEmpty);
      expect(find.text('Before you activate'), findsNothing);
      await _tap(tester, find.widgetWithText(AsyncActionButton, 'Activate Lease'));
      expect(state.tenancy.stage, LifecycleStage.live);
      expect(state.nav.tab, AppTab.live);
      expect(state.tenancy.lease!.flatLabel, 'B-1104, Tower B, Lodha Amara');
      expect(find.widgetWithText(Tab, 'Day-1 Inspection'), findsOneWidget);

      // ---- Live ----
      await _section(tester, 'Day-1 Inspection');
      expect(find.text('8 of 8 rooms recorded'), findsOneWidget);
      await _section(tester, 'Repairs');
      expect(find.text('Repair Paper Trail'), findsOneWidget);
      await _section(tester, 'Flatmates');
      expect(find.text('Deposit Chain'), findsOneWidget);
      await _section(tester, 'Rent & TDS');
      expect(find.text('Section 393 TDS status'), findsOneWidget);

      // ---- Exit ----
      await _navTo(tester, navType, 'Exit');
      expect(state.nav.tab, AppTab.exit);
      await _section(tester, 'Move-Out Compare');
      await _tap(tester, find.widgetWithText(FilledButton, 'Start move-out'));
      expect(state.tenancy.stage, LifecycleStage.exit);
      expect(find.text('Closing meter readings'), findsOneWidget);
      await _section(tester, 'Deposit Refund');
      expect(find.text('Net refundable'), findsOneWidget);
      expect(find.text('Move-Out Inspection & Deposit Refund Demand'), findsOneWidget);
      await _section(tester, 'Handover');
      expect(find.text('Export Flatmate Exit & Settlement PDF'), findsOneWidget);

      // Back home: the stepper reflects the final stage.
      await _navTo(tester, navType, 'Home');
      expect(find.text('Current stage: Exit'), findsOneWidget);
      expect(find.byType(navType), findsOneWidget);
    });
  }
}
