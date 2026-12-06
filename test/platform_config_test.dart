// Static verification of Android/iOS build settings (runs on machines without the Android SDK).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android: compileSdk 36, targetSdk 36, minSdk 24, Devanagari OCR model', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains(RegExp(r'compileSdk\s*=\s*36\b')));
    expect(gradle, contains(RegExp(r'targetSdk\s*=\s*36\b')));
    expect(gradle, contains(RegExp(r'minSdk\s*=\s*24\b')));
    expect(gradle, contains('com.google.mlkit:text-recognition-devanagari'));
  });

  test('Android manifest declares only the needed foreground permissions', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    for (final p in ['INTERNET', 'RECORD_AUDIO', 'CAMERA', 'ACCESS_FINE_LOCATION', 'ACCESS_COARSE_LOCATION']) {
      expect(manifest, contains('android.permission.$p'), reason: p);
    }
    expect(manifest, isNot(contains('ACCESS_BACKGROUND_LOCATION')));
    expect(manifest, isNot(contains('READ_CONTACTS')));
  });

  test('iOS: deployment target 16 and privacy usage strings', () {
    expect(File('ios/Podfile').readAsStringSync(), contains("platform :ios, '16.0'"));
    final pbx = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(pbx, isNot(contains('IPHONEOS_DEPLOYMENT_TARGET = 15.0')));
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    for (final k in [
      'NSMicrophoneUsageDescription',
      'NSCameraUsageDescription',
      'NSPhotoLibraryUsageDescription',
      'NSLocationWhenInUseUsageDescription',
    ]) {
      expect(plist, contains(k), reason: k);
    }
  });
}
