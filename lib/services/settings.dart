import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Settings extends ChangeNotifier {
  bool showMap = true,
      showCompass = true,
      showLocation = true,
      showWeather = true;
  bool showSensor = true, showAuthor = true, showNote = true, showLogo = true;
  bool stampTop = false, grid = false;
  bool shutterSound = true, haptic = true;
  bool showQr = false; // QR code (Google Maps link) on stamp
  double fontSize = 1.0, opacity = 0.6;
  int quality = 1, timer = 0;
  int themeMode = 0; // 0 system, 1 light, 2 dark
  int gpsAccuracy = 0; // 0 best, 1 high, 2 balanced
  int gpsInterval = 1; // seconds
  int coordFormat = 0; // 0 decimal, 1 DMS
  int volumeAction = 1; // 0 capture photo, 1 control volume, 2 zoom control
  int tapAction = 0; // 0 focus, 1 capture photo
  int stampOrientation = 0; // 0 auto, 1 portrait, 2 landscape
  int addressMode = 0; // 0 auto detect, 1 manual
  int mapProvider = 0; // 0 OpenStreetMap, 1 Carto Voyager, 2 Google Maps
  int aspectRatio = 2; // default 16:9 // 0 = 1:1, 1 = 4:3, 2 = 16:9, 3 = Full
  int intervalSec = 0; // interval shooting seconds, 0 = off
  int mapType = 0; // 0 street, 1 satellite
  int stampTemplate =
      0; // 0 Classic, 1 Compact, 2 Pro, 3 Minimal, 4 Advance, 5 DateTime,
  // 6 Scan Location, 7 Classic Plus, 8 Reporting, 9 Navigation Compass
  int stampPosition =
      0; // 0 bottom-left, 1 bottom-right, 2 top-left, 3 top-right
  String author = '', note = '', manualAddress = '';
  String cartoKey = '', googleKey = '';
  // Last API-key test result per provider, persisted so reopening
  // Settings shows it: 0 = not tested, 1 = connected, 2 = not connected.
  int cartoStatus = 0, googleStatus = 0;
  int cartoStatusAt = 0, googleStatusAt = 0; // epoch ms of the test
  String cartoStatusMsg = '', googleStatusMsg = '';
  String companyLogoPath = ''; // user-picked logo shown on stamp
  // Stamp editor (all default to the previous behaviour).
  bool showAddress = true, showCoords = true, showDateTime = true;
  bool showAltitude = true, showAccuracy = true, showPlusCode = true;
  bool showFlag = true, showWatermark = true;
  int panelTheme = 0; // 0 Dark, 1 Light, 2 Blue, 3 Green, 4 Transparent
  int accentColor = 0; // index into stampAccentColors
  double cornerRadius = 26; // stamp panel corner radius (design px)
  int mapSizePref = 1; // 0 small, 1 medium, 2 large mini-map
  int dateFormat = 0; // 0 '18 Dec 2026', 1 ISO, 2 US, 3 '18/12/2026'
  String watermarkText = 'GPS Camera Pro';
  List<String> fieldOrder = List.of(defaultFieldOrder);

  static const defaultFieldOrder = [
    'address',
    'coords',
    'pluscode',
    'datetime',
    'accuracy',
    'altitude',
    'compass',
    'sensor',
    'weather',
    'author',
    'note',
  ];
  // Accent presets (ARGB): teal, amber, blue, green, pink, white.
  static const stampAccentColors = [
    0xFF7FE3D0,
    0xFFFBBF24,
    0xFF60A5FA,
    0xFF4ADE80,
    0xFFF472B6,
    0xFFFFFFFF,
  ];
  // Panel base colors (ARGB) per panelTheme; transparent handled specially.
  static const stampPanelColors = [
    0xFF000000,
    0xFFFFFFFF,
    0xFF0B3D66,
    0xFF0B4D2E,
    0xFF000000,
  ];

  /// Restore every stamp-editor setting to its default.
  void resetStampDefaults() {
    showMap = showCompass = showLocation = showWeather = true;
    showSensor = showAuthor = showNote = showLogo = true;
    showQr = false;
    showAddress = showCoords = showDateTime = true;
    showAltitude = showAccuracy = showPlusCode = true;
    showFlag = showWatermark = true;
    fontSize = 1.0;
    opacity = 0.6;
    stampTemplate = 0;
    stampPosition = 0;
    stampTop = false;
    panelTheme = 0;
    accentColor = 0;
    cornerRadius = 26;
    mapSizePref = 1;
    dateFormat = 0;
    coordFormat = 0;
    watermarkText = 'GPS Camera Pro';
    fieldOrder = List.of(defaultFieldOrder);
  }

  SharedPreferences? _p;
  bool _loaded = false;

  void changed() => notifyListeners();

  /// Clamp every numeric setting into the range the UI/services expect, so
  /// a stale or corrupt saved value can never crash a dropdown, slider,
  /// list index or colour alpha.
  void _normalize() {
    int clampI(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);
    int allowed(int v, List<int> xs, int fallback) =>
        xs.contains(v) ? v : fallback;
    fontSize = fontSize.clamp(0.6, 1.6).toDouble();
    opacity = opacity.clamp(0.1, 1.0).toDouble();
    cornerRadius = cornerRadius.clamp(0, 44).toDouble();
    quality = clampI(quality, 0, 2);
    timer = allowed(timer, const [0, 3, 10], 0);
    themeMode = clampI(themeMode, 0, 2);
    gpsAccuracy = clampI(gpsAccuracy, 0, 2);
    gpsInterval = allowed(gpsInterval, const [1, 2, 5, 10], 1);
    coordFormat = clampI(coordFormat, 0, 1);
    volumeAction = clampI(volumeAction, 0, 2);
    tapAction = clampI(tapAction, 0, 1);
    stampOrientation = clampI(stampOrientation, 0, 2);
    addressMode = clampI(addressMode, 0, 1);
    mapProvider = clampI(mapProvider, 0, 2);
    cartoStatus = clampI(cartoStatus, 0, 2);
    googleStatus = clampI(googleStatus, 0, 2);
    if (cartoKey.trim().isEmpty) {
      cartoStatus = 0;
      cartoStatusAt = 0;
      cartoStatusMsg = '';
    }
    if (googleKey.trim().isEmpty) {
      googleStatus = 0;
      googleStatusAt = 0;
      googleStatusMsg = '';
    }
    aspectRatio = clampI(aspectRatio, 0, 3);
    intervalSec = allowed(intervalSec, const [0, 3, 5, 10, 30, 60], 0);
    mapType = clampI(mapType, 0, 1);
    stampTemplate = clampI(stampTemplate, 0, 9);
    stampPosition = clampI(stampPosition, 0, 3);
    stampTop = stampPosition >= 2;
    panelTheme = clampI(panelTheme, 0, 4);
    accentColor = clampI(accentColor, 0, stampAccentColors.length - 1);
    mapSizePref = clampI(mapSizePref, 0, 2);
    dateFormat = clampI(dateFormat, 0, 3);
    final seen = <String>{};
    fieldOrder = [
      for (final k in fieldOrder)
        if (defaultFieldOrder.contains(k) && seen.add(k)) k,
      for (final k in defaultFieldOrder)
        if (!seen.contains(k)) k,
    ];
  }

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    _loaded = true;
    final raw = _p!.getString('settings');
    if (raw == null) {
      _normalize();
      return;
    }
    Map<String, dynamic> j;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        _normalize();
        return;
      }
      j = decoded;
    } catch (_) {
      _normalize(); // corrupt saved JSON: fall back to defaults, never crash
      return;
    }
    _applyJson(j);
  }

  void _applyJson(Map<String, dynamic> j) {
    bool b(String k, bool fallback) => j[k] is bool ? j[k] as bool : fallback;
    int i(String k, int fallback) =>
        j[k] is num ? (j[k] as num).toInt() : fallback;
    double d(String k, double fallback) =>
        j[k] is num ? (j[k] as num).toDouble() : fallback;
    String t(String k, String fallback) =>
        j[k] is String ? j[k] as String : fallback;
    showMap = b('showMap', showMap);
    showCompass = b('showCompass', showCompass);
    showLocation = b('showLocation', showLocation);
    showWeather = b('showWeather', showWeather);
    showSensor = b('showSensor', showSensor);
    showAuthor = b('showAuthor', showAuthor);
    showNote = b('showNote', showNote);
    showLogo = b('showLogo', showLogo);
    stampTop = b('stampTop', stampTop);
    grid = b('grid', grid);
    fontSize = d('fontSize', fontSize);
    opacity = d('opacity', opacity);
    quality = i('quality', quality);
    timer = i('timer', timer);
    themeMode = i('themeMode', themeMode);
    gpsAccuracy = i('gpsAccuracy', gpsAccuracy);
    gpsInterval = i('gpsInterval', gpsInterval);
    coordFormat = i('coordFormat', coordFormat);
    volumeAction = i('volumeAction', volumeAction);
    tapAction = i('tapAction', tapAction);
    stampOrientation = i('stampOrientation', stampOrientation);
    addressMode = i('addressMode', addressMode);
    author = t('author', author);
    note = t('note', note);
    manualAddress = t('manualAddress', manualAddress);
    mapProvider = i('mapProvider', mapProvider);
    cartoKey = t('cartoKey', cartoKey);
    googleKey = t('googleKey', googleKey);
    cartoStatus = i('cartoStatus', cartoStatus);
    googleStatus = i('googleStatus', googleStatus);
    cartoStatusAt = i('cartoStatusAt', cartoStatusAt);
    googleStatusAt = i('googleStatusAt', googleStatusAt);
    cartoStatusMsg = t('cartoStatusMsg', cartoStatusMsg);
    googleStatusMsg = t('googleStatusMsg', googleStatusMsg);
    aspectRatio = i('aspectRatio', aspectRatio);
    intervalSec = i('intervalSec', intervalSec);
    mapType = i('mapType', mapType);
    shutterSound = b('shutterSound', shutterSound);
    showQr = b('showQr', showQr);
    stampTemplate = i('stampTemplate', stampTemplate);
    // Migrate old stampTop flag to the new position setting.
    stampPosition = i('stampPosition', stampTop ? 2 : 0);
    companyLogoPath = t('companyLogoPath', companyLogoPath);
    haptic = b('haptic', haptic);
    // Editor fields migrate from the old master "Location data" toggle.
    showAddress = b('showAddress', showLocation);
    showCoords = b('showCoords', showLocation);
    showDateTime = b('showDateTime', showDateTime);
    showAltitude = b('showAltitude', showLocation);
    showAccuracy = b('showAccuracy', showLocation);
    showPlusCode = b('showPlusCode', showLocation);
    showFlag = b('showFlag', showFlag);
    showWatermark = b('showWatermark', showWatermark);
    panelTheme = i('panelTheme', panelTheme);
    accentColor = i('accentColor', accentColor);
    cornerRadius = d('cornerRadius', cornerRadius);
    mapSizePref = i('mapSizePref', mapSizePref);
    dateFormat = i('dateFormat', dateFormat);
    watermarkText = t('watermarkText', watermarkText);
    final order = j['fieldOrder'];
    if (order is List) {
      fieldOrder = order.whereType<String>().toList();
    }
    _normalize();
  }

  Map<String, dynamic> _toJson() => {
        'showMap': showMap,
        'showCompass': showCompass,
        'showLocation': showLocation,
        'showWeather': showWeather,
        'showSensor': showSensor,
        'showAuthor': showAuthor,
        'showNote': showNote,
        'showLogo': showLogo,
        'stampTop': stampTop,
        'grid': grid,
        'fontSize': fontSize,
        'opacity': opacity,
        'quality': quality,
        'timer': timer,
        'themeMode': themeMode,
        'gpsAccuracy': gpsAccuracy,
        'gpsInterval': gpsInterval,
        'coordFormat': coordFormat,
        'volumeAction': volumeAction,
        'tapAction': tapAction,
        'stampOrientation': stampOrientation,
        'addressMode': addressMode,
        'author': author,
        'note': note,
        'manualAddress': manualAddress,
        'mapProvider': mapProvider,
        'cartoKey': cartoKey,
        'googleKey': googleKey,
        'cartoStatus': cartoStatus,
        'googleStatus': googleStatus,
        'cartoStatusAt': cartoStatusAt,
        'googleStatusAt': googleStatusAt,
        'cartoStatusMsg': cartoStatusMsg,
        'googleStatusMsg': googleStatusMsg,
        'aspectRatio': aspectRatio,
        'intervalSec': intervalSec,
        'mapType': mapType,
        'shutterSound': shutterSound,
        'showQr': showQr,
        'stampTemplate': stampTemplate,
        'stampPosition': stampPosition,
        'companyLogoPath': companyLogoPath,
        'haptic': haptic,
        'showAddress': showAddress,
        'showCoords': showCoords,
        'showDateTime': showDateTime,
        'showAltitude': showAltitude,
        'showAccuracy': showAccuracy,
        'showPlusCode': showPlusCode,
        'showFlag': showFlag,
        'showWatermark': showWatermark,
        'panelTheme': panelTheme,
        'accentColor': accentColor,
        'cornerRadius': cornerRadius,
        'mapSizePref': mapSizePref,
        'dateFormat': dateFormat,
        'watermarkText': watermarkText,
        'fieldOrder': fieldOrder,
      };

  /// Independent copy (e.g. settings as they were at capture time, while
  /// the photo is still being stamped in the background queue).
  Settings clone() => Settings().._applyJson(_toJson());

  Future<void> save() async {
    // Never overwrite stored settings with defaults before load() ran.
    if (!_loaded || _p == null) return;
    _normalize();
    try {
      await _p!.setString('settings', jsonEncode(_toJson()));
    } catch (_) {}
  }
}

final settings = Settings();
