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
    ][s.gpsAccuracy.clamp(0, 2)];
    if (Platform.isAndroid) {
      return AndroidSettings(
          accuracy: acc,
          distanceFilter: 0,
          intervalDuration: Duration(seconds: s.gpsInterval.clamp(1, 60)));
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
      String country = '',
      String countryCode = '',
      double? elevation,
      double? aqi,
      DateTime? capturedAt}) {
    final now = capturedAt ?? DateTime.now();
    final off = now.timeZoneOffset;
    final hh = off.inHours.abs().toString().padLeft(2, '0');
    final mm = (off.inMinutes.abs() % 60).toString().padLeft(2, '0');
    return StampData()
      ..lat = p.latitude
      ..lon = p.longitude
      // Sea-level elevation when known; raw GPS altitude is measured from
      // the WGS84 ellipsoid and reads tens of metres too high in Bangladesh.
      ..alt = elevation ?? p.altitude
      ..altIsSeaLevel = elevation != null
      ..acc = p.accuracy
      ..speed = p.speed < 0 ? 0 : p.speed
      ..heading = (heading + 360) % 360
      ..mag = mag
      ..address = address
      ..author = author
      ..note = note
      ..country = country
      ..countryCode = countryCode
      ..capturedAt = now
      ..date = DateFormat('dd MMM yyyy').format(now)
      ..time = DateFormat('hh:mm:ss a').format(now)
      ..tz = now.timeZoneName
      ..offset = '${off.isNegative ? '-' : '+'}$hh:$mm'
      ..aqi = aqi
      ..applyWeather(wx);
  }

  /// Reverse geocode in English (Nominatim), with the platform geocoder as
  /// fallback. Returns (address, country, ISO country code).
  static Future<(String, String, String)> addressInfo(
      double lat, double lon) async {
    try {
      final u = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': '$lat',
        'lon': '$lon',
        'zoom': '16',
        'addressdetails': '1',
        'accept-language': 'en',
      });
      final r = await http.get(u, headers: {
        'User-Agent':
            'GPSCameraPro/2.0.0 (github.com/tayhidofficial/gps-camera-pro)'
      }).timeout(const Duration(seconds: 5));
      if (r.statusCode == 200) {
        final j = jsonDecode(r.body) as Map<String, dynamic>;
        final a = j['address'] is Map ? j['address'] as Map : const {};
        String part(String k) => a[k] is String ? (a[k] as String).trim() : '';
        final country = part('country');
        final code = part('country_code').toUpperCase();
        final parts = <String>[
          [part('house_number'), part('road')]
              .where((e) => e.isNotEmpty)
              .join(' '),
          part('suburb').isNotEmpty ? part('suburb') : part('neighbourhood'),
          part('village').isNotEmpty
              ? part('village')
              : part('town').isNotEmpty
                  ? part('town')
                  : part('city'),
          part('county'),
          part('state'),
          part('postcode'),
          country,
        ].where((e) => e.isNotEmpty).toSet().toList();
        if (parts.isNotEmpty) return (parts.join(', '), country, code);
      }
    } catch (_) {}
    try {
      final p = (await placemarkFromCoordinates(lat, lon)).first;
      final addr = [
        p.street,
        p.subLocality,
        p.locality,
        p.subAdministrativeArea,
        p.administrativeArea,
        p.postalCode,
        p.country
      ].where((e) => e != null && e.isNotEmpty).toSet().join(', ');
      return (addr, p.country ?? '', (p.isoCountryCode ?? '').toUpperCase());
    } catch (_) {
      return ('', '', '');
    }
  }

  static Future<String> address(double lat, double lon) async =>
      (await addressInfo(lat, lon)).$1;

  // Sea-level elevation cache, keyed by coordinates rounded to 3 decimals
  // (~100 m), so repeated shots in one place need no extra request.
  static final _elevCache = <String, double?>{};

  static String _elevKey(double lat, double lon) =>
      '${lat.toStringAsFixed(3)},${lon.toStringAsFixed(3)}';

  /// Cached elevation without a network request (null if not fetched yet).
  static double? cachedElevation(double lat, double lon) =>
      _elevCache[_elevKey(lat, lon)];

  /// Ground elevation above sea level from Open-Meteo (free, no key).
  static Future<double?> elevation(double lat, double lon) async {
    final key = _elevKey(lat, lon);
    if (_elevCache.containsKey(key)) return _elevCache[key];
    try {
      final u = Uri.https('api.open-meteo.com', '/v1/elevation',
          {'latitude': '$lat', 'longitude': '$lon'});
      final r = await http.get(u).timeout(const Duration(seconds: 5));
      if (r.statusCode != 200) return null;
      final list = jsonDecode(r.body)['elevation'];
      if (list is! List || list.isEmpty || list.first is! num) return null;
      final v = (list.first as num).toDouble();
      if (_elevCache.length > 64) _elevCache.clear();
      _elevCache[key] = v; // only successes are cached; offline retries later
      return v;
    } catch (_) {
      return null;
    }
  }

  // US AQI cache, keyed by coordinates rounded to 2 decimals (~1 km);
  // air quality is regional, so one fetch serves nearby shots.
  static final _aqiCache = <String, double?>{};

  static String _aqiKey(double lat, double lon) =>
      '${lat.toStringAsFixed(2)},${lon.toStringAsFixed(2)}';

  /// Cached AQI without a network request (null if not fetched yet).
  static double? cachedAqi(double lat, double lon) =>
      _aqiCache[_aqiKey(lat, lon)];

  /// US AQI from Open-Meteo air quality (free, no key). Null offline.
  static Future<double?> airQuality(double lat, double lon) async {
    final key = _aqiKey(lat, lon);
    if (_aqiCache.containsKey(key)) return _aqiCache[key];
    try {
      final u = Uri.https('air-quality-api.open-meteo.com', '/v1/air-quality',
          {'latitude': '$lat', 'longitude': '$lon', 'current': 'us_aqi'});
      final r = await http.get(u).timeout(const Duration(seconds: 5));
      if (r.statusCode != 200) return null;
      final cur = jsonDecode(r.body)['current'];
      final raw = cur is Map ? cur['us_aqi'] : null;
      if (raw is! num) return null;
      final v = raw.toDouble();
      if (_aqiCache.length > 64) _aqiCache.clear();
      _aqiCache[key] = v; // only successes are cached; offline retries later
      return v;
    } catch (_) {
      return null;
    }
  }

  static Future<Wx?> weather(double lat, double lon) async {
    try {
      final u = Uri.parse(
          'https://api.open-meteo.com/v1/forecast?latitude=$lat&longitude=$lon'
          '&current=temperature_2m,relative_humidity_2m,surface_pressure,wind_speed_10m,wind_direction_10m');
      final r = await http.get(u).timeout(const Duration(seconds: 6));
      if (r.statusCode != 200) return null;
      final c = jsonDecode(r.body)['current'];
      if (c is! Map) return null;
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
