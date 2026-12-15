import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http/http.dart' as http;
import '../models/models.dart';
import 'settings.dart';

class StampService {
  /// Draws the stamp on the photo and saves it as JPG
  static Future<File> render(String src, StampData d, Settings s, String outPath) async {
    final codec = await ui.instantiateImageCodec(await File(src).readAsBytes(), targetWidth: 2048);
    final img = (await codec.getNextFrame()).image;
    final w = img.width.toDouble(), h = img.height.toDouble();
    final k = w / 1080 * s.fontSize;
    final pad = 24 * k, gap = 20 * k, mapSize = 220 * k;

    final tile = s.showMap ? await _tile(d.lat, d.lon) : null;
    ui.Image? logo;
    if (s.showLogo) {
      try {
        final b = await rootBundle.load('assets/logos/logo.png');
        logo = (await (await ui.instantiateImageCodec(b.buffer.asUint8List(), targetWidth: 256))
                .getNextFrame())
            .image;
      } catch (_) {}
    }
    final mapW = tile == null ? 0.0 : mapSize + gap;
    final logoS = logo == null ? 0.0 : 110 * k;
    final logoW = logo == null ? 0.0 : logoS + gap;

    final tp = TextPainter(
      text: TextSpan(
          text: d.lines(s).join('\n'),
          style: TextStyle(color: Colors.white, fontSize: 28 * k, height: 1.3)),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: w - 2 * pad - mapW - logoW);

    final panelH = max<double>(tp.height, tile == null ? 0.0 : mapSize) + 2 * pad;
    final top = s.stampTop ? 0.0 : h - panelH;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawImage(img, Offset.zero, Paint());
    c.drawRect(Rect.fromLTWH(0, top, w, panelH), Paint()..color = Color.fromRGBO(0, 0, 0, s.opacity));
    if (tile != null) {
      final dst = Rect.fromLTWH(pad, top + pad, mapSize, mapSize);
      c.drawImageRect(tile.$1, const Rect.fromLTWH(0, 0, 256, 256), dst, Paint());
      final pin = Offset(dst.left + tile.$2 * mapSize, dst.top + tile.$3 * mapSize);
      c.drawCircle(pin, 9 * k, Paint()..color = Colors.white);
      c.drawCircle(pin, 6 * k, Paint()..color = Colors.red);
    }
    tp.paint(c, Offset(pad + mapW, top + pad));
    if (logo != null) {
      c.drawImageRect(
          logo,
          Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
          Rect.fromLTWH(w - pad - logoS, top + pad, logoS, logoS),
          Paint()..filterQuality = FilterQuality.high);
    }
    final out = await rec.endRecording().toImage(w.toInt(), h.toInt());
    final png = (await out.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    final jpg = await FlutterImageCompress.compressWithList(png,
        minWidth: w.toInt(), minHeight: h.toInt(), quality: 92, format: CompressFormat.jpeg);
    return File(outPath).writeAsBytes(jpg);
  }

  /// OSM tile + fractional pin position inside it
  static Future<(ui.Image, double, double)?> _tile(double lat, double lon) async {
    try {
      const z = 16;
      final n = (1 << z).toDouble();
      final xf = (lon + 180) / 360 * n;
      final lr = lat * pi / 180;
      final yf = (1 - log(tan(lr) + 1 / cos(lr)) / pi) / 2 * n;
      final x = xf.floor(), y = yf.floor();
      final r = await http.get(Uri.parse('https://tile.openstreetmap.org/$z/$x/$y.png'),
          headers: {'User-Agent': 'GPSCameraPro/1.0'}).timeout(const Duration(seconds: 6));
      if (r.statusCode != 200) return null;
      final f = await (await ui.instantiateImageCodec(r.bodyBytes)).getNextFrame();
      return (f.image, xf - x, yf - y);
    } catch (_) {
      return null;
    }
  }
}
