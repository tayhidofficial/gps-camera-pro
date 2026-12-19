import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'settings.dart';

/// Offline map tiles: a persistent on-disk cache under
/// `<app documents>/offline_tiles/<layer>/<z>/<x>/<y>.png`.
///
/// Layers: `osm_0` OpenStreetMap street, `esri_1` Esri World Imagery
/// satellite, `carto_0` Carto Voyager (user's free key), `google_0` /
/// `google_1` Google Static Maps centred images (user's own key, cached
/// by rounded coordinates under `google_<type>/<zoom>/<lat>_<lon>.png`,
/// zoom included so a zoom change never serves a stale-zoom image as
/// fresh; older-zoom images remain readable as an offline fallback).
///
/// Every tile the stamp/gallery uses is auto-cached here, so revisiting
/// an area works with no internet. "Download this area" pre-fetches
/// street + satellite tiles around the current GPS position; it only
/// bulk-downloads the free OSM/Esri layers (Carto/Google terms do not
/// allow bulk offline download — their tiles are only auto-cached as
/// they are used).
class OfflineMapService {
  static const userAgent = 'GPSCameraPro/2.0.3';
  static const maxDownloadTiles = 600;
  static const minZoom = 13;
  // Bulk area downloads still top out at z16 (tile-count cap); the
  // stamp/live mini-map target zoom below is closer, and falls back
  // to these cached lower zooms (crop-scaled) when offline.
  static const maxZoom = 16;

  /// Mini-map target zoom (stamp + live preview + prefetch, one
  /// source of truth): satellite z18 for Esri World Imagery and
  /// Google hybrid, street z18 for OSM, Carto Voyager and Google
  /// roadmap — a close-up where buildings/roads are identifiable,
  /// one level (2x linear) closer than the old z17. Satellite z19
  /// was rejected: Esri imagery gaps/upscaling are common there.
  static const satelliteZoom = 18;
  static const streetZoom = 18;

  static int mapZoomFor(Settings s) =>
      s.mapType == 1 ? satelliteZoom : streetZoom;

  static int zoomForLayer(String layer) =>
      layer.endsWith('_1') ? satelliteZoom : streetZoom;

  static Directory? _rootCache;

  static Future<Directory> root() async {
    final cached = _rootCache;
    if (cached != null) return cached;
    final d = Directory(
        '${(await getApplicationDocumentsDirectory()).path}/offline_tiles');
    if (!await d.exists()) await d.create(recursive: true);
    return _rootCache = d;
  }

  /// Effective tile layer for the current settings. Mirrors the stamp:
  /// Google when provider 2 with a key; satellite is Esri unless Google;
  /// Carto street when provider 1 with a key; otherwise OSM street.
  static String layerFor(Settings s) {
    if (s.mapProvider == 2 && s.googleKey.trim().isNotEmpty) {
      return 'google_${s.mapType == 1 ? 1 : 0}';
    }
    if (s.mapType == 1) return 'esri_1';
    if (s.mapProvider == 1 && s.cartoKey.trim().isNotEmpty) return 'carto_0';
    return 'osm_0';
  }

  static bool isGoogle(String layer) => layer.startsWith('google_');

  static Future<File> tileFile(String layer, int z, int x, int y) async =>
      File('${(await root()).path}/$layer/$z/$x/$y.png');

  static Future<File> googleFile(double lat, double lon, int mapType,
      {int zoom = satelliteZoom}) async {
    String fmt(double v) =>
        v.toStringAsFixed(4).replaceAll('-', 'm').replaceAll('.', '_');
    return File('${(await root()).path}/google_${mapType == 1 ? 1 : 0}/$zoom/'
        '${fmt(lat)}_${fmt(lon)}.png');
  }

  /// PNG/JPEG magic check so a truncated/corrupt cache file is treated
  /// as missing instead of breaking the stamp.
  static bool looksLikeImage(Uint8List b) {
    if (b.length < 8) return false;
    final png = b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;
    final jpg = b[0] == 0xFF && b[1] == 0xD8;
    return png || jpg;
  }

  static Future<Uint8List?> _readFile(File f) async {
    try {
      if (!await f.exists()) return null;
      final b = await f.readAsBytes();
      if (!looksLikeImage(b)) {
        // Corrupt/partial file: delete so it can be refetched online.
        try {
          await f.delete();
        } catch (_) {}
        return null;
      }
      return b;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeFile(File f, List<int> bytes) async {
    try {
      await f.parent.create(recursive: true);
      // Write to a temp name first so a killed app cannot leave a
      // half-written tile that later looks valid.
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(f.path);
    } catch (_) {
      // Cache write failure must never break capture/stamping.
    }
  }

  static Future<Uint8List?> readTile(String layer, int z, int x, int y) async =>
      _readFile(await tileFile(layer, z, x, y));

  static Future<void> writeTile(
          String layer, int z, int x, int y, List<int> bytes) async =>
      _writeFile(await tileFile(layer, z, x, y), bytes);

  static Future<Uint8List?> readGoogle(double lat, double lon, int mapType,
          {int zoom = satelliteZoom}) async =>
      _readFile(await googleFile(lat, lon, mapType, zoom: zoom));

  static Future<void> writeGoogle(
          double lat, double lon, int mapType, List<int> bytes,
          {int zoom = satelliteZoom}) async =>
      _writeFile(await googleFile(lat, lon, mapType, zoom: zoom), bytes);

  static Uri tileUrl(String layer, int z, int x, int y,
      {String cartoKey = ''}) {
    switch (layer) {
      case 'esri_1':
        // Esri World Imagery: note the {z}/{y}/{x} order.
        return Uri.parse('https://server.arcgisonline.com/ArcGIS/rest/'
            'services/World_Imagery/MapServer/tile/$z/$y/$x');
      case 'carto_0':
        return Uri.parse('https://basemaps.cartocdn.com/rastertiles/'
            'voyager/$z/$x/$y.png'
            '?key=${Uri.encodeQueryComponent(cartoKey.trim())}');
      default:
        return Uri.parse('https://tile.openstreetmap.org/$z/$x/$y.png');
    }
  }

  /// Disk-first tile bytes: cached copy if present (works offline),
  /// otherwise one network fetch that is saved to disk for next time.
  /// Returns null offline with nothing cached. Never throws.
  static Future<Uint8List?> fetchTileBytes(String layer, int z, int x, int y,
      {String cartoKey = '',
      Duration timeout = const Duration(seconds: 4)}) async {
    final cached = await readTile(layer, z, x, y);
    if (cached != null) return cached;
    try {
      final r = await http.get(tileUrl(layer, z, x, y, cartoKey: cartoKey),
          headers: {'User-Agent': userAgent}).timeout(timeout);
      if (r.statusCode != 200 || !looksLikeImage(r.bodyBytes)) return null;
      await writeTile(layer, z, x, y, r.bodyBytes);
      return r.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  // ---- Area download planning -------------------------------------------

  /// Fractional Web-Mercator tile coordinates at zoom [z].
  static (double, double) tileFraction(double lat, double lon, int z) {
    final n = (1 << z).toDouble();
    final clat = lat.clamp(-85.0511, 85.0511).toDouble();
    final clon = ((lon + 180) % 360 + 360) % 360 - 180;
    final xf = (clon + 180) / 360 * n;
    final lr = clat * pi / 180;
    final yf = (1 - log(tan(lr) + 1 / cos(lr)) / pi) / 2 * n;
    return (xf, yf);
  }

  /// Inclusive tile index range covering [radiusKm] around a point at
  /// zoom [z]. Longitude range widens with latitude; indices clamp to
  /// the valid tile grid (no antimeridian wrap — same as gallery map).
  static ({int x0, int x1, int y0, int y1}) tileRange(
      double lat, double lon, double radiusKm, int z) {
    final dLat = radiusKm / 111.32;
    final cosLat = max(cos(lat.clamp(-85.0, 85.0) * pi / 180), 0.01);
    final dLon = radiusKm / (111.32 * cosLat);
    final (x0f, y1f) = tileFraction(lat - dLat, lon - dLon, z);
    final (x1f, y0f) = tileFraction(lat + dLat, lon + dLon, z);
    final maxT = (1 << z) - 1;
    return (
      x0: x0f.floor().clamp(0, maxT),
      x1: x1f.floor().clamp(0, maxT),
      y0: y0f.floor().clamp(0, maxT),
      y1: y1f.floor().clamp(0, maxT),
    );
  }

  /// A bounded download plan: zooms [minZoom]..[topZoom] for each layer,
  /// where topZoom is the highest zoom whose full-coverage tile count
  /// (all layers, all zooms) stays within [maxDownloadTiles]. Bigger
  /// radius / both layers therefore trade top zoom for coverage; the
  /// stamp falls back to a lower cached zoom when its z18 target
  /// is not cached.
  static OfflinePlan plan(
      double lat, double lon, double radiusKm, List<String> layers) {
    // Extreme latitudes widen the longitude range hugely; shrink the
    // radius until even minZoom fits the cap, so a plan can never
    // exceed maxDownloadTiles.
    var radius = radiusKm;
    while (radius > 0.25) {
      final r = tileRange(lat, lon, radius, minZoom);
      if ((r.x1 - r.x0 + 1) * (r.y1 - r.y0 + 1) * layers.length <=
          maxDownloadTiles) {
        break;
      }
      radius /= 2;
    }
    var topZoom = minZoom;
    for (var z = maxZoom; z >= minZoom; z--) {
      var total = 0;
      for (var zz = minZoom; zz <= z; zz++) {
        final r = tileRange(lat, lon, radius, zz);
        total += (r.x1 - r.x0 + 1) * (r.y1 - r.y0 + 1) * layers.length;
      }
      if (total <= maxDownloadTiles) {
        topZoom = z;
        break;
      }
    }
    final jobs = <(String, int, int, int)>[];
    var estBytes = 0;
    for (final layer in layers) {
      // Rough average tile sizes for the estimate shown to the user.
      final avg = layer == 'esri_1' ? 32000 : 16000;
      for (var z = minZoom; z <= topZoom; z++) {
        final r = tileRange(lat, lon, radius, z);
        for (var x = r.x0; x <= r.x1; x++) {
          for (var y = r.y0; y <= r.y1; y++) {
            jobs.add((layer, z, x, y));
            estBytes += avg;
          }
        }
      }
    }
    return OfflinePlan(
        jobs: jobs,
        topZoom: topZoom,
        layers: layers,
        estBytes: estBytes,
        radiusKm: radius);
  }

  /// Downloads a plan with polite concurrency (4), skipping tiles that
  /// are already cached. [isCancelled] is polled between tiles.
  /// Returns (downloaded, skipped, failed, cancelled).
  static Future<(int, int, int, bool)> download(
    OfflinePlan plan, {
    required void Function(int done, int total) onProgress,
    required bool Function() isCancelled,
  }) async {
    var next = 0, done = 0, downloaded = 0, skipped = 0, failed = 0;
    Future<void> worker() async {
      while (true) {
        if (isCancelled()) return;
        final i = next++;
        if (i >= plan.jobs.length) return;
        final (layer, z, x, y) = plan.jobs[i];
        if (await readTile(layer, z, x, y) != null) {
          skipped++;
        } else {
          final b = await fetchTileBytes(layer, z, x, y,
              timeout: const Duration(seconds: 10));
          if (b != null) {
            downloaded++;
          } else {
            failed++;
          }
        }
        done++;
        onProgress(done, plan.jobs.length);
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    return (downloaded, skipped, failed, isCancelled());
  }

  /// (tile count, total bytes) of everything cached on disk.
  static Future<(int, int)> stats() async {
    var count = 0, bytes = 0;
    try {
      final d = await root();
      await for (final e in d.list(recursive: true, followLinks: false)) {
        if (e is File && e.path.endsWith('.png')) {
          count++;
          try {
            bytes += await e.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return (count, bytes);
  }

  /// Auto-cached tiles must not grow forever: past 300 MB, delete the
  /// oldest tiles until back under 250 MB. Called from Settings.
  static Future<void> pruneIfNeeded() async {
    try {
      final d = await root();
      final files = <(File, int, DateTime)>[];
      var total = 0;
      await for (final e in d.list(recursive: true, followLinks: false)) {
        if (e is File && e.path.endsWith('.png')) {
          try {
            final st = await e.stat();
            files.add((e, st.size, st.modified));
            total += st.size;
          } catch (_) {}
        }
      }
      const cap = 300 * 1024 * 1024, target = 250 * 1024 * 1024;
      if (total <= cap) return;
      files.sort((a, b) => a.$3.compareTo(b.$3));
      for (final f in files) {
        if (total <= target) break;
        try {
          await f.$1.delete();
          total -= f.$2;
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<void> clear() async {
    try {
      final d = await root();
      if (await d.exists()) await d.delete(recursive: true);
      await d.create(recursive: true);
    } catch (_) {}
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class OfflinePlan {
  final List<(String, int, int, int)> jobs;
  final int topZoom;
  final List<String> layers;
  final int estBytes;

  /// Effective radius (may be shrunk at extreme latitudes to fit cap).
  final double radiusKm;
  const OfflinePlan(
      {required this.jobs,
      required this.topZoom,
      required this.layers,
      required this.estBytes,
      required this.radiusKm});
}
