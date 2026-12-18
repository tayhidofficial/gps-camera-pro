import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/settings.dart';
import '../utils/helpers.dart';

/// temperature C, humidity %, pressure hPa, wind km/h, wind direction deg
typedef Wx = (double, double, double, double, double);

class PhotoRecord {
  final String path, name, address, date, note;
  final double lat, lon, alt;
  PhotoRecord(
      {required this.path,
      required this.name,
      required this.address,
      required this.date,
      required this.note,
      required this.lat,
      required this.lon,
      required this.alt});

  bool get isVideo => path.toLowerCase().endsWith('.mp4');

  Map<String, dynamic> toJson() => {
        'path': path,
        'name': name,
        'address': address,
        'date': date,
        'note': note,
        'lat': lat,
        'lon': lon,
        'alt': alt,
      };
  factory PhotoRecord.fromJson(Map<String, dynamic> j) => PhotoRecord(
      path: j['path'] is String ? j['path'] as String : '',
      name: j['name'] is String ? j['name'] as String : '',
      address: j['address'] is String ? j['address'] as String : '',
      date: j['date'] is String ? j['date'] as String : '',
      note: j['note'] is String ? j['note'] as String : '',
      lat: j['lat'] is num ? (j['lat'] as num).toDouble() : 0,
      lon: j['lon'] is num ? (j['lon'] as num).toDouble() : 0,
      alt: j['alt'] is num ? (j['alt'] as num).toDouble() : 0);
}

class StampData {
  double lat = 0, lon = 0, alt = 0, acc = 0, speed = 0, heading = 0, mag = 0;
  double? temp, hum, pres, wind, windDir;
  double? aqi; // US AQI from Open-Meteo air quality (Navigation template)
  String address = '', date = '', time = '', tz = '', offset = '';
  String author = '', note = '';
  String country = '', countryCode = '';
  bool altIsSeaLevel = false; // true when alt came from elevation lookup
  DateTime capturedAt = DateTime.now();
  String get plus => plusCode(lat, lon);

  /// Country flag emoji from the ISO country code (regional indicators).
  String get flag {
    final cc = countryCode.trim().toUpperCase();
    if (cc.length != 2) return '';
    final a = cc.codeUnitAt(0), b = cc.codeUnitAt(1);
    if (a < 65 || a > 90 || b < 65 || b > 90) return '';
    return String.fromCharCodes([0x1F1E6 + a - 65, 0x1F1E6 + b - 65]);
  }

  void applyWeather(Wx? w) {
    if (w == null) return;
    temp = w.$1;
    hum = w.$2;
    pres = w.$3;
    wind = w.$4;
    windDir = w.$5;
  }

  /// Short Plus Code (locality part), e.g. `24p3+xp`.
  String get shortPlus => plus.substring(4).toLowerCase();

  /// `24q4+g24, Bilkada, Rajshahi, Bangladesh` style line.
  String get plusAddress =>
      address.isEmpty ? shortPlus : '$shortPlus, $address';

  /// `Lat 24.037462° Long 89.104325°` (or DMS per coordinate format).
  String latLong(Settings s) => s.coordFormat == 1
      ? fmtCoord(lat, lon, 1)
      : 'Lat ${lat.toStringAsFixed(6)}° Long ${lon.toStringAsFixed(6)}°';

  /// `Friday, 18/12/2026 08:32 PM GMT +06:00`
  String get gmtDateTime =>
      '${DateFormat('EEEE, dd/MM/yyyy hh:mm a').format(capturedAt)} GMT $offset';

  /// `Friday, 18/12/2026 08:32 PM`
  String get shortDateTime =>
      DateFormat('EEEE, dd/MM/yyyy hh:mm a').format(capturedAt);

  String get noteLine =>
      'Note : ${note.trim().isEmpty ? 'Captured by GPS Camera Pro' : note.trim()}';

  /// Date in the user's chosen stamp format.
  String fmtDate(Settings s) {
    const patterns = ['dd MMM yyyy', 'yyyy-MM-dd', 'MM/dd/yyyy', 'dd/MM/yyyy'];
    return DateFormat(patterns[s.dateFormat.clamp(0, 3)]).format(capturedAt);
  }

  /// Stamp rows as (icon, text), in the user's field order. Every field
  /// has its own toggle (Stamp Editor); the template only changes layout.
  List<(IconData, String)> rows(Settings s) {
    final byKey = <String, List<(IconData, String)>>{
      if (s.showAddress && address.isNotEmpty)
        'address': [
          (
            Icons.location_on,
            (s.showFlag && flag.isNotEmpty) ? '$flag $address' : address
          )
        ],
      if (s.showCoords)
        'coords': [(Icons.my_location, fmtCoord(lat, lon, s.coordFormat))],
      if (s.showPlusCode) 'pluscode': [(Icons.tag, 'Plus Code $plus')],
      if (s.showDateTime)
        'datetime': [
          (Icons.calendar_month, '${fmtDate(s)}  •  $time  $tz (UTC$offset)')
        ],
      if (s.showAccuracy)
        'accuracy': [(Icons.gps_fixed, 'Accuracy ±${acc.round()} m')],
      if (s.showAltitude)
        'altitude': [
          (
            Icons.terrain,
            'Altitude ${alt.round()} m${altIsSeaLevel ? ' above sea level' : ''}'
          )
        ],
      if (s.showCompass)
        'compass': [
          (
            Icons.explore,
            'Direction ${compassName(heading)} ${heading.round()}°'
          )
        ],
      if (s.showSensor)
        'sensor': [
          (
            Icons.sensors,
            'Magnetic ${mag.toStringAsFixed(1)} µT  •  Speed ${(speed * 3.6).toStringAsFixed(1)} km/h'
          )
        ],
      if (s.showWeather && temp != null)
        'weather': [
          (
            Icons.thermostat,
            '${temp!.toStringAsFixed(1)}°C  •  Humidity ${hum?.round() ?? '-'}%  •  Pressure ${pres?.round() ?? '-'} hPa'
          ),
          (
            Icons.air,
            'Wind ${wind?.toStringAsFixed(1) ?? '-'} km/h ${windDir?.round() ?? '-'}°'
          ),
        ],
      if (s.showAuthor && author.isNotEmpty)
        'author': [(Icons.person, 'By: $author')],
      if (s.showNote && note.isNotEmpty)
        'note': [(Icons.sticky_note_2, 'Note: $note')],
    };
    return [
      for (final k in s.fieldOrder) ...?byKey[k],
      // Safety: any field missing from a stale saved order still shows.
      for (final e in byKey.entries)
        if (!s.fieldOrder.contains(e.key)) ...e.value,
    ];
  }

  List<String> lines(Settings s) => rows(s).map((e) => e.$2.trim()).toList();

  /// Full human-readable metadata summary (EXIF description / user comment).
  String metadataText() {
    final b = StringBuffer()
      ..writeln('GPS Camera Pro')
      ..writeln('Latitude: $lat')
      ..writeln('Longitude: $lon')
      ..writeln(
          'Altitude: ${alt.toStringAsFixed(1)} m${altIsSeaLevel ? ' above sea level' : ''}')
      ..writeln('GPS accuracy: ±${acc.round()} m')
      ..writeln('Plus Code: $plus');
    if (address.isNotEmpty) b.writeln('Address: $address');
    if (country.isNotEmpty) b.writeln('Country: $country');
    b
      ..writeln('Date: $date')
      ..writeln('Time: $time $tz (UTC$offset)')
      ..writeln('Compass: ${compassName(heading)} ${heading.round()} degrees')
      ..writeln('Magnetic field: ${mag.toStringAsFixed(1)} uT')
      ..writeln('Speed: ${(speed * 3.6).toStringAsFixed(1)} km/h');
    if (temp != null) {
      b.writeln(
          'Weather: ${temp!.toStringAsFixed(1)} C, humidity ${hum?.round() ?? '-'}%, '
          'pressure ${pres?.round() ?? '-'} hPa, wind ${wind?.toStringAsFixed(1) ?? '-'} km/h ${windDir?.round() ?? '-'} degrees');
    }
    if (aqi != null) b.writeln('AQI: ${aqi!.round()} (${aqiLabel(aqi!)})');
    if (author.isNotEmpty) b.writeln('Author: $author');
    if (note.isNotEmpty) b.writeln('Note: $note');
    return b.toString().trim();
  }
}
