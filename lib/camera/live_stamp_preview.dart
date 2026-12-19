import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../models/models.dart';
import '../services/offline_map_service.dart';
import '../services/qr_service.dart';
import '../services/settings.dart';
import '../utils/helpers.dart';

/// Live, on-viewfinder rendering of the stamp that will be burned into
/// the next photo. Mirrors `StampService.render` (same templates, field
/// toggles/order, panel theme/accent, position, fixed top-right
/// watermark and QR rules)
/// and the Stamp Editor preview's design language, but with the real
/// current [StampData] instead of sample text.
///
/// Sizing matches the renderer: the panel spans the photo width minus a
/// ~3.2% margin on each side (Compact: 80%), and every font/map/chip
/// size is derived from the renderer's `k` scale (which already includes
/// the ~35%-smaller-than-v2.0.0 factor), so what you frame is what you
/// get. The widget fills the aspect-ratio viewport; the panel is pinned
/// to the configured corner inside it.
///
/// Cheap by construction: the map thumbnail is one disk-cached tile
/// (fetched at most once per tile, never per frame), the QR is a small
/// CustomPaint, and the parent only rebuilds on data/settings change.
class LiveStampPreview extends StatelessWidget {
  final StampData data;
  final Settings settings;

  /// Size of the aspect-ratio viewport this preview is laid out in.
  final Size viewport;

  /// Extra inset at the top/bottom when the viewport extends under
  /// the top bar/HUD or the bottom controls (Full / 9:16), so the
  /// stamp stays visible instead of hiding behind the shutter row.
  /// Zero when the viewport already clears the controls, in which
  /// case the panel sits at its exact rendered position.
  final double topInset;
  final double bottomInset;

  const LiveStampPreview({
    super.key,
    required this.data,
    required this.settings,
    required this.viewport,
    this.topInset = 0,
    this.bottomInset = 0,
  });

  @override
  Widget build(BuildContext context) {
    final s = settings;
    final d = data;
    final w = viewport.width;
    final h = viewport.height;
    if (w <= 0 || h <= 0) return const SizedBox.shrink();

    // Renderer scale k, expressed per viewport pixel (see StampService:
    // k = min(base, min(w/700, h/640)) * 0.65, base from fontSize and
    // stamp orientation). u = on-screen px per design unit.
    final landscape =
        s.stampOrientation == 2 || (s.stampOrientation == 0 && w >= h);
    final base =
        (landscape ? w : max(w, h * 0.75)) / 1080 * s.fontSize.clamp(0.6, 1.6);
    final u = min(base, min(w / 700, h / 640)) * 0.65;
    final margin = w * 0.032;
    final tpl = s.stampTemplate.clamp(0, 9);
    final atTop = s.stampPosition >= 2;
    final leftSide = s.stampPosition == 0 || s.stampPosition == 2;
    final panelW = tpl == 1 ? min(w * 0.8, w - 2 * margin) : w - 2 * margin;

    final accent = Color(Settings.stampAccentColors[
        s.accentColor.clamp(0, Settings.stampAccentColors.length - 1)]);
    final light = s.panelTheme == 1;
    final text = light ? const Color(0xFF14202B) : Colors.white;
    final st = _StampStyle(
      s: s,
      d: d,
      u: u,
      accent: accent,
      text: text,
      light: light,
    );

    final panel = _panel(st, tpl, panelW);

    // Fixed watermark: app logo + 'GPS Camera Pro', always, single
    // pill at the top-right, as rendered — ignores showWatermark /
    // watermarkText / showLogo / company logo and stamp position.
    // QR overlay for templates 4/5/7/8/9: left side, opposite end
    // vertically from the panel, so it never collides with the
    // watermark (0-3 carry it in the chips column, 6 forces its
    // own big QR inside the panel).
    final showQrOverlay = s.showQr && tpl >= 4 && tpl != 6;
    final qrS = 150 * u;

    return Stack(fit: StackFit.expand, children: [
      Positioned(
        left: leftSide ? margin : null,
        right: leftSide ? null : margin,
        top: atTop ? margin + topInset : null,
        bottom: atTop ? null : margin + bottomInset,
        width: panelW,
        child: panel,
      ),
      if (showQrOverlay)
        Positioned(
          left: margin,
          top: atTop ? null : margin + topInset,
          bottom: atTop ? margin + bottomInset : null,
          child: _QrBox(lat: d.lat, lon: d.lon, size: qrS),
        ),
      Positioned(
        right: margin,
        top: margin + topInset,
        child: _watermark(st, 'GPS Camera Pro', w - 2 * margin),
      ),
    ]);
  }

  Widget _watermark(_StampStyle st, String label, double maxW) {
    final logoS = 30 * st.u;
    return Container(
      constraints: BoxConstraints(maxWidth: maxW),
      padding: EdgeInsets.symmetric(horizontal: 12 * st.u, vertical: 6 * st.u),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(21 * st.u),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Image.asset('assets/logos/logo.png',
            width: logoS, height: logoS, fit: BoxFit.contain),
        SizedBox(width: 8 * st.u),
        Flexible(
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 20 * st.u,
                  fontWeight: FontWeight.bold)),
        ),
      ]),
    );
  }

  BoxDecoration _panelDeco(_StampStyle st) {
    final s = st.s;
    return BoxDecoration(
      color: s.panelTheme == 4
          ? Colors.transparent
          : Color(Settings.stampPanelColors[s.panelTheme.clamp(0, 4)])
              .withValues(alpha: s.opacity),
      borderRadius: BorderRadius.circular(s.cornerRadius * st.u),
      border: Border.all(color: st.accent.withValues(alpha: 0.35)),
    );
  }

  Widget _panel(_StampStyle st, int tpl, double panelW) {
    return switch (tpl) {
      4 => _advance(st, panelW),
      5 => _dateTime(st, panelW),
      6 => _scan(st, panelW),
      7 => _classicPlus(st, panelW),
      8 => _reporting(st, panelW),
      9 => _navigation(st, panelW),
      _ => _classic(st, tpl, panelW),
    };
  }

  // ---- shared pieces -------------------------------------------------

  Widget _titleLine(_StampStyle st) {
    final s = st.s, d = st.d;
    if (!s.showAddress) return const SizedBox.shrink();
    final title = d.address.isEmpty ? d.latLong(s) : d.address;
    final flag = (s.showFlag && d.flag.isNotEmpty) ? ' ${d.flag}' : '';
    return Text('$title$flag',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: st.style(34, bold: true, height: 1.2));
  }

  List<String> _infoLines(_StampStyle st,
      {bool plus = false,
      bool gmt = true,
      bool note = false,
      bool author = false}) {
    final s = st.s, d = st.d;
    return [
      if (s.showAddress && d.address.isNotEmpty) d.plusAddress,
      if (s.showCoords) d.latLong(s),
      if (plus && s.showPlusCode) 'Plus Code : ${d.plus}',
      if (s.showDateTime) gmt ? d.gmtDateTime : d.shortDateTime,
      if (author && s.showAuthor && d.author.isNotEmpty) 'Author: ${d.author}',
      if (note && s.showNote) d.noteLine,
    ];
  }

  Widget _lines(_StampStyle st, List<String> ls,
      {bool firstBold = false, double size = 25}) {
    if (ls.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < ls.length; i++)
          Text(ls[i],
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style:
                  st.style(size, bold: firstBold && i == 0, height: 35 / 25)),
      ],
    );
  }

  Widget _iconLine(_StampStyle st, IconData icon, String value,
      {double size = 25}) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: size * st.u, color: st.accent),
      SizedBox(width: 6 * st.u),
      Flexible(
        child: Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: st.style(size, height: 1.25)),
      ),
    ]);
  }

  Widget _map(_StampStyle st, double width, double height,
      {double radius = 16}) {
    return _MapThumb(
      lat: st.d.lat,
      lon: st.d.lon,
      settings: st.s,
      width: width,
      height: height,
      radius: radius * st.u,
    );
  }

  // ---- templates 0-3: Classic / Compact / Pro / Minimal --------------

  Widget _classic(_StampStyle st, int tpl, double panelW) {
    final s = st.s, d = st.d, u = st.u;
    final pad = 22 * u, gap = 16 * u;
    final font = (tpl == 1 ? 22.0 : 26.0);
    final rows = d.rows(s);
    var mapSize = (tpl == 1
            ? 150.0
            : tpl == 3
                ? 160.0
                : 200.0) *
        u *
        [0.75, 1.0, 1.3][s.mapSizePref.clamp(0, 2)];

    final chips = <(IconData, String)>[
      if (tpl == 2 && s.showAccuracy) (Icons.gps_fixed, '±${d.acc.round()} m'),
      if (s.showWeather && d.temp != null)
        (Icons.thermostat, '${d.temp!.toStringAsFixed(1)}°C'),
      if (s.showCompass)
        (Icons.explore, '${_short(d.heading)} ${d.heading.round()}°'),
      if (s.showAltitude) (Icons.terrain, '${d.alt.round()} m'),
    ];
    if (tpl == 1 || tpl == 3) chips.clear();
    final chipW = chips.isEmpty ? 0.0 : 148 * u;
    final qrSize = s.showQr ? 150 * u : 0.0;
    final rightW = max(chipW, qrSize);
    // Shrink the map before squeezing the text column (as rendered).
    if (s.showMap) {
      final room = panelW -
          2 * pad -
          (rightW == 0 ? 0 : rightW + gap) -
          font * u -
          gap * 1.6 -
          170 * u;
      mapSize = min(mapSize, max(room, 0.0));
    }
    final showMap = s.showMap && mapSize > 8;

    return Container(
      width: panelW,
      padding: EdgeInsets.all(pad),
      decoration: _panelDeco(st),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (showMap) ...[
          _map(st, mapSize, mapSize),
          SizedBox(width: gap),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (rows.isEmpty)
                Text('No fields selected', style: st.style(font)),
              for (final r in rows)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 1.5 * u),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(r.$1, size: font * 1.05 * u, color: st.accent),
                        SizedBox(width: 10 * u),
                        Expanded(
                          child: Text(r.$2,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: st.style(font, height: 1.3)),
                        ),
                      ]),
                ),
            ],
          ),
        ),
        if (rightW > 0) ...[
          SizedBox(width: gap),
          SizedBox(
            width: rightW,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final c in chips)
                  Container(
                    margin: EdgeInsets.only(bottom: 10 * u),
                    padding: EdgeInsets.symmetric(
                        horizontal: 10 * u, vertical: 8 * u),
                    decoration: BoxDecoration(
                      color: (st.light ? Colors.black : Colors.white)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12 * u),
                    ),
                    child: Row(children: [
                      Icon(c.$1, size: 24 * u, color: st.accent),
                      SizedBox(width: 6 * u),
                      Expanded(
                        child: Text(c.$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: st.style(21, bold: true, height: 1.2)),
                      ),
                    ]),
                  ),
                if (s.showQr)
                  Align(
                    alignment: Alignment.centerRight,
                    child: _QrBox(lat: d.lat, lon: d.lon, size: qrSize),
                  ),
              ],
            ),
          ),
        ],
      ]),
    );
  }

  // ---- template 4: Advance -------------------------------------------

  Widget _advance(_StampStyle st, double panelW) {
    final s = st.s, d = st.d, u = st.u;
    final pad = 22 * u, gap = 16 * u;
    final mapScale = [0.75, 1.0, 1.3][s.mapSizePref.clamp(0, 2)];
    final mapW = s.showMap ? min(300 * u * mapScale, panelW * 0.34) : 0.0;
    final right = <(IconData, String)>[
      if (s.showWeather && d.temp != null)
        (Icons.thermostat, '${d.temp!.toStringAsFixed(2)}° C'),
      if (s.showCompass)
        (Icons.explore, '${d.heading.round()}° ${_short(d.heading)}'),
      if (s.showSensor) (Icons.explore, '${d.mag.toStringAsFixed(2)} µT'),
    ];
    final bottom = <(IconData, String)>[
      if (s.showWeather && d.wind != null)
        (Icons.air, '${d.wind!.toStringAsFixed(2)} km/h'),
      if (s.showWeather && d.hum != null)
        (Icons.water_drop, '${d.hum!.round()}%'),
      if (s.showAltitude) (Icons.terrain, '${d.alt.round()} m'),
    ];
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (mapW > 0) ...[
        _map(st, mapW, mapW * 1.15, radius: s.cornerRadius.toDouble()),
        SizedBox(width: gap),
      ],
      Expanded(
        child: Container(
          padding: EdgeInsets.all(pad),
          decoration: _panelDeco(st),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _titleLine(st),
                  _lines(st, _infoLines(st, plus: true)),
                  if (bottom.isNotEmpty) ...[
                    SizedBox(height: 8 * u),
                    Wrap(
                      spacing: 18 * u,
                      runSpacing: 4 * u,
                      children: [
                        for (final b in bottom) _iconLine(st, b.$1, b.$2),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (right.isNotEmpty) ...[
              SizedBox(width: gap),
              SizedBox(
                width: min(185 * u, panelW * 0.24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < right.length; i++) ...[
                      if (i > 0) SizedBox(height: 26 * u),
                      _iconLine(st, right[i].$1, right[i].$2),
                    ],
                  ],
                ),
              ),
            ],
          ]),
        ),
      ),
    ]);
  }

  // ---- template 5: DateTime ------------------------------------------

  Widget _dateTime(_StampStyle st, double panelW) {
    final s = st.s, d = st.d, u = st.u;
    final pad = 22 * u;
    final now = d.capturedAt;
    return Container(
      width: panelW,
      padding: EdgeInsets.all(pad),
      decoration: _panelDeco(st),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            Text(DateFormat('hh:mm a').format(now),
                style: st.style(64, bold: true, height: 1.1)),
            Container(
              width: 5 * u,
              height: 84 * u,
              margin: EdgeInsets.symmetric(horizontal: 18 * u),
              color: const Color(0xFFFFC400),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(DateFormat('dd MMMM yyyy').format(now),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: st.style(32, bold: true, height: 1.2)),
                  Text(DateFormat('EEEE').format(now),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: st.style(30, bold: true, height: 1.2)),
                ],
              ),
            ),
          ]),
          SizedBox(height: 8 * u),
          _titleLine(st),
          _lines(st, _infoLines(st, note: true), firstBold: true),
          if (!s.showAddress && !s.showCoords && !s.showDateTime)
            const SizedBox.shrink(),
        ],
      ),
    );
  }

  // ---- template 6: Scan Location -------------------------------------

  Widget _scan(_StampStyle st, double panelW) {
    final d = st.d, u = st.u;
    final pad = 22 * u, gap = 16 * u;
    final qrS = min(252 * u, panelW * 0.32);
    return Container(
      width: panelW,
      padding: EdgeInsets.all(pad),
      decoration: _panelDeco(st),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _titleLine(st),
              _lines(st, _infoLines(st, gmt: false), firstBold: true),
            ],
          ),
        ),
        SizedBox(width: gap),
        _QrBox(lat: d.lat, lon: d.lon, size: qrS),
      ]),
    );
  }

  // ---- template 7: Classic Plus --------------------------------------

  Widget _classicPlus(_StampStyle st, double panelW) {
    final s = st.s, u = st.u;
    final pad = 22 * u;
    final mapScale = [0.75, 1.0, 1.3][s.mapSizePref.clamp(0, 2)];
    final mapW = s.showMap ? min(300 * u * mapScale, panelW * 0.36) : 0.0;
    return Container(
      width: panelW,
      decoration: _panelDeco(st),
      clipBehavior: Clip.antiAlias,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (mapW > 0) _map(st, mapW, mapW * 1.15, radius: 0),
        Expanded(
          child: Padding(
            padding: EdgeInsets.all(pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _titleLine(st),
                _lines(st, _infoLines(st, note: true)),
              ],
            ),
          ),
        ),
      ]),
    );
  }

  // ---- template 8: Reporting -----------------------------------------

  Widget _reporting(_StampStyle st, double panelW) {
    final s = st.s, u = st.u;
    final pad = 22 * u, gap = 16 * u;
    final mapScale = [0.75, 1.0, 1.3][s.mapSizePref.clamp(0, 2)];
    final mapW = s.showMap ? min(270 * u * mapScale, panelW * 0.32) : 0.0;
    return Container(
      width: panelW,
      padding: EdgeInsets.all(pad),
      decoration: _panelDeco(st),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (mapW > 0) ...[
          SizedBox(
            width: mapW,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: mapW,
                padding: EdgeInsets.symmetric(vertical: 9 * u),
                decoration: BoxDecoration(
                  color: const Color(0xFF16A34A),
                  borderRadius: BorderRadius.circular(10 * u),
                ),
                child: Text('Check In',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 26 * u,
                        fontWeight: FontWeight.bold)),
              ),
              SizedBox(height: 10 * u),
              _map(st, mapW, mapW * 0.9),
            ]),
          ),
          SizedBox(width: gap),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _titleLine(st),
              _lines(st, _infoLines(st, note: true)),
            ],
          ),
        ),
      ]),
    );
  }

  // ---- template 9: Navigation Compass --------------------------------

  Widget _navigation(_StampStyle st, double panelW) {
    final s = st.s, d = st.d, u = st.u;
    final pad = 22 * u, gap = 16 * u;
    final leftW = min(300 * u, panelW * 0.36);
    final dialD = leftW - 2 * pad;
    final stats = <(IconData, String)>[
      if (s.showAltitude) (Icons.terrain, '${d.alt.round()} m'),
      if (s.showWeather && d.temp != null)
        (Icons.thermostat, '${d.temp!.toStringAsFixed(2)}° C'),
      if (s.showSensor) (Icons.explore, '${d.mag.toStringAsFixed(2)} µT'),
      if (s.showWeather && d.wind != null)
        (Icons.air, '${d.wind!.toStringAsFixed(2)} km/h'),
      if (s.showWeather && d.hum != null)
        (Icons.water_drop, '${d.hum!.round()}%'),
      if (s.showWeather && d.pres != null)
        (Icons.speed, '${d.pres!.round()} hpa'),
      if (s.showAccuracy) (Icons.my_location, '${d.acc.round()} m'),
    ];
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          width: leftW,
          padding: EdgeInsets.all(pad),
          decoration: _panelDeco(st),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: dialD,
              height: dialD,
              child: CustomPaint(
                painter: _CompassPainter(
                  heading: d.heading,
                  text: st.text,
                  accent: st.accent,
                  u: u,
                ),
                child: Center(
                  child: Text('${d.heading.round()}° ${_short(d.heading)}',
                      style: st.style(30, bold: true, height: 1.1)),
                ),
              ),
            ),
            SizedBox(height: 14 * u),
            Container(
              width: dialD,
              padding: EdgeInsets.symmetric(vertical: 10 * u),
              decoration: BoxDecoration(
                color: const Color(0xFF6B7280),
                borderRadius: BorderRadius.circular(12 * u),
              ),
              child: Text('Facing ${compassName(d.heading)}',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 25 * u,
                      fontWeight: FontWeight.bold)),
            ),
          ]),
        ),
        SizedBox(width: gap),
        Expanded(
          child: Container(
            padding: EdgeInsets.all(pad),
            decoration: _panelDeco(st),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _titleLine(st),
                _lines(st, _infoLines(st, plus: true, author: true)),
                if (s.showCompass)
                  Text('Azimuth/Bearing : ${d.heading.toStringAsFixed(1)}°',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: st.style(25, height: 1.4)),
                if (d.aqi != null)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('AQI: ', style: st.style(23, height: 1.4)),
                    Container(
                      width: 16 * u,
                      height: 16 * u,
                      decoration: BoxDecoration(
                          color: _aqiColor(d.aqi!), shape: BoxShape.circle),
                    ),
                    Flexible(
                      child: Text(' ${d.aqi!.round()} (${aqiLabel(d.aqi!)})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: st.style(23, height: 1.4)),
                    ),
                  ]),
                if (stats.isNotEmpty) ...[
                  SizedBox(height: 8 * u),
                  Wrap(
                    spacing: 20 * u,
                    runSpacing: 6 * u,
                    children: [
                      for (final it in stats) _iconLine(st, it.$1, it.$2),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ]),
    );
  }
}

/// Shared sizes/colors for one preview build. Font sizes are given in
/// renderer design units and scaled by [u].
class _StampStyle {
  final Settings s;
  final StampData d;
  final double u;
  final Color accent;
  final Color text;
  final bool light;

  const _StampStyle({
    required this.s,
    required this.d,
    required this.u,
    required this.accent,
    required this.text,
    required this.light,
  });

  TextStyle style(double designSize,
      {bool bold = false, double height = 1.3, Color? color}) {
    return TextStyle(
      color: color ?? text,
      fontSize: designSize * u,
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
      height: height,
      // Transparent panel theme: keep text readable over any scene.
      shadows: s.panelTheme == 4
          ? const [Shadow(color: Colors.black87, blurRadius: 4)]
          : null,
    );
  }
}

String _short(double heading) {
  const names = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  return names[((((heading % 360) + 360) % 360) / 45 + 0.5).floor() % 8];
}

Color _aqiColor(double aqi) => aqi <= 50
    ? const Color(0xFF16A34A)
    : aqi <= 100
        ? const Color(0xFFEAB308)
        : aqi <= 150
            ? const Color(0xFFF97316)
            : aqi <= 200
                ? const Color(0xFFDC2626)
                : aqi <= 300
                    ? const Color(0xFF9333EA)
                    : const Color(0xFF881337);

/// Real QR (Google Maps link for the coordinates), painted with the
/// same encoder the stamp uses.
class _QrBox extends StatelessWidget {
  final double lat, lon, size;
  const _QrBox({required this.lat, required this.lon, required this.size});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _QrPainter(lat, lon)),
    );
  }
}

class _QrPainter extends CustomPainter {
  final double lat, lon;
  const _QrPainter(this.lat, this.lon);

  @override
  void paint(Canvas canvas, Size size) {
    QrService.draw(canvas, Offset.zero & size, lat, lon);
  }

  @override
  bool shouldRepaint(_QrPainter old) =>
      QrService.mapsUrl(old.lat, old.lon) != QrService.mapsUrl(lat, lon);
}

/// Compass dial: tick ring + cardinal letters rotate against the
/// heading, amber marker fixed at the top (direction of travel).
class _CompassPainter extends CustomPainter {
  final double heading;
  final Color text;
  final Color accent;
  final double u;
  const _CompassPainter(
      {required this.heading,
      required this.text,
      required this.accent,
      required this.u});

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final ring = Paint()
      ..color = text.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = max(1.0, 2 * u);
    canvas.drawCircle(center, radius - 1, ring);
    final tick = Paint()
      ..color = text.withValues(alpha: 0.55)
      ..strokeWidth = max(1.0, 2 * u);
    for (var i = 0; i < 72; i++) {
      final deg = i * 5 - heading;
      final a = (deg - 90) * pi / 180;
      final len = i % 18 == 0 ? 14 * u : (i % 6 == 0 ? 10 * u : 6 * u);
      canvas.drawLine(
        center + Offset(cos(a), sin(a)) * (radius - len - 2 * u),
        center + Offset(cos(a), sin(a)) * (radius - 2 * u),
        tick,
      );
    }
    const cardinals = [
      ('N', 0.0, true),
      ('E', 90.0, false),
      ('S', 180.0, false),
      ('W', 270.0, false)
    ];
    for (final (label, deg, isNorth) in cardinals) {
      final a = (deg - heading - 90) * pi / 180;
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: isNorth ? Colors.redAccent : text,
            fontSize: 24 * u,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final pos = center +
          Offset(cos(a), sin(a)) * (radius - 30 * u) -
          Offset(tp.width / 2, tp.height / 2);
      tp.paint(canvas, pos);
    }
    // Fixed top marker.
    final marker = Path()
      ..moveTo(center.dx, center.dy - radius + 2 * u)
      ..lineTo(center.dx - 8 * u, center.dy - radius - 8 * u)
      ..lineTo(center.dx + 8 * u, center.dy - radius - 8 * u)
      ..close();
    canvas.drawPath(marker, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_CompassPainter old) =>
      old.heading != heading || old.text != text || old.u != u;
}

/// Map thumbnail at the stamp's target zoom (z18 satellite/street,
/// see OfflineMapService.mapZoomFor), pin at the exact center.
/// Stitches the 1-4 tiles the visible window overlaps (disk first,
/// then one parallel network fetch that also warms the stamp's
/// cache), so a pin near a tile edge never shows a blank side.
/// Offline with only a lower zoom cached (z17/z16 area downloads),
/// that tile is crop-scaled to the same framing — pin still
/// centered, only sharpness drops — and a background retry upgrades
/// to the target zoom. Google static images are read from the
/// zoom-keyed disk cache only (the camera's prefetch warms them),
/// with the same lower-zoom crop-scaled fallback. Rebuilds never
/// refetch: loads key on layer/zoom/visible tile range.
class _MapThumb extends StatefulWidget {
  final double lat, lon, width, height, radius;
  final Settings settings;
  const _MapThumb({
    required this.lat,
    required this.lon,
    required this.settings,
    required this.width,
    required this.height,
    required this.radius,
  });

  @override
  State<_MapThumb> createState() => _MapThumbState();
}

class _MapThumbState extends State<_MapThumb> {
  // Tile-layer result: (bytes, tileX, tileY) at [_zoomUsed], tile
  // coords unwrapped (x may exceed the grid at the antimeridian).
  List<(Uint8List, int, int)> _tiles = const [];
  // Google result: one centered static image at [_zoomUsed].
  Uint8List? _googleBytes;
  String _key = '';
  // Zoom the current image came from, and the target zoom its
  // framing matches; their difference drives the crop scaling.
  int _zoomUsed = OfflineMapService.satelliteZoom;
  int _frameZoom = OfflineMapService.satelliteZoom;
  // Fractional tile coords of the pin at [_zoomUsed].
  double _xf = 0, _yf = 0;
  int _expectedTiles = 0;
  bool _complete = false;
  Timer? _retry;
  int _retries = 0;

  int get _targetZoom => OfflineMapService.mapZoomFor(widget.settings);

  /// Digital crop for a lower-zoom fallback, capped at 4x (z16
  /// equivalent) exactly as in the stamp composite.
  double get _cropScale => min(1 << (_frameZoom - _zoomUsed), 4).toDouble();

  /// On-screen size of one source tile (or the Google image): the
  /// visible window is 1/1.6 of a target-zoom tile across, a
  /// close-up matching the stamped photo's framing.
  double get _tileDisplay =>
      max(widget.width, widget.height) * 1.6 * _cropScale;

  String get _tileKey {
    final s = widget.settings;
    final layer = OfflineMapService.layerFor(s);
    final z = _targetZoom;
    if (OfflineMapService.isGoogle(layer)) {
      return '$layer/$z/${widget.lat.toStringAsFixed(4)}_'
          '${widget.lon.toStringAsFixed(4)}';
    }
    final (xf, yf) = OfflineMapService.tileFraction(widget.lat, widget.lon, z);
    final base = max(widget.width, widget.height) * 1.6;
    final halfW = widget.width / 2 / base, halfH = widget.height / 2 / base;
    return '$layer/$z/${(xf - halfW).floor()}-${(xf + halfW).floor()}/'
        '${(yf - halfH).floor()}-${(yf + halfH).floor()}';
  }

  void _setPin(int z) {
    final (xf, yf) = OfflineMapService.tileFraction(widget.lat, widget.lon, z);
    // Clamp inside the tile grid (pole/antimeridian edge) so the
    // pin tile always exists, as in the stamp composite.
    final maxF = (1 << z) - 0.001;
    _xf = xf.clamp(0.0, maxF).toDouble();
    _yf = yf.clamp(0.0, maxF).toDouble();
  }

  @override
  void initState() {
    super.initState();
    _zoomUsed = _frameZoom = _targetZoom;
    _setPin(_zoomUsed);
    _load();
  }

  @override
  void didUpdateWidget(_MapThumb old) {
    super.didUpdateWidget(old);
    // Pin moves with the fix even when the tile set is unchanged.
    _setPin(_zoomUsed);
    if (_tileKey != _key) {
      _retries = 0;
      _load();
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  void _scheduleRetry() {
    if (_complete || _retries >= 3) return;
    // Prefetch may still be warming the cache (or we just came
    // online): retry a few times, then keep what we have.
    _retries++;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 4), () {
      if (mounted && !_complete) _load();
    });
  }

  Future<void> _load() async {
    final key = _tileKey;
    _key = key;
    final s = widget.settings;
    final layer = OfflineMapService.layerFor(s);
    final target = _targetZoom;
    try {
      if (OfflineMapService.isGoogle(layer)) {
        for (var z2 = target; z2 >= target - 2; z2--) {
          final bytes = await OfflineMapService.readGoogle(
              widget.lat, widget.lon, s.mapType,
              zoom: z2);
          if (bytes == null) continue;
          if (!mounted || _key != key) return;
          setState(() {
            _googleBytes = bytes;
            _tiles = const [];
            _zoomUsed = z2;
            _frameZoom = target;
            _expectedTiles = 0;
            _complete = z2 == target;
            _setPin(z2);
          });
          _scheduleRetry();
          return;
        }
      } else {
        for (var z2 = target; z2 >= OfflineMapService.minZoom; z2--) {
          var (xf, yf) =
              OfflineMapService.tileFraction(widget.lat, widget.lon, z2);
          final maxF = (1 << z2) - 0.001;
          xf = xf.clamp(0.0, maxF).toDouble();
          yf = yf.clamp(0.0, maxF).toDouble();
          final crop = min(1 << (target - z2), 4).toDouble();
          final base = max(widget.width, widget.height) * 1.6 * crop;
          final halfW = widget.width / 2 / base;
          final halfH = widget.height / 2 / base;
          final n = 1 << z2;
          final coords = <(int, int)>[
            for (var ty = (yf - halfH).floor();
                ty <= (yf + halfH).floor();
                ty++)
              if (ty >= 0 && ty < n)
                for (var tx = (xf - halfW).floor();
                    tx <= (xf + halfW).floor();
                    tx++)
                  (tx, ty),
          ];
          int wrapX(int tx) => ((tx % n) + n) % n;
          // Disk first: a cached pin tile shows instantly, never
          // held up by a neighbour's network fetch.
          var bytes = await Future.wait([
            for (final (tx, ty) in coords)
              OfflineMapService.readTile(layer, z2, wrapX(tx), ty),
          ]);
          final pinIdx = coords.indexOf((xf.floor(), yf.floor()));
          if ((pinIdx < 0 || bytes[pinIdx] == null) && z2 >= target - 1) {
            // Nothing usable cached at this zoom: fetch online
            // (target zoom, then one level down for imagery gaps).
            // Deeper zooms are disk-only fallback, no network.
            bytes = await Future.wait([
              for (final (tx, ty) in coords)
                OfflineMapService.fetchTileBytes(layer, z2, wrapX(tx), ty,
                    cartoKey: s.cartoKey),
            ]);
          }
          if (pinIdx < 0 || bytes[pinIdx] == null) continue;
          if (!mounted || _key != key) return;
          final tiles = <(Uint8List, int, int)>[
            for (var i = 0; i < coords.length; i++)
              if (bytes[i] != null) (bytes[i]!, coords[i].$1, coords[i].$2),
          ];
          setState(() {
            _tiles = tiles;
            _googleBytes = null;
            _zoomUsed = z2;
            _frameZoom = target;
            _expectedTiles = coords.length;
            _complete = z2 == target && tiles.length == coords.length;
            _setPin(z2);
          });
          if (tiles.length < coords.length && z2 == target) {
            // Fill missing neighbours in the background; the pin
            // tile already on screen stays put meanwhile.
            _fillMissing(key, layer, z2, coords, bytes, s.cartoKey);
          } else {
            _scheduleRetry();
          }
          return;
        }
      }
    } catch (_) {
      // Fall through to the placeholder + retry below.
    }
    if (!mounted || _key != key) return;
    setState(() {
      _tiles = const [];
      _googleBytes = null;
      _zoomUsed = _frameZoom = target;
      _expectedTiles = 0;
      _complete = false;
      _setPin(target);
    });
    _scheduleRetry();
  }

  /// Background fetch of neighbour tiles missing from disk at the
  /// target zoom; merges them in when they land (same key only).
  Future<void> _fillMissing(String key, String layer, int z,
      List<(int, int)> coords, List<Uint8List?> have, String cartoKey) async {
    final n = 1 << z;
    final missing = [
      for (var i = 0; i < coords.length; i++)
        if (have[i] == null) coords[i],
    ];
    final fetched = await Future.wait([
      for (final (tx, ty) in missing)
        OfflineMapService.fetchTileBytes(layer, z, ((tx % n) + n) % n, ty,
            cartoKey: cartoKey),
    ]);
    if (!mounted || _key != key) return;
    final add = <(Uint8List, int, int)>[
      for (var i = 0; i < missing.length; i++)
        if (fetched[i] != null) (fetched[i]!, missing[i].$1, missing[i].$2),
    ];
    if (add.isEmpty) {
      _scheduleRetry();
      return;
    }
    setState(() {
      _tiles = [..._tiles, ...add];
      _complete = _zoomUsed == _frameZoom && _tiles.length >= _expectedTiles;
    });
    _scheduleRetry();
  }

  String get _attribution {
    final s = widget.settings;
    if (s.mapProvider == 2 && s.googleKey.trim().isNotEmpty) return '';
    if (s.mapType == 1) return 'Esri';
    if (s.mapProvider == 1 && s.cartoKey.trim().isNotEmpty) {
      return '© OpenStreetMap, © CARTO';
    }
    return '© OpenStreetMap';
  }

  @override
  Widget build(BuildContext context) {
    final tileD = _tileDisplay;
    final pin = min(widget.width, widget.height) * 0.09;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: Stack(fit: StackFit.expand, children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                Color(0xFFBFE3D0),
                Color(0xFF8FC7A8),
                Color(0xFF6FB3C9),
              ]),
            ),
          ),
          if (_googleBytes != null)
            // Centered static image, crop-scaled when it came from
            // a lower zoom: pin in the middle either way.
            Positioned(
              left: widget.width / 2 - tileD / 2,
              top: widget.height / 2 - tileD / 2,
              width: tileD,
              height: tileD,
              child: Image.memory(_googleBytes!,
                  fit: BoxFit.fill, gaplessPlayback: true),
            ),
          for (final (bytes, tx, ty) in _tiles)
            // Each tile positioned so the pin sits at the exact
            // center of the thumbnail, matching the stamped photo.
            Positioned(
              left: widget.width / 2 - (_xf - tx) * tileD,
              top: widget.height / 2 - (_yf - ty) * tileD,
              width: tileD,
              height: tileD,
              child:
                  Image.memory(bytes, fit: BoxFit.fill, gaplessPlayback: true),
            ),
          Positioned(
            left: widget.width / 2 - pin,
            top: widget.height / 2 - pin,
            child: _pinDot(pin),
          ),
          if (_attribution.isNotEmpty)
            Positioned(
              left: 3,
              bottom: 2,
              child: Text(_attribution,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: max(6.0, widget.width * 0.045),
                    shadows: const [
                      Shadow(color: Colors.black87, blurRadius: 3)
                    ],
                  )),
            ),
        ]),
      ),
    );
  }

  Widget _pinDot(double r) {
    return Container(
      width: r * 2,
      height: r * 2,
      decoration:
          const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
      child: Center(
        child: Container(
          width: r * 1.3,
          height: r * 1.3,
          decoration:
              const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
        ),
      ),
    );
  }
}
