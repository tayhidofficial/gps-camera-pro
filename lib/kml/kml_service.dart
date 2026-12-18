import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/models.dart';

class KmlService {
  static String _e(String s) => s
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String build(List<PhotoRecord> rs) {
    final b = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n'
        '<kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>GPS Camera Pro</name>\n');
    for (final r in rs.where((r) => r.lat != 0 || r.lon != 0)) {
      b.write('<Placemark><name>${_e(r.name)}</name><description>'
          '${_e('Address: ${r.address}\nDate/Time: ${r.date}\nAltitude: ${r.alt.round()} m\nNote: ${r.note}')}'
          '</description><Point><coordinates>${r.lon},${r.lat},${r.alt}</coordinates></Point></Placemark>\n');
    }
    b.write('</Document></kml>');
    return b.toString();
  }

  static Future<void> exportAndShare(List<PhotoRecord> rs) async {
    if (!rs.any((r) => r.lat != 0 || r.lon != 0)) return;
    final dir = await getTemporaryDirectory();
    final f = File(
        '${dir.path}/gps_camera_pro_${DateTime.now().millisecondsSinceEpoch}.kml');
    await f.writeAsString(build(rs));
    await Share.shareXFiles([XFile(f.path)], text: 'GPS Camera Pro KML report');
  }
}
