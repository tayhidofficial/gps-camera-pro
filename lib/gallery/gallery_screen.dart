import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../kml/kml_service.dart';
import '../models/models.dart';
import '../services/device_service.dart';
import '../services/pdf_service.dart';
import '../services/store.dart';
import '../utils/helpers.dart';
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

  /// Opens the full-screen gallery-style viewer at [index] within
  /// [items] (the currently filtered list, so swiping follows the
  /// search/map context). No popup dialog anywhere in this flow.
  Future<void> _openViewer(List<PhotoRecord> items, int index) async {
    if (items.isEmpty) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FullScreenViewer(
        items: items,
        initialIndex: index.clamp(0, items.length - 1),
        onDelete: (r) async {
          try {
            await Store.remove([r]);
            return true;
          } catch (_) {
            return false;
          }
        },
      ),
    ));
    // Reflect any deletions made inside the viewer.
    if (mounted) await _load();
  }

  Future<void> _delete() async {
    final targets = _items.where((e) => _sel.contains(e.path)).toList();
    if (targets.isEmpty) return;
    try {
      await Store.remove(targets);
      _sel.clear();
      await _load();
      if (mounted) {
        showTopMessage(context, 'Deleted ${targets.length} item(s)');
      }
    } catch (_) {
      if (mounted) {
        showTopMessage(context, 'Could not delete the selected item(s)',
            error: true);
      }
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
                      onTapPin: (r) {
                        final i = _filtered.indexWhere((e) => e.path == r.path);
                        _openViewer(_filtered, i < 0 ? 0 : i);
                      })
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
                              onTap: () {
                                if (_sel.isNotEmpty) {
                                  _toggle(r.path);
                                  return;
                                }
                                // Direct full-screen gallery-style view.
                                _openViewer(_filtered, i);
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

/// Full-screen gallery-style viewer: swipe between items, pinch to
/// zoom photos, tap to show/hide the bars. Top bar carries share /
/// open-in-gallery / delete; address + date sit in a bottom overlay.
class FullScreenViewer extends StatefulWidget {
  final List<PhotoRecord> items;
  final int initialIndex;

  /// Deletes the record from storage; returns false on failure.
  final Future<bool> Function(PhotoRecord) onDelete;
  const FullScreenViewer(
      {super.key,
      required this.items,
      required this.initialIndex,
      required this.onDelete});

  @override
  State<FullScreenViewer> createState() => _FullScreenViewerState();
}

class _FullScreenViewerState extends State<FullScreenViewer> {
  late final List<PhotoRecord> _items = List.of(widget.items);
  late int _index = widget.initialIndex;
  late final PageController _pages =
      PageController(initialPage: widget.initialIndex);
  bool _chrome = true;
  bool _busy = false;
  bool _viewerZoomed = false;

  PhotoRecord get _current => _items[_index];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    try {
      await Share.shareXFiles([XFile(_current.path)]);
    } catch (_) {
      if (mounted) {
        showTopMessage(context, 'Could not share this file', error: true);
      }
    }
  }

  Future<void> _openInGallery() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await DeviceService.openInGallery(_current.path);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      showTopMessage(context, 'Could not open in the gallery app', error: true);
    }
  }

  Future<void> _deleteCurrent() async {
    if (_busy) return;
    setState(() => _busy = true);
    final target = _current;
    final ok = await widget.onDelete(target);
    if (!mounted) return;
    if (!ok) {
      setState(() => _busy = false);
      showTopMessage(context, 'Could not delete this file', error: true);
      return;
    }
    _items.removeAt(_index);
    if (_items.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    if (_index >= _items.length) _index = _items.length - 1;
    setState(() => _busy = false);
    // PageView keeps its old offset after a removal; snap to _index.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pages.hasClients) _pages.jumpToPage(_index);
    });
    showTopMessage(context, 'Deleted ${target.name}');
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const Scaffold(backgroundColor: Colors.black);
    final r = _current;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit: StackFit.expand, children: [
        GestureDetector(
          onTap: () => setState(() => _chrome = !_chrome),
          child: PageView.builder(
            controller: _pages,
            physics: _viewerZoomed
                ? const NeverScrollableScrollPhysics()
                : const PageScrollPhysics(),
            itemCount: _items.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (_, i) {
              final item = _items[i];
              return item.isVideo
                  ? _VideoPlaceholder(onOpen: _openInGallery)
                  : _ZoomableImage(
                      key: ValueKey(item.path),
                      path: item.path,
                      onZoomChanged: (z) {
                        if (z != _viewerZoomed && mounted) {
                          setState(() => _viewerZoomed = z);
                        }
                      },
                    );
            },
          ),
        ),
        if (_chrome) ...[
          // Top bar: back, name/counter, share, open-in-gallery, delete.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black54, Colors.transparent]),
              ),
              child: SafeArea(
                bottom: false,
                child: Row(children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back, color: Colors.white),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(r.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600)),
                        Text('${_index + 1} / ${_items.length}',
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 12)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Share',
                    icon: const Icon(Icons.share, color: Colors.white),
                    onPressed: _busy ? null : _share,
                  ),
                  IconButton(
                    tooltip: 'Open in gallery',
                    icon: const Icon(Icons.open_in_new, color: Colors.white),
                    onPressed: _busy ? null : _openInGallery,
                  ),
                  IconButton(
                    tooltip: 'Delete',
                    icon: const Icon(Icons.delete_outline, color: Colors.white),
                    onPressed: _busy ? null : _deleteCurrent,
                  ),
                ]),
              ),
            ),
          ),
          // Bottom info overlay: address, date, coordinates, note.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Colors.black54, Colors.transparent]),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (r.address.isNotEmpty)
                        Text(r.address,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 15)),
                      Text(
                        [
                          if (r.date.isNotEmpty) r.date,
                          if (r.lat != 0 || r.lon != 0)
                            '${r.lat.toStringAsFixed(6)}, '
                                '${r.lon.toStringAsFixed(6)}',
                        ].join('  •  '),
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 13),
                      ),
                      if (r.note.trim().isNotEmpty)
                        Text(r.note.trim(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 13)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}

/// Pinch-zoomable photo, gallery-style: smooth pinch + pan when
/// zoomed, double-tap zooms to the tapped point and back. At 1x
/// horizontal swipes still turn the PageView page.
class _ZoomableImage extends StatefulWidget {
  final String path;
  final ValueChanged<bool>? onZoomChanged;
  const _ZoomableImage({super.key, required this.path, this.onZoomChanged});

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<_ZoomableImage>
    with SingleTickerProviderStateMixin {
  final _transform = TransformationController();
  late final AnimationController _anim = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 260));
  Animation<Matrix4>? _animMatrix;
  bool _zoomed = false;
  Offset? _doubleTapPos;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_onTransform);
    _anim.addListener(() {
      final m = _animMatrix?.value;
      if (m != null) _transform.value = m;
    });
  }

  void _onTransform() {
    final zoomed = _transform.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _zoomed) {
      _zoomed = zoomed;
      // Notify parent (PageView physics) without rebuilding the
      // InteractiveViewer mid-gesture — that flip caused jitter.
      widget.onZoomChanged?.call(zoomed);
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    _transform.removeListener(_onTransform);
    _transform.dispose();
    super.dispose();
  }

  void _doubleTap() {
    final scale = _transform.value.getMaxScaleOnAxis();
    final Matrix4 target;
    if (scale > 1.01) {
      target = Matrix4.identity();
    } else {
      const s = 2.5;
      final p = _doubleTapPos ?? Offset.zero;
      // Zoom into the tapped point: keep it fixed on screen.
      target = Matrix4.identity()
        ..translate(p.dx * (1 - s), p.dy * (1 - s))
        ..scale(s);
    }
    _animMatrix = Matrix4Tween(begin: _transform.value.clone(), end: target)
        .animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    _anim.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTapDown: (d) => _doubleTapPos = d.localPosition,
      onDoubleTap: _doubleTap,
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 1,
        maxScale: 6,
        // Pan only when zoomed (else PageView swipe wins); the
        // parent also locks page scrolling while zoomed.
        panEnabled: _zoomed,
        scaleEnabled: true,
        boundaryMargin: const EdgeInsets.all(60),
        scaleFactor: 120,
        child: Center(
          child: Image.file(
            File(widget.path),
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.broken_image_outlined,
                    color: Colors.white54, size: 64),
                SizedBox(height: 8),
                Text('Could not load this image',
                    style: TextStyle(color: Colors.white70)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Videos play in the phone's gallery app; the viewer shows a
/// placeholder with a direct open action.
class _VideoPlaceholder extends StatelessWidget {
  final VoidCallback onOpen;
  const _VideoPlaceholder({required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.play_circle_fill, color: Colors.white, size: 84),
        const SizedBox(height: 12),
        const Text('Video', style: TextStyle(color: Colors.white70)),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: onOpen,
          icon: const Icon(Icons.open_in_new),
          label: const Text('Open in gallery'),
        ),
      ]),
    );
  }
}
