import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/core/hunt/flat_scorer.dart';
import 'package:rentshield/core/passport/passport_watermark_service.dart' show MaskRegion;
import 'package:rentshield/services/share_service.dart';
import 'package:rentshield/state/app_state.dart';
import 'package:rentshield/state/feature_controller.dart';
import 'package:rentshield/state/shell_navigation.dart';

import '../support/app_harness.dart';

Future<void> _section(WidgetTester tester, AppState state, int i) async {
  state.nav.go(AppTab.hunt, subTab: i);
  await tester.pumpAndSettle();
  expectNoOverflow(tester);
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
  expectNoOverflow(tester);
}

void main() {
  for (final (name, size) in [('mobile', kMobile), ('desktop', kDesktop), ('narrow', const Size(320, 640))]) {
    testWidgets('Hunt on a fresh install ($name)', (tester) async {
      final state = buildTestState();
      await pumpApp(tester, state, size: size);

      await _section(tester, state, 0);
      expect(find.text('Flat Audit'), findsOneWidget);
      expect(find.text('No flat being audited'), findsOneWidget);

      // Add a flat through the dialog.
      await _tap(tester, find.text('Add a flat to audit'));
      await tester.enterText(find.widgetWithText(TextFormField, 'Flat label (e.g. B-1104, Tower B)'), 'T-1, Test Towers');
      await tester.enterText(find.widgetWithText(TextFormField, 'Monthly rent'), '30000');
      await _tap(tester, find.text('Save'));
      expect(state.hunt.flats.single.label, 'T-1, Test Towers');
      expect(find.text('Ambient noise'), findsOneWidget);
      expect(find.text('12-point inspection'), findsOneWidget);

      await _section(tester, state, 1);
      expect(find.text('Select & Move to Sign Stage'), findsOneWidget);
      await state.hunt.removeFlat(state.hunt.flats.single.id);
      await tester.pumpAndSettle();
      expect(find.text('No flats to compare yet'), findsOneWidget);

      await _section(tester, state, 2);
      expect(find.text('Save profile'), findsOneWidget);
      expect(find.text('No ID documents yet'), findsOneWidget);
      expect(find.text('Save the purpose to preview the watermark.'), findsOneWidget);
    });

    testWidgets('Hunt with demo data ($name)', (tester) async {
      final share = RecordingShareService();
      final state = await buildDemoState(tester, share: share);
      await pumpApp(tester, state, size: size);

      await _section(tester, state, 0);
      expect(find.text('Ambient noise'), findsOneWidget);
      expect(find.text('B-1104, Tower B, Lodha Amara'), findsOneWidget);
      expect(find.text('Saved reading: 47 dB · Quiet'), findsOneWidget);

      // Live noise sample (fake mic: 48 dB) and network check (fake median 40 ms).
      await _tap(tester, find.text('Start 10 s sample'));
      expect(state.hunt.flats.first.noiseDb, 48);
      await _tap(tester, find.text('Run network check'));
      expect(find.text('40 ms'), findsOneWidget);
      // Inspection toggle.
      await _tap(tester, find.text('Unsure').first);
      expect(state.hunt.flats.first.stateOf(InspectionItem.waterPressure), CheckState.unknown);

      await _section(tester, state, 1);
      expect(find.text('Select & Move to Sign Stage'), findsNWidgets(3));
      expect(find.text('Best value'), findsOneWidget);
      expect(find.text('C-1502, Rustomjee Urbania'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('select_demo_flat_b1104')));
      expect(state.tenancy.stage, LifecycleStage.sign);
      expect(state.tenancy.prefill?.flatId, 'demo_flat_b1104');
      expect(state.nav.tab, AppTab.sign);

      await _section(tester, state, 2);
      expect(find.text('Aadhaar card (front)'), findsOneWidget);
      expect(find.text('Mask first 8 Aadhaar digits'), findsOneWidget);
      expect(find.textContaining('FOR FLAT VERIFICATION ONLY'), findsOneWidget);

      // Guided mask editor: the box starts on the Aadhaar number and is saved as a custom region.
      await _tap(tester, find.text('Adjust mask').first);
      expect(find.text('Also apply the standard first-8-digits box'), findsOneWidget);
      await _tap(tester, find.widgetWithText(FilledButton, 'Save'));
      expect(state.hunt.idDocs.first.maskRegions.single, MaskRegion.aadhaarFirst8Default);

      await tester.runAsync(() => state.services.entitlements.setDevUnlock(true));
      await tester.pumpAndSettle();
      final generate = find.text('Generate KYC Pack PDF');
      expect(generate, findsOneWidget);
      if (size == kMobile) {
        await tester.ensureVisible(generate);
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(generate);
          for (var i = 0; i < 100 && share.pdfs.isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        });
        await tester.pumpAndSettle();
        expect(share.pdfs.keys, contains('RentShield_KYC_Pack.pdf'));
        expectNoOverflow(tester);
      }
    });
  }
}
