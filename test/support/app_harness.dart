// Widget-test harness: in-memory store, fake sensors/OCR/media/share, real JSON assets.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/app.dart';
import 'package:rentshield/services/share_service.dart';
import 'package:rentshield/state/app_services.dart';
import 'package:rentshield/state/app_state.dart';

const kMobile = Size(390, 844);
const kDesktop = Size(1440, 900);

AppState buildTestState({RecordingShareService? share}) {
  final services = AppServices.fake(
    rulesJson: File('assets/data/state_tenancy_rules.json').readAsStringSync(),
    trapsJson: File('assets/data/agreement_traps.json').readAsStringSync(),
    share: share,
    ocrText: 'Name: SURESH KULKARNI\nFlat No. B-1104, Tower B',
  );
  return AppState(services)..loadAll();
}

/// Fresh state with the "Demo Metro Tenancy" loaded (runs outside the fake-async zone
/// because demo loading generates images/hashes).
Future<AppState> buildDemoState(WidgetTester tester, {RecordingShareService? share}) async {
  final state = buildTestState(share: share);
  await tester.runAsync(state.loadDemo);
  return state;
}

/// Sets the logical viewport (devicePixelRatio 1) and resets it after the test.
void setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

Future<void> pumpApp(WidgetTester tester, AppState state, {Size size = kMobile}) async {
  setViewport(tester, size);
  await tester.pumpWidget(RentShieldApp(state: state));
  await tester.pumpAndSettle();
}

/// Fails the test if any RenderFlex overflow (or other FlutterError) was reported.
void expectNoOverflow(WidgetTester tester) {
  final e = tester.takeException();
  expect(e, isNull, reason: 'Unexpected exception/overflow: $e');
}
