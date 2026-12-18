import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../features/attendance/attendance_repository.dart' show GeoPoint;
import 'capabilities.dart';

/// Why no position could be read; each has its own guidance in the UI (S-ATT-02).
enum LocationProblem { serviceDisabled, denied, deniedForever, unavailable }

class LocationException implements Exception {
  const LocationException(this.problem);
  final LocationProblem problem;
  @override
  String toString() => 'LocationException($problem)';
}

abstract class LocationService {
  /// One fix, asking for permission if needed. Throws [LocationException].
  Future<GeoPoint> current();

  /// Opens the OS settings page; false where impossible (Web — the browser decides).
  Future<bool> openSettings();
}

/// geolocator on Web / iOS / Android.
class GeolocatorLocationService implements LocationService {
  const GeolocatorLocationService();

  @override
  Future<GeoPoint> current() async {
    if (!await Geolocator.isLocationServiceEnabled()) throw const LocationException(LocationProblem.serviceDisabled);
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.deniedForever) throw const LocationException(LocationProblem.deniedForever);
    if (permission == LocationPermission.denied || permission == LocationPermission.unableToDetermine) {
      throw const LocationException(LocationProblem.denied);
    }
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
      );
      return GeoPoint(lat: p.latitude, lng: p.longitude, accuracyM: p.accuracy);
    } on Object {
      throw const LocationException(LocationProblem.unavailable);
    }
  }

  @override
  Future<bool> openSettings() async => PlatformCapabilities.current().gpsSettingsLink && await Geolocator.openAppSettings();
}

final locationServiceProvider = Provider<LocationService>((ref) => const GeolocatorLocationService());
