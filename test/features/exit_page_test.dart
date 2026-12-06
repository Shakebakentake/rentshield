import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/services/share_service.dart';
import 'package:rentshield/state/app_state.dart';
import 'package:rentshield/state/feature_controller.dart';
import 'package:rentshield/state/shell_navigation.dart';
import 'package:rentshield/ui/widgets.dart';

import '../support/app_harness.dart';

Future<void> _go(WidgetTester tester, AppState state, int subTab) async {
  state.nav.go(AppTab.exit, subTab: subTab);
  await tester.pumpAndSettle();
  expectNoOverflow(tester);
}

/// Taps [finder] in the real async zone so engine work (hashing, PDF build) completes.
Future<void> _tapAsync(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    await tester.tap(finder);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
  });
  await tester.pumpAndSettle();
  expectNoOverflow(tester);
}

void main() {
  for (final (name, size) in const [('mobile', kMobile), ('desktop', kDesktop), ('320 wide', Size(320, 640))]) {
    testWidgets('fresh install shows empty states ($name)', (tester) async {
      final state = buildTestState();
      await pumpApp(tester, state, size: size);

      await _go(tester, state, 0);
      expect(find.text('Activate a lease first'), findsOneWidget);
      await _go(tester, state, 1);
      expect(find.text('Activate a lease first'), findsOneWidget);
      await _go(tester, state, 2);
      expect(find.text('No flatmate handover planned'), findsOneWidget);

      await tester.tap(find.text('Go to Live > Flatmates'));
      await tester.pumpAndSettle();
      expect(state.nav.tab, AppTab.live);
      expect(state.nav.subTabOf(AppTab.live), 2);
    });

    testWidgets('demo tenancy: compare, refund and handover ($name)', (tester) async {
      final share = RecordingShareService();
      final state = await buildDemoState(tester, share: share);
      await pumpApp(tester, state, size: size);

      await _go(tester, state, 0);
      for (final room in ['Living Room', 'Kitchen', 'Bedroom 1', 'Bedroom 2']) {
        expect(find.text(room), findsOneWidget);
      }
      expect(find.text('Start move-out'), findsWidgets);
      expect(find.text('Same angle as Day-1'), findsWidgets);
      expect(find.text('Closing meter readings'), findsOneWidget);
      expect(find.text('Units consumed: 2369.1'), findsOneWidget);

      await _go(tester, state, 1);
      final c = state.exit.refundComputation!;
      expect(formatInr(c.netRefundable), '₹1,53,040');
      expect(find.text('Net refundable'), findsOneWidget);
      expect(find.text('₹1,53,040'), findsOneWidget);
      expect(find.text('Repainting charge (one month rent)'), findsOneWidget);
      expect(find.text('Move-Out Inspection & Deposit Refund Demand'), findsOneWidget);
      expect(find.text('Export Refund Demand PDF'), findsOneWidget);

      await _go(tester, state, 2);
      expect(find.text('Export Flatmate Exit & Settlement PDF'), findsOneWidget);
      expect(find.text('Rohan Desai'), findsOneWidget);
      expect(find.text('Ishaan Rao'), findsOneWidget);
      expect(find.text(formatInr(state.ledger.handoverResult!.netIncomingPaysOutgoing)), findsWidgets);
    });
  }

  testWidgets('start move-out, add a move-out photo and export both PDFs', (tester) async {
    final share = RecordingShareService();
    final state = await buildDemoState(tester, share: share);
    await pumpApp(tester, state);

    await _go(tester, state, 0);
    await tester.tap(find.widgetWithText(FilledButton, 'Start move-out'));
    await tester.pumpAndSettle();
    expect(state.tenancy.stage, LifecycleStage.exit);
    expect(state.tenancy.handoverDate, DateTime(2027, 3, 31));
    expect(find.text('Keys returned to landlord'), findsOneWidget);

    final before = state.exit.comparisons.length;
    await _tapAsync(tester, find.text('Same angle as Day-1').first);
    expect(state.exit.comparisons.length, before + 1);

    await _go(tester, state, 1);
    await _tapAsync(tester, find.text('Export Refund Demand PDF'));
    expect(share.pdfs.keys, contains('RentShield_Deposit_Refund_Demand.pdf'));

    await _go(tester, state, 2);
    await _tapAsync(tester, find.text('Export Flatmate Exit & Settlement PDF'));
    expect(share.pdfs.keys, contains('RentShield_Flatmate_Settlement.pdf'));
  });
}
