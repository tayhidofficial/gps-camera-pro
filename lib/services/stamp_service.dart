import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http/http.dart' as http;
import '../models/models.dart';
import 'exif_service.dart';
import 'settings.dart';

class StampService {
  static final _tileCache = <String, (ui.Image, double, double)?>{};

  /// Draws the stamp on the photo, embeds EXIF metadata, saves as JPG.
  /// Runs after capture (background), never blocks the shutter.
  static Future<File> render(
      String src, StampData d, Settings s, String outPath) async {
    final codec = await ui.instantiateImageCodec(await File(src).readAsBytes(),
        targetWidth: 2048);
    final img = (await codec.getNextFrame()).image;
    final w = img.width.toDouble(), h = img.height.toDouble();
    final landscape =
        s.stampOrientation == 2 || (s.stampOrientation == 0 && w >= h);
    final k = (landscape ? w : max(w, h * 0.75)) / 1080 * s.fontSize;
    final pad = 24 * k, gap = 18 * k, mapSize = (landscape ? 220 : 170) * k;
    final fontSize = 27 * k, lineH = fontSize * 1.45, iconS = fontSize * 1.05;

    final tile = s.showMap ? await _tile(d.lat, d.lon, s) : null;
    final logo = s.showLogo ? await _loadLogo() : null;
    final logoS = logo == null ? 0.0 : 100 * k;

    // Lay out each stamp row: [icon] text (text may wrap).
    final rows = d.rows(s);
    final textW = landscape
        ? w -
            2 * pad -
            (tile == null ? 0 : mapSize + gap) -
            (logo == null ? 0 : logoS + gap) -
            iconS -
            gap * 0.6
        : w - 2 * pad - iconS - gap * 0.6;
    final painters = <TextPainter>[];
    var rowsH = 0.0;
    for (final r in rows) {
      final tp = TextPainter(
        text: TextSpan(
            text: r.$2,
            style: TextStyle(
                color: Colors.white, fontSize: fontSize, height: 1.3)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: max(textW, 50));
      painters.add(tp);
      rowsH += max(tp.height, lineH);
    }

    final headerH = landscape ? 0.0 : max(tile == null ? 0.0 : mapSize, logoS);
    final panelH = (landscape
            ? max(rowsH, tile == null ? 0.0 : mapSize)
            : headerH + gap + rowsH) +
        2 * pad;
    final top = s.stampTop ? 0.0 : h - panelH;

    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawImage(img, Offset.zero, Paint());
    // Rounded panel with a soft top edge for readability on any background.
    final panel = RRect.fromRectAndCorners(
      Rect.fromLTWH(0, top, w, panelH),
      topLeft: Radius.circular(s.stampTop ? 0 : 28 * k),
      topRight: Radius.circular(s.stampTop ? 0 : 28 * k),
      bottomLeft: Radius.circular(s.stampTop ? 28 * k : 0),
      bottomRight: Radius.circular(s.stampTop ? 28 * k : 0),
    );
    c.drawRRect(panel, Paint()..color = Color.fromRGBO(0, 0, 0, s.opacity));

    void drawTile(double x, double y) {
      if (tile == null) return;
      final dst = Rect.fromLTWH(x, y, mapSize, mapSize);
      c.save();
      c.clipRRect(RRect.fromRectAndRadius(dst, Radius.circular(14 * k)));
      c.drawImageRect(
          tile.$1,
          Rect.fromLTWH(
              0, 0, tile.$1.width.toDouble(), tile.$1.height.toDouble()),
          dst,
          Paint());
      // Map attribution (required by OpenStreetMap / CARTO).
      final attr = s.mapProvider == 1 && s.cartoKey.trim().isNotEmpty
          ? '© OpenStreetMap, © CARTO'
          : s.mapProvider == 2 && s.googleKey.trim().isNotEmpty
              ? ''
              : '© OpenStreetMap';
      if (attr.isNotEmpty) {
        final ap = TextPainter(
          text: TextSpan(
              text: attr,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 11 * k,
                  backgroundColor: const Color.fromRGBO(0, 0, 0, 0.45))),
          textDirection: TextDirection.ltr,
        )..layout();
        ap.paint(c, Offset(dst.left + 4 * k, dst.bottom - ap.height - 3 * k));
      }
      c.restore();
      final pin =
          Offset(dst.left + tile.$2 * mapSize, dst.top + tile.$3 * mapSize);
      c.drawCircle(pin, 9 * k, Paint()..color = Colors.white);
      c.drawCircle(pin, 6 * k, Paint()..color = Colors.red);
    }

    void drawLogo(double x, double y) {
      if (logo == null) return;
      c.drawImageRect(
          logo,
          Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
          Rect.fromLTWH(x, y, logoS, logoS),
          Paint()..filterQuality = FilterQuality.high);
    }

    double rowsX, rowsY;
    if (landscape) {
      drawTile(pad, top + pad);
      drawLogo(w - pad - logoS, top + pad);
      rowsX = pad + (tile == null ? 0 : mapSize + gap);
      rowsY = top + pad;
    } else {
      // Portrait layout: map + logo header row, stamp rows below, full width.
      drawTile(pad, top + pad);
      drawLogo(w - pad - logoS, top + pad);
      rowsX = pad;
      rowsY = top + pad + headerH + gap;
    }

    var y = rowsY;
    for (var i = 0; i < rows.length; i++) {
      final iconTp = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(rows[i].$1.codePoint),
          style: TextStyle(
            fontSize: iconS,
            fontFamily: rows[i].$1.fontFamily,
            color: const Color(0xFF7FE3D0),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      iconTp.paint(c, Offset(rowsX, y + (lineH - iconS) / 2 - 2 * k));
      painters[i].paint(c,
          Offset(rowsX + iconS + gap * 0.6, y + (lineH - fontSize * 1.3) / 2));
      y += max(painters[i].height, lineH);
    }

    final out = await rec.endRecording().toImage(w.toInt(), h.toInt());
    final png = (await out.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    final jpg = await FlutterImageCompress.compressWithList(png,
        minWidth: w.toInt(),
        minHeight: h.toInt(),
        quality: 92,
        format: CompressFormat.jpeg);
    return File(outPath).writeAsBytes(ExifService.embed(jpg, d));
  }

  static Future<ui.Image?> _loadLogo() async {
    try {
      final b = await rootBundle.load('assets/logos/logo.png');
      return (await (await ui.instantiateImageCodec(b.buffer.asUint8List(),
                  targetWidth: 256))
              .getNextFrame())
          .image;
    } catch (_) {
      return null;
    }
  }

  /// Mini-map image + fractional pin position inside it (cached).
  /// Provider: 0 OpenStreetMap, 1 Carto Voyager (free key),
  /// 2 Google Static Maps (user's own API key). Missing key = OSM.
  static Future<(ui.Image, double, double)?> _tile(
      double lat, double lon, Settings s) async {
    try {
      const z = 16;
      final provider = (s.mapProvider == 1 && s.cartoKey.trim().isNotEmpty) ||
              (s.mapProvider == 2 && s.googleKey.trim().isNotEmpty)
          ? s.mapProvider
          : 0;
      final n = (1 << z).toDouble();
      final xf = (lon + 180) / 360 * n;
      final lr = lat * pi / 180;
      final yf = (1 - log(tan(lr) + 1 / cos(lr)) / pi) / 2 * n;
      final x = xf.floor(), y = yf.floor();
      final key = '$provider/$z/$x/$y';
      if (_tileCache.containsKey(key)) {
        final t = _tileCache[key];
        return t == null ? null : (t.$1, t.$2, t.$3);
      }
      final Uri url;
      final (double, double) pin;
      if (provider == 2) {
        url = Uri.https('maps.googleapis.com', '/maps/api/staticmap', {
          'center': '$lat,$lon',
          'zoom': '$z',
          'size': '256x256',
          'scale': '2',
          'maptype': 'roadmap',
          'key': s.googleKey.trim(),
        });
        pin = (0.5, 0.5);
      } else if (provider == 1) {
        url = Uri.parse(
            'https://basemaps.cartocdn.com/rastertiles/voyager/$z/$x/$y.png'
            '?key=${Uri.encodeQueryComponent(s.cartoKey.trim())}');
        pin = (xf - x, yf - y);
      } else {
        url = Uri.parse('https://tile.openstreetmap.org/$z/$x/$y.png');
        pin = (xf - x, yf - y);
      }
      final r = await http.get(url, headers: {
        'User-Agent': 'GPSCameraPro/1.5'
      }).timeout(const Duration(seconds: 4));
      if (r.statusCode != 200) {
        _tileCache[key] = null;
        return null;
      }
      final f =
          await (await ui.instantiateImageCodec(r.bodyBytes)).getNextFrame();
      final result = (f.image, pin.$1, pin.$2);
      if (_tileCache.length > 24) _tileCache.clear();
      _tileCache[key] = result;
      return result;
    } catch (_) {
      return null;
    }
  }
}
