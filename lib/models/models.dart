import '../services/settings.dart';
import '../utils/helpers.dart';

/// temperature C, humidity %, pressure hPa, wind km/h, wind direction deg
typedef Wx = (double, double, double, double, double);

class PhotoRecord {
  final String path, name, address, date, note;
  final double lat, lon, alt;
  PhotoRecord({required this.path, required this.name, required this.address, required this.date,
      required this.note, required this.lat, required this.lon, required this.alt});

  Map<String, dynamic> toJson() => {
        'path': path, 'name': name, 'address': address, 'date': date,
        'note': note, 'lat': lat, 'lon': lon, 'alt': alt,
      };
  factory PhotoRecord.fromJson(Map<String, dynamic> j) => PhotoRecord(
        path: j['path'], name: j['name'], address: j['address'], date: j['date'],
        note: j['note'], lat: (j['lat'] as num).toDouble(), lon: (j['lon'] as num).toDouble(),
        alt: (j['alt'] as num).toDouble());
}

class StampData {
  double lat = 0, lon = 0, alt = 0, acc = 0, speed = 0, heading = 0, mag = 0;
  double? temp, hum, pres, wind, windDir;
  String address = '', date = '', time = '', tz = '', offset = '';
  String get plus => plusCode(lat, lon);

  void applyWeather(Wx? w) {
    if (w == null) return;
    temp = w.$1;
    hum = w.$2;
    pres = w.$3;
    wind = w.$4;
    windDir = w.$5;
  }

  List<String> lines(Settings s) {
    final l = <String>[];
    if (s.showLocation) {
      if (address.isNotEmpty) l.add(address);
      l.add(fmtCoord(lat, lon, s.coordFormat));
      l.add('Plus Code $plus');
      l.add('Accuracy ±${acc.round()} m | Altitude ${alt.round()} m');
    }
    l.add('$date  $time  $tz (UTC$offset)');
    if (s.showCompass) l.add('Direction ${compassName(heading)} ${heading.round()}°');
    if (s.showSensor) {
      l.add('Magnetic ${mag.toStringAsFixed(1)} µT | Speed ${(speed * 3.6).toStringAsFixed(1)} km/h');
    }
    if (s.showWeather && temp != null) {
      l.add('Temp ${temp!.toStringAsFixed(1)}°C | Humidity ${hum?.round()}% | Pressure ${pres?.round()} hPa');
      l.add('Wind ${wind?.toStringAsFixed(1)} km/h ${windDir?.round()}°');
    }
    if (s.showAuthor && s.author.isNotEmpty) l.add('By: ${s.author}');
    if (s.showNote && s.note.isNotEmpty) l.add('Note: ${s.note}');
    return l;
  }
}
