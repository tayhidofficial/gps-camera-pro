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

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  static const _volumeChannel = MethodChannel('gps_camera_pro/volume');

  List<CameraDescription> _cams = [];
  CameraController? _ctrl;
  int _idx = 0, _countdown = 0, _processing = 0, _recSeconds = 0;
  FlashMode _flash = FlashMode.off;
  bool _capturing = false, _camDenied = false, _camInit = false, _asked = false;
  bool _videoMode = false, _recording = false, _torch = false;
  double _zoom = 1,
      _baseZoom = 1,
      _minZoom = 1,
      _maxZoom = 1,
      _heading = 0,
      _mag = 0;
  Position? _pos, _addrPos, _wxPos;
  String _addr = '';
  Wx? _wx;
  DateTime? _addrAt, _wxAt;
  bool _addrBusy = false, _wxBusy = false;
  _Loc _loc = _Loc.checking;
  String? _lastThumb;
  Offset? _tapPos;
  Size? _tapSize;
  Future<void> _queue = Future.value();
  Timer? _recTimer;
  StreamSubscription? _posSub, _svcSub, _compSub, _magSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _volumeChannel.setMethodCallHandler((call) async {
      if (call.method == 'volumeKey') _onVolumeKey(call.arguments == 'up');
    });
    _syncVolumeMode();
    _init();
  }

  Future<void> _syncVolumeMode() async {
    try {
      await _volumeChannel.invokeMethod('setMode', settings.volumeAction);
    } catch (_) {}
  }

  void _onVolumeKey(bool up) {
    if (settings.volumeAction == 0) {
      _shoot();
    } else if (settings.volumeAction == 2) {
      _setZoom(_zoom + (up ? 0.25 : -0.25));
    }
  }

  Future<void> _init() async {
    _compSub = FlutterCompass.events?.listen((e) {
      if (e.heading != null && mounted) setState(() => _heading = e.heading!);
    }, onError: (_) {});
    _magSub = magnetometerEventStream().listen(
        (e) => _mag = sqrt(e.x * e.x + e.y * e.y + e.z * e.z),
        onError: (_) {});
    _svcSub = Geolocator.getServiceStatusStream()
        .listen((_) => _initLocation(), onError: (_) {});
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
    const q = [
      ResolutionPreset.high,
      ResolutionPreset.veryHigh,
      ResolutionPreset.max
    ];
    final c = CameraController(_cams[_idx], q[settings.quality],
        enableAudio: _videoMode);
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

  void _setZoom(double z) {
    final v = z.clamp(_minZoom, _maxZoom).toDouble();
    setState(() => _zoom = v);
    _ctrl?.setZoomLevel(v);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      if (_recording) _toggleRecord();
      final c = _ctrl;
      _ctrl = null;
      c?.dispose();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed) {
      if (_ctrl == null) _initCamera();
      _initLocation();
    }
  }

  // ---------- location (permission + real-time stream, cached) ----------
  Future<bool?> _rationale() => showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.location_on),
          title: const Text('Location permission'),
          content: const Text(
              'GPS Camera Pro needs your location to stamp coordinates, address, '
              'map and weather on photos. Coordinates are shared only to look up the address, '
              'weather and map tile. Photos stay on your device.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Not now')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Continue')),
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
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.unableToDetermine) {
      if (mounted) setState(() => _loc = _Loc.denied);
      return;
    }
    if (_posSub != null) return;
    if (mounted) setState(() => _loc = _Loc.ok);
    _posSub = Geolocator.getPositionStream(
            locationSettings: LocationService.settingsFor(settings))
        .listen(_onPos, onError: (_) {});
  }

  void _onPos(Position p) {
    _pos = p;
    _refresh(p);
    if (mounted) setState(() {});
  }

  String get _displayAddress =>
      settings.addressMode == 1 && settings.manualAddress.trim().isNotEmpty
          ? settings.manualAddress.trim()
          : _addr;

  /// Address every 60 s or 30 m, weather every 10 min or 2 km (background only)
  void _refresh(Position p) {
    final now = DateTime.now();
    final addrStale = _addrAt == null ||
        now.difference(_addrAt!).inSeconds > 60 ||
        Geolocator.distanceBetween(_addrPos!.latitude, _addrPos!.longitude,
                p.latitude, p.longitude) >
            30;
    if (settings.addressMode == 0 && addrStale && !_addrBusy) {
      _addrBusy = true;
      _addrAt = now;
      _addrPos = p;
      LocationService.address(p.latitude, p.longitude).then((a) {
        if (a.isNotEmpty) _addr = a;
      }).whenComplete(() {
        _addrBusy = false;
        if (mounted) setState(() {});
      });
    }
    final wxStale = _wxAt == null ||
        now.difference(_wxAt!).inMinutes >= 10 ||
        Geolocator.distanceBetween(
                _wxPos!.latitude, _wxPos!.longitude, p.latitude, p.longitude) >
            2000;
    if (wxStale && !_wxBusy) {
      _wxBusy = true;
      _wxAt = now;
      _wxPos = p;
      LocationService.weather(p.latitude, p.longitude).then((w) {
        if (w != null) _wx = w;
      }).whenComplete(() {
        _wxBusy = false;
        if (mounted) setState(() {});
      });
    }
  }

  // ---------- capture: instant shutter, stamp in background ----------
  void _shoot() {
    if (_videoMode) {
      _toggleRecord();
    } else {
      _takePhoto();
    }
  }

  Future<void> _takePhoto() async {
    final c = _ctrl;
    if (_capturing || c == null) return;
    if (_loc != _Loc.ok) {
      _msg('Turn on location to take stamped photos');
      return;
    }
    setState(() => _capturing = true);
    try {
      for (var i = settings.timer; i > 0; i--) {
        setState(() => _countdown = i);
        await Future.delayed(const Duration(seconds: 1));
      }
      setState(() => _countdown = 0);
      HapticFeedback.mediumImpact();
      final shot = await c.takePicture();
      // Snapshot cached data at capture time; never wait for GPS/address/weather.
      final snap = (
        pos: _pos,
        addr: _displayAddress,
        wx: _wx,
        heading: _heading,
        mag: _mag,
        author: settings.author,
        note: settings.note,
        at: DateTime.now(),
      );
      if (mounted) {
        setState(() {
          _capturing = false; // shutter is free again immediately
          _processing++;
        });
      }
      _queue =
          _queue.then((_) => _processPhoto(shot.path, snap)).catchError((_) {});
    } catch (e) {
      _msg('Could not take photo: $e');
      if (mounted) {
        setState(() {
          _capturing = false;
          _countdown = 0;
        });
      }
    }
  }

  Future<void> _processPhoto(
      String shotPath,
      ({
        Position? pos,
        String addr,
        Wx? wx,
        double heading,
        double mag,
        String author,
        String note,
        DateTime at
      }) snap) async {
    try {
      var p = snap.pos;
      p ??= await Geolocator.getCurrentPosition(
              locationSettings: LocationService.settingsFor(settings))
          .timeout(const Duration(seconds: 5));
      var addr = snap.addr;
      if (addr.isEmpty && settings.addressMode == 0) {
        addr = await LocationService.address(p.latitude, p.longitude)
            .timeout(const Duration(seconds: 4), onTimeout: () => '');
      }
      final d = LocationService.build(p,
          heading: snap.heading,
          mag: snap.mag,
          address: addr,
          wx: snap.wx,
          author: snap.author,
          note: snap.note,
          capturedAt: snap.at);
      final dir = await Store.photoDir();
      final stamp = DateFormat('yyyyMMdd_HHmmss_SSS').format(snap.at);
      final name = 'GPS_$stamp.jpg';
      // Original saved first, then the stamped final photo.
      await File(shotPath).copy('${dir.path}/GPS_${stamp}_original.jpg');
      final out =
          await StampService.render(shotPath, d, settings, '${dir.path}/$name');
      try {
        await File(shotPath).delete();
      } catch (_) {}
      var saved = 'Saved: $name';
      try {
        await Gal.requestAccess();
        await Gal.putImage(out.path, album: 'GPS Camera Pro');
      } catch (_) {
        saved = 'Saved in app only (gallery access denied)';
      }
      await Store.add(PhotoRecord(
          path: out.path,
          name: name,
          address: d.address,
          date: '${d.date} ${d.time}',
          note: snap.note,
          lat: d.lat,
          lon: d.lon,
          alt: d.alt));
      if (mounted) setState(() => _lastThumb = out.path);
      _msg(saved);
    } catch (e) {
      _msg('Photo processing failed: $e');
    } finally {
      if (mounted) setState(() => _processing = max(0, _processing - 1));
    }
  }

  // ---------- video ----------
  Future<void> _switchMode(bool video) async {
    if (_recording || _videoMode == video) return;
    if (video) {
      final st = await Permission.microphone.request();
      if (!st.isGranted) {
        _msg('Microphone permission is needed for video sound');
        return;
      }
    }
    setState(() => _videoMode = video);
    await _start();
  }

  Future<void> _toggleRecord() async {
    final c = _ctrl;
    if (c == null || _capturing) return;
    if (!_recording) {
      try {
        await c.prepareForVideoRecording();
        if (_flash != FlashMode.off) {
          _torch = true;
          await c.setFlashMode(FlashMode.torch);
        }
        await c.startVideoRecording();
        _recSeconds = 0;
        _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() => _recSeconds++);
        });
        if (mounted) setState(() => _recording = true);
      } catch (e) {
        _msg('Could not start recording: $e');
      }
      return;
    }
    _recTimer?.cancel();
    if (mounted) setState(() => _recording = false);
    try {
      final file = await c.stopVideoRecording();
      if (_torch) {
        _torch = false;
        await c.setFlashMode(_flash);
      }
      final dir = await Store.photoDir();
      final now = DateTime.now();
      final name = 'GPS_${DateFormat('yyyyMMdd_HHmmss').format(now)}.mp4';
      final out = await File(file.path).copy('${dir.path}/$name');
      try {
        await Gal.requestAccess();
        await Gal.putVideo(out.path, album: 'GPS Camera Pro');
      } catch (_) {}
      final p = _pos;
      await Store.add(PhotoRecord(
          path: out.path,
          name: name,
          address: _displayAddress,
          date: DateFormat('dd MMM yyyy hh:mm:ss a').format(now),
          note: settings.note,
          lat: p?.latitude ?? 0,
          lon: p?.longitude ?? 0,
          alt: p?.altitude ?? 0));
      _msg('Video saved: $name');
    } catch (e) {
      _msg('Could not save video: $e');
    }
  }

  Future<void> _loadThumb() async {
    final l = (await Store.all())
        .where((e) => !e.isVideo && File(e.path).existsSync());
    if (mounted) setState(() => _lastThumb = l.isEmpty ? null : l.first.path);
  }

  void _msg(String m) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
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
    _recTimer?.cancel();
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
          const Text('Camera permission is required',
              style: TextStyle(color: Colors.white)),
          const SizedBox(height: 12),
          FilledButton(
              onPressed: openAppSettings, child: const Text('Open settings')),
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
                  onTapDown: (t) {
                    _tapPos = t.localPosition;
                    _tapSize = bc.biggest;
                  },
                  onTap: () {
                    if (settings.tapAction == 1) {
                      _shoot();
                    } else if (_tapPos != null && _tapSize != null) {
                      _focus(_tapPos!, _tapSize!);
                    }
                  },
                  onScaleStart: (_) => _baseZoom = _zoom,
                  onScaleUpdate: (d) {
                    if (d.pointerCount >= 2) {
                      _setZoom(_baseZoom * d.scale);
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
            if (_processing > 0)
              Positioned(
                top: 8,
                right: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(20)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 8),
                    Text('Stamping $_processing photo(s)…',
                        style:
                            const TextStyle(color: Colors.white, fontSize: 12)),
                  ]),
                ),
              ),
            if (_recording)
              Positioned(
                top: 8,
                left: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                      color: Colors.red.shade900,
                      borderRadius: BorderRadius.circular(20)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.fiber_manual_record,
                        color: Colors.white, size: 12),
                    const SizedBox(width: 6),
                    Text(
                        '${(_recSeconds ~/ 60).toString().padLeft(2, '0')}:${(_recSeconds % 60).toString().padLeft(2, '0')}',
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13)),
                  ]),
                ),
              ),
            if (_countdown > 0)
              Text('$_countdown',
                  style: const TextStyle(color: Colors.white, fontSize: 96)),
          ]),
        ),
        _zoomBar(),
        _modeBar(),
        _bottomBar(),
      ]);
    }
    return Scaffold(backgroundColor: Colors.black, body: SafeArea(child: body));
  }

  Widget _zoomBar() {
    Widget chip(String label, double z) {
      final active = (_zoom - z).abs() < 0.05;
      return GestureDetector(
        onTap: () => _setZoom(z),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: active ? Colors.amber : Colors.white24,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(label,
              style: TextStyle(
                  color: active ? Colors.black : Colors.white,
                  fontWeight: FontWeight.bold)),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        chip('1x', _minZoom),
        const SizedBox(width: 10),
        chip('2x', min(2.0, _maxZoom)),
        const SizedBox(width: 14),
        Text('${_zoom.toStringAsFixed(1)}x',
            style: const TextStyle(color: Colors.white70)),
      ]),
    );
  }

  Widget _modeBar() {
    Widget mode(String label, bool video) {
      final active = _videoMode == video;
      return TextButton(
        onPressed: _recording ? null : () => _switchMode(video),
        child: Text(label,
            style: TextStyle(
                color: active ? Colors.amber : Colors.white70,
                fontWeight: active ? FontWeight.bold : FontWeight.normal,
                letterSpacing: 1.2)),
      );
    }

    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      mode('PHOTO', false),
      const Text('|', style: TextStyle(color: Colors.white38)),
      mode('VIDEO', true),
    ]);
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
            if (_recording) {
              _torch = _flash != FlashMode.off;
              await _ctrl
                  ?.setFlashMode(_torch ? FlashMode.torch : FlashMode.off);
            } else {
              await _ctrl?.setFlashMode(_flash);
            }
            setState(() {});
          }),
      TextButton(
          onPressed: () {
            settings.timer = settings.timer == 0
                ? 3
                : settings.timer == 3
                    ? 10
                    : 0;
            settings.save();
            setState(() {});
          },
          child: Text(settings.timer == 0 ? 'Timer off' : '${settings.timer}s',
              style: const TextStyle(color: Colors.white))),
      IconButton(
          icon: Icon(Icons.grid_on,
              color: settings.grid ? Colors.amber : Colors.white),
          onPressed: () {
            settings.grid = !settings.grid;
            settings.save();
            setState(() {});
          }),
      IconButton(
          icon: const Icon(Icons.settings, color: Colors.white),
          onPressed: () async {
            await Navigator.push(context,
                MaterialPageRoute(builder: (_) => const SettingsScreen()));
            await _syncVolumeMode();
            await _posSub?.cancel();
            _posSub = null;
            _initLocation();
            if (!_recording) _start();
            setState(() {});
          }),
    ]);
  }

  Widget _card(String t) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
            color: Colors.black54, borderRadius: BorderRadius.circular(8)),
        child: Text(t,
            style: const TextStyle(
                color: Colors.white, fontSize: 12, height: 1.35)),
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
        decoration: BoxDecoration(
            color: Colors.red.shade900, borderRadius: BorderRadius.circular(8)),
        child: Row(children: [
          const Icon(Icons.location_off, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Expanded(
              child: Text(msg,
                  style: const TextStyle(color: Colors.white, fontSize: 13))),
          if (act != null) TextButton(onPressed: act, child: Text(label)),
        ]),
      );
    }
    final p = _pos;
    if (p == null) return _card('Getting GPS fix...');
    final w = _wx;
    return _card([
      if (_displayAddress.isNotEmpty) _displayAddress,
      fmtCoord(p.latitude, p.longitude, settings.coordFormat),
      '${compassName(_heading)} ${((_heading + 360) % 360).round()}°  |  ±${p.accuracy.round()} m  |  Alt ${p.altitude.round()} m',
      if (w != null)
        '${w.$1.toStringAsFixed(1)}°C  •  ${w.$2.round()}%  •  wind ${w.$4.toStringAsFixed(0)} km/h',
    ].join('\n'));
  }

  Widget _bottomBar() => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          GestureDetector(
            onTap: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const GalleryScreen()))
                .then((_) => _loadThumb()),
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white54, width: 2)),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _lastThumb == null
                    ? const Icon(Icons.photo_library, color: Colors.white)
                    : Image.file(File(_lastThumb!),
                        fit: BoxFit.cover, cacheWidth: 120),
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
                  color: _capturing
                      ? Colors.grey
                      : _videoMode
                          ? Colors.red
                          : Colors.white,
                  border: Border.all(color: Colors.white54, width: 4)),
              child: _capturing
                  ? const Padding(
                      padding: EdgeInsets.all(20),
                      child: CircularProgressIndicator(strokeWidth: 3))
                  : _recording
                      ? const Icon(Icons.stop, color: Colors.white, size: 32)
                      : _videoMode
                          ? const Icon(Icons.videocam,
                              color: Colors.white, size: 30)
                          : null,
            ),
          ),
          IconButton(
              iconSize: 32,
              icon: const Icon(Icons.cameraswitch, color: Colors.white),
              onPressed: _recording
                  ? null
                  : () {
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
      c.drawLine(
          Offset(s.width * i / 3, 0), Offset(s.width * i / 3, s.height), p);
      c.drawLine(
          Offset(0, s.height * i / 3), Offset(s.width, s.height * i / 3), p);
    }
  }

  @override
  bool shouldRepaint(_) => false;
}
