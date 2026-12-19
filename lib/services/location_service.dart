import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import 'settings.dart';

class LocationService {
  // ---- Last known fix, shared across screens ----
  // The splash screen obtains the first fix during the welcome and
  // remembers it here, so the camera can seed its stamp/preview from
  // it immediately instead of showing "Getting GPS fix…" again while
  // its own position stream warms up.
  static Position? _lastPosition;
  static DateTime? _lastPositionAt;

  /// Most recent remembered position, or null if none yet this session.
  static Position? get cachedPosition => _lastPosition;

  /// When [cachedPosition] was fixed (the position's own timestamp),
  /// so callers can judge how stale the seed is.
  static DateTime? get cachedPositionAt => _lastPositionAt;

  /// Remember [p] as the latest fix. Older fixes never overwrite a
  /// newer one (e.g. a stale last-known position arriving late).
  static void rememberPosition(Position p) {
    final prev = _lastPosition;
    if (prev != null && p.timestamp.isBefore(prev.timestamp)) return;
    _lastPosition = p;
    _lastPositionAt = p.timestamp;
  }

  /// Fire-and-forget warm-up for a fresh fix: remembers the position
  /// and prefetches address, weather and sea-level elevation into
  /// their caches, so the camera's first stamp needs no network wait.
  /// Never throws and never blocks; offline simply leaves the caches
  /// empty and the camera retries on its normal schedule.
  static void prefetch(Position p) {
    rememberPosition(p);
    if (cachedAddressInfoFor(p.latitude, p.longitude) == null) {
      unawaited(addressInfo(p.latitude, p.longitude));
    }
    if (cachedWeatherFor(p.latitude, p.longitude) == null) {
      unawaited(weather(p.latitude, p.longitude));
    }
    // elevation() is already cache-first, so this is free when warm.
    unawaited(elevation(p.latitude, p.longitude));
  }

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

  // Last successful reverse geocode, so a prefetch during the splash
  // can seed the camera. Keyed implicitly by where/when it was fetched.
  static (String, String, String)? _lastAddressInfo;
  static double? _lastAddressLat, _lastAddressLon;
  static DateTime? _lastAddressAt;

  static void _rememberAddress(
      double lat, double lon, (String, String, String) info) {
    if (info.$1.isEmpty) return; // only successes are cached
    _lastAddressInfo = info;
    _lastAddressLat = lat;
    _lastAddressLon = lon;
    _lastAddressAt = DateTime.now();
  }

  /// Cached address info for a point within ~50 m of where it was
  /// fetched and less than 2 minutes old; null otherwise. Lets the
  /// camera seed its address/country from the splash prefetch.
  static (String, String, String)? cachedAddressInfoFor(
      double lat, double lon) {
    final info = _lastAddressInfo, at = _lastAddressAt;
    if (info == null || at == null) return null;
    if (DateTime.now().difference(at).inSeconds > 120) return null;
    if (Geolocator.distanceBetween(
            _lastAddressLat!, _lastAddressLon!, lat, lon) >
        50) {
      return null;
    }
    return info;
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
            'GPSCameraPro/2.0.5 (github.com/tayhidofficial/gps-camera-pro)'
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
        if (parts.isNotEmpty) {
          final info = (parts.join(', '), country, code);
          _rememberAddress(lat, lon, info);
          return info;
        }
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
      final info =
          (addr, p.country ?? '', (p.isoCountryCode ?? '').toUpperCase());
      _rememberAddress(lat, lon, info);
      return info;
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

  // Last successful weather fetch (splash prefetch seeds the camera).
  static Wx? _lastWeather;
  static double? _lastWeatherLat, _lastWeatherLon;
  static DateTime? _lastWeatherAt;

  /// Cached weather for a point within ~2 km of where it was fetched
  /// and less than 10 minutes old (matching the camera's refresh
  /// cadence); null otherwise.
  static Wx? cachedWeatherFor(double lat, double lon) {
    final wx = _lastWeather, at = _lastWeatherAt;
    if (wx == null || at == null) return null;
    if (DateTime.now().difference(at).inMinutes >= 10) return null;
    if (Geolocator.distanceBetween(
            _lastWeatherLat!, _lastWeatherLon!, lat, lon) >
        2000) {
      return null;
    }
    return wx;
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
      final wx = (
        (c['temperature_2m'] as num).toDouble(),
        (c['relative_humidity_2m'] as num).toDouble(),
        (c['surface_pressure'] as num).toDouble(),
        (c['wind_speed_10m'] as num).toDouble(),
        (c['wind_direction_10m'] as num).toDouble(),
      );
      _lastWeather = wx; // only successes are cached
      _lastWeatherLat = lat;
      _lastWeatherLon = lon;
      _lastWeatherAt = DateTime.now();
      return wx;
    } catch (_) {
      return null;
    }
  }
}
