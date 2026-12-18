import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

/// Draws a QR code (Google Maps link for the coordinates) on the stamp.
/// Uses the tiny pure-Dart `qr` package (no native code, negligible size).
class QrService {
  static String mapsUrl(double lat, double lon) =>
      'https://maps.google.com/?q=${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';

  /// Paints the QR into [rect] including a white quiet zone, so it stays
  /// scannable over any photo. Returns false if encoding failed.
  static bool draw(Canvas c, Rect rect, double lat, double lon) {
    try {
      final code = QrCode.fromData(
          data: mapsUrl(lat, lon), errorCorrectLevel: QrErrorCorrectLevel.M);
      final img = QrImage(code);
      final n = img.moduleCount;
      const quiet = 2; // modules of white border on each side
      final cell = rect.width / (n + quiet * 2);
      c.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(cell * 1.5)),
          Paint()..color = Colors.white);
      final dark = Paint()..color = Colors.black;
      for (var y = 0; y < n; y++) {
        for (var x = 0; x < n; x++) {
          if (img.isDark(y, x)) {
            c.drawRect(
                Rect.fromLTWH(rect.left + (x + quiet) * cell,
                    rect.top + (y + quiet) * cell, cell + 0.5, cell + 0.5),
                dark);
          }
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}
