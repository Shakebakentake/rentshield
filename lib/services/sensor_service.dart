// Platform-safe sensor abstraction. Shared UI imports ONLY this file.
// Android/iOS get live microphone dB, magnetometer compass and GPS (sensor_service_mobile.dart);
// Web gets manual entry + browser geolocation (sensor_service_web.dart). No dart:io here.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'sensor_service_web.dart' if (dart.library.io) 'sensor_service_mobile.dart' as platform;

typedef GpsFix = ({double lat, double lng, double? accuracyM});

class LatencyResult {
  const LatencyResult({required this.samplesMs, required this.target});
  final List<int> samplesMs;
  final Uri target;

  /// Median of successful samples, null if every probe failed (offline).
  int? get medianMs {
    if (samplesMs.isEmpty) return null;
    final s = [...samplesMs]..sort();
    return s[s.length ~/ 2];
  }
}

abstract class SensorService {
  bool get supportsLiveNoise;
  bool get supportsCompass;
  bool get supportsGps;

  /// Live ambient level in dB(A)-approx. Only valid when [supportsLiveNoise].
  Stream<double> noiseDb();

  /// Heading in degrees 0..360 (0 = North). Only valid when [supportsCompass].
  Stream<double> compassHeading();

  /// One-shot location fix (asks permission). Null when denied/unavailable.
  Future<GpsFix?> currentLocation();

  /// User-triggered latency probe. Never runs in the background.
  Future<LatencyResult> pingLatency({int samples = 3}) async {
    // Web: same-origin request avoids CORS. Mobile: Google's tiny 204 endpoint.
    final base = kIsWeb ? Uri.base.resolve('favicon.png') : Uri.parse('https://www.gstatic.com/generate_204');
    final results = <int>[];
    for (var i = 0; i < samples; i++) {
      final target = base.replace(queryParameters: {'rs': '${DateTime.now().microsecondsSinceEpoch}'});
      final sw = Stopwatch()..start();
      try {
        await http.head(target).timeout(const Duration(seconds: 4));
        results.add(sw.elapsedMilliseconds);
      } catch (_) {
        // Offline or blocked: skip this sample.
      }
    }
    return LatencyResult(samplesMs: results, target: base);
  }
}

SensorService createSensorService() => platform.createPlatformSensorService();

/// Deterministic fake for widget tests and demos.
class FakeSensorService extends SensorService {
  FakeSensorService({this.db = 48, this.heading = 92, this.fix = (lat: 19.0760, lng: 72.8777, accuracyM: 8.0)});
  final double db;
  final double heading;
  final GpsFix? fix;

  @override
  bool get supportsLiveNoise => true;
  @override
  bool get supportsCompass => true;
  @override
  bool get supportsGps => true;

  @override
  Stream<double> noiseDb() => Stream.value(db);
  @override
  Stream<double> compassHeading() => Stream.value(heading);
  @override
  Future<GpsFix?> currentLocation() async => fix;
  @override
  Future<LatencyResult> pingLatency({int samples = 3}) async =>
      LatencyResult(samplesMs: const [38, 42, 40], target: Uri.parse('https://example.test'));
}
