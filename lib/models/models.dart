import 'package:flutter/material.dart';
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
      path: j['path'],
      name: j['name'],
      address: j['address'],
      date: j['date'],
      note: j['note'],
      lat: (j['lat'] as num).toDouble(),
      lon: (j['lon'] as num).toDouble(),
      alt: (j['alt'] as num).toDouble());
}

class StampData {
  double lat = 0, lon = 0, alt = 0, acc = 0, speed = 0, heading = 0, mag = 0;
  double? temp, hum, pres, wind, windDir;
  String address = '', date = '', time = '', tz = '', offset = '';
  String author = '', note = '';
  DateTime capturedAt = DateTime.now();
  String get plus => plusCode(lat, lon);

  void applyWeather(Wx? w) {
    if (w == null) return;
    temp = w.$1;
    hum = w.$2;
    pres = w.$3;
    wind = w.$4;
    windDir = w.$5;
  }

  /// Stamp rows as (icon, text) so the stamp can draw a small icon per row.
  List<(IconData, String)> rows(Settings s) {
    final r = <(IconData, String)>[];
    if (s.showLocation) {
      if (address.isNotEmpty) r.add((Icons.location_on, address));
      r.add((
        Icons.my_location,
        '${fmtCoord(lat, lon, s.coordFormat)}  •  Plus Code $plus'
      ));
      r.add((
        Icons.gps_fixed,
        'Accuracy ±${acc.round()} m  •  Altitude ${alt.round()} m'
      ));
    }
    r.add((Icons.calendar_month, '$date  •  $time  $tz (UTC$offset)'));
    if (s.showCompass) {
      r.add((
        Icons.explore,
        'Direction ${compassName(heading)} ${heading.round()}°'
      ));
    }
    if (s.showSensor) {
      r.add((
        Icons.sensors,
        'Magnetic ${mag.toStringAsFixed(1)} µT  •  Speed ${(speed * 3.6).toStringAsFixed(1)} km/h'
      ));
    }
    if (s.showWeather && temp != null) {
      r.add((
        Icons.thermostat,
        '${temp!.toStringAsFixed(1)}°C  •  Humidity ${hum?.round()}%  •  Pressure ${pres?.round()} hPa'
      ));
      r.add((
        Icons.air,
        'Wind ${wind?.toStringAsFixed(1)} km/h ${windDir?.round()}°'
      ));
    }
    if (s.showAuthor && author.isNotEmpty) r.add((Icons.person, 'By: $author'));
    if (s.showNote && note.isNotEmpty)
      r.add((Icons.sticky_note_2, 'Note: $note'));
    return r;
  }

  List<String> lines(Settings s) => rows(s).map((e) => e.$2.trim()).toList();

  /// Full human-readable metadata summary (EXIF description / user comment).
  String metadataText() {
    final b = StringBuffer()
      ..writeln('GPS Camera Pro')
      ..writeln('Latitude: $lat')
      ..writeln('Longitude: $lon')
      ..writeln('Altitude: ${alt.toStringAsFixed(1)} m')
      ..writeln('GPS accuracy: ±${acc.round()} m')
      ..writeln('Plus Code: $plus');
    if (address.isNotEmpty) b.writeln('Address: $address');
    b
      ..writeln('Date: $date')
      ..writeln('Time: $time $tz (UTC$offset)')
      ..writeln('Compass: ${compassName(heading)} ${heading.round()} degrees')
      ..writeln('Magnetic field: ${mag.toStringAsFixed(1)} uT')
      ..writeln('Speed: ${(speed * 3.6).toStringAsFixed(1)} km/h');
    if (temp != null) {
      b.writeln(
          'Weather: ${temp!.toStringAsFixed(1)} C, humidity ${hum?.round()}%, '
          'pressure ${pres?.round()} hPa, wind ${wind?.toStringAsFixed(1)} km/h ${windDir?.round()} degrees');
    }
    if (author.isNotEmpty) b.writeln('Author: $author');
    if (note.isNotEmpty) b.writeln('Note: $note');
    return b.toString().trim();
  }
}
