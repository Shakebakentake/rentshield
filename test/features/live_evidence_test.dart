import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/core/vault/evidence_service.dart';
import 'package:rentshield/services/share_service.dart';
import 'package:rentshield/state/app_state.dart';
import 'package:rentshield/state/shell_navigation.dart';

import '../support/app_harness.dart';

Future<void> _show(WidgetTester tester, AppState state, int subTab) async {
  state.nav.go(AppTab.live, subTab: subTab);
  await tester.pumpAndSettle();
  expectNoOverflow(tester);
}

/// Scrolls [f] into view (any scrollable ancestor), then taps it.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
}

Future<void> _pumpDialog(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// Lets real async work (hashing, PDF, image decode) finish, then settles the UI.
Future<void> _settleAsync(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await tester.pumpAndSettle();
}

void main() {
  for (final (name, size) in [('mobile', kMobile), ('desktop', kDesktop), ('narrow', const Size(320, 640))]) {
    group(name, () {
      testWidgets('fresh install: Day-1 asks for a lease, Repairs is empty', (tester) async {
        final state = buildTestState();
        await pumpApp(tester, state, size: size);
        await _show(tester, state, 0);
        expect(find.text('Activate your lease first'), findsOneWidget);

        await _show(tester, state, 1);
        expect(find.text('Repair Paper Trail'), findsOneWidget);
        expect(find.text('No repairs logged'), findsOneWidget);

        // Log a defect without a lease: works, notice card points to Sign.
        await tester.tap(find.widgetWithText(FilledButton, 'Log defect'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Geyser not heating');
        await tester.pump();
        await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Log defect')));
        await _settleAsync(tester);
        expect(state.evidence.tickets.single.title, 'Geyser not heating');
        expect(find.text('Geyser not heating'), findsWidgets);
        expect(find.text('No active lease'), findsOneWidget);
        expectNoOverflow(tester);

        await tester.pump(const Duration(seconds: 5)); // let the "Logged" SnackBar go
        await tester.pumpAndSettle();
        await _tap(tester, find.text('Activate lease in Sign').last);
        await tester.pumpAndSettle();
        expect(state.nav.tab, AppTab.sign);
        expect(state.nav.subTabOf(AppTab.sign), 2);
      });

      testWidgets('demo: Day-1 wizard rooms, photo capture/verify, PDF export', (tester) async {
        final share = RecordingShareService();
        final state = await buildDemoState(tester, share: share);
        await tester.runAsync(() => state.services.entitlements.setDevUnlock(true));
        await pumpApp(tester, state, size: size);
        await _show(tester, state, 0);
        for (final room in ['Living Room', 'Kitchen', 'Bedroom 1', 'Balcony', 'Utility Meters']) {
          expect(find.text(room), findsWidgets);
        }
        expect(find.text('8 of 8 rooms recorded'), findsOneWidget);

        final export = find.text('Export Day-1 Condition Report PDF');
        await _tap(tester, export);
        await tester.runAsync(() async {
          for (var i = 0; i < 100 && share.pdfs.isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        });
        await tester.pumpAndSettle();
        expect(share.pdfs.keys, contains('RentShield_Day1_Condition_Report.pdf'));
        expectNoOverflow(tester);

        // Open the Kitchen room (pushed page on phones, side pane on desktop).
        await _tap(tester, find.text('Kitchen').first);
        await _settleAsync(tester);
        expect(find.text('Kitchen checklist'), findsOneWidget);
        expect(find.text('Day-1 photos'), findsOneWidget);
        expectNoOverflow(tester);

        // Pick a condition chip.
        final before = state.evidence.checklistFor('Kitchen').items.values.first.condition;
        final target = before == ItemCondition.fair ? 'Good' : 'Fair';
        await _tap(tester, find.widgetWithText(ChoiceChip, target).first);
        await tester.pumpAndSettle();
        expect(state.evidence.checklistFor('Kitchen').items.values.first.condition.label, target);

        // Capture a sealed photo.
        final photos = state.evidence.recordsOf(EvidenceKind.moveIn, room: 'Kitchen').length;
        await _tap(tester, find.text('Take photo'));
        await _pumpDialog(tester); // button spinner runs while the dialog is up
        await tester.enterText(find.byType(TextField).last, 'North wall');
        await tester.tap(find.text('Continue'));
        await _settleAsync(tester);
        expect(state.evidence.recordsOf(EvidenceKind.moveIn, room: 'Kitchen').length, photos + 1);
        expect(find.text('North wall'), findsOneWidget);
        expectNoOverflow(tester);

        // Verify the newest photo and open its details sheet.
        await _tap(tester, find.text('Verify').first);
        await tester.pumpAndSettle();
        expect(find.text('Intact'), findsOneWidget);
        await _tap(tester, find.byTooltip('Integrity details').first);
        await tester.pumpAndSettle();
        expect(find.text('Photo SHA-256'), findsOneWidget);
        expectNoOverflow(tester);
      });

      testWidgets('demo: meters room shows readings', (tester) async {
        final state = await buildDemoState(tester);
        await pumpApp(tester, state, size: size);
        await _show(tester, state, 0);
        await _tap(tester, find.text('Utility Meters').first);
        await _settleAsync(tester);
        expect(find.text('Meter readings'), findsOneWidget);
        expect(find.text('Electricity meter: 4521.3'), findsOneWidget);
        expectNoOverflow(tester);
      });

      testWidgets('demo: Repairs list, filter, ticket detail, WhatsApp notice', (tester) async {
        final share = RecordingShareService();
        final state = await buildDemoState(tester, share: share);
        await pumpApp(tester, state, size: size);
        await _show(tester, state, 1);
        expect(find.text('Bedroom 2 AC not cooling'), findsOneWidget);
        expect(find.text('Bathroom 1 seepage spreading'), findsOneWidget);
        expect(find.text('Kitchen sink trap leaking'), findsNothing);

        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();
        expect(find.text('Kitchen sink trap leaking'), findsOneWidget);
        expectNoOverflow(tester);

        await _tap(tester, find.text('Bathroom 1 seepage spreading'));
        await _settleAsync(tester);
        expect(find.text('History'), findsOneWidget);
        expect(find.text('Send WhatsApp notice'), findsOneWidget);
        expectNoOverflow(tester);

        await _tap(tester, find.text('Send WhatsApp notice'));
        await _pumpDialog(tester); // button spinner runs while the dialog is up
        expect(share.whatsApps, hasLength(1));
        expect(find.text('Mark as notified?'), findsOneWidget);
        await tester.tap(find.text('Mark notified'));
        await tester.pumpAndSettle();
        expect(state.evidence.ticketById('9a2d7c48demoseep')!.status, TicketStatus.notified);
        expectNoOverflow(tester);
      });
    });
  }
}
