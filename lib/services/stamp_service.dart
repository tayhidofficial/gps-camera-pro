import 'dart:io';
import 'dart:typed_data';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../utils/helpers.dart';
import 'exif_service.dart';
import 'offline_map_service.dart';
import 'qr_service.dart';
import 'settings.dart';

class StampService {
  static final _tileCache = <String, (ui.Image, double, double)?>{};
  // Cache keys whose image is not a complete target-zoom (z18) map
  // (lower-zoom or partial disk fallback): served instantly,
  // upgraded in the background (see
  // _revalidate) so the next shot gets the sharper centered map.
  static final _tileCacheStale = <String>{};
  // In-flight tile fetches, so a prefetch and a capture-time render for
  // the same spot share one network request instead of racing two.
  static final _tileInFlight = <String, Future<(ui.Image, double, double)?>>{};
  // Stale-while-revalidate backoff: when a cached lower-zoom map is
  // served instantly, a background target-zoom fetch upgrades
  // the cache for the next shot; after a failure (offline) do not
  // retry that background fetch until this time, per layer.
  static final _revalidateAfter = <String, DateTime>{};
  // Decoded logo, cached across shots (key includes the file mtime for
  // a user-picked company logo, so replacing the file still updates).
  static String? _logoCacheKey;
  static ui.Image? _logoCacheImage;

  /// Center-crop rectangle for the chosen aspect ratio setting.
  /// 0 = 1:1, 1 = 4:3, 2 = 16:9, 3 = Full (no crop). Portrait photos use
  /// the tall form (3:4 / 9:16), landscape photos the wide form.
  static Rect _cropRect(double w, double h, int aspectRatio) {
    if (aspectRatio == 3) return Rect.fromLTWH(0, 0, w, h);
    final portrait = h > w;
    final target = aspectRatio == 0
        ? 1.0
        : aspectRatio == 1
            ? (portrait ? 3 / 4 : 4 / 3)
            : (portrait ? 9 / 16 : 16 / 9);
    var cw = w, ch = w / target;
    if (ch > h) {
      ch = h;
      cw = h * target;
    }
    return Rect.fromLTWH((w - cw) / 2, (h - ch) / 2, cw, ch);
  }

  /// Draws the stamp card on the photo, embeds EXIF metadata, saves as JPG.
  /// Runs after capture (background), never blocks the shutter.
  static Future<File> render(
      String src, StampData d, Settings s, String outPath) async {
    // 1920 wide is plenty for a stamped share photo and decodes /
    // encodes noticeably faster than 2048; Max quality keeps 2048.
    final codec = await ui.instantiateImageCodec(await File(src).readAsBytes(),
        targetWidth: s.quality.clamp(0, 2) == 2 ? 2048 : 1920);
    final img = (await codec.getNextFrame()).image;
    final srcRect =
        _cropRect(img.width.toDouble(), img.height.toDouble(), s.aspectRatio);
    final w = srcRect.width, h = srcRect.height;
    final landscape =
        s.stampOrientation == 2 || (s.stampOrientation == 0 && w >= h);
    // Scale cap: at max font size / narrow portrait / short landscape
    // (panorama) the design must still fit the photo. 700 design units
    // wide leaves tpl9 a usable text column; 640 tall covers the
    // tallest template (9) with every line wrapped to its cap.
    var k =
        (landscape ? w : max(w, h * 0.75)) / 1080 * s.fontSize.clamp(0.6, 1.6);
    // Competitor-compact stamp: everything sized in k (fonts, map,
    // chips, QR, dial, paddings) renders ~35% smaller relative to the
    // photo than v2.0.0, across all 10 templates. The panel itself
    // now spans the full photo width edge to edge (see panelW below),
    // so the text column is wider relative to the font and values
    // fit whole; pad keeps text clear of the photo edges.
    k = min(k, min(w / 700, h / 640)) * 0.65;
    final pad = 25 * k, gap = 16 * k;
    // Template sizing: 0 Classic, 1 Compact (smaller), 2 Pro (full),
    // 3 Minimal (few rows, no chips).
    final tpl = s.stampTemplate.clamp(0, 9);
    var mapSize = (tpl == 1
            ? 150
            : tpl == 3
                ? 160
                : landscape
                    ? 230
                    : 200) *
        k *
        [0.75, 1.0, 1.3][s.mapSizePref.clamp(0, 2)];
    // Panel theme / accent / text colors from the Stamp Editor.
    final accent = Color(Settings.stampAccentColors[
        s.accentColor.clamp(0, Settings.stampAccentColors.length - 1)]);
    final lightPanel = s.panelTheme == 1;
    final textColor = lightPanel ? const Color(0xFF14202B) : Colors.white;
    final subTextColor = lightPanel
        ? const Color.fromRGBO(20, 32, 43, 0.75)
        : const Color.fromRGBO(255, 255, 255, 0.75);
    final fontSize = (tpl == 1 ? 22 : 26) * k,
        lineH = fontSize * 1.42,
        iconS = fontSize * 1.05;
    // Overlay inset (~3% of photo width) for the fixed top-right
    // watermark / QR chip. The stamp panel itself is
    // full-width and flush with the photo edges (no margin).
    final margin = w * 0.032;

    // Tile and logo in parallel. The tile gets a hard 2.5 s deadline
    // at render time: disk cache answers instantly, a slow network
    // falls back to no-map instead of holding up the stamped photo
    // (the fetch itself keeps running and warms the cache for the
    // next shot). Never fails the render.
    final fetched = await Future.wait<Object?>([
      s.showMap
          ? _tile(d.lat, d.lon, s).timeout(const Duration(milliseconds: 2500),
              onTimeout: () => null)
          : Future<Object?>.value(null),
      // Fixed watermark always carries the app logo (see
      // drawWatermark), regardless of logo/watermark settings.
      _loadLogo(s, appOnly: true),
    ]);
    final tile = fetched[0] as (ui.Image, double, double)?;
    final logo = fetched[1] as ui.Image?;

    // Right-side icon chips: weather, compass heading, altitude.
    final chips = <(IconData, String, String)>[
      if (tpl == 2 && s.showAccuracy)
        (Icons.gps_fixed, '±${d.acc.round()} m', 'Accuracy'),
      if (s.showWeather && d.temp != null)
        (Icons.thermostat, '${d.temp!.toStringAsFixed(1)}°C', 'Weather'),
      if (s.showCompass)
        (
          Icons.explore,
          '${compassShort(d.heading)} ${d.heading.round()}°',
          'Direction'
        ),
      if (s.showAltitude) (Icons.terrain, '${d.alt.round()} m', 'Altitude'),
    ];
    if (tpl == 1 || tpl == 3) chips.clear();
    final chipW = chips.isEmpty ? 0.0 : 148 * k;
    // Optional QR column (Google Maps link) at the panel's right side.
    final qrSize = s.showQr ? 150 * k : 0.0;
    final rightW = [chipW, qrSize].reduce(max);
    final chipH = 58 * k;
    final chipsH = chips.isEmpty
        ? 0.0
        : chips.length * chipH + (chips.length - 1) * 10 * k;
    final rightH =
        chipsH + (qrSize == 0 ? 0 : (chipsH == 0 ? 0 : gap) + qrSize);

    // Lay out each detail row: [icon] text (text may wrap, capped).
    final rows = d.rows(s);
    // Stamp position: 0 bottom-left, 1 bottom-right, 2 top-left,
    // 3 top-right. The panel spans 100% of the photo width in every
    // position (left/right variants included); the position only
    // picks top vs bottom flush edge, the watermark is fixed
    // top-right regardless. Inner pad keeps text off the edges.
    final panelW = w;
    final panelX = 0.0;
    // Shrink the mini-map before squeezing the text column below a
    // readable width (large map + chips/QR + max font, narrow portrait).
    if (tile != null) {
      final room = panelW -
          2 * pad -
          (rightW == 0 ? 0 : rightW + gap) -
          iconS -
          gap * 0.6 -
          gap -
          170 * k;
      mapSize = min(mapSize, max(room, 0.0));
    }
    final textW = panelW -
        2 * pad -
        (tile == null || mapSize == 0 ? 0 : mapSize + gap) -
        (rightW == 0 ? 0 : rightW + gap) -
        iconS -
        gap * 0.6;
    final painters = <TextPainter>[];
    var rowsH = 0.0;
    // Total row budget so the panel itself always fits the photo height;
    // long address (first row) gets 3 lines, other rows 2, then rows
    // degrade to 1 line / are dropped instead of pushing off-photo.
    final rowsBudget = max(lineH, h - 2 * pad);
    for (var i = 0; i < rows.length; i++) {
      final left = rowsBudget - rowsH;
      if (left < lineH * 0.9) break;
      final fitLines = (left / (fontSize * 1.3)).floor();
      // Address (and every other row) may wrap to 3 lines; if it still
      // does not fit, shrink the font a little instead of ellipsizing
      // ('Banglad…' must never appear).
      final cap = min(3, max(fitLines, 1));
      var rowFs = fontSize;
      late TextPainter tp;
      while (true) {
        tp = TextPainter(
          text: TextSpan(
              text: rows[i].$2,
              style: TextStyle(color: textColor, fontSize: rowFs, height: 1.3)),
          textDirection: ui.TextDirection.ltr,
          maxLines: cap,
        )..layout(maxWidth: max(textW, 50));
        if (!tp.didExceedMaxLines || rowFs <= fontSize * 0.7) break;
        rowFs *= 0.92;
      }
      painters.add(tp);
      rowsH += max(tp.height, lineH);
    }

    final contentH = max(rowsH, max(tile == null ? 0.0 : mapSize, rightH));
    final panelH = contentH + 2 * pad;
    final stampAtTop = s.stampPosition >= 2;
    final panelTop = stampAtTop ? 0.0 : h - panelH;

    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawImageRect(img, srcRect, Rect.fromLTWH(0, 0, w, h), Paint());

    // ---- shared drawing helpers (also used by templates 4-9) ----
    // Text that must fit maxLines / maxW shrinks its font (down to
    // 55%) instead of ellipsizing, so titles, addresses and stat
    // values always show whole ('13.1…', '101…', 'Banglad…' are the
    // bugs this replaces). Callers may compute a negative width when
    // fixed columns crowd a narrow panel; never hand TextPainter a
    // bad width.
    TextPainter tp(String t, double size,
        {bool bold = false,
        Color? color,
        double maxW = 100000,
        int? maxLines}) {
      var fs = size;
      while (true) {
        final p = TextPainter(
          text: TextSpan(
              text: t,
              style: TextStyle(
                  color: color ?? textColor,
                  fontSize: fs,
                  fontWeight: bold ? FontWeight.bold : FontWeight.normal,
                  height: 1.25)),
          textDirection: ui.TextDirection.ltr,
          maxLines: maxLines,
        )..layout(maxWidth: max(maxW, 8.0));
        if (maxLines == null ||
            (!p.didExceedMaxLines && p.width <= max(maxW, 8.0) + 1) ||
            fs <= size * 0.55) {
          return p;
        }
        fs *= 0.9;
      }
    }

    double text(String t, Offset o, double size,
        {bool bold = false,
        Color? color,
        double maxW = 100000,
        int? maxLines}) {
      final p =
          tp(t, size, bold: bold, color: color, maxW: maxW, maxLines: maxLines);
      p.paint(c, o);
      return p.height;
    }

    void icon(IconData ic, Offset o, double size, Color color) {
      TextPainter(
        text: TextSpan(
            text: String.fromCharCode(ic.codePoint),
            style: TextStyle(
                fontSize: size, fontFamily: ic.fontFamily, color: color)),
        textDirection: ui.TextDirection.ltr,
      )
        ..layout()
        ..paint(c, o);
    }

    /// Icon + text on one line; returns the total width used.
    double iconText(IconData ic, String t, Offset o, double size,
        {Color? iconColor, bool bold = false, double maxW = 100000}) {
      icon(ic, o, size * 1.15, iconColor ?? accent);
      // One line only: grid/column callers reserve fixed row heights.
      final p = tp(t, size, bold: bold, maxW: maxW - size * 1.35, maxLines: 1);
      p.paint(c, o + Offset(size * 1.35, size * 0.08));
      return size * 1.35 + p.width;
    }

    // Rounded rect for a panel/map touching photo edges: corners at
    // a photo corner are square (flush), the free corners keep the
    // radius, so a bottom panel has rounded top corners and a square
    // bottom edge sitting flush on the photo's bottom edge.
    RRect flushRRect(Rect r, double radius) {
      final rad = Radius.circular(radius);
      bool flushL = r.left <= 0.5, flushR = r.right >= w - 0.5;
      bool flushT = r.top <= 0.5, flushB = r.bottom >= h - 0.5;
      return RRect.fromRectAndCorners(r,
          topLeft: flushL && flushT ? Radius.zero : rad,
          topRight: flushR && flushT ? Radius.zero : rad,
          bottomLeft: flushL && flushB ? Radius.zero : rad,
          bottomRight: flushR && flushB ? Radius.zero : rad);
    }

    void panelRect(Rect r, {double? radius}) {
      final rad = radius ?? s.cornerRadius * k;
      if (s.panelTheme != 4) {
        c.drawRRect(
            flushRRect(r, rad),
            Paint()
              ..color =
                  Color(Settings.stampPanelColors[s.panelTheme.clamp(0, 4)])
                      .withValues(alpha: s.opacity));
      }
      // Accent outline only on edges that are not flush with the
      // photo, so no stray line runs along the photo's own edge.
      final flushL = r.left <= 0.5, flushR = r.right >= w - 0.5;
      final flushT = r.top <= 0.5, flushB = r.bottom >= h - 0.5;
      double cr(bool a, bool b) => a && b ? 0 : rad;
      final rTL = cr(flushL, flushT), rTR = cr(flushR, flushT);
      final rBR = cr(flushR, flushB), rBL = cr(flushL, flushB);
      final path = Path();
      // Top edge + top-right arc, right edge + bottom-right arc, ...
      // A flush edge is skipped (moveTo its end); its corner arcs are
      // still drawn, they curve away from the photo edge.
      if (flushT) {
        path.moveTo(r.right - rTR, r.top);
      } else {
        path.moveTo(r.left + rTL, r.top);
        path.lineTo(r.right - rTR, r.top);
      }
      if (rTR > 0) {
        path.arcToPoint(Offset(r.right, r.top + rTR),
            radius: Radius.circular(rTR));
      }
      if (flushR) {
        path.moveTo(r.right, r.bottom - rBR);
      } else {
        path.lineTo(r.right, r.bottom - rBR);
      }
      if (rBR > 0) {
        path.arcToPoint(Offset(r.right - rBR, r.bottom),
            radius: Radius.circular(rBR));
      }
      if (flushB) {
        path.moveTo(r.left + rBL, r.bottom);
      } else {
        path.lineTo(r.left + rBL, r.bottom);
      }
      if (rBL > 0) {
        path.arcToPoint(Offset(r.left, r.bottom - rBL),
            radius: Radius.circular(rBL));
      }
      if (flushL) {
        path.moveTo(r.left, r.top + rTL);
      } else {
        path.lineTo(r.left, r.top + rTL);
      }
      if (rTL > 0) {
        path.arcToPoint(Offset(r.left + rTL, r.top),
            radius: Radius.circular(rTL));
      }
      c.drawPath(
          path,
          Paint()
            ..color = accent.withValues(alpha: 0.35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * k);
    }

    void tileRect(Rect dst, {double radius = 16}) {
      if (tile == null) return;
      final imgW = tile.$1.width.toDouble(), imgH = tile.$1.height.toDouble();
      // Crop the source around the pin at the destination's aspect
      // ratio, so the pin lands at the exact center of the map rect
      // (the tile image is built centered on the pin; see _fetchTile)
      // with no stretch distortion on tall/wide map rects.
      final pinPx = Offset(tile.$2 * imgW, tile.$3 * imgH);
      var halfW = min(pinPx.dx, imgW - pinPx.dx);
      var halfH = min(pinPx.dy, imgH - pinPx.dy);
      halfW = min(halfW, halfH * dst.width / dst.height);
      halfH = halfW * dst.height / dst.width;
      final src =
          Rect.fromCenter(center: pinPx, width: halfW * 2, height: halfH * 2);
      c.save();
      c.clipRRect(flushRRect(dst, radius * k));
      c.drawImageRect(
          tile.$1, src, dst, Paint()..filterQuality = FilterQuality.medium);
      final google = s.mapProvider == 2 && s.googleKey.trim().isNotEmpty;
      final attr = google
          ? ''
          : s.mapType == 1
              ? 'Esri, Maxar, Earthstar Geographics'
              : s.mapProvider == 1 && s.cartoKey.trim().isNotEmpty
                  ? '© OpenStreetMap, © CARTO'
                  : '© OpenStreetMap';
      if (attr.isNotEmpty) {
        final ap = tp(attr, 11 * k,
            color: Colors.white, maxW: dst.width - 8 * k, maxLines: 1);
        c.drawRect(
            Rect.fromLTWH(dst.left + 2 * k, dst.bottom - ap.height - 5 * k,
                ap.width + 6 * k, ap.height + 3 * k),
            Paint()..color = const Color.fromRGBO(0, 0, 0, 0.45));
        ap.paint(c, Offset(dst.left + 5 * k, dst.bottom - ap.height - 3 * k));
      }
      c.restore();
      // Pin at the exact center of the map thumbnail.
      c.drawCircle(dst.center, 9 * k, Paint()..color = Colors.white);
      c.drawCircle(dst.center, 6 * k, Paint()..color = Colors.red);
    }

    // Fixed watermark: app logo + 'GPS Camera Pro', always, single
    // pill at the photo's top-right — ignores showWatermark /
    // watermarkText / showLogo / company logo and the stamp
    // position (drawn last, so it stays visible even over a
    // top-flush stamp panel). No opposite-corner duplicate.
    void drawWatermark() {
      const wmLabel = 'GPS Camera Pro';
      final wmLogoS = logo == null ? 0.0 : 30 * k;
      final wmText = tp(wmLabel, 20 * k,
          bold: true,
          color: Colors.white,
          maxW: w - 2 * margin - 24 * k - wmLogoS - 8 * k,
          maxLines: 1);
      final wmW = wmText.width + wmLogoS + (logo == null ? 0 : 8 * k) + 24 * k;
      final wmH = 42 * k;
      final wmX = w - margin - wmW;
      final wmY = margin;
      c.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(wmX, wmY, wmW, wmH), Radius.circular(wmH / 2)),
          Paint()..color = const Color.fromRGBO(0, 0, 0, 0.45));
      if (logo != null) {
        c.drawImageRect(
            logo,
            Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
            Rect.fromLTWH(
                wmX + 10 * k, wmY + (wmH - wmLogoS) / 2, wmLogoS, wmLogoS),
            Paint()..filterQuality = FilterQuality.high);
      }
      wmText.paint(
          c,
          Offset(wmX + 12 * k + wmLogoS + (logo == null ? 0 : 8 * k),
              wmY + (wmH - wmText.height) / 2));
    }

    // Optional QR for templates 4/5/7/8/9 (template 6 forces its own big
    // QR inside the panel; 0-3 draw it in the chips column). Placed on
    // the left, vertically opposite the panel, so it never covers
    // stamp data or the fixed top-right watermark.
    void drawQrOverlay(bool atTop) {
      if (!s.showQr || tpl == 6) return;
      final qrS = 150 * k;
      final x = margin;
      final y = atTop ? h - margin - qrS : margin;
      QrService.draw(c, Rect.fromLTWH(x, y, qrS, qrS), d.lat, d.lon);
    }

    // ---- templates 4-9 (user-supplied designs) ----
    if (tpl >= 4) {
      // Full photo width, edge to edge, flush top or bottom.
      final pw = w;
      final px = 0.0;
      final fs = 25 * k, lh = 35 * k;
      final atTop = s.stampPosition >= 2;
      final title = d.address.isEmpty ? d.latLong(s) : d.address;
      final flagT = (s.showFlag && d.flag.isNotEmpty) ? ' ${d.flag}' : '';
      final mapScale = [0.75, 1.0, 1.3][s.mapSizePref.clamp(0, 2)];
      final hasMap = s.showMap && tile != null;
      double topFor(double panelH) => atTop ? 0.0 : h - panelH;

      // Plain info lines shared by several templates.
      List<String> lines(
              {bool plus = false,
              bool gmt = true,
              bool note = false,
              bool author = false}) =>
          [
            if (s.showAddress && d.address.isNotEmpty) d.plusAddress,
            if (s.showCoords) d.latLong(s),
            if (plus && s.showPlusCode) 'Plus Code : ${d.plus}',
            if (s.showDateTime) gmt ? d.gmtDateTime : d.shortDateTime,
            if (author && s.showAuthor && d.author.isNotEmpty)
              'Author: ${d.author}',
            if (note && s.showNote) d.noteLine,
          ];

      double drawLines(List<String> ls, double x, double y, double maxW,
          {double size = 0, bool firstBold = false}) {
        var yy = y;
        for (var i = 0; i < ls.length; i++) {
          final p = tp(ls[i], size == 0 ? fs : size,
              bold: firstBold && i == 0, maxW: maxW, maxLines: 3);
          p.paint(c, Offset(x, yy));
          yy += max(p.height, lh * (size == 0 ? 1 : size / fs));
        }
        return yy;
      }

      double linesH(List<String> ls, double maxW, {double size = 0}) {
        var sum = 0.0;
        for (final l in ls) {
          final p = tp(l, size == 0 ? fs : size, maxW: maxW, maxLines: 3);
          sum += max(p.height, lh * (size == 0 ? 1 : size / fs));
        }
        return sum;
      }

      if (tpl == 4) {
        // Advance: map square left, dark panel right, stats column + row.
        // Fixed columns shrink first so text keeps a usable width.
        final mapW = hasMap ? min(300 * k * mapScale, pw * 0.34) : 0.0;
        final rightItems = <(IconData, String)>[
          if (s.showWeather && d.temp != null)
            (Icons.thermostat, '${d.temp!.toStringAsFixed(1)}°C'),
          if (s.showCompass)
            (Icons.explore, '${d.heading.round()}° ${compassShort(d.heading)}'),
          if (s.showSensor) (Icons.explore, '${d.mag.toStringAsFixed(1)} µT'),
        ];
        final rightW = rightItems.isEmpty ? 0.0 : min(185 * k, pw * 0.24);
        final panelX2 = px + (mapW > 0 ? mapW + gap : 0);
        final panelW2 = pw - (panelX2 - px);
        final innerW = panelW2 - 2 * pad - (rightW > 0 ? rightW + gap : 0);
        final titleP = s.showAddress
            ? tp('$title$flagT', 34 * k, bold: true, maxW: innerW, maxLines: 3)
            : null;
        final ls = lines(plus: true);
        final bottom = <(IconData, String)>[
          if (s.showWeather && d.wind != null)
            (Icons.air, '${d.wind!.toStringAsFixed(1)} km/h'),
          if (s.showWeather && d.hum != null)
            (Icons.water_drop, '${d.hum!.round()}%'),
          if (s.showAltitude) (Icons.terrain, '${d.alt.round()} m'),
        ];
        var panelH = 2 * pad +
            (titleP?.height ?? 0) +
            linesH(ls, innerW) +
            (bottom.isEmpty ? 0 : lh + 6 * k);
        if (mapW > 0) panelH = max(panelH, mapW);
        final top = topFor(panelH);
        if (mapW > 0) {
          tileRect(Rect.fromLTWH(px, top, mapW, panelH),
              radius: s.cornerRadius);
        }
        panelRect(Rect.fromLTWH(panelX2, top, panelW2, panelH));
        var y = top + pad;
        final x = panelX2 + pad;
        if (titleP != null) {
          titleP.paint(c, Offset(x, y));
          y += titleP.height;
        }
        y = drawLines(ls, x, y, innerW);
        if (bottom.isNotEmpty) {
          // Equal slots inside the text column; never run into the
          // stats column / panel edge at narrow widths.
          final slot = innerW / bottom.length;
          for (var i = 0; i < bottom.length; i++) {
            iconText(
                bottom[i].$1, bottom[i].$2, Offset(x + i * slot, y + 4 * k), fs,
                maxW: slot - 10 * k);
          }
        }
        if (rightItems.isNotEmpty) {
          final rx = panelX2 + panelW2 - pad - rightW;
          final step = (panelH - 2 * pad) / rightItems.length;
          for (var i = 0; i < rightItems.length; i++) {
            iconText(rightItems[i].$1, rightItems[i].$2,
                Offset(rx, top + pad + i * step + step * 0.22), fs,
                maxW: rightW);
          }
        }
      } else if (tpl == 5) {
        // DateTime: huge time | yellow divider | date + weekday, no map.
        final innerW = pw - 2 * pad;
        final titleP = s.showAddress
            ? tp('$title$flagT', 33 * k, bold: true, maxW: innerW, maxLines: 3)
            : null;
        final ls = lines(note: true);
        final panelH =
            2 * pad + 96 * k + (titleP?.height ?? 0) + linesH(ls, innerW);
        final top = topFor(panelH);
        panelRect(Rect.fromLTWH(px, top, pw, panelH));
        final x = px + pad;
        var y = top + pad;
        final timeStr = DateFormat('hh:mm a').format(d.capturedAt);
        // Shrink time/date together on narrow panels instead of
        // ellipsizing the date away.
        final timeP =
            tp(timeStr, min(64 * k, innerW * 0.105), bold: true, maxLines: 1);
        timeP.paint(c, Offset(x, y + 8 * k));
        final divX = x + timeP.width + 22 * k;
        c.drawRect(Rect.fromLTWH(divX, y + 6 * k, 5 * k, 84 * k),
            Paint()..color = const Color(0xFFFFC400));
        final dateW = innerW - (divX - x) - 22 * k;
        text(DateFormat('dd MMMM yyyy').format(d.capturedAt),
            Offset(divX + 22 * k, y), min(40 * k, dateW / 8.2),
            bold: true, maxW: dateW, maxLines: 1);
        text(DateFormat('EEEE').format(d.capturedAt),
            Offset(divX + 22 * k, y + 50 * k), min(36 * k, dateW / 5.2),
            bold: true, maxW: dateW, maxLines: 1);
        y += 96 * k;
        if (titleP != null) {
          titleP.paint(c, Offset(x, y));
          y += titleP.height;
        }
        drawLines(ls, x, y, innerW, firstBold: true);
      } else if (tpl == 6) {
        // Scan Location: big QR right in a white rounded box (QR forced).
        final qrS = min(252 * k, pw * 0.32);
        final innerW = pw - 2 * pad - qrS - gap;
        final titleP = s.showAddress
            ? tp('$title$flagT', 38 * k, bold: true, maxW: innerW, maxLines: 3)
            : null;
        final ls = lines(gmt: false);
        final contentH = (titleP?.height ?? 0) + linesH(ls, innerW);
        final panelH = max(qrS, contentH) + 2 * pad;
        final top = topFor(panelH);
        panelRect(Rect.fromLTWH(px, top, pw, panelH));
        final x = px + pad;
        var y = top + pad;
        if (titleP != null) {
          titleP.paint(c, Offset(x, y));
          y += titleP.height;
        }
        drawLines(ls, x, y, innerW, firstBold: true);
        final qrRect = Rect.fromLTWH(
            px + pw - pad - qrS, top + (panelH - qrS) / 2, qrS, qrS);
        c.drawRRect(RRect.fromRectAndRadius(qrRect, Radius.circular(20 * k)),
            Paint()..color = Colors.white);
        QrService.draw(c, qrRect.deflate(10 * k), d.lat, d.lon);
      } else if (tpl == 7) {
        // Classic Plus: map flush full-height left, panel right.
        final mapW = hasMap ? min(300 * k * mapScale, pw * 0.36) : 0.0;
        final innerW = pw - mapW - 2 * pad;
        final titleP = s.showAddress
            ? tp('$title$flagT', 34 * k, bold: true, maxW: innerW, maxLines: 3)
            : null;
        final ls = lines(note: true);
        final panelH = 2 * pad + (titleP?.height ?? 0) + linesH(ls, innerW);
        final top = topFor(panelH);
        panelRect(Rect.fromLTWH(px, top, pw, panelH));
        if (mapW > 0) {
          c.save();
          c.clipRRect(flushRRect(
              Rect.fromLTWH(px, top, pw, panelH), s.cornerRadius * k));
          tileRect(Rect.fromLTWH(px, top, mapW, panelH), radius: 0);
          c.restore();
        }
        final x = px + mapW + pad;
        var y = top + pad;
        if (titleP != null) {
          titleP.paint(c, Offset(x, y));
          y += titleP.height;
        }
        drawLines(ls, x, y, innerW);
      } else if (tpl == 8) {
        // Reporting: green Check In badge above the map, info right.
        final leftW = hasMap ? min(300 * k * mapScale, pw * 0.36) : 0.0;
        final innerW = pw - 2 * pad - (leftW > 0 ? leftW + gap : 0);
        final titleP = s.showAddress
            ? tp('$title$flagT', 34 * k, bold: true, maxW: innerW, maxLines: 3)
            : null;
        final ls = lines(note: true);
        final contentH = (titleP?.height ?? 0) + linesH(ls, innerW);
        final panelH =
            max(contentH, leftW > 0 ? min(300 * k, leftW + 58 * k) : 0) +
                2 * pad;
        final top = topFor(panelH);
        panelRect(Rect.fromLTWH(px, top, pw, panelH));
        if (leftW > 0) {
          final badgeH = 48 * k;
          final badge = Rect.fromLTWH(px + pad, top + pad, leftW, badgeH);
          c.drawRRect(RRect.fromRectAndRadius(badge, Radius.circular(12 * k)),
              Paint()..color = const Color(0xFF16A34A));
          final bp = tp('Check In', 26 * k,
              bold: true,
              color: Colors.white,
              maxW: badge.width - 12 * k,
              maxLines: 1);
          bp.paint(
              c, Offset(badge.center.dx - bp.width / 2, badge.top + 7 * k));
          tileRect(
              Rect.fromLTWH(px + pad, top + pad + badgeH + 10 * k, leftW,
                  panelH - 2 * pad - badgeH - 10 * k),
              radius: 14);
        }
        final x = px + pad + (leftW > 0 ? leftW + gap : 0);
        var y = top + pad;
        if (titleP != null) {
          titleP.paint(c, Offset(x, y));
          y += titleP.height;
        }
        drawLines(ls, x, y, innerW);
      } else {
        // 9 Navigation Compass: dial panel left, full data panel right.
        final leftW = min(336 * k, pw * 0.42);
        final rightX = px + leftW + gap;
        final rightW = pw - leftW - gap;
        final innerW = rightW - 2 * pad;
        final titleP = s.showAddress
            ? tp('$title$flagT', 30 * k, bold: true, maxW: innerW, maxLines: 3)
            : null;
        final ls = lines(plus: true, author: true);
        final grid = <(IconData, String)>[
          if (s.showAltitude) (Icons.terrain, '${d.alt.round()} m'),
          if (s.showWeather && d.temp != null)
            (Icons.thermostat, '${d.temp!.toStringAsFixed(1)}°C'),
          if (s.showSensor) (Icons.explore, '${d.mag.toStringAsFixed(1)} µT'),
          if (s.showWeather && d.wind != null)
            (Icons.air, '${d.wind!.toStringAsFixed(1)} km/h'),
          if (s.showWeather && d.hum != null)
            (Icons.water_drop, '${d.hum!.round()}%'),
          if (s.showWeather && d.pres != null)
            (Icons.speed, '${d.pres!.round()} hPa'),
          if (s.showAccuracy) (Icons.my_location, '${d.acc.round()} m'),
        ];
        final gridRows = grid.isEmpty ? 0 : (grid.length / 4).ceil();
        final extraLines = (s.showCompass ? 1 : 0) + (d.aqi != null ? 1 : 0);
        final rightH = 2 * pad +
            (titleP?.height ?? 0) +
            linesH(ls, innerW, size: 23 * k) +
            extraLines * 32 * k +
            gridRows * 40 * k +
            (gridRows > 0 ? 8 * k : 0);
        final dialD = leftW - 2 * pad;
        final leftH = 2 * pad + dialD + 14 * k + 52 * k;
        final panelH = max(rightH, leftH);
        final top = topFor(panelH);

        // Left: compass dial + facing pill.
        panelRect(Rect.fromLTWH(px, top, leftW, panelH));
        final center = Offset(px + leftW / 2, top + pad + dialD / 2);
        final radius = dialD / 2;
        final tickPaint = Paint()
          ..color = textColor.withValues(alpha: 0.85)
          ..strokeWidth = 2 * k;
        c.drawCircle(
            center,
            radius,
            Paint()
              ..color = textColor.withValues(alpha: 0.5)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5 * k);
        for (var deg = 0; deg < 360; deg += 10) {
          final a = (deg - d.heading - 90) * pi / 180;
          final len = deg % 30 == 0 ? 16 * k : 9 * k;
          c.drawLine(
              center + Offset(cos(a), sin(a)) * (radius - len),
              center + Offset(cos(a), sin(a)) * radius,
              deg == 0
                  ? (Paint()
                    ..color = Colors.red
                    ..strokeWidth = 3 * k)
                  : tickPaint);
        }
        for (var deg = 0; deg < 360; deg += 30) {
          final label = switch (deg) {
            0 => 'N',
            90 => 'E',
            180 => 'S',
            270 => 'W',
            _ => '$deg',
          };
          final a = (deg - d.heading - 90) * pi / 180;
          final lp = tp(label, (deg % 90 == 0 ? 30 : 20) * k,
              bold: deg % 90 == 0, color: deg == 0 ? Colors.red : textColor);
          final pos = center + Offset(cos(a), sin(a)) * (radius - 42 * k);
          lp.paint(c, pos - Offset(lp.width / 2, lp.height / 2));
        }
        // Fixed marker at the top of the dial.
        c.drawLine(
            center + Offset(0, -radius - 8 * k),
            center + Offset(0, -radius + 10 * k),
            Paint()
              ..color = accent
              ..strokeWidth = 4 * k);
        final centerP = tp(
            '${d.heading.round()}° ${compassShort(d.heading)}', 30 * k,
            bold: true);
        centerP.paint(
            c, center - Offset(centerP.width / 2, centerP.height / 2));
        final facing = compassName(d.heading)
            .replaceAll('Northwest', 'North West')
            .replaceAll('Northeast', 'North East')
            .replaceAll('Southwest', 'South West')
            .replaceAll('Southeast', 'South East');
        final pill = Rect.fromLTWH(
            px + pad, top + panelH - pad - 52 * k, leftW - 2 * pad, 52 * k);
        c.drawRRect(RRect.fromRectAndRadius(pill, Radius.circular(14 * k)),
            Paint()..color = const Color(0xFF6B7280));
        final pillP = tp('Facing $facing', 25 * k,
            bold: true,
            color: Colors.white,
            maxW: pill.width - 16 * k,
            maxLines: 1);
        pillP.paint(
            c, Offset(pill.center.dx - pillP.width / 2, pill.top + 10 * k));

        // Right: data panel.
        panelRect(Rect.fromLTWH(rightX, top, rightW, panelH));
        final x = rightX + pad;
        var y = top + pad;
        if (titleP != null) {
          titleP.paint(c, Offset(x, y));
          y += titleP.height;
        }
        y = drawLines(ls, x, y, innerW, size: 23 * k);
        if (s.showCompass) {
          text('Azimuth/Bearing : ${d.heading.toStringAsFixed(1)}°',
              Offset(x, y), 23 * k,
              maxW: innerW, maxLines: 1);
          y += 32 * k;
        }
        if (d.aqi != null) {
          final aqi = d.aqi!;
          final dot = aqi <= 50
              ? const Color(0xFF22C55E)
              : aqi <= 100
                  ? const Color(0xFFEAB308)
                  : aqi <= 150
                      ? const Color(0xFFF97316)
                      : aqi <= 200
                          ? const Color(0xFFEF4444)
                          : aqi <= 300
                              ? const Color(0xFFA855F7)
                              : const Color(0xFF881337);
          final pre = tp('AQI: ', 23 * k);
          pre.paint(c, Offset(x, y));
          c.drawCircle(Offset(x + pre.width + 13 * k, y + 15 * k), 11 * k,
              Paint()..color = dot);
          text('${aqi.round()} (${aqiLabel(aqi)})',
              Offset(x + pre.width + 32 * k, y), 23 * k,
              maxW: innerW - pre.width - 32 * k, maxLines: 1);
          y += 32 * k;
        }
        if (grid.isNotEmpty) {
          y += 8 * k;
          final colW = innerW / 4;
          for (var i = 0; i < grid.length; i++) {
            iconText(grid[i].$1, grid[i].$2,
                Offset(x + (i % 4) * colW, y + (i ~/ 4) * 40 * k), 22 * k,
                maxW: colW - 6 * k);
          }
        }
      }

      drawQrOverlay(atTop);
      drawWatermark();
      final done = await _finish(rec, w, h, d, outPath);
      img.dispose();
      return done;
    }

    // Stamp card: full-width panel flush with the top/bottom edge.
    panelRect(Rect.fromLTWH(panelX, panelTop, panelW, panelH));

    void drawTile(double x, double y) {
      if (tile == null || mapSize <= 0) return;
      tileRect(Rect.fromLTWH(x, y, mapSize, mapSize));
    }

    final innerX = panelX + pad;
    final innerY = panelTop + pad;
    drawTile(innerX, innerY);
    final rowsX = innerX + (tile == null || mapSize == 0 ? 0 : mapSize + gap);

    var y = innerY;
    // painters may be shorter than rows when the height budget ran out.
    for (var i = 0; i < painters.length; i++) {
      final iconTp = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(rows[i].$1.codePoint),
          style: TextStyle(
            fontSize: iconS,
            fontFamily: rows[i].$1.fontFamily,
            // Accuracy row icon is colored by GPS quality.
            color: rows[i].$2.startsWith('Accuracy')
                ? (d.acc <= 10
                    ? const Color(0xFF4ADE80)
                    : d.acc <= 30
                        ? const Color(0xFFFBBF24)
                        : const Color(0xFFF87171))
                : accent,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      iconTp.paint(c, Offset(rowsX, y + (lineH - iconS) / 2 - 2 * k));
      painters[i].paint(c,
          Offset(rowsX + iconS + gap * 0.6, y + (lineH - fontSize * 1.3) / 2));
      y += max(painters[i].height, lineH);
    }

    // Right-side chips column.
    if (chips.isNotEmpty) {
      final chipX = panelX + panelW - pad - chipW;
      var chipY = innerY;
      for (final chip in chips) {
        final rect = RRect.fromRectAndRadius(
            Rect.fromLTWH(chipX, chipY, chipW, chipH), Radius.circular(14 * k));
        c.drawRRect(
            rect,
            Paint()
              ..color = (lightPanel ? Colors.black : Colors.white)
                  .withValues(alpha: 0.14));
        final iconTp = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(chip.$1.codePoint),
            style: TextStyle(
              fontSize: 26 * k,
              fontFamily: chip.$1.fontFamily,
              color: accent,
            ),
          ),
          textDirection: ui.TextDirection.ltr,
        )..layout();
        iconTp.paint(c, Offset(chipX + 10 * k, chipY + (chipH - 26 * k) / 2));
        final valueTp =
            tp(chip.$2, 21 * k, bold: true, maxW: chipW - 46 * k, maxLines: 1);
        valueTp.paint(c, Offset(chipX + 44 * k, chipY + 8 * k));
        final labelTp = tp(chip.$3, 15 * k,
            color: subTextColor, maxW: chipW - 46 * k, maxLines: 1);
        labelTp.paint(
            c, Offset(chipX + 44 * k, chipY + 8 * k + valueTp.height));
        chipY += chipH + 10 * k;
      }
    }

    // QR code (Google Maps link) under the chips / at panel right.
    if (qrSize > 0) {
      final qrX = panelX + panelW - pad - qrSize;
      final qrY = innerY + (chipsH == 0 ? 0 : chipsH + gap);
      QrService.draw(c, Rect.fromLTWH(qrX, qrY, qrSize, qrSize), d.lat, d.lon);
    }

    drawWatermark();

    final done = await _finish(rec, w, h, d, outPath);
    img.dispose();
    return done;
  }

  static Future<File> _finish(ui.PictureRecorder rec, double w, double h,
      StampData d, String outPath) async {
    final iw = w.round().clamp(1, 100000), ih = h.round().clamp(1, 100000);
    final pic = rec.endRecording();
    final out = await pic.toImage(iw, ih);
    pic.dispose();
    try {
      // Fast path: rawRgba -> uncompressed BMP (a byte shuffle, no
      // codec) -> native JPEG. PNG-encoding a full photo just to
      // decode it again for JPEG was the slowest step of stamping.
      // flutter_image_compress needs an encoded image, and BMP is
      // the cheapest encoding there is; if a platform decoder ever
      // rejects it, fall back to the old PNG path below.
      Uint8List? jpg;
      try {
        final raw = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (raw != null) {
          final bmp = _bmp24(
              raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
              iw,
              ih);
          final outJpg = await FlutterImageCompress.compressWithList(bmp,
              minWidth: iw,
              minHeight: ih,
              quality: 90,
              format: CompressFormat.jpeg);
          // Sanity: a real JPEG starts with the SOI marker FF D8.
          if (outJpg.length > 2 && outJpg[0] == 0xFF && outJpg[1] == 0xD8) {
            jpg = outJpg;
          }
        }
      } catch (_) {
        jpg = null; // fall through to PNG
      }
      if (jpg == null) {
        final pngData = await out.toByteData(format: ui.ImageByteFormat.png);
        if (pngData == null) {
          throw StateError('Could not encode stamped photo');
        }
        jpg = await FlutterImageCompress.compressWithList(
            pngData.buffer.asUint8List(),
            minWidth: iw,
            minHeight: ih,
            quality: 90,
            format: CompressFormat.jpeg);
      }
      return await File(outPath).writeAsBytes(ExifService.embed(jpg, d));
    } finally {
      out.dispose();
    }
  }

  /// 24-bit BMP (bottom-up BGR) from raw RGBA bytes. Rows are padded
  /// to a 4-byte stride, per the BMP spec.
  static Uint8List _bmp24(Uint8List rgba, int w, int h) {
    final stride = ((w * 3 + 3) ~/ 4) * 4;
    final bmp = Uint8List(54 + stride * h);
    final hdr = ByteData.view(bmp.buffer);
    hdr.setUint8(0, 0x42); // 'B'
    hdr.setUint8(1, 0x4D); // 'M'
    hdr.setUint32(2, bmp.length, Endian.little);
    hdr.setUint32(10, 54, Endian.little); // pixel data offset
    hdr.setUint32(14, 40, Endian.little); // BITMAPINFOHEADER size
    hdr.setInt32(18, w, Endian.little);
    hdr.setInt32(22, h, Endian.little); // positive = bottom-up
    hdr.setUint16(26, 1, Endian.little); // planes
    hdr.setUint16(28, 24, Endian.little); // bits per pixel
    hdr.setUint32(34, stride * h, Endian.little);
    for (var y = 0; y < h; y++) {
      var src = (h - 1 - y) * w * 4;
      var dst = 54 + y * stride;
      for (var x = 0; x < w; x++) {
        bmp[dst] = rgba[src + 2];
        bmp[dst + 1] = rgba[src + 1];
        bmp[dst + 2] = rgba[src];
        src += 4;
        dst += 3;
      }
    }
    return bmp;
  }

  /// App logo for the fixed watermark ([appOnly], the only current
  /// caller), or the company logo if the user picked one.
  /// Decoded once and cached statically across shots; a company logo
  /// is keyed by path + mtime so replacing the file still updates it.
  static Future<ui.Image?> _loadLogo(Settings s, {bool appOnly = false}) async {
    var key = 'asset';
    if (!appOnly && s.companyLogoPath.isNotEmpty) {
      try {
        final stat = await File(s.companyLogoPath).stat();
        if (stat.type != FileSystemEntityType.notFound) {
          key = '${s.companyLogoPath}@${stat.modified.millisecondsSinceEpoch}';
        }
      } catch (_) {
        // Unreadable company logo: fall through to the app logo.
      }
    }
    if (_logoCacheKey == key) return _logoCacheImage;
    ui.Image? img;
    if (key != 'asset') {
      try {
        img = (await (await ui.instantiateImageCodec(
                    await File(s.companyLogoPath).readAsBytes(),
                    targetWidth: 256))
                .getNextFrame())
            .image;
      } catch (_) {
        img = null; // corrupt company logo: try the app logo below
      }
    }
    if (img == null) {
      try {
        final b = await rootBundle.load('assets/logos/logo.png');
        img = (await (await ui.instantiateImageCodec(b.buffer.asUint8List(),
                    targetWidth: 256))
                .getNextFrame())
            .image;
        key = 'asset';
      } catch (_) {
        img = null;
      }
    }
    _logoCacheKey = key;
    _logoCacheImage = img;
    return img;
  }

  /// Warm the target-zoom (z18) tile + logo caches before capture
  /// (call on GPS fix /
  /// location update, throttled by the caller) so stamping after the
  /// shutter does no network or logo decode work. The background
  /// fetch may take up to 8 s; a capture in the meantime only waits
  /// 2.5 s for it (see render) and the fetch still finishes and
  /// caches for the next shot. Never throws.
  static Future<void> prefetch(double lat, double lon, Settings s) async {
    try {
      await Future.wait<Object?>([
        if (s.showMap)
          _tile(lat, lon, s, netTimeout: const Duration(seconds: 8)),
        _loadLogo(s, appOnly: true),
      ]);
    } catch (_) {
      // Warming is best-effort only.
    }
  }

  /// Mini-map target zoom per provider/type (satellite z18, street
  /// z18; see OfflineMapService). Offline area downloads top out at
  /// z16, so a target miss falls back to the cached lower zoom,
  /// crop-scaled to the same framing with the pin centered
  /// (see _composite / _fetchTile).
  static int _mapZoom(Settings s) => OfflineMapService.mapZoomFor(s);

  /// Mini-map image with the pin at its exact center (0.5, 0.5),
  /// cached per rounded coordinate. Provider: 0 OpenStreetMap,
  /// 1 Carto Voyager (free key), 2 Google Static Maps (user's own
  /// API key). Missing key = OSM. Satellite (mapType 1): Google
  /// hybrid, or Esri World Imagery tiles.
  static Future<(ui.Image, double, double)?> _tile(
      double lat, double lon, Settings s,
      {Duration netTimeout = const Duration(milliseconds: 2500)}) {
    // Share one fetch between a prefetch and a capture-time render
    // for (nearly) the same spot; the first caller's timeout wins.
    final flightKey =
        '${s.mapProvider}/${s.mapType}/${_mapZoom(s)}/${lat.toStringAsFixed(4)},${lon.toStringAsFixed(4)}';
    final running = _tileInFlight[flightKey];
    if (running != null) return running;
    final fetch = _fetchTile(lat, lon, s, netTimeout);
    _tileInFlight[flightKey] = fetch;
    return fetch.whenComplete(() {
      if (identical(_tileInFlight[flightKey], fetch)) {
        _tileInFlight.remove(flightKey);
      }
    });
  }

  static Future<ui.Image?> _decode(List<int> bytes) async {
    try {
      return (await (await ui.instantiateImageCodec(Uint8List.fromList(bytes)))
              .getNextFrame())
          .image;
    } catch (_) {
      return null;
    }
  }

  static void _cacheTile(
      String key, (ui.Image, double, double) result, bool stale) {
    if (_tileCache.length > 12 && !_tileCache.containsKey(key)) {
      _tileCache.clear();
      _tileCacheStale.clear();
    }
    _tileCache[key] = result;
    if (stale) {
      _tileCacheStale.add(key);
    } else {
      _tileCacheStale.remove(key);
    }
  }

  /// Background upgrade of a stale (lower-zoom / partial) map to a
  /// complete target-zoom one. Runs at most once per layer per 30 s
  /// window: the timestamp is set before starting (so it also
  /// deduplicates concurrent attempts) and cleared only on success,
  /// so offline shots do not spam the network.
  static void _revalidate(String layer, Future<bool> Function() upgrade) {
    final now = DateTime.now();
    final after = _revalidateAfter[layer];
    if (after != null && now.isBefore(after)) return;
    _revalidateAfter[layer] = now.add(const Duration(seconds: 30));
    () async {
      try {
        if (await upgrade()) _revalidateAfter.remove(layer);
      } catch (_) {
        // Keep the backoff; the stale map keeps serving meanwhile.
      }
    }();
  }

  /// Composite map image centered exactly on the pin, framed as one
  /// tile wide at [targetZoom] (z18), stitched from tiles at zoom
  /// [z2] (xf/yf are fractional tile coords at [targetZoom]).
  ///
  /// Lower-zoom fallback ([z2] < [targetZoom], e.g. z17/z16 cached
  /// offline): the window shrinks to 1/2^(target-z2) of a [z2] tile
  /// and each tile is drawn that many times larger, so the ground
  /// framing and the centered pin match the target zoom exactly —
  /// only sharpness drops. Digital crop is capped at 4x (z16
  /// equivalent); deeper fallbacks widen the framing instead of
  /// upscaling mush. x wraps at the antimeridian, y past the poles
  /// stays blank over a stretched backdrop. Returns the 512x512
  /// image plus whether every needed tile was present; null when
  /// the tile containing the pin itself is unavailable. Disk-only
  /// unless [online], which fetches (and auto-caches) missing
  /// tiles. Never throws.
  static Future<(ui.Image, bool)?> _composite(
      String layer, int z2, double xf, double yf,
      {required int targetZoom,
      required bool online,
      String cartoKey = '',
      Duration timeout = const Duration(seconds: 8)}) async {
    try {
      final scale = (1 << (targetZoom - z2)).toDouble();
      final cropScale = min(scale, 4.0);
      final xf2 = xf / scale, yf2 = yf / scale;
      final half = 0.5 / cropScale;
      final left = xf2 - half, top = yf2 - half;
      final n = 1 << z2;
      final txs = [for (var x = left.floor(); x < left + 2 * half; x++) x];
      final tys = [for (var y = top.floor(); y < top + 2 * half; y++) y];
      // Fetch/read all needed tiles in parallel.
      final jobs = <(int, int, Future<Uint8List?>)>[
        for (final ty in tys)
          if (ty >= 0 && ty < n)
            for (final tx in txs)
              (
                tx,
                ty,
                online
                    ? OfflineMapService.fetchTileBytes(
                        layer, z2, ((tx % n) + n) % n, ty,
                        cartoKey: cartoKey, timeout: timeout)
                    : OfflineMapService.readTile(
                        layer, z2, ((tx % n) + n) % n, ty),
              ),
      ];
      final bytes = await Future.wait([for (final j in jobs) j.$3]);
      final pinTx = xf2.floor(), pinTy = yf2.floor();
      ui.Image? pinImg;
      final tiles = <(int, int, ui.Image)>[];
      var complete = true;
      for (var i = 0; i < jobs.length; i++) {
        final b = bytes[i];
        final img = b == null ? null : await _decode(b);
        if (img == null) {
          complete = false;
          if (jobs[i].$1 == pinTx && jobs[i].$2 == pinTy) {
            for (final t in tiles) {
              t.$3.dispose();
            }
            return null; // no tile under the pin: unusable
          }
          continue;
        }
        tiles.add((jobs[i].$1, jobs[i].$2, img));
        if (jobs[i].$1 == pinTx && jobs[i].$2 == pinTy) pinImg = img;
      }
      if (pinImg == null) {
        for (final t in tiles) {
          t.$3.dispose();
        }
        return null;
      }
      const size = 512.0;
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      // Backdrop: the pin tile stretched over the whole window, so a
      // missing neighbour quadrant (partial offline cache) or polar
      // blank shows smeared map instead of a hole. Fully covered
      // when the composite is complete.
      c.drawImageRect(
          pinImg,
          Rect.fromLTWH(
              0, 0, pinImg.width.toDouble(), pinImg.height.toDouble()),
          const Rect.fromLTWH(0, 0, size, size),
          Paint()..filterQuality = FilterQuality.medium);
      for (final (tx, ty, img) in tiles) {
        c.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            Rect.fromLTWH(
                (tx - left) * size * cropScale,
                (ty - top) * size * cropScale,
                size * cropScale,
                size * cropScale),
            Paint()..filterQuality = FilterQuality.medium);
      }
      final out = await rec.endRecording().toImage(512, 512);
      for (final t in tiles) {
        t.$3.dispose();
      }
      return (out, complete);
    } catch (_) {
      return null;
    }
  }

  /// Center-crop [img] to [fraction] of its width/height, scaled to
  /// 512x512: a lower-zoom Google image reframed to the target zoom
  /// (pin stays dead center). Returns [img] itself when no crop is
  /// needed or cropping fails.
  static Future<ui.Image> _cropCenter(ui.Image img, double fraction) async {
    if (fraction >= 0.999) return img;
    try {
      final w = img.width.toDouble(), h = img.height.toDouble();
      final rec = ui.PictureRecorder();
      Canvas(rec).drawImageRect(
          img,
          Rect.fromCenter(
              center: Offset(w / 2, h / 2),
              width: w * fraction,
              height: h * fraction),
          const Rect.fromLTWH(0, 0, 512, 512),
          Paint()..filterQuality = FilterQuality.medium);
      final out = await rec.endRecording().toImage(512, 512);
      img.dispose();
      return out;
    } catch (_) {
      return img;
    }
  }

  /// Online target-zoom tile composite; caches and reports success
  /// only when complete, so a partial fetch never replaces a
  /// complete lower-zoom map already serving from cache.
  static Future<bool> _upgradeTiles(String layer, double xf, double yf,
      Settings s, String key, int zoom) async {
    final comp = await _composite(layer, zoom, xf, yf,
        targetZoom: zoom, online: true, cartoKey: s.cartoKey);
    if (comp != null && comp.$2) {
      _cacheTile(key, (comp.$1, 0.5, 0.5), false);
      return true;
    }
    comp?.$1.dispose();
    // Target zoom unavailable here (e.g. an Esri imagery gap): a
    // complete zoom-1 composite, crop-scaled to the same framing,
    // still beats a partial map; served as stale so the target
    // zoom is retried after the backoff.
    final lower = await _composite(layer, zoom - 1, xf, yf,
        targetZoom: zoom, online: true, cartoKey: s.cartoKey);
    if (lower != null && lower.$2) {
      _cacheTile(key, (lower.$1, 0.5, 0.5), true);
    } else {
      lower?.$1.dispose();
    }
    return false;
  }

  /// Google Static Maps at [zoom] (z18), centered on the exact
  /// coordinates. Caches (fresh) and writes through to the
  /// zoom-keyed disk cache on success.
  static Future<(ui.Image, double, double)?> _googleOnline(double lat,
      double lon, Settings s, String key, int zoom, Duration timeout) async {
    try {
      final url = Uri.https('maps.googleapis.com', '/maps/api/staticmap', {
        'center': '$lat,$lon',
        'zoom': '$zoom',
        'size': '256x256',
        'scale': '2',
        'maptype': s.mapType == 1 ? 'hybrid' : 'roadmap',
        'key': s.googleKey.trim(),
      });
      final r = await http.get(url, headers: {
        'User-Agent': OfflineMapService.userAgent
      }).timeout(timeout);
      if (r.statusCode != 200) return null; // don't cache failures
      await OfflineMapService.writeGoogle(lat, lon, s.mapType, r.bodyBytes,
          zoom: zoom);
      final img = await _decode(r.bodyBytes);
      if (img == null) return null;
      final result = (img, 0.5, 0.5);
      _cacheTile(key, result, false);
      return result;
    } catch (_) {
      return null;
    }
  }

  static Future<(ui.Image, double, double)?> _fetchTile(
      double lat, double lon, Settings s, Duration netTimeout) async {
    try {
      final provider = (s.mapProvider == 1 && s.cartoKey.trim().isNotEmpty) ||
              (s.mapProvider == 2 && s.googleKey.trim().isNotEmpty)
          ? s.mapProvider
          : 0;
      final zoom = _mapZoom(s);
      final n = (1 << zoom).toDouble();
      final clat = lat.clamp(-85.0511, 85.0511).toDouble();
      final clon = ((lon + 180) % 360 + 360) % 360 - 180;
      // Clamp inside the tile grid so the pin tile always exists
      // (exact antimeridian / pole latitudes land on the boundary).
      final xf = ((clon + 180) / 360 * n).clamp(0.0, n - 0.001).toDouble();
      final lr = clat * pi / 180;
      final yf = ((1 - log(tan(lr) + 1 / cos(lr)) / pi) / 2 * n)
          .clamp(0.0, n - 0.001)
          .toDouble();
      // The composite is centered on this exact spot, so (like
      // Google) it is keyed by rounded coordinates and zoom, not
      // by tile.
      final key =
          '$provider/${s.mapType}/$zoom/${lat.toStringAsFixed(4)},${lon.toStringAsFixed(4)}';
      final layer = OfflineMapService.layerFor(s);
      final hit = _tileCache[key];
      if (hit != null) {
        if (_tileCacheStale.contains(key)) {
          _revalidate(
              layer,
              () => provider == 2
                  ? _googleOnline(
                          lat, lon, s, key, zoom, const Duration(seconds: 8))
                      .then((r) => r != null)
                  : _upgradeTiles(layer, xf, yf, s, key, zoom));
        }
        return hit;
      }

      if (provider == 2) {
        // Disk image first (works offline, pin centered): the
        // zoom-keyed path means a hit at [zoom] is fresh; a
        // lower-zoom hit (e.g. z17 cached by an older version) is
        // center-cropped to the target framing, served as stale,
        // and upgraded in the background. Nothing cached: fetch
        // the target zoom now (render-time timeout still applies).
        for (var z2 = zoom; z2 >= zoom - 2; z2--) {
          final cached =
              await OfflineMapService.readGoogle(lat, lon, s.mapType, zoom: z2);
          final decoded = cached == null ? null : await _decode(cached);
          if (decoded == null) continue;
          final img = await _cropCenter(
              decoded, 1 / min(1 << (zoom - z2), 4).toDouble());
          final result = (img, 0.5, 0.5);
          _cacheTile(key, result, z2 != zoom);
          if (z2 != zoom) {
            _revalidate(
                layer,
                () => _googleOnline(
                        lat, lon, s, key, zoom, const Duration(seconds: 8))
                    .then((r) => r != null));
          }
          return result;
        }
        return _googleOnline(lat, lon, s, key, zoom, netTimeout);
      }

      // Disk first, best available: complete target zoom, else
      // complete lower zoom crop-scaled to the same framing
      // (offline area downloads top out at z16), else the highest
      // partial composite whose pin tile is cached. Anything short
      // of complete target zoom serves instantly as stale while a
      // background fetch upgrades it, so an offline target-zoom
      // miss never delays or loses the map.
      (ui.Image, double, double)? partial;
      for (var z2 = zoom; z2 >= OfflineMapService.minZoom; z2--) {
        final comp = await _composite(layer, z2, xf, yf,
            targetZoom: zoom, online: false);
        if (comp == null) continue;
        final result = (comp.$1, 0.5, 0.5);
        if (comp.$2) {
          partial?.$1.dispose();
          _cacheTile(key, result, z2 != zoom);
          if (z2 != zoom) {
            _revalidate(
                layer, () => _upgradeTiles(layer, xf, yf, s, key, zoom));
          }
          return result;
        }
        if (partial == null) {
          partial = result;
        } else {
          comp.$1.dispose();
        }
      }
      if (partial != null) {
        _cacheTile(key, partial, true);
        _revalidate(layer, () => _upgradeTiles(layer, xf, yf, s, key, zoom));
        return partial;
      }
      // Nothing cached at any zoom: fetch the target zoom online
      // now (also auto-caches the tiles to disk for offline reuse;
      // the caller's render-time timeout still bounds the wait and
      // this fetch keeps warming the cache if it overruns). A
      // partial result still centers the pin over the backdrop.
      var comp = await _composite(layer, zoom, xf, yf,
          targetZoom: zoom,
          online: true,
          cartoKey: s.cartoKey,
          timeout: netTimeout);
      if (comp == null || !comp.$2) {
        // Target zoom unavailable here: prefer a complete
        // zoom-1 composite (same framing, crop-scaled) over a
        // partial target-zoom backdrop.
        final lower = await _composite(layer, zoom - 1, xf, yf,
            targetZoom: zoom,
            online: true,
            cartoKey: s.cartoKey,
            timeout: netTimeout);
        if (lower != null && lower.$2) {
          comp?.$1.dispose();
          comp = (lower.$1, false); // complete, but stale vs target
        } else {
          lower?.$1.dispose();
        }
      }
      if (comp == null) return null;
      final result = (comp.$1, 0.5, 0.5);
      _cacheTile(key, result, !comp.$2);
      if (!comp.$2) {
        // Just tried online; back off before the next upgrade try.
        _revalidateAfter[layer] =
            DateTime.now().add(const Duration(seconds: 30));
      }
      return result;
    } catch (_) {
      return null;
    }
  }
}

/// Short compass point (N, NE, E, ...) for the stamp chips.
String compassShort(double d) {
  const n = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  return n[((((d % 360) + 360) % 360) / 45 + 0.5).floor() % 8];
}
