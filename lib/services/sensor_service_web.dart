// Web implementation: no microphone dB / magnetometer -> UI shows manual entry.
// Browser geolocation works through geolocator_web.
import 'package:geolocator/geolocator.dart';

import 'sensor_service.dart';

SensorService createPlatformSensorService() => WebSensorService();

class WebSensorService extends SensorService {
  @override
  bool get supportsLiveNoise => false;
  @override
  bool get supportsCompass => false;
  @override
  bool get supportsGps => true;

  @override
  Stream<double> noiseDb() => const Stream.empty();
  @override
  Stream<double> compassHeading() => const Stream.empty();

  @override
  Future<GpsFix?> currentLocation() async {
    try {
      final p = await Geolocator.getCurrentPosition();
      return (lat: p.latitude, lng: p.longitude, accuracyM: p.accuracy);
    } catch (_) {
      return null;
    }
  }
}
