import 'dart:convert';
import 'dart:typed_data';
import '../models/models.dart';

/// Writes EXIF metadata (GPS, address, date/time, altitude, accuracy,
/// compass, weather/sensor summary, author, note) into a JPEG, in pure Dart
/// so no extra plugin is needed. Existing EXIF APP1 segment is replaced.
class ExifService {
  static Uint8List embed(Uint8List jpeg, StampData d) {
    try {
      if (jpeg.length < 4 || jpeg[0] != 0xFF || jpeg[1] != 0xD8) return jpeg;
      final app1 = _app1(d);
      if (app1 == null) return jpeg;

      // Walk segments, dropping any existing EXIF APP1, and remember where
      // the JFIF APP0 segment ends so EXIF goes right after it.
      var insertAt = 2;
      var pos = 2;
      final kept = BytesBuilder()..add(jpeg.sublist(0, 2));
      while (pos + 4 <= jpeg.length && jpeg[pos] == 0xFF) {
        final marker = jpeg[pos + 1];
        if (marker == 0xDA) break; // start of scan: rest is image data
        final len = (jpeg[pos + 2] << 8) | jpeg[pos + 3];
        if (len < 2 || pos + 2 + len > jpeg.length) break;
        final seg = jpeg.sublist(pos, pos + 2 + len);
        final isExif = marker == 0xE1 &&
            len >= 8 &&
            seg[4] == 0x45 &&
            seg[5] == 0x78 &&
            seg[6] == 0x69 &&
            seg[7] == 0x66; // Exif
        if (!isExif) kept.add(seg);
        if (marker == 0xE0) insertAt = kept.length; // after APP0
        pos += 2 + len;
      }
      final head = kept.toBytes();
      final out = BytesBuilder()
        ..add(head.sublist(0, insertAt))
        ..add(app1)
        ..add(head.sublist(insertAt))
        ..add(jpeg.sublist(pos));
      return out.toBytes();
    } catch (_) {
      return jpeg; // metadata must never break saving the photo
    }
  }

  static String _ascii(String s) => s.replaceAll(RegExp(r'[^\x20-\x7E]'), '?');

  static String _dt(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}:${t.month.toString().padLeft(2, '0')}:'
      '${t.day.toString().padLeft(2, '0')} ${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

  static String _offset(DateTime t) {
    final o = t.timeZoneOffset;
    final sign = o.isNegative ? '-' : '+';
    final a = o.abs();
    return '$sign${a.inHours.toString().padLeft(2, '0')}:'
        '${(a.inMinutes % 60).toString().padLeft(2, '0')}';
  }

  static double _finite(double v, [double fallback = 0]) =>
      v.isFinite ? v : fallback;

  static Uint8List? _app1(StampData d) {
    final utc = d.capturedAt.toUtc();
    final desc = _ascii(d.metadataText().replaceAll('\n', ' | '));
    final comment = BytesBuilder()
      ..add(ascii.encode('UNICODE\x00'))
      ..add(_utf16be(d.metadataText()));

    final ifd0 = <_Entry>[
      _Entry.ascii(0x010E, desc), // ImageDescription
      _Entry.ascii(0x0131, 'GPS Camera Pro 2.0.4'), // Software
      _Entry.ascii(0x0132, _dt(d.capturedAt)), // DateTime
      if (d.author.isNotEmpty) _Entry.ascii(0x013B, _ascii(d.author)), // Artist
      _Entry.long(0x8769, 0), // ExifIFD pointer (patched below)
      _Entry.long(0x8825, 0), // GPSIFD pointer (patched below)
    ];
    final exif = <_Entry>[
      _Entry.ascii(0x9003, _dt(d.capturedAt)), // DateTimeOriginal
      _Entry.ascii(0x9004, _dt(d.capturedAt)), // DateTimeDigitized
      _Entry.ascii(0x9010, _offset(d.capturedAt)), // OffsetTime
      _Entry.ascii(0x9011, _offset(d.capturedAt)), // OffsetTimeOriginal
      _Entry.ascii(0x9012, _offset(d.capturedAt)), // OffsetTimeDigitized
      _Entry.undefined(0x9286, comment.toBytes()), // UserComment
    ];
    final gps = <_Entry>[
      _Entry.bytes(0x0000, [2, 3, 0, 0]), // GPSVersionID
      _Entry.ascii(0x0001, _finite(d.lat) >= 0 ? 'N' : 'S'),
      _Entry.rationals(0x0002, _dms(_finite(d.lat).clamp(-90, 90).toDouble())),
      _Entry.ascii(0x0003, _finite(d.lon) >= 0 ? 'E' : 'W'),
      _Entry.rationals(
          0x0004, _dms(_finite(d.lon).clamp(-180, 180).toDouble())),
      _Entry.bytes(0x0005, [_finite(d.alt) < 0 ? 1 : 0]), // altitude ref
      _Entry.rationals(0x0006, [_finite(d.alt).abs()]),
      _Entry.rationals(0x0007, [
        utc.hour.toDouble(),
        utc.minute.toDouble(),
        utc.second + utc.millisecond / 1000,
      ]), // GPSTimeStamp (UTC)
      _Entry.ascii(0x000C, 'K'), // speed ref: km/h
      _Entry.rationals(0x000D, [_finite(d.speed).abs() * 3.6]), // GPSSpeed
      _Entry.ascii(0x0010, 'M'), // direction ref: magnetic north
      _Entry.rationals(0x0011, [(_finite(d.heading) % 360 + 360) % 360]),
      _Entry.ascii(0x001D,
          '${utc.year.toString().padLeft(4, '0')}:${utc.month.toString().padLeft(2, '0')}:${utc.day.toString().padLeft(2, '0')}'),
      _Entry.rationals(0x001F,
          [_finite(d.acc) < 0 ? 0 : _finite(d.acc)]), // GPSHPositioningError
    ];

    // Layout: TIFF header (8) | IFD0 | ExifIFD | GPSIFD | external values.
    int ifdSize(List<_Entry> e) => 2 + e.length * 12 + 4;
    final ifd0Off = 8;
    final exifOff = ifd0Off + ifdSize(ifd0);
    final gpsOff = exifOff + ifdSize(exif);
    var dataOff = gpsOff + ifdSize(gps);

    for (final e in ifd0) {
      if (e.tag == 0x8769) e.value = _longBytes(exifOff);
      if (e.tag == 0x8825) e.value = _longBytes(gpsOff);
    }

    final data = BytesBuilder();
    Uint8List buildIfd(List<_Entry> entries) {
      final sorted = [...entries]..sort((a, b) => a.tag.compareTo(b.tag));
      final b = BytesBuilder();
      b.add(_shortBytes(sorted.length));
      for (final e in sorted) {
        b.add(_shortBytes(e.tag));
        b.add(_shortBytes(e.type));
        b.add(_longBytes(e.count));
        if (e.value.length <= 4) {
          b.add(e.value);
          b.add(Uint8List(4 - e.value.length));
        } else {
          if (dataOff.isOdd) {
            data.addByte(0);
            dataOff++;
          }
          b.add(_longBytes(dataOff));
          data.add(e.value);
          dataOff += e.value.length;
        }
      }
      b.add(_longBytes(0)); // no next IFD
      return b.toBytes();
    }

    final tiff = BytesBuilder()
      ..add(ascii.encode('II')) // little endian
      ..add(_shortBytes(42))
      ..add(_longBytes(ifd0Off))
      ..add(buildIfd(ifd0))
      ..add(buildIfd(exif))
      ..add(buildIfd(gps))
      ..add(data.toBytes());
    final tiffBytes = tiff.toBytes();

    final segLen = 2 + 6 + tiffBytes.length; // length field + "Exif\0\0" + TIFF
    if (segLen > 0xFFFF) return null;
    return (BytesBuilder()
          ..add([0xFF, 0xE1, (segLen >> 8) & 0xFF, segLen & 0xFF])
          ..add(ascii.encode('Exif\x00\x00'))
          ..add(tiffBytes))
        .toBytes();
  }

  static List<double> _dms(double v) {
    final a = v.abs();
    var deg = a.floorToDouble();
    var min = ((a - deg) * 60).floorToDouble();
    var sec = (a - deg - min / 60) * 3600;
    if (sec >= 59.99995) {
      sec = 0;
      if (++min == 60) {
        min = 0;
        deg++;
      }
    }
    return [deg, min, sec];
  }

  static Uint8List _utf16be(String s) {
    final units = s.codeUnits;
    final out = Uint8List(units.length * 2);
    for (var i = 0; i < units.length; i++) {
      out[i * 2] = (units[i] >> 8) & 0xFF;
      out[i * 2 + 1] = units[i] & 0xFF;
    }
    return out;
  }

  static Uint8List _shortBytes(int v) =>
      Uint8List.fromList([v & 0xFF, (v >> 8) & 0xFF]);
  static Uint8List _longBytes(int v) => Uint8List.fromList(
      [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
}

class _Entry {
  final int tag;
  final int type;
  final int count;
  Uint8List value;
  _Entry(this.tag, this.type, this.count, this.value);

  factory _Entry.ascii(int tag, String s) {
    final bytes = ascii.encode('$s\x00');
    return _Entry(tag, 2, bytes.length, Uint8List.fromList(bytes));
  }
  factory _Entry.bytes(int tag, List<int> v) =>
      _Entry(tag, 1, v.length, Uint8List.fromList(v));
  factory _Entry.undefined(int tag, Uint8List v) => _Entry(tag, 7, v.length, v);
  factory _Entry.long(int tag, int v) =>
      _Entry(tag, 4, 1, ExifService._longBytes(v));
  factory _Entry.rationals(int tag, List<double> vs) {
    final b = BytesBuilder();
    for (final v in vs) {
      final num = ((!v.isFinite || v < 0 ? 0 : v) * 10000).round();
      b.add(ExifService._longBytes(num));
      b.add(ExifService._longBytes(10000));
    }
    return _Entry(tag, 5, vs.length, b.toBytes());
  }
}
