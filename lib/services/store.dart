import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';

class Store {
  static Future<Directory> photoDir() async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/GPSCameraPro');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  static Future<List<PhotoRecord>> all() async {
    final p = await SharedPreferences.getInstance();
    return (p.getStringList('records') ?? []).map((e) => PhotoRecord.fromJson(jsonDecode(e))).toList();
  }

  static Future<void> _save(List<PhotoRecord> l) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('records', l.map((e) => jsonEncode(e.toJson())).toList());
  }

  static Future<void> add(PhotoRecord r) async {
    final l = await all();
    l.insert(0, r);
    await _save(l);
  }

  static Future<void> remove(Iterable<PhotoRecord> rs) async {
    final paths = rs.map((e) => e.path).toSet();
    for (final p in paths) {
      final f = File(p);
      if (await f.exists()) await f.delete();
    }
    final l = await all();
    l.removeWhere((e) => paths.contains(e.path));
    await _save(l);
  }
}
