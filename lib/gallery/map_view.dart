import 'dart:io';
import 'dart:typed_data';
import 'dart:math';
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/offline_map_service.dart';

/// Lightweight map of gallery photos: OpenStreetMap tiles stitched into a
/// 4x4 grid, pins projected with Web-Mercator math, pan/zoom via
/// InteractiveViewer. Tiles come from the offline disk cache first (and
/// are auto-cached after a network fetch), so the map also works with
/// no internet in downloaded/visited areas. No map SDK dependency.
class GalleryMapView extends StatelessWidget {
  final List<PhotoRecord> items;
  final void Function(PhotoRecord) onTapPin;
  const GalleryMapView(
      {super.key, required this.items, required this.onTapPin});

  static double _x(double lon, int z) => (lon + 180) / 360 * (1 << z) * 256;
  static double _y(double lat, int z) {
    final r = lat.clamp(-85.0, 85.0) * pi / 180;
    return (1 - log(tan(r) + 1 / cos(r)) / pi) / 2 * (1 << z) * 256;
  }

  @override
  Widget build(BuildContext context) {
    // Cap pins rendered to keep scrolling/zooming smooth on huge galleries.
    final pts = items
        .where((r) =>
            (r.lat != 0 || r.lon != 0) &&
            r.lat >= -90 &&
            r.lat <= 90 &&
            r.lon >= -180 &&
            r.lon <= 180)
        .take(200)
        .toList();
    if (pts.isEmpty) {
      return const Center(
          child: Padding(
        padding: EdgeInsets.all(24),
        child: Text('No photos with GPS coordinates yet',
            textAlign: TextAlign.center),
      ));
    }
    var minLat = 90.0, maxLat = -90.0, minLon = 180.0, maxLon = -180.0;
    for (final r in pts) {
      minLat = min(minLat, r.lat);
      maxLat = max(maxLat, r.lat);
      minLon = min(minLon, r.lon);
      maxLon = max(maxLon, r.lon);
    }
    // Pick a zoom where the bounds roughly fit a 4-tile-wide canvas.
    final spanLon = max(maxLon - minLon, 0.002);
    final spanLat = max(maxLat - minLat, 0.002);
    var z =
        min(log(360 / spanLon) / log(2), log(180 / spanLat) / log(2)).floor();
    z = z.clamp(3, 17).toInt();
    final cx = _x((minLon + maxLon) / 2, z);
    final cy = _y((minLat + maxLat) / 2, z);
    const tiles = 4, size = tiles * 256.0;
    final originX = cx - size / 2, originY = cy - size / 2;
    final tileX0 = (originX / 256).floor(), tileY0 = (originY / 256).floor();
    final maxTile = (1 << z) - 1;

    return Column(children: [
      Expanded(
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 4,
          // Fit the whole 4x4-tile canvas initially; zoom from there.
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: size,
              height: size,
              child: Stack(children: [
                for (var ty = 0; ty < tiles; ty++)
                  for (var tx = 0; tx < tiles; tx++)
                    Positioned(
                      left: (tileX0 + tx) * 256 - originX,
                      top: (tileY0 + ty) * 256 - originY,
                      width: 256,
                      height: 256,
                      child: _CachedTile(
                        z: z,
                        x: (tileX0 + tx).clamp(0, maxTile),
                        y: (tileY0 + ty).clamp(0, maxTile),
                      ),
                    ),
                for (final r in pts)
                  Positioned(
                    // Keep edge pins fully inside the canvas.
                    left: (_x(r.lon, z) - originX - 24)
                        .clamp(0.0, size - 48)
                        .toDouble(),
                    top: (_y(r.lat, z) - originY - 48)
                        .clamp(0.0, size - 48)
                        .toDouble(),
                    child: GestureDetector(
                      onTap: () => onTapPin(r),
                      child: const Icon(Icons.location_on,
                          color: Colors.red, size: 48),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
      const Padding(
        padding: EdgeInsets.all(6),
        child: Text('© OpenStreetMap contributors',
            style: TextStyle(fontSize: 11, color: Colors.grey)),
      ),
    ]);
  }
}

/// Small preview dialog used when a map pin is tapped.
void showPhotoPreview(BuildContext context, PhotoRecord r) {
  showDialog(
    context: context,
    builder: (_) => Dialog(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (!r.isVideo)
          Flexible(child: Image.file(File(r.path), cacheWidth: 720)),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Text(
                '${r.name}\n${r.address}\n${r.date}\n'
                '${r.lat.toStringAsFixed(6)}, ${r.lon.toStringAsFixed(6)}',
                textAlign: TextAlign.center),
          ),
        ),
      ]),
    ),
  );
}

/// One map tile: offline disk cache first, network fetch (auto-cached)
/// otherwise, plain placeholder when neither is available.
class _CachedTile extends StatefulWidget {
  final int z, x, y;
  const _CachedTile({required this.z, required this.x, required this.y});
  @override
  State<_CachedTile> createState() => _CachedTileState();
}

class _CachedTileState extends State<_CachedTile> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final b = await OfflineMapService.fetchTileBytes(
        'osm_0', widget.z, widget.x, widget.y);
    if (!mounted) return;
    setState(() {
      _bytes = b;
      _failed = b == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final b = _bytes;
    if (b != null) return Image.memory(b, fit: BoxFit.cover);
    return ColoredBox(
      color: const Color(0xFFE8EDE3),
      child: _failed
          ? null
          : const Center(
              child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))),
    );
  }
}
