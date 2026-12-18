import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../kml/kml_service.dart';
import '../models/models.dart';
import '../services/device_service.dart';
import '../services/pdf_service.dart';
import '../services/store.dart';
import 'map_view.dart';

class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key});
  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  List<PhotoRecord> _items = [];
  final _sel = <String>{};
  bool _loading = true;
  bool _mapMode = false;
  String _query = '';
  Timer? _debounce;

  /// Search filter: file name, date, address/place and note.
  List<PhotoRecord> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items
        .where((r) =>
            r.name.toLowerCase().contains(q) ||
            r.date.toLowerCase().contains(q) ||
            r.address.toLowerCase().contains(q) ||
            r.note.toLowerCase().contains(q))
        .toList();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await Store.all();
      if (mounted) {
        setState(() {
          _items = l.where((e) => File(e.path).existsSync()).toList();
          _sel.removeWhere((path) => !_items.any((e) => e.path == path));
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<PhotoRecord> get _chosen => _sel.isEmpty
      ? _filtered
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
    if (ok == true && mounted) {
      try {
        await Store.remove(_items.where((e) => _sel.contains(e.path)));
      } catch (_) {}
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
        title: Text(
            _sel.isEmpty
                ? 'Gallery (${_items.length})'
                : '${_sel.length} selected',
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
              tooltip: _mapMode ? 'Grid view' : 'Map view',
              icon: Icon(_mapMode ? Icons.grid_view : Icons.map),
              onPressed: () => setState(() => _mapMode = !_mapMode)),
          IconButton(
              tooltip: 'Export PDF report',
              icon: const Icon(Icons.picture_as_pdf_outlined),
              onPressed: _chosen.isEmpty
                  ? null
                  : () => PdfService.exportAndShare(_chosen)),
          IconButton(
              tooltip: _sel.isEmpty
                  ? 'Export shown as KML'
                  : 'Export selected as KML',
              icon: const Icon(Icons.map_outlined),
              onPressed: _chosen.isEmpty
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
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search by place, date or file name',
              hintMaxLines: 1,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(24))),
              isDense: true,
            ),
            onChanged: (v) {
              // Debounce so typing stays smooth on large galleries.
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 250), () {
                if (mounted) setState(() => _query = v);
              });
            },
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _mapMode
                  ? GalleryMapView(
                      items: _filtered,
                      onTapPin: (r) => showPhotoPreview(context, r))
                  : _filtered.isEmpty
                      ? Center(
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.photo_camera_outlined,
                                size: 64,
                                color: Theme.of(context).colorScheme.outline),
                            const SizedBox(height: 8),
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 24),
                              child: Text('No photos or videos yet',
                                  textAlign: TextAlign.center),
                            ),
                          ]),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.all(6),
                          // Extent-based: ~3 across on phones, more in
                          // landscape/tablet instead of giant cells.
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 140,
                                  mainAxisSpacing: 6,
                                  crossAxisSpacing: 6),
                          itemCount: _filtered.length,
                          itemBuilder: (_, i) {
                            final r = _filtered[i];
                            final on = _sel.contains(r.path);
                            return GestureDetector(
                              onLongPress: () => _toggle(r.path),
                              onTap: () async {
                                if (_sel.isNotEmpty) {
                                  _toggle(r.path);
                                  return;
                                }
                                // Open in the phone's default gallery app;
                                // fall back to the in-app preview if that fails.
                                if (await DeviceService.openInGallery(r.path))
                                  return;
                                if (!context.mounted) return;
                                showDialog(
                                  context: context,
                                  builder: (_) => Dialog(
                                    child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                              child: r.isVideo
                                                  ? const Padding(
                                                      padding:
                                                          EdgeInsets.all(32),
                                                      child: Icon(
                                                          Icons
                                                              .play_circle_fill,
                                                          size: 72))
                                                  : InteractiveViewer(
                                                      child: Image.file(
                                                          File(r.path),
                                                          cacheWidth: 1080))),
                                          Flexible(
                                            child: SingleChildScrollView(
                                              padding: const EdgeInsets.all(12),
                                              child: Text(
                                                  '${r.address}\n${r.date}',
                                                  textAlign: TextAlign.center),
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 12),
                                            child: FilledButton.icon(
                                              onPressed: () =>
                                                  DeviceService.openInGallery(
                                                      r.path),
                                              icon:
                                                  const Icon(Icons.open_in_new),
                                              label:
                                                  const Text('Open in gallery'),
                                            ),
                                          ),
                                        ]),
                                  ),
                                );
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
                                        fit: BoxFit.cover, cacheWidth: 240),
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
        ),
      ]),
    );
  }
}
