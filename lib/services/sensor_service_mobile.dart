// Android/iOS implementation (selected via `if (dart.library.io)`).
import 'dart:async';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:noise_meter/noise_meter.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'sensor_service.dart';

SensorService createPlatformSensorService() => MobileSensorService();

class MobileSensorService extends SensorService {
  @override
  bool get supportsLiveNoise => true;
  @override
  bool get supportsCompass => true;
  @override
  bool get supportsGps => true;

  /// noise_meter requests microphone permission itself; audio is analysed in-memory, never stored.
  @override
  Stream<double> noiseDb() => NoiseMeter().noise.map((r) => r.meanDecibel).where((d) => d.isFinite);

  /// Limitation: flat-phone heading from raw magnetometer (no tilt compensation / declination).
  /// Good enough for "which way does the balcony face"; fuse with accelerometer if precision matters.
  @override
  Stream<double> compassHeading() => magnetometerEventStream().map((e) {
        final deg = math.atan2(e.y, e.x) * 180 / math.pi;
        return (90 - deg + 360) % 360;
      });

  @override
  Future<GpsFix?> currentLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return null;
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)),
      );
      return (lat: p.latitude, lng: p.longitude, accuracyM: p.accuracy);
    } catch (_) {
      return null;
    }
  }
}
