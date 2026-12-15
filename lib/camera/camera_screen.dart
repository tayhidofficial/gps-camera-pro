import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:gal/gal.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../gallery/gallery_screen.dart';
import '../models/models.dart';
import '../services/location_service.dart';
import '../services/settings.dart';
import '../services/stamp_service.dart';
import '../services/store.dart';
import '../settings/settings_screen.dart';
import '../utils/helpers.dart';

enum _Loc { checking, ok, denied, deniedForever, serviceOff }

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});
  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> with WidgetsBindingObserver {
  List<CameraDescription> _cams = [];
  CameraController? _ctrl;
  int _idx = 0, _countdown = 0;
  FlashMode _flash = FlashMode.off;
  bool _busy = false, _camDenied = false, _camInit = false, _asked = false;
  double _zoom = 1, _baseZoom = 1, _minZoom = 1, _maxZoom = 1, _heading = 0, _mag = 0;
  Position? _pos, _addrPos, _wxPos;
  String _addr = '';
  Wx? _wx;
  DateTime? _addrAt, _wxAt;
  bool _addrBusy = false, _wxBusy = false;
  _Loc _loc = _Loc.checking;
  String? _lastThumb;
  StreamSubscription? _posSub, _svcSub, _compSub, _magSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  Future<void> _init() async {
    _compSub = FlutterCompass.events?.listen((e) {
      if (e.heading != null && mounted) setState(() => _heading = e.heading!);
    }, onError: (_) {});
    _magSub = magnetometerEventStream()
        .listen((e) => _mag = sqrt(e.x * e.x + e.y * e.y + e.z * e.z), onError: (_) {});
    _svcSub = Geolocator.getServiceStatusStream().listen((_) => _initLocation(), onError: (_) {});
    _loadThumb();
    await _initCamera();
    await _initLocation();
  }

  // ---------- camera ----------
  Future<void> _initCamera() async {
    if (_camInit) return;
    _camInit = true;
    try {
      final st = await Permission.camera.request();
      if (!st.isGranted) {
        if (mounted) setState(() => _camDenied = true);
        return;
      }
      _camDenied = false;
      if (_cams.isEmpty) _cams = await availableCameras();
      await _start();
    } finally {
      _camInit = false;
    }
  }

  Future<void> _start() async {
    if (_cams.isEmpty) return;
    final old = _ctrl;
    _ctrl = null;
    await old?.dispose();
    const q = [ResolutionPreset.high, ResolutionPreset.veryHigh, ResolutionPreset.max];
    final c = CameraController(_cams[_idx], q[settings.quality], enableAudio: false);
    try {
      await c.initialize();
      _minZoom = await c.getMinZoomLevel();
      _maxZoom = min(await c.getMaxZoomLevel(), 8.0);
      _zoom = _minZoom;
      await c.setFlashMode(_flash);
      if (mounted) setState(() => _ctrl = c);
    } catch (e) {
      _msg('Camera error: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      final c = _ctrl;
      _ctrl = null;
      c?.dispose();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed) {
      if (_ctrl == null) _initCamera();
      _initLocation(); // re-check after returning from system settings
    }
  }

  // ---------- location (permission + real-time stream) ----------
  Future<bool?> _rationale() => showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.location_on),
          title: const Text('Location permission'),
          content: const Text('GPS Camera Pro needs your location to stamp coordinates, address, '
              'map and weather on photos. Coordinates are shared only to look up the address, '
              'weather and map tile. Photos stay on your device.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continue')),
          ],
        ),
      );

  bool _locBusy = false;

  Future<void> _initLocation({bool ask = false}) async {
    if (_locBusy) return;
    _locBusy = true;
    try {
      await _initLocationImpl(ask: ask);
    } finally {
      _locBusy = false;
    }
  }

  Future<void> _initLocationImpl({bool ask = false}) async {
    if (!mounted) return;
    if (!await Geolocator.isLocationServiceEnabled()) {
      await _posSub?.cancel();
      _posSub = null;
      if (mounted) setState(() => _loc = _Loc.serviceOff);
      return;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      if (!_asked || ask) {
        _asked = true;
        if (await _rationale() != true) {
          if (mounted) setState(() => _loc = _Loc.denied);
          return;
        }
        perm = await Geolocator.requestPermission();
      }
    }
    if (perm == LocationPermission.deniedForever) {
      if (mounted) setState(() => _loc = _Loc.deniedForever);
      return;
    }
    if (perm == LocationPermission.denied || perm == LocationPermission.unableToDetermine) {
      if (mounted) setState(() => _loc = _Loc.denied);
      return;
    }
    if (_posSub != null) return; // already streaming
    if (mounted) setState(() => _loc = _Loc.ok);
    _posSub = Geolocator.getPositionStream(locationSettings: LocationService.settingsFor(settings))
        .listen(_onPos, onError: (_) {});
  }

  void _onPos(Position p) {
    _pos = p;
    _refresh(p);
    if (mounted) setState(() {});
  }

  /// Address every 60 s or 30 m, weather every 10 min or 2 km
  void _refresh(Position p) {
    final now = DateTime.now();
    final addrStale = _addrAt == null ||
        now.difference(_addrAt!).inSeconds > 60 ||
        Geolocator.distanceBetween(_addrPos!.latitude, _addrPos!.longitude, p.latitude, p.longitude) > 30;
    if (addrStale && !_addrBusy) {
      _addrBusy = true;
      _addrAt = now;
      _addrPos = p;
      LocationService.address(p.latitude, p.longitude)
          .then((a) {
            if (a.isNotEmpty) _addr = a;
          })
          .whenComplete(() {
            _addrBusy = false;
            if (mounted) setState(() {});
          });
    }
    final wxStale = _wxAt == null ||
        now.difference(_wxAt!).inMinutes >= 10 ||
        Geolocator.distanceBetween(_wxPos!.latitude, _wxPos!.longitude, p.latitude, p.longitude) > 2000;
    if (wxStale && !_wxBusy) {
      _wxBusy = true;
      _wxAt = now;
      _wxPos = p;
      LocationService.weather(p.latitude, p.longitude)
          .then((w) {
            if (w != null) _wx = w;
          })
          .whenComplete(() {
            _wxBusy = false;
            if (mounted) setState(() {});
          });
    }
  }

  // ---------- capture ----------
  Future<void> _shoot() async {
    final c = _ctrl;
    if (_busy || c == null) return;
    if (_loc != _Loc.ok) {
      _msg('Turn on location to take stamped photos');
      return;
    }
    setState(() => _busy = true);
    try {
      for (var i = settings.timer; i > 0; i--) {
        setState(() => _countdown = i);
        await Future.delayed(const Duration(seconds: 1));
      }
      setState(() => _countdown = 0);
      HapticFeedback.mediumImpact();
      final shot = await c.takePicture();
      final p = _pos ??
          await Geolocator.getCurrentPosition(locationSettings: LocationService.settingsFor(settings))
              .timeout(const Duration(seconds: 10));
      if (_addr.isEmpty) _addr = await LocationService.address(p.latitude, p.longitude);
      _wx ??= await LocationService.weather(p.latitude, p.longitude);
      final d = LocationService.build(p, heading: _heading, mag: _mag, address: _addr, wx: _wx);
      final dir = await Store.photoDir();
      final name = 'GPS_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.jpg';
      final out = await StampService.render(shot.path, d, settings, '${dir.path}/$name');
      try {
        await File(shot.path).delete();
      } catch (_) {}
      var saved = 'Saved: $name';
      try {
        await Gal.requestAccess();
        await Gal.putImage(out.path, album: 'GPS Camera Pro');
      } catch (_) {
        saved = 'Saved in app only (gallery access denied)';
      }
      await Store.add(PhotoRecord(
          path: out.path, name: name, address: d.address, date: '${d.date} ${d.time}',
          note: settings.note, lat: d.lat, lon: d.lon, alt: d.alt));
      if (mounted) setState(() => _lastThumb = out.path);
      _msg(saved);
    } catch (e) {
      _msg('Could not take photo: $e');
    } finally {
      if (mounted) setState(() {
        _busy = false;
        _countdown = 0;
      });
    }
  }

  Future<void> _loadThumb() async {
    final l = (await Store.all()).where((e) => File(e.path).existsSync());
    if (mounted) setState(() => _lastThumb = l.isEmpty ? null : l.first.path);
  }

  void _msg(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _focus(Offset p, Size s) async {
    try {
      final o = Offset(p.dx / s.width, p.dy / s.height);
      await _ctrl!.setFocusPoint(o);
      await _ctrl!.setExposurePoint(o);
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _posSub?.cancel();
    _svcSub?.cancel();
    _compSub?.cancel();
    _magSub?.cancel();
    _ctrl?.dispose();
    super.dispose();
  }

  // ---------- UI ----------
  @override
  Widget build(BuildContext context) {
    final c = _ctrl;
    Widget body;
    if (_camDenied) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.no_photography, color: Colors.white70, size: 64),
          const SizedBox(height: 12),
          const Text('Camera permission is required', style: TextStyle(color: Colors.white)),
          const SizedBox(height: 12),
          FilledButton(onPressed: openAppSettings, child: const Text('Open settings')),
        ]),
      );
    } else if (c == null || !c.value.isInitialized) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = Column(children: [
        _topBar(),
        Expanded(
          child: Stack(alignment: Alignment.center, children: [
            AspectRatio(
              aspectRatio: 1 / c.value.aspectRatio,
              child: LayoutBuilder(
                builder: (ctx, bc) => GestureDetector(
                  onTapDown: (t) => _focus(t.localPosition, bc.biggest),
                  onScaleStart: (_) => _baseZoom = _zoom,
                  onScaleUpdate: (d) {
                    if (d.pointerCount >= 2) {
                      final z = (_baseZoom * d.scale).clamp(_minZoom, _maxZoom).toDouble();
                      setState(() => _zoom = z);
                      c.setZoomLevel(z);
                    }
                  },
                  child: Stack(fit: StackFit.expand, children: [
                    CameraPreview(c),
                    if (settings.grid) CustomPaint(painter: _GridPainter()),
                  ]),
                ),
              ),
            ),
            Positioned(left: 8, right: 8, bottom: 8, child: _liveInfo()),
            if (_countdown > 0)
              Text('$_countdown', style: const TextStyle(color: Colors.white, fontSize: 96)),
          ]),
        ),
        Slider(
          value: _zoom.clamp(_minZoom, _maxZoom).toDouble(),
          min: _minZoom,
          max: max(_maxZoom, _minZoom + 0.01),
          onChanged: (v) {
            setState(() => _zoom = v);
            c.setZoomLevel(v);
          },
        ),
        _bottomBar(),
      ]);
    }
    return Scaffold(backgroundColor: Colors.black, body: SafeArea(child: body));
  }

  Widget _topBar() {
    final icon = _flash == FlashMode.off
        ? Icons.flash_off
        : _flash == FlashMode.auto
            ? Icons.flash_auto
            : Icons.flash_on;
    return Row(children: [
      Padding(
        padding: const EdgeInsets.only(left: 12, right: 4),
        child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset('assets/logos/logo.png', width: 30, height: 30)),
      ),
      const Spacer(),
      IconButton(
          icon: Icon(icon, color: Colors.white),
          onPressed: () async {
            _flash = _flash == FlashMode.off
                ? FlashMode.auto
                : _flash == FlashMode.auto
                    ? FlashMode.always
                    : FlashMode.off;
            await _ctrl?.setFlashMode(_flash);
            setState(() {});
          }),
      TextButton(
          onPressed: () {
            settings.timer = settings.timer == 0 ? 3 : settings.timer == 3 ? 10 : 0;
            settings.save();
            setState(() {});
          },
          child: Text(settings.timer == 0 ? 'Timer off' : '${settings.timer}s',
              style: const TextStyle(color: Colors.white))),
      IconButton(
          icon: Icon(Icons.grid_on, color: settings.grid ? Colors.amber : Colors.white),
          onPressed: () {
            settings.grid = !settings.grid;
            settings.save();
            setState(() {});
          }),
      IconButton(
          icon: const Icon(Icons.settings, color: Colors.white),
          onPressed: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
            // accuracy/interval may have changed: restart the stream; quality may have changed
            await _posSub?.cancel();
            _posSub = null;
            _initLocation();
            _start();
          }),
    ]);
  }

  Widget _card(String t) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
        child: Text(t, style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.35)),
      );

  Widget _liveInfo() {
    if (_loc != _Loc.ok) {
      String msg = 'Checking location...', label = '';
      VoidCallback? act;
      if (_loc == _Loc.serviceOff) {
        msg = 'GPS is turned off';
        label = 'Turn on';
        act = Geolocator.openLocationSettings;
      } else if (_loc == _Loc.deniedForever) {
        msg = 'Location permission is blocked';
        label = 'Open settings';
        act = Geolocator.openAppSettings;
      } else if (_loc == _Loc.denied) {
        msg = 'Location permission is needed for stamps';
        label = 'Allow';
        act = () => _initLocation(ask: true);
      }
      return Container(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        decoration: BoxDecoration(color: Colors.red.shade900, borderRadius: BorderRadius.circular(8)),
        child: Row(children: [
          const Icon(Icons.location_off, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(msg, style: const TextStyle(color: Colors.white, fontSize: 13))),
          if (act != null) TextButton(onPressed: act, child: Text(label)),
        ]),
      );
    }
    final p = _pos;
    if (p == null) return _card('Getting GPS fix...');
    final w = _wx;
    return _card([
      if (_addr.isNotEmpty) _addr,
      fmtCoord(p.latitude, p.longitude, settings.coordFormat),
      '${compassName(_heading)} ${((_heading + 360) % 360).round()}°  |  ±${p.accuracy.round()} m  |  Alt ${p.altitude.round()} m',
      if (w != null) '${w.$1.toStringAsFixed(1)}°C  •  ${w.$2.round()}%  •  wind ${w.$4.toStringAsFixed(0)} km/h',
    ].join('\n'));
  }

  Widget _bottomBar() => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          GestureDetector(
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GalleryScreen()))
                .then((_) => _loadThumb()),
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.white54, width: 2)),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _lastThumb == null
                    ? const Icon(Icons.photo_library, color: Colors.white)
                    : Image.file(File(_lastThumb!), fit: BoxFit.cover, cacheWidth: 120),
              ),
            ),
          ),
          GestureDetector(
            onTap: _shoot,
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _busy ? Colors.grey : Colors.white,
                  border: Border.all(color: Colors.white54, width: 4)),
              child: _busy
                  ? const Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator(strokeWidth: 3))
                  : null,
            ),
          ),
          IconButton(
              iconSize: 32,
              icon: const Icon(Icons.cameraswitch, color: Colors.white),
              onPressed: () {
                if (_cams.length > 1) {
                  _idx = (_idx + 1) % _cams.length;
                  _start();
                }
              }),
        ]),
      );
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final p = Paint()
      ..color = Colors.white54
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      c.drawLine(Offset(s.width * i / 3, 0), Offset(s.width * i / 3, s.height), p);
      c.drawLine(Offset(0, s.height * i / 3), Offset(s.width, s.height * i / 3), p);
    }
  }

  @override
  bool shouldRepaint(_) => false;
}
