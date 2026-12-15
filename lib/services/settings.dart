import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Settings extends ChangeNotifier {
  bool showMap = true, showCompass = true, showLocation = true, showWeather = true;
  bool showSensor = true, showAuthor = true, showNote = true, showLogo = true;
  bool stampTop = false, grid = false;
  double fontSize = 1.0, opacity = 0.6;
  int quality = 1, timer = 0;
  int themeMode = 0; // 0 system, 1 light, 2 dark
  int gpsAccuracy = 0; // 0 best, 1 high, 2 balanced
  int gpsInterval = 1; // seconds
  int coordFormat = 0; // 0 decimal, 1 DMS
  String author = '', note = '';
  late SharedPreferences _p;

  void changed() => notifyListeners();

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    final s = _p.getString('settings');
    if (s == null) return;
    final j = jsonDecode(s) as Map<String, dynamic>;
    showMap = j['showMap'] ?? showMap;
    showCompass = j['showCompass'] ?? showCompass;
    showLocation = j['showLocation'] ?? showLocation;
    showWeather = j['showWeather'] ?? showWeather;
    showSensor = j['showSensor'] ?? showSensor;
    showAuthor = j['showAuthor'] ?? showAuthor;
    showNote = j['showNote'] ?? showNote;
    showLogo = j['showLogo'] ?? showLogo;
    stampTop = j['stampTop'] ?? stampTop;
    grid = j['grid'] ?? grid;
    fontSize = (j['fontSize'] ?? fontSize).toDouble();
    opacity = (j['opacity'] ?? opacity).toDouble();
    quality = j['quality'] ?? quality;
    timer = j['timer'] ?? timer;
    themeMode = j['themeMode'] ?? themeMode;
    gpsAccuracy = j['gpsAccuracy'] ?? gpsAccuracy;
    gpsInterval = j['gpsInterval'] ?? gpsInterval;
    coordFormat = j['coordFormat'] ?? coordFormat;
    author = j['author'] ?? author;
    note = j['note'] ?? note;
  }

  Future<void> save() => _p
      .setString(
          'settings',
          jsonEncode({
            'showMap': showMap, 'showCompass': showCompass, 'showLocation': showLocation,
            'showWeather': showWeather, 'showSensor': showSensor, 'showAuthor': showAuthor,
            'showNote': showNote, 'showLogo': showLogo, 'stampTop': stampTop, 'grid': grid,
            'fontSize': fontSize, 'opacity': opacity, 'quality': quality, 'timer': timer,
            'themeMode': themeMode, 'gpsAccuracy': gpsAccuracy, 'gpsInterval': gpsInterval,
            'coordFormat': coordFormat, 'author': author, 'note': note,
          }))
      .then((_) {});
}

final settings = Settings();
