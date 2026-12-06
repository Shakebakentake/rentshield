import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/features/sign/sign_widgets.dart';
import 'package:rentshield/services/share_service.dart';
import 'package:rentshield/state/app_state.dart';
import 'package:rentshield/state/feature_controller.dart';
import 'package:rentshield/state/shell_navigation.dart';
import 'package:rentshield/state/tenancy_controller.dart';
import 'package:rentshield/ui/widgets.dart';

import '../support/app_harness.dart';

Future<void> _openSection(WidgetTester tester, String label) async {
  final tab = find.widgetWithText(Tab, label);
  await tester.ensureVisible(tab); // the scrollable TabBar is wider than a phone
  await tester.pumpAndSettle();
  // TabBar labels don't take hits themselves in this Flutter version; the tab's InkWell does.
  await tester.tap(tab, warnIfMissed: false);
  await tester.pumpAndSettle();
  expectNoOverflow(tester);
}

Future<void> _openSign(WidgetTester tester, AppState state, {int subTab = 0}) async {
  state.nav.go(AppTab.sign, subTab: subTab);
  await tester.pumpAndSettle();
  expectNoOverflow(tester);
}

Finder _chip(TrafficLight level) => find.byWidgetPredicate((w) => w is SeverityChip && w.level == level);

Finder get _findingTiles => find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('finding_'),
    description: 'finding card');

Future<void> _tapVisible(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  for (final (name, size) in [('mobile', kMobile), ('desktop', kDesktop), ('narrow', const Size(320, 640))]) {
    testWidgets('fresh install: all three Sign sections render ($name)', (tester) async {
      final state = buildTestState();
      await pumpApp(tester, state, size: size);
      await _openSign(tester, state);

      expect(find.text('Owner documents'), findsOneWidget);
      expect(find.text('WhatsApp Chat Analyzer'), findsOneWidget);
      expect(find.text('Verify first'), findsOneWidget); // nothing uploaded yet

      await _openSection(tester, 'Trap Scanner');
      expect(find.text('Add the draft agreement'), findsOneWidget);
      expect(find.text('Deposit cap & registration'), findsOneWidget);

      await _openSection(tester, 'Activate Lease');
      expect(find.text('Before you activate'), findsOneWidget);
      expect(find.widgetWithText(AsyncActionButton, 'Activate Lease'), findsOneWidget);
    });

    testWidgets('demo: chips, amendment kit and UP preset update the scan ($name)', (tester) async {
      final share = RecordingShareService();
      final state = await buildDemoState(tester, share: share);
      await pumpApp(tester, state, size: size);
      await _openSign(tester, state);

      expect(find.text('All consistent'), findsOneWidget);
      expect(find.text('${state.sign.chatMessages.length} messages parsed'), findsOneWidget);
      expect(_chip(TrafficLight.red), findsWidgets); // token without refund terms
      expect(find.text('Nothing is sent until you tap Send in WhatsApp.'), findsOneWidget);

      await _openSection(tester, 'Trap Scanner');
      final mh = state.sign.trapReport!;
      expect(find.text('${mh.redCount} red'), findsOneWidget);
      expect(find.text('${mh.amberCount} amber'), findsOneWidget);
      expect(_chip(TrafficLight.red), findsWidgets);
      expect(_chip(TrafficLight.amber), findsWidgets);
      expect(find.text('Copy full negotiation message'), findsOneWidget);

      await _tapVisible(tester, find.descendant(of: _findingTiles.first, matching: find.byType(ListTile)).first);
      expectNoOverflow(tester);
      final copy = find.text('Copy Amendment WhatsApp Message');
      expect(copy, findsOneWidget);
      await _tapVisible(tester, copy);
      expect(share.copied, hasLength(1));
      expect(share.copied.single, state.sign.amendmentMessage(mh.findings.first));

      await _tapVisible(tester, find.text('Red (${mh.redCount})'));
      expect(_findingTiles, findsNWidgets(mh.redCount));
      expectNoOverflow(tester);

      // Switch the state preset to Uttar Pradesh.
      await _tapVisible(tester, find.byType(StatePresetSelector));
      await tester.tap(find.text('Uttar Pradesh').last);
      await tester.pumpAndSettle();
      expectNoOverflow(tester);

      final up = state.sign.trapReport!;
      expect(state.sign.stateCode, 'UP');
      expect(up.stateCode, 'UP');
      expect(up.redCount, greaterThan(mh.redCount)); // 3-month deposit breaks the 2-month cap
      expect(find.text('${up.redCount} red'), findsOneWidget);
      expect(find.textContaining('Uttar Pradesh Regulation of Urban Premises Tenancy Act'), findsWidgets);

      await _openSection(tester, 'Activate Lease');
      expect(find.text('Active lease'), findsOneWidget);
      await _tapVisible(tester, find.text('Edit lease'));
      expectNoOverflow(tester);
      expect(find.widgetWithText(AsyncActionButton, 'Save lease changes'), findsOneWidget);
    });

    testWidgets('fresh install: prefill, fill and activate lease -> Live ($name)', (tester) async {
      final state = buildTestState();
      await tester.runAsync(() => state.tenancy.moveToSign(const SignPrefill(
            flatId: 'f1',
            label: 'B-1104, Tower B, Lodha Amara',
            address: 'Lodha Amara, Kolshet Road, Thane West 400607',
            rent: 52000,
            deposit: 156000,
            maintenance: 3500,
          )));
      await pumpApp(tester, state, size: size);
      await _openSign(tester, state, subTab: 2);

      expect(find.text('Enter the tenant name.'), findsOneWidget);
      for (final (label, value) in [('Tenant name', 'Aarav Mehta'), ('Landlord name', 'Suresh Kulkarni')]) {
        final field = find.widgetWithText(TextField, label);
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
      }
      expectNoOverflow(tester);
      expect(state.sign.draftErrors, isEmpty);
      expect(find.text('Before you activate'), findsNothing);

      await _tapVisible(tester, find.widgetWithText(AsyncActionButton, 'Activate Lease'));
      expect(state.tenancy.stage, LifecycleStage.live);
      expect(state.tenancy.lease!.monthlyRent, 52000);
      expect(state.tenancy.lease!.tenantName, 'Aarav Mehta');
      expect(state.nav.tab, AppTab.live);
      expectNoOverflow(tester);
    });
  }
}
