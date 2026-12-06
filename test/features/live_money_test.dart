import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/core/common/lease_terms.dart';
import 'package:rentshield/services/share_service.dart';
import 'package:rentshield/state/app_state.dart';
import 'package:rentshield/state/shell_navigation.dart';

import '../support/app_harness.dart';

Future<void> _open(WidgetTester tester, AppState state, int subTab) async {
  state.nav.go(AppTab.live, subTab: subTab);
  await tester.pumpAndSettle();
  expectNoOverflow(tester);
}

void main() {
  for (final (name, size) in [('mobile', kMobile), ('desktop', kDesktop), ('narrow', const Size(320, 640))]) {
    group(name, () {
      testWidgets('fresh install shows empty states with CTAs', (tester) async {
        final state = buildTestState();
        await pumpApp(tester, state, size: size);

        await _open(tester, state, 2);
        expect(find.text('No flatmates yet'), findsOneWidget);
        expect(find.text('Add flatmate'), findsOneWidget);

        await _open(tester, state, 3);
        expect(find.text('Activate your lease first'), findsOneWidget);
        await tester.tap(find.text('Go to Activate Lease'));
        await tester.pumpAndSettle();
        expect(state.nav.tab, AppTab.sign);
        expect(state.nav.subTabOf(AppTab.sign), 2);
        expectNoOverflow(tester);
      });

      testWidgets('demo flatmates ledger', (tester) async {
        final state = await buildDemoState(tester);
        await pumpApp(tester, state, size: size);
        await _open(tester, state, 2);

        for (final t in ['Aarav Mehta', 'Rohan Desai', 'Kabir Shah', 'Ishaan Rao']) {
          expect(find.text(t), findsWidgets, reason: t);
        }
        expect(find.textContaining('Flatmates owe you'), findsOneWidget);
        expect(find.text('Deposit Chain'), findsOneWidget);
        expect(find.text('Monthly bill splitter'), findsOneWidget);
        expect(find.text('Appliance depreciation'), findsOneWidget);
        expect(find.text('Handover planner'), findsOneWidget);
        expect(find.textContaining('Ishaan pays Rohan'), findsOneWidget);

        final pdfLink = find.text('Settlement PDF in Exit > Handover');
        await tester.ensureVisible(pdfLink);
        await tester.pumpAndSettle();
        await tester.tap(pdfLink);
        await tester.pumpAndSettle();
        expect(state.nav.tab, AppTab.exit);
        expect(state.nav.subTabOf(AppTab.exit), 2);
        expectNoOverflow(tester);
      });

      testWidgets('demo rent & TDS, then NRI landlord', (tester) async {
        final share = RecordingShareService();
        final state = await buildDemoState(tester, share: share);
        await pumpApp(tester, state, size: size);
        await _open(tester, state, 3);

        expect(find.text('Section 393 TDS status'), findsOneWidget);
        expect(find.textContaining('Form 141'), findsWidgets);
        expect(find.text('Form 141 filing checklist'), findsOneWidget);
        expect(find.text('Download HRA Receipt PDF pack'), findsOneWidget);
        expect(find.textContaining('NRI landlord alert'), findsNothing);

        final download = find.text('Download HRA Receipt PDF pack');
        await tester.ensureVisible(download);
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(download);
          for (var i = 0; i < 100 && share.pdfs.isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        });
        await tester.pumpAndSettle();
        expect(share.pdfs.keys, contains('RentShield_HRA_Receipts.pdf'));

        final lease = state.tenancy.lease!;
        await tester.runAsync(() => state.tenancy.updateLease(lease.copyWith(landlordResidency: LandlordResidency.nri)));
        await tester.pumpAndSettle();
        expectNoOverflow(tester);
        expect(find.text('NRI landlord alert: TAN required'), findsOneWidget);
        expect(find.textContaining('31.2% base'), findsOneWidget);
        expect(find.text('Monthly deduction & deposit'), findsOneWidget);
      });
    });
  }

  testWidgets('dialogs open without overflow on mobile', (tester) async {
    final state = await buildDemoState(tester);
    await pumpApp(tester, state);
    Future<void> openAndClose(Finder opener, String title) async {
      await tester.ensureVisible(opener);
      await tester.pumpAndSettle();
      await tester.tap(opener);
      await tester.pumpAndSettle();
      expect(find.text(title), findsWidgets);
      expectNoOverflow(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }

    await _open(tester, state, 2);
    await openAndClose(find.byTooltip('Add flatmate'), 'Add flatmate');
    await openAndClose(find.byTooltip('Add deposit event'), 'Deposit event');
    await openAndClose(find.text('Add bill'), 'Add bill');
    await openAndClose(find.byTooltip('Add appliance'), 'Add appliance');
    await _open(tester, state, 3);
    await openAndClose(find.text('Log rent payment'), 'Log rent payment');
  });
}
