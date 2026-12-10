import 'package:geolocator/geolocator.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:http/http.dart' as http;
import 'dart:convert';

class MapService {
  static const _apiKey = '__QODART_SECRET_d60f194d422d5905__';

  // In-memory cache for reverse geocoding results.
  // Key: rounded "lat,lng" (6 decimals ≈ ~0.11 m precision).
  // Value: (address, expiry timestamp).
  static const Duration _geocodeTtl = Duration(days: 7);
  static final Map<String, ({String? address, DateTime expiresAt})>
  _geocodeCache = {};

  static String _geoKey(double lat, double lng) =>
      '${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';

  /// Requests location permission and returns current [Position].
  /// Throws a [String] error message if permission denied or service disabled.
  ///
  /// macOS and Windows support the full permission flow, so we prompt the user
  /// there just like on mobile. Only Linux skips it (partial plugin support).
  static Future<Position> getCurrentLocation() async {
    final bool isLinux =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

    try {
      if (!isLinux) {
        bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
        if (!serviceEnabled) {
          throw 'Location services are disabled. Turn on Location Services in your system settings.';
        }

        LocationPermission permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          // Prompt the OS permission dialog (macOS / Windows / mobile).
          permission = await Geolocator.requestPermission();
          if (permission == LocationPermission.denied) {
            throw 'Location permission denied.';
          }
        }
        if (permission == LocationPermission.deniedForever) {
          throw 'Location permission permanently denied. Enable it in your system settings under Privacy & Security ▸ Location.';
        }
      }

      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
    } on MissingPluginException {
      // Native location plugin not registered in the running build.
      // Usually means the app needs a full rebuild after adding geolocator
      // (hot reload/restart does not register new platform plugins).
      throw 'Location is unavailable on this build. Please fully restart the app. '
          'You can still tap the map to select a location manually.';
    } on PlatformException catch (e) {
      throw e.message ?? 'Unable to get current location.';
    }
  }

  /// Reverse geocodes [lat]/[lng] to a human-readable address string.
  /// Returns null on failure. Results are cached in-memory for [_geocodeTtl].
  static Future<String?> getAddressFromLatLng(double lat, double lng) async {
    final key = _geoKey(lat, lng);
    final now = DateTime.now();
    final cached = _geocodeCache[key];
    if (cached != null && cached.expiresAt.isAfter(now)) {
      return cached.address;
    }

    final url = Uri.parse(
      'https://maps.googleapis.com/maps/api/geocode/json'
      '?latlng=$lat,$lng&key=$_apiKey',
    );
    String? address;
    try {
      final response = await http.get(url);
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final results = data['results'] as List?;
        if (results != null && results.isNotEmpty) {
          address = results.first['formatted_address'] as String?;
        }
      }
    } catch (e) {
      debugPrint('MapService.getAddressFromLatLng error: $e');
    }

    _geocodeCache[key] = (address: address, expiresAt: now.add(_geocodeTtl));
    return address;
  }

  /// Returns distance in meters between two lat/lng points.
  static double distanceBetween(
    double startLat,
    double startLng,
    double endLat,
    double endLng,
  ) => Geolocator.distanceBetween(startLat, startLng, endLat, endLng);

  /// Requests location permission silently (call after login).
  /// Returns the granted [LocationPermission].
  ///
  /// Prompts on macOS, Windows and mobile. Skips Linux (partial support).
  /// Never throws — returns [LocationPermission.denied] on any failure so the
  /// post-login flow is not interrupted.
  static Future<LocationPermission> requestPermission() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
      return LocationPermission.always;
    }

    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      return permission;
    } on MissingPluginException {
      return LocationPermission.denied;
    } on PlatformException catch (e) {
      debugPrint('MapService.requestPermission error: ${e.message}');
      return LocationPermission.denied;
    }
  }
}
