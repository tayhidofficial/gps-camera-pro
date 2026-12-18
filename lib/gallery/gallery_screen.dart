import 'dart:io';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../kml/kml_service.dart';
import '../models/models.dart';
import '../services/store.dart';

class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key});
  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  List<PhotoRecord> _items = [];
  final _sel = <String>{};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await Store.all();
    if (mounted) {
      setState(() {
        _items = l.where((e) => File(e.path).existsSync()).toList();
        _loading = false;
      });
    }
  }

  List<PhotoRecord> get _chosen => _sel.isEmpty
      ? _items
      : _items.where((e) => _sel.contains(e.path)).toList();

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${_sel.length} item(s)?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) {
      await Store.remove(_chosen);
      _sel.clear();
      await _load();
    }
  }

  void _toggle(String path) =>
      setState(() => _sel.contains(path) ? _sel.remove(path) : _sel.add(path));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: _sel.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(_sel.clear)),
        title: Text(_sel.isEmpty
            ? 'Gallery (${_items.length})'
            : '${_sel.length} selected'),
        actions: [
          IconButton(
              tooltip:
                  _sel.isEmpty ? 'Export all as KML' : 'Export selected as KML',
              icon: const Icon(Icons.map_outlined),
              onPressed: _items.isEmpty
                  ? null
                  : () => KmlService.exportAndShare(_chosen)),
          if (_sel.isNotEmpty) ...[
            IconButton(
                icon: const Icon(Icons.share),
                onPressed: () => Share.shareXFiles(
                    _chosen.map((e) => XFile(e.path)).toList())),
            IconButton(
                icon: const Icon(Icons.delete_outline), onPressed: _delete),
          ],
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.photo_camera_outlined,
                        size: 64, color: Theme.of(context).colorScheme.outline),
                    const SizedBox(height: 8),
                    const Text('No photos or videos yet'),
                  ]),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(6),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 6,
                      crossAxisSpacing: 6),
                  itemCount: _items.length,
                  itemBuilder: (_, i) {
                    final r = _items[i];
                    final on = _sel.contains(r.path);
                    return GestureDetector(
                      onLongPress: () => _toggle(r.path),
                      onTap: () {
                        if (_sel.isNotEmpty) {
                          _toggle(r.path);
                        } else {
                          showDialog(
                            context: context,
                            builder: (_) => Dialog(
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                        child: r.isVideo
                                            ? const Padding(
                                                padding: EdgeInsets.all(32),
                                                child: Icon(
                                                    Icons.play_circle_fill,
                                                    size: 72))
                                            : InteractiveViewer(
                                                child:
                                                    Image.file(File(r.path)))),
                                    Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Text('${r.address}\n${r.date}',
                                          textAlign: TextAlign.center),
                                    ),
                                  ]),
                            ),
                          );
                        }
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(fit: StackFit.expand, children: [
                          if (r.isVideo)
                            Container(
                              color: Colors.black87,
                              child: const Center(
                                  child: Icon(Icons.play_circle_fill,
                                      color: Colors.white, size: 44)),
                            )
                          else
                            Image.file(File(r.path),
                                fit: BoxFit.cover, cacheWidth: 300),
                          if (on)
                            Container(
                                color: Theme.of(context)
                                    .colorScheme
                                    .primary
                                    .withAlpha(140),
                                child: const Icon(Icons.check_circle,
                                    color: Colors.white)),
                        ]),
                      ),
                    );
                  },
                ),
    );
  }
}
