import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

enum LocationLookupStatus {
  success,
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
  unavailable,
}

class LocationLookupResult {
  const LocationLookupResult({required this.status, this.placemark});

  final LocationLookupStatus status;
  final Placemark? placemark;
}

class CurrentLocationService {
  const CurrentLocationService._();

  static Future<String?> loadDisplayLocation() async {
    final place = await loadCurrentPlacemark(accuracy: LocationAccuracy.low);
    return place == null ? null : _formatPlacemark(place);
  }

  static Future<Placemark?> loadCurrentPlacemark({
    LocationAccuracy accuracy = LocationAccuracy.high,
  }) async {
    final result = await loadCurrentPlacemarkDetailed(accuracy: accuracy);
    return result.placemark;
  }

  static Future<LocationLookupResult> loadCurrentPlacemarkDetailed({
    LocationAccuracy accuracy = LocationAccuracy.high,
  }) async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return const LocationLookupResult(
          status: LocationLookupStatus.serviceDisabled,
        );
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        return const LocationLookupResult(
          status: LocationLookupStatus.permissionDeniedForever,
        );
      }
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return const LocationLookupResult(
          status: LocationLookupStatus.permissionDenied,
        );
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: accuracy,
          timeLimit: const Duration(seconds: 10),
        ),
      );

      final placemarks = await Geocoding().placemarkFromCoordinates(
        position.latitude,
        position.longitude,
      );
      if (placemarks.isEmpty) {
        return const LocationLookupResult(
          status: LocationLookupStatus.unavailable,
        );
      }
      return LocationLookupResult(
        status: LocationLookupStatus.success,
        placemark: placemarks.first,
      );
    } catch (_) {
      return const LocationLookupResult(
        status: LocationLookupStatus.unavailable,
      );
    }
  }

  static Future<bool> openLocationSettings() =>
      Geolocator.openLocationSettings();

  static Future<bool> openAppSettings() => Geolocator.openAppSettings();

  static String? _formatPlacemark(Placemark placemark) {
    final parts = <String?>[
      _firstNonEmpty([
        placemark.locality,
        placemark.subAdministrativeArea,
        placemark.subLocality,
      ]),
      _firstNonEmpty([placemark.administrativeArea, placemark.country]),
    ].whereType<String>().toList();

    if (parts.isEmpty) return null;
    return parts.toSet().join(', ');
  }

  static String? _firstNonEmpty(List<String?> values) {
    for (final value in values) {
      final normalized = value?.trim();
      if (normalized != null && normalized.isNotEmpty) return normalized;
    }
    return null;
  }
}
