import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Result of testing a user-supplied map API key. [message] is safe to
/// show in the UI — it never contains the key itself.
class ApiTestResult {
  final bool ok;
  final String message;
  const ApiTestResult(this.ok, this.message);
}

/// Real connection tests for the optional Carto / Google map keys.
/// Each test makes one tiny request exactly like the stamp mini-map
/// does, so "Connected" means the stamp will really get tiles.
class MapApiService {
  static const _timeout = Duration(seconds: 8);
  static const _headers = {'User-Agent': 'GPSCameraPro/2.0.3'};

  /// Carto Voyager raster tile over Rajshahi (z14). Success is
  /// 200 image/png. (Checked 2026-12-18: Carto's CDN currently serves
  /// the tile even with an invalid key, so Connected proves tiles are
  /// reachable/working; if Carto enforces keys, 401/403 is handled.)
  static Future<ApiTestResult> testCarto(String key) async {
    final url = Uri.parse(
        'https://basemaps.cartocdn.com/rastertiles/voyager/14/12246/7064.png'
        '?key=${Uri.encodeQueryComponent(key.trim())}');
    try {
      final r = await http.get(url, headers: _headers).timeout(_timeout);
      final type = r.headers['content-type'] ?? '';
      if (r.statusCode == 200 && type.startsWith('image/')) {
        return const ApiTestResult(true, 'Carto Voyager tiles are working.');
      }
      if (r.statusCode == 401 || r.statusCode == 403) {
        return ApiTestResult(false,
            'Invalid Carto API key (HTTP ${r.statusCode}). Check the key from your email.');
      }
      return ApiTestResult(
          false, 'Carto returned HTTP ${r.statusCode}. Try again later.');
    } on TimeoutException {
      return const ApiTestResult(
          false, 'No response in 8 s — check your internet connection.');
    } catch (_) {
      return const ApiTestResult(
          false, 'Network error — check your internet connection.');
    }
  }

  /// Google Static Maps 64x64 image. Success is 200 image/*; failures
  /// come back as 403 with a text/JSON explanation (API not enabled,
  /// billing not active, key restrictions, invalid key…).
  static Future<ApiTestResult> testGoogle(String key) async {
    final url = Uri.https('maps.googleapis.com', '/maps/api/staticmap', {
      'center': '24.031856,89.098959',
      'zoom': '14',
      'size': '64x64',
      'key': key.trim(),
    });
    try {
      final r = await http.get(url, headers: _headers).timeout(_timeout);
      final type = r.headers['content-type'] ?? '';
      if (r.statusCode == 200 && type.startsWith('image/')) {
        return const ApiTestResult(true, 'Google Static Maps is working.');
      }
      // Error body is plain text or JSON; surface a short, key-free hint.
      var hint = '';
      try {
        final body = utf8.decode(r.bodyBytes, allowMalformed: true).trim();
        final lower = body.toLowerCase();
        if (lower.contains('not activated') ||
            lower.contains('not enabled') ||
            lower.contains('has not been used')) {
          hint = 'Enable the Maps Static API in Google Cloud.';
        } else if (lower.contains('billing')) {
          hint = 'Billing is not active on the Google Cloud project.';
        } else if (lower.contains('api key not valid') ||
            lower.contains('invalid') && lower.contains('key')) {
          hint = 'The API key is invalid.';
        } else if (lower.contains('referer') ||
            lower.contains('restriction') ||
            lower.contains('not authorized')) {
          hint = 'Key restrictions block this app — allow Android apps / '
              'no restriction for testing.';
        } else if (body.isNotEmpty && body.length <= 160) {
          hint = body
              .replaceAll(key.trim(), '•••')
              .replaceAll(RegExp(r'\s+'), ' ');
        }
      } catch (_) {}
      return ApiTestResult(
          false,
          'Google returned HTTP ${r.statusCode}.'
          '${hint.isEmpty ? '' : ' $hint'}');
    } on TimeoutException {
      return const ApiTestResult(
          false, 'No response in 8 s — check your internet connection.');
    } catch (_) {
      return const ApiTestResult(
          false, 'Network error — check your internet connection.');
    }
  }
}
