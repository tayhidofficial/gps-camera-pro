import 'dart:convert';
import 'dart:io' show Platform;
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import '../models/models.dart';
import 'settings.dart';

class LocationService {
  /// Settings for the real-time position stream (accuracy + update interval from Settings)
  static LocationSettings settingsFor(Settings s) {
    final acc = [
      LocationAccuracy.best,
      LocationAccuracy.high,
      LocationAccuracy.medium
    ][s.gpsAccuracy];
    if (Platform.isAndroid) {
      return AndroidSettings(
          accuracy: acc,
          distanceFilter: 0,
          intervalDuration: Duration(seconds: s.gpsInterval));
    }
    return LocationSettings(accuracy: acc, distanceFilter: 0);
  }

  static StampData build(Position p,
      {required double heading,
      required double mag,
      String address = '',
      Wx? wx,
      String author = '',
      String note = '',
      DateTime? capturedAt}) {
    final now = capturedAt ?? DateTime.now();
    final off = now.timeZoneOffset;
    final hh = off.inHours.abs().toString().padLeft(2, '0');
    final mm = (off.inMinutes.abs() % 60).toString().padLeft(2, '0');
    return StampData()
      ..lat = p.latitude
      ..lon = p.longitude
      ..alt = p.altitude
      ..acc = p.accuracy
      ..speed = p.speed < 0 ? 0 : p.speed
      ..heading = (heading + 360) % 360
      ..mag = mag
      ..address = address
      ..author = author
      ..note = note
      ..capturedAt = now
      ..date = DateFormat('dd MMM yyyy').format(now)
      ..time = DateFormat('hh:mm:ss a').format(now)
      ..tz = now.timeZoneName
      ..offset = '${off.isNegative ? '-' : '+'}$hh:$mm'
      ..applyWeather(wx);
  }

  static Future<String> address(double lat, double lon) async {
    try {
      final p = (await placemarkFromCoordinates(lat, lon)).first;
      return [
        p.street,
        p.subLocality,
        p.locality,
        p.subAdministrativeArea,
        p.administrativeArea,
        p.postalCode,
        p.country
      ].where((e) => e != null && e.isNotEmpty).toSet().join(', ');
    } catch (_) {
      return '';
    }
  }

  static Future<Wx?> weather(double lat, double lon) async {
    try {
      final u = Uri.parse(
          'https://api.open-meteo.com/v1/forecast?latitude=$lat&longitude=$lon'
          '&current=temperature_2m,relative_humidity_2m,surface_pressure,wind_speed_10m,wind_direction_10m');
      final r = await http.get(u).timeout(const Duration(seconds: 6));
      final c = jsonDecode(r.body)['current'];
      return (
        (c['temperature_2m'] as num).toDouble(),
        (c['relative_humidity_2m'] as num).toDouble(),
        (c['surface_pressure'] as num).toDouble(),
        (c['wind_speed_10m'] as num).toDouble(),
        (c['wind_direction_10m'] as num).toDouble(),
      );
    } catch (_) {
      return null;
    }
  }
}
