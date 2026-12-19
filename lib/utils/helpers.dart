import 'dart:async';

import 'package:flutter/material.dart';

const _alpha = '23456789CFGHJMPQRVWX';

/// Open Location Code (Plus Code), 10 digits
String plusCode(double lat, double lon) {
  var la = ((lat.clamp(-90.0, 89.999999).toDouble() + 90) * 8000).floor();
  var lo = (((lon + 180) % 360) * 8000).floor();
  final lc = <String>[], oc = <String>[];
  for (var i = 0; i < 5; i++) {
    lc.insert(0, _alpha[la % 20]);
    la ~/= 20;
    oc.insert(0, _alpha[lo % 20]);
    lo ~/= 20;
  }
  final b = StringBuffer();
  for (var i = 0; i < 5; i++) {
    if (i == 4) b.write('+');
    b.write(lc[i]);
    b.write(oc[i]);
  }
  return b.toString();
}

String compassName(double d) {
  const n = [
    'North',
    'Northeast',
    'East',
    'Southeast',
    'South',
    'Southwest',
    'West',
    'Northwest'
  ];
  return n[((((d % 360) + 360) % 360) / 45 + 0.5).floor() % 8];
}

String _dms(double v, String pos, String neg) {
  final a = v.abs();
  var d = a.floor();
  var m = ((a - d) * 60).floor();
  var s = ((a - d) * 60 - m) * 60;
  if (s >= 59.995) {
    // Rounding would print 60.00"; carry into minutes/degrees instead.
    s = 0;
    if (++m == 60) {
      m = 0;
      d++;
    }
  }
  return '$d°$m\'${s.toStringAsFixed(2)}"${v >= 0 ? pos : neg}';
}

/// US AQI band label (Open-Meteo `us_aqi`).
String aqiLabel(double aqi) => aqi <= 50
    ? 'Good'
    : aqi <= 100
        ? 'Moderate'
        : aqi <= 150
            ? 'Unhealthy for Sensitive Groups'
            : aqi <= 200
                ? 'Unhealthy'
                : aqi <= 300
                    ? 'Very Unhealthy'
                    : 'Hazardous';

/// format 0 = decimal degrees, 1 = degrees/minutes/seconds
String fmtCoord(double lat, double lon, int format) => format == 1
    ? '${_dms(lat, 'N', 'S')} ${_dms(lon, 'E', 'W')}'
    : 'Lat ${lat.toStringAsFixed(6)}, Lon ${lon.toStringAsFixed(6)}';

OverlayEntry? _topMessageEntry;
Timer? _topMessageTimer;

/// Non-blocking banner pinned to the top of the screen (instead of a
/// bottom SnackBar, which is easy to miss / hidden behind controls).
/// Auto-dismisses after a few seconds; tap or swipe left/right to dismiss sooner. A new
/// message replaces any banner still showing.
void showTopMessage(BuildContext context, String message,
    {bool error = false}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  _topMessageTimer?.cancel();
  try {
    _topMessageEntry?.remove();
  } catch (_) {}
  _topMessageEntry = null;
  final topPad = MediaQuery.maybeOf(context)?.padding.top ?? 0;
  late final OverlayEntry entry;
  void dismiss() {
    _topMessageTimer?.cancel();
    if (_topMessageEntry != entry) return;
    _topMessageEntry = null;
    try {
      entry.remove();
    } catch (_) {}
  }

  entry = OverlayEntry(
    builder: (_) => Positioned(
      top: topPad + 12,
      left: 16,
      right: 16,
      child: Material(
        color: Colors.transparent,
        child: Dismissible(
          key: const ValueKey('top-message'),
          direction: DismissDirection.horizontal,
          onDismissed: (_) => dismiss(),
          child: GestureDetector(
            onTap: dismiss,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: error ? Colors.red.shade700 : const Color(0xFF1F2937),
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [
                  BoxShadow(
                      color: Colors.black38,
                      blurRadius: 10,
                      offset: Offset(0, 4))
                ],
              ),
              child: Row(children: [
                Icon(error ? Icons.error_outline : Icons.check_circle_outline,
                    color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(message,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white, fontSize: 14)),
                ),
              ]),
            ),
          ),
        ),
      ),
    ),
  );
  _topMessageEntry = entry;
  overlay.insert(entry);
  _topMessageTimer = Timer(const Duration(milliseconds: 3500), dismiss);
}
