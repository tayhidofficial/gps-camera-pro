import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show ImageFilter;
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
import '../services/device_service.dart';
import '../services/location_service.dart';
import '../services/settings.dart';
import '../services/stamp_service.dart';
import '../services/store.dart';
import '../settings/settings_screen.dart';
import '../settings/stamp_editor_screen.dart';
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
  bool _quickOpen = false, _dialActive = false;
  bool _proMode = false, _focusLocked = false;
  double _exposure = 0, _minExposure = 0, _maxExposure = 0;
  bool _shutterFlash = false, _shutterDown = false;
  bool _intervalOn = false;
  bool _recBusy = false;
  int _startGen = 0;
  int _intervalCount = 0, _intervalNext = 0;
  Timer? _intervalTimer;
  int _mainBackIdx = 0, _ultraIdx = -1, _frontIdx = -1;
  String _country = '', _countryCode = '';
  double? _elevation;
  bool _elevBusy = false;
  DateTime? _elevAt;
  Position? _elevPos;
  double _zoom = 1,
      _baseZoom = 1,
      _minZoom = 1,
      _maxZoom = 1,
      _heading = 0,
      _mag = 0;
  Position? _pos, _addrPos, _wxPos, _aqiPos;
  double? _aqi;
  String _addr = '';
  Wx? _wx;
  DateTime? _addrAt, _wxAt, _aqiAt;
  bool _addrBusy = false, _wxBusy = false, _aqiBusy = false;
  _Loc _loc = _Loc.checking;
  String? _lastThumb;
  Offset? _tapPos;
  Size? _tapSize;
  Future<void> _queue = Future.value();
  Timer? _recTimer;
  OverlayEntry? _banner;
  Timer? _bannerTimer;
  DateTime? _prefetchAt;
  Position? _prefetchPos;
  StreamSubscription? _posSub, _svcSub, _compSub, _magSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _volumeChannel.setMethodCallHandler((call) async {
      if (call.method == 'volumeKey') _onVolumeKey(call.arguments == 'up');
    });
    _syncVolumeMode();
    // Seed from the last known position so the camera opens GPS-ready
    // (instant shutter + live chip) while a fresh fix streams in.
    try {
      final cached = LocationService.cachedPosition;
      if (cached != null) {
        _pos = cached;
        final info = LocationService.cachedAddressInfoFor(
            cached.latitude, cached.longitude);
        if (info != null) {
          _addr = info.$1;
          _country = info.$2;
          _countryCode = info.$3;
        }
        _wx =
            LocationService.cachedWeatherFor(cached.latitude, cached.longitude);
        if (DateTime.now().difference(cached.timestamp).inMinutes < 5) {
          _loc = _Loc.ok;
        }
      }
    } catch (_) {}
    _init();
  }

  Future<void> _syncVolumeMode() async {
    try {
      await _volumeChannel.invokeMethod('setMode', settings.volumeAction);
    } catch (_) {}
  }

  void _onVolumeKey(bool up) {
    if (!mounted) return;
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
    if (_pos != null) _refresh(_pos!); // address/elevation/weather + tile
    // Camera and GPS start in parallel: neither waits for the other.
    unawaited(_initCamera());
    unawaited(_initLocation());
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
      if (_cams.isEmpty) {
        _cams = await availableCameras();
        _classifyLenses();
      }
      await _start();
    } finally {
      _camInit = false;
    }
  }

  /// First back camera = main lens, any extra back camera = ultrawide.
  void _classifyLenses() {
    _mainBackIdx = 0;
    _ultraIdx = -1;
    _frontIdx = -1;
    var seenBack = false;
    for (var i = 0; i < _cams.length; i++) {
      final dir = _cams[i].lensDirection;
      if (dir == CameraLensDirection.back) {
        if (!seenBack) {
          _mainBackIdx = i;
          seenBack = true;
        } else if (_ultraIdx < 0) {
          _ultraIdx = i;
        }
      } else if (dir == CameraLensDirection.front && _frontIdx < 0) {
        _frontIdx = i;
      }
    }
    _idx = _mainBackIdx;
  }

  bool get _onUltra => _ultraIdx >= 0 && _idx == _ultraIdx;
  bool get _onFront => _frontIdx >= 0 && _idx == _frontIdx;

  Future<void> _start({double? zoom, bool resetZoom = false}) async {
    if (_cams.isEmpty) return;
    final gen = ++_startGen;
    final old = _ctrl;
    _ctrl = null;
    await old?.dispose();
    if (gen != _startGen) return; // superseded by a newer start
    const q = [
      ResolutionPreset.high,
      ResolutionPreset.veryHigh,
      ResolutionPreset.max
    ];
    _idx = _idx.clamp(0, _cams.length - 1);
    final c = CameraController(_cams[_idx], q[settings.quality.clamp(0, 2)],
        enableAudio: _videoMode);
    try {
      await c.initialize();
      if (!mounted || gen != _startGen) {
        await c.dispose();
        return;
      }
      try {
        _minExposure = await c.getMinExposureOffset();
        _maxExposure = await c.getMaxExposureOffset();
        if (_maxExposure >= _minExposure) {
          _exposure = _exposure.clamp(_minExposure, _maxExposure).toDouble();
          if (_exposure != 0) await c.setExposureOffset(_exposure);
        }
      } catch (_) {}
      try {
        _minZoom = await c.getMinZoomLevel();
        _maxZoom = await c.getMaxZoomLevel(); // full device zoom, no cap
        if (_maxZoom < _minZoom) _maxZoom = _minZoom;
        final want = resetZoom ? _minZoom : (zoom ?? _zoom);
        _zoom = want.clamp(_minZoom, _maxZoom).toDouble();
        if (_zoom != _minZoom) await c.setZoomLevel(_zoom);
      } catch (_) {}
      try {
        await c.setFlashMode(_flash);
      } catch (_) {} // e.g. front camera without flash must not kill preview
      if (_focusLocked) {
        try {
          await c.setFocusMode(FocusMode.locked);
          await c.setExposureMode(ExposureMode.locked);
        } catch (_) {}
      }
      if (!mounted || gen != _startGen) {
        await c.dispose();
        return;
      }
      setState(() => _ctrl = c);
    } catch (e) {
      try {
        await c.dispose();
      } catch (_) {}
      if (gen == _startGen) _msg('Camera error: $e');
    }
  }

  void _setZoom(double z) {
    if (!mounted || _maxZoom < _minZoom) return;
    final v = z.clamp(_minZoom, _maxZoom).toDouble();
    setState(() => _zoom = v);
    _ctrl?.setZoomLevel(v).catchError((_) {});
  }

  void _setExposure(double v) {
    if (!mounted || _maxExposure < _minExposure) return;
    final val = v.clamp(_minExposure, _maxExposure).toDouble();
    setState(() => _exposure = val);
    _ctrl?.setExposureOffset(val).catchError((_) {});
  }

  Future<void> _setFocusLock(bool lock) async {
    if (!mounted) return;
    setState(() => _focusLocked = lock);
    try {
      await _ctrl?.setFocusMode(lock ? FocusMode.locked : FocusMode.auto);
      await _ctrl
          ?.setExposureMode(lock ? ExposureMode.locked : ExposureMode.auto);
    } catch (_) {
      if (mounted) setState(() => _focusLocked = !lock); // revert on failure
    }
  }

  String get _zoomLabel => _onUltra ? '0.6x' : '${_zoom.toStringAsFixed(1)}x';

  /// Focal stops shown as chips / on the dial: (label, zoom, lens index).
  /// Lens index -1 means "stay on the current lens".
  List<(String, double, int)> get _stops => [
        if (_ultraIdx >= 0 && !_onFront) ('0.6x', 0.6, _ultraIdx),
        ('1x', max(1.0, _minZoom), _mainBackIdx),
        if (_maxZoom >= 2) ('2x', 2.0, _mainBackIdx),
        if (_maxZoom >= 5) ('5x', 5.0, _mainBackIdx),
        if (_maxZoom >= 10) ('10x', 10.0, _mainBackIdx),
      ];

  void _goStop((String, double, int) stop) {
    if (_recording) return;
    if (stop.$3 >= 0 && stop.$3 != _idx) {
      _idx = stop.$3;
      _start(zoom: stop.$2, resetZoom: stop.$3 == _ultraIdx);
    } else {
      _setZoom(stop.$2);
    }
  }

  // ---------- interval shooting ----------
  void _toggleInterval() => _intervalOn ? _stopInterval() : _startInterval();

  void _startInterval() {
    if (!mounted || _videoMode || settings.intervalSec <= 0) return;
    setState(() {
      _intervalOn = true;
      _intervalCount = 0;
      _intervalNext = settings.intervalSec;
    });
    _intervalShot();
    _intervalTimer?.cancel();
    _intervalTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_intervalOn || !mounted) return;
      if (settings.intervalSec <= 0) {
        _stopInterval();
        return;
      }
      if (_intervalNext > 1) {
        setState(() => _intervalNext--);
      } else {
        setState(() => _intervalNext = settings.intervalSec);
        _intervalShot();
      }
    });
  }

  void _intervalShot() {
    if (_capturing || _videoMode || _recording || _loc != _Loc.ok) return;
    _intervalCount++;
    _takePhoto();
  }

  void _stopInterval() {
    _intervalTimer?.cancel();
    _intervalTimer = null;
    if (_intervalOn && mounted) setState(() => _intervalOn = false);
    _intervalOn = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      // Screenshot, share sheet, permission dialog, incoming call UI:
      // keep the controller alive so returning shows the live preview
      // instantly instead of a black reload. Only stop interval shots.
      _stopInterval();
    } else if (state == AppLifecycleState.paused) {
      _stopInterval();
      _startGen++; // cancel any in-flight camera start
      if (_recording) {
        // Finish/save the video before releasing the controller.
        _toggleRecord().whenComplete(_disposeCamera);
      } else {
        _disposeCamera();
      }
    } else if (state == AppLifecycleState.resumed) {
      final c = _ctrl;
      if (c != null && c.value.isInitialized) {
        if (mounted) setState(() {}); // preview still live, no re-init
      } else {
        _initCamera();
      }
      _initLocation();
    }
  }

  void _disposeCamera() {
    final c = _ctrl;
    _ctrl = null;
    c?.dispose();
    if (mounted) setState(() {});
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
  bool _locRestartQueued = false;

  Future<void> _initLocation({bool ask = false}) async {
    if (_locBusy) {
      // e.g. settings return cancelled the stream while a check was in
      // flight: queue a restart instead of silently losing GPS updates.
      _locRestartQueued = true;
      return;
    }
    _locBusy = true;
    try {
      await _initLocationImpl(ask: ask);
    } finally {
      _locBusy = false;
      if (_locRestartQueued && mounted) {
        _locRestartQueued = false;
        _initLocation(ask: ask);
      }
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
        if (!mounted) return;
        if (await _rationale() != true) {
          if (mounted) setState(() => _loc = _Loc.denied);
          return;
        }
        perm = await Geolocator.requestPermission();
      }
    }
    if (perm == LocationPermission.deniedForever) {
      await _posSub?.cancel();
      _posSub = null;
      if (mounted) setState(() => _loc = _Loc.deniedForever);
      return;
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.unableToDetermine) {
      await _posSub?.cancel();
      _posSub = null;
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
    LocationService.rememberPosition(p);
    _refresh(p);
    _prefetchTile(p);
    if (mounted) setState(() {});
  }

  /// Warm the stamp map tile in the background (throttled: 20 s / 50 m)
  /// so capture-time stamping never waits on the network.
  void _prefetchTile(Position p) {
    final now = DateTime.now();
    final due = _prefetchAt == null ||
        now.difference(_prefetchAt!).inSeconds >= 20 ||
        (_prefetchPos != null &&
            Geolocator.distanceBetween(_prefetchPos!.latitude,
                    _prefetchPos!.longitude, p.latitude, p.longitude) >
                50);
    if (!due) return;
    _prefetchAt = now;
    _prefetchPos = p;
    try {
      StampService.prefetch(p.latitude, p.longitude, settings);
    } catch (_) {}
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
      LocationService.addressInfo(p.latitude, p.longitude).then((info) {
        if (info.$1.isEmpty) {
          _addrAt = now.subtract(const Duration(seconds: 30)); // retry in ~30 s
        } else {
          _addr = info.$1;
        }
        if (info.$2.isNotEmpty) _country = info.$2;
        if (info.$3.isNotEmpty) _countryCode = info.$3;
      }).whenComplete(() {
        _addrBusy = false;
        if (mounted) setState(() {});
      });
    }
    final elevCached = LocationService.cachedElevation(p.latitude, p.longitude);
    if (elevCached != null) {
      _elevation = elevCached;
      _elevPos = p;
    } else {
      // Don't keep showing another place's elevation after moving away.
      if (_elevPos != null &&
          Geolocator.distanceBetween(_elevPos!.latitude, _elevPos!.longitude,
                  p.latitude, p.longitude) >
              500) {
        _elevation = null;
      }
      final elevDue = _elevAt == null ||
          now.difference(_elevAt!).inSeconds >= 60 ||
          (_elevPos != null &&
              Geolocator.distanceBetween(_elevPos!.latitude,
                      _elevPos!.longitude, p.latitude, p.longitude) >
                  100);
      if (elevDue && !_elevBusy) {
        _elevBusy = true;
        _elevAt = now;
        _elevPos = p;
        LocationService.elevation(p.latitude, p.longitude).then((e) {
          if (e != null) _elevation = e;
        }).whenComplete(() {
          _elevBusy = false;
          if (mounted) setState(() {});
        });
      }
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
        if (w != null) {
          _wx = w;
        } else {
          _wxAt = now.subtract(const Duration(minutes: 9)); // retry in ~1 min
        }
      }).whenComplete(() {
        _wxBusy = false;
        if (mounted) setState(() {});
      });
    }
    // AQI only for the Navigation Compass template; cached, background.
    if (settings.stampTemplate == 9) {
      _aqi ??= LocationService.cachedAqi(p.latitude, p.longitude);
      final aqiStale = _aqiAt == null ||
          now.difference(_aqiAt!).inMinutes >= 30 ||
          Geolocator.distanceBetween(_aqiPos!.latitude, _aqiPos!.longitude,
                  p.latitude, p.longitude) >
              5000;
      if (aqiStale && !_aqiBusy) {
        _aqiBusy = true;
        _aqiAt = now;
        _aqiPos = p;
        LocationService.airQuality(p.latitude, p.longitude).then((v) {
          if (v != null) {
            _aqi = v;
          } else {
            _aqiAt =
                now.subtract(const Duration(minutes: 29)); // retry in ~1 min
          }
        }).whenComplete(() {
          _aqiBusy = false;
          if (mounted) setState(() {});
        });
      }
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

  /// Shutter sound (general ringer mode only) + haptic, per settings.
  void _captureFeedback({bool sound = true}) {
    if (settings.haptic) HapticFeedback.mediumImpact();
    if (sound && settings.shutterSound) {
      DeviceService.shutterSound(); // fire-and-forget
    }
  }

  Future<void> _takePhoto() async {
    final c = _ctrl;
    if (_capturing || c == null) return;
    if (_loc != _Loc.ok) {
      _msg('Turn on location to take stamped photos');
      return;
    }
    if (!mounted) return;
    setState(() => _capturing = true);
    try {
      for (var i = settings.timer; i > 0; i--) {
        if (!mounted) return;
        setState(() => _countdown = i);
        await Future.delayed(const Duration(seconds: 1));
      }
      if (!mounted) return;
      setState(() => _countdown = 0);
      _captureFeedback();
      final shot = await c.takePicture();
      // Instant preview: show the original shot in the thumbnail right away
      // (swapped for the stamped version when processing finishes), with a
      // brief shutter flash for immediate feedback.
      if (mounted) {
        setState(() {
          _lastThumb = shot.path;
          _shutterFlash = true;
        });
        Future.delayed(const Duration(milliseconds: 140), () {
          if (mounted) setState(() => _shutterFlash = false);
        });
      }
      // Snapshot cached data at capture time; never wait for GPS/address/weather.
      final snap = (
        pos: _pos,
        addr: _displayAddress,
        wx: _wx,
        aqi: _aqi,
        heading: _heading,
        mag: _mag,
        author: settings.author,
        note: settings.note,
        country: _country,
        countryCode: _countryCode,
        elevation: _elevation ??
            (_pos == null
                ? null
                : LocationService.cachedElevation(
                    _pos!.latitude, _pos!.longitude)),
        at: DateTime.now(),
        cfg: settings.clone(),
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
        double? aqi,
        double heading,
        double mag,
        String author,
        String note,
        String country,
        String countryCode,
        double? elevation,
        DateTime at,
        Settings cfg
      }) snap) async {
    try {
      var p = snap.pos;
      if (p == null) {
        try {
          p = await Geolocator.getCurrentPosition(
                  locationSettings: LocationService.settingsFor(settings))
              .timeout(const Duration(seconds: 5));
        } catch (_) {
          // Slow/no GPS must never lose the photo: use the last known fix.
          p = LocationService.cachedPosition ?? _pos;
        }
      }
      if (p == null) {
        _msg('No GPS fix yet \u2014 saved the original photo without a stamp');
        final dir = await Store.photoDir();
        final stamp = DateFormat('yyyyMMdd_HHmmss_SSS').format(snap.at);
        final name = 'GPS_${stamp}_original.jpg';
        final out = await File(shotPath).copy('${dir.path}/$name');
        try {
          await File(shotPath).delete();
        } catch (_) {}
        try {
          await Gal.requestAccess();
          await Gal.putImage(out.path, album: 'GPS Camera Pro');
        } catch (_) {}
        await Store.add(PhotoRecord(
            path: out.path,
            name: name,
            address: snap.addr,
            date: DateFormat('dd MMM yyyy hh:mm:ss a').format(snap.at),
            note: snap.note,
            lat: 0,
            lon: 0,
            alt: 0));
        if (mounted) setState(() => _lastThumb = out.path);
        return;
      }
      var addr = snap.addr;
      var country = snap.country, countryCode = snap.countryCode;
      if (addr.isEmpty && snap.cfg.addressMode == 0) {
        final info = await LocationService.addressInfo(p.latitude, p.longitude)
            .timeout(const Duration(seconds: 4), onTimeout: () => ('', '', ''));
        addr = info.$1;
        if (info.$2.isNotEmpty) country = info.$2;
        if (info.$3.isNotEmpty) countryCode = info.$3;
      }
      final elevation = snap.elevation ??
          await LocationService.elevation(p.latitude, p.longitude)
              .timeout(const Duration(seconds: 3), onTimeout: () => null);
      final aqi = snap.aqi ??
          (settings.stampTemplate == 9
              ? await LocationService.airQuality(p.latitude, p.longitude)
                  .timeout(const Duration(seconds: 3), onTimeout: () => null)
              : null);
      final d = LocationService.build(p,
          heading: snap.heading,
          mag: snap.mag,
          address: addr,
          wx: snap.wx,
          author: snap.author,
          note: snap.note,
          country: country,
          countryCode: countryCode,
          elevation: elevation,
          aqi: aqi,
          capturedAt: snap.at);
      final dir = await Store.photoDir();
      final stamp = DateFormat('yyyyMMdd_HHmmss_SSS').format(snap.at);
      final name = 'GPS_$stamp.jpg';
      // Original saved first, then the stamped final photo.
      await File(shotPath).copy('${dir.path}/GPS_${stamp}_original.jpg');
      final out =
          await StampService.render(shotPath, d, snap.cfg, '${dir.path}/$name');
      // Swap thumbnail from the instant original to the stamped photo
      // before the temporary shot file is deleted.
      if (mounted && _lastThumb == shotPath) {
        setState(() => _lastThumb = out.path);
      }
      try {
        await File(shotPath).delete();
      } catch (_) {}
      var galleryDenied = false;
      try {
        await Gal.requestAccess();
        await Gal.putImage(out.path, album: 'GPS Camera Pro');
      } catch (_) {
        galleryDenied = true;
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
      if (mounted && _processing <= 1) {
        setState(() => _lastThumb = out.path);
      }
      // No "saved" toast on success; warn only if gallery access was denied.
      if (galleryDenied) {
        _msg('Saved in app only (gallery access denied)');
      }
    } catch (e) {
      _msg('Photo processing failed: $e');
    } finally {
      if (mounted) setState(() => _processing = max(0, _processing - 1));
    }
  }

  // ---------- video ----------
  Future<void> _switchMode(bool video) async {
    if (_recording || _recBusy || _videoMode == video) return;
    if (video) {
      final st = await Permission.microphone.request();
      if (!st.isGranted) {
        _msg('Microphone permission is needed for video sound');
        return;
      }
      if (!mounted) return;
    }
    _stopInterval();
    setState(() => _videoMode = video);
    await _start();
  }

  Future<void> _toggleRecord() async {
    final c = _ctrl;
    if (c == null || _capturing || _recBusy) return;
    _recBusy = true;
    try {
      if (!_recording) {
        _stopInterval();
        try {
          await c.prepareForVideoRecording();
          if (_flash != FlashMode.off) {
            _torch = true;
            await c.setFlashMode(FlashMode.torch);
          }
          await c.startVideoRecording();
          _captureFeedback(sound: false);
          _recSeconds = 0;
          _recTimer?.cancel();
          _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
            if (mounted) setState(() => _recSeconds++);
          });
          if (mounted) setState(() => _recording = true);
        } catch (e) {
          _recTimer?.cancel();
          if (_torch) {
            _torch = false;
            try {
              await c.setFlashMode(_flash);
            } catch (_) {}
          }
          _msg('Could not start recording: $e');
        }
        return;
      }
      _recTimer?.cancel();
      try {
        final file = await c.stopVideoRecording();
        if (_torch) {
          _torch = false;
          try {
            await c.setFlashMode(_flash);
          } catch (_) {}
        }
        final dir = await Store.photoDir();
        final now = DateTime.now();
        final name = 'GPS_${DateFormat('yyyyMMdd_HHmmss_SSS').format(now)}.mp4';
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
            alt: _elevation ?? p?.altitude ?? 0));
        if (mounted) setState(() => _lastThumb = out.path);
        _captureFeedback(sound: false);
      } catch (e) {
        _torch = false;
        _msg('Could not save video: $e');
      } finally {
        if (mounted) {
          setState(() => _recording = false);
        } else {
          _recording = false;
        }
      }
    } finally {
      _recBusy = false;
    }
  }

  Future<void> _loadThumb() async {
    try {
      final l = (await Store.all()).where((e) => File(e.path).existsSync());
      if (mounted) {
        setState(() => _lastThumb = l.isEmpty ? null : l.first.path);
      }
    } catch (_) {}
  }

  /// Errors/warnings as a banner at the TOP of the screen (overlay entry,
  /// auto-dismisses, replaces any banner already showing).
  void _msg(String m) {
    if (!mounted) return;
    _bannerTimer?.cancel();
    _banner?.remove();
    _banner = null;
    final top = MediaQuery.paddingOf(context).top;
    final entry = OverlayEntry(
      builder: (_) => Positioned(
        top: top + 60,
        left: 16,
        right: 16,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
          builder: (_, t, child) => Opacity(
            opacity: t,
            child: Transform.translate(
                offset: Offset(0, -14 * (1 - t)), child: child),
          ),
          child: Material(
            color: Colors.transparent,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  decoration: BoxDecoration(
                    color: const Color(0xD92A1414),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                        color: Colors.redAccent.withValues(alpha: .45)),
                  ),
                  child: Row(children: [
                    const Icon(Icons.error_outline,
                        color: Colors.redAccent, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(m,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              height: 1.3)),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _banner = entry;
    try {
      Overlay.of(context, rootOverlay: true).insert(entry);
    } catch (_) {
      _banner = null;
      return;
    }
    _bannerTimer = Timer(const Duration(milliseconds: 3600), () {
      if (_banner == entry) {
        entry.remove();
        _banner = null;
      }
    });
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
    _volumeChannel.setMethodCallHandler(null);
    _intervalTimer?.cancel();
    _recTimer?.cancel();
    _posSub?.cancel();
    _svcSub?.cancel();
    _compSub?.cancel();
    _magSub?.cancel();
    _bannerTimer?.cancel();
    _banner?.remove();
    _banner = null;
    _ctrl?.dispose();
    super.dispose();
  }

  // ---------- UI ----------
  // Full-screen preview fixed behind every control: top bar, HUD chips,
  // quick/PRO panel, live-info chip, zoom dial/bar, mode bar and shutter
  // are all overlays, so opening a panel never resizes the preview.
  @override
  Widget build(BuildContext context) {
    final c = _ctrl;
    final ready = !_camDenied && c != null && c.value.isInitialized;
    final size = MediaQuery.sizeOf(context);
    final topPad = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit: StackFit.expand, children: [
        if (_camDenied)
          Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.no_photography, color: Colors.white70, size: 64),
              const SizedBox(height: 12),
              const Text('Camera permission is required',
                  style: TextStyle(color: Colors.white)),
              const SizedBox(height: 12),
              FilledButton(
                  onPressed: openAppSettings,
                  child: const Text('Open settings')),
            ]),
          )
        else if (!ready)
          const Center(child: CircularProgressIndicator())
        else ...[
          _previewCover(c, size),
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (t) {
                _tapPos = t.localPosition;
                _tapSize = size;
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
                if (d.pointerCount >= 2) _setZoom(_baseZoom * d.scale);
              },
              child: const SizedBox.expand(),
            ),
          ),
          if (settings.grid)
            Positioned.fill(
                child:
                    IgnorePointer(child: CustomPaint(painter: _GridPainter()))),
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _shutterFlash ? 0.85 : 0,
                duration: const Duration(milliseconds: 90),
                child: const ColoredBox(color: Colors.white),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topPad + 120,
            child: const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black54, Colors.transparent],
                  ),
                ),
              ),
            ),
          ),
          const Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: 240,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(bottom: false, child: _topBar()),
          ),
          Positioned(
            top: topPad + 56,
            left: 12,
            right: 12,
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              _accuracyChip(),
              if (_recording)
                _hudChip(
                  color: Colors.red.shade900,
                  icon: Icons.fiber_manual_record,
                  label:
                      '${(_recSeconds ~/ 60).toString().padLeft(2, '0')}:${(_recSeconds % 60).toString().padLeft(2, '0')}',
                ),
              if (_intervalOn)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(20)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.timer_outlined,
                        color: Colors.amber, size: 16),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 190),
                      child: Text(
                          'Interval \u2022 $_intervalCount shot(s) \u2022 next ${_intervalNext}s',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13)),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: _stopInterval,
                      child: const Icon(Icons.stop_circle_outlined,
                          color: Colors.redAccent, size: 20),
                    ),
                  ]),
                ),
              if (_processing > 0)
                Container(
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
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 170),
                      child: Text('Stamping $_processing photo(s)\u2026',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12)),
                    ),
                  ]),
                ),
            ]),
          ),
          if (_quickOpen || _proMode)
            Positioned(
              top: topPad + 96,
              left: 12,
              right: 12,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: size.height * 0.54),
                child: SingleChildScrollView(
                  child: _proMode ? _proPanel() : _quickPanel(),
                ),
              ),
            ),
          if (!_dialActive)
            Positioned(left: 12, right: 12, bottom: 186, child: _liveInfo()),
          if (_dialActive)
            Positioned(
              left: 0,
              right: 0,
              bottom: 178,
              child: IgnorePointer(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_zoomLabel,
                      style: const TextStyle(
                          color: Colors.amber,
                          fontSize: 30,
                          fontWeight: FontWeight.bold,
                          shadows: [
                            Shadow(color: Colors.black87, blurRadius: 8)
                          ])),
                  const SizedBox(height: 2),
                  SizedBox(
                    width: 300,
                    height: 64,
                    child: CustomPaint(
                        painter: _ZoomDialPainter(
                      zoom: _onUltra ? 0.6 : _zoom,
                      minZoom: _ultraIdx >= 0 && !_onFront ? 0.6 : _minZoom,
                      maxZoom: max(_maxZoom, 2.0),
                      stops: [for (final st in _stops) st.$2],
                    )),
                  ),
                ]),
              ),
            ),
          if (_countdown > 0)
            Center(
              child: Text('$_countdown',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 96,
                      shadows: [
                        Shadow(color: Colors.black87, blurRadius: 16)
                      ])),
            ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              top: false,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _zoomBar(),
                _modeBar(),
                _bottomBar(),
              ]),
            ),
          ),
        ],
      ]),
    );
  }

  /// Preview sized to COVER the whole screen (center-cropped, no side
  /// bars) at the camera's aspect ratio.
  Widget _previewCover(CameraController c, Size screen) {
    final pa = 1 / c.value.aspectRatio; // portrait preview w/h
    final double w, h;
    if (screen.width / screen.height > pa) {
      w = screen.width;
      h = screen.width / pa;
    } else {
      h = screen.height;
      w = screen.height * pa;
    }
    return Center(
      child: SizedBox(width: w, height: h, child: CameraPreview(c)),
    );
  }

  Widget _hudChip(
      {required Color color, required IconData icon, required String label}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration:
          BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: Colors.white, size: 12),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 13)),
      ]),
    );
  }

  /// GPS accuracy signal: green <=10 m, amber <=30 m, red worse/no fix.
  Widget _accuracyChip() {
    final acc = _pos?.accuracy;
    final color = acc == null || _loc != _Loc.ok
        ? Colors.redAccent
        : acc <= 10
            ? const Color(0xFF4ADE80)
            : acc <= 30
                ? const Color(0xFFFBBF24)
                : Colors.redAccent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
          color: Colors.black54, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(acc == null ? 'GPS --' : 'GPS ±${acc.round()} m',
            style: TextStyle(
                color: color, fontSize: 12, fontWeight: FontWeight.bold)),
      ]),
    );
  }

  Widget _zoomBar() {
    Widget chip((String, double, int) stop) {
      final active = stop.$3 == _ultraIdx && _ultraIdx >= 0
          ? _onUltra
          : !_onUltra && (_zoom - stop.$2).abs() < 0.05;
      return GestureDetector(
        onTap: () => _goStop(stop),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          decoration: BoxDecoration(
            color: active ? Colors.amber : Colors.white24,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(stop.$1,
              style: TextStyle(
                  color: active ? Colors.black : Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13)),
        ),
      );
    }

    // Drag on the zoom control area = smooth exponential zoom dial:
    // drag right or up to zoom in, left or down to zoom out.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => setState(() => _dialActive = true),
      onPanEnd: (_) => setState(() => _dialActive = false),
      onPanCancel: () => setState(() => _dialActive = false),
      onPanUpdate: (d) {
        if (_onUltra && d.delta.dx - d.delta.dy > 0) {
          _goStop(('1x', max(1.0, _minZoom), _mainBackIdx));
          return;
        }
        _setZoom(_zoom * exp((d.delta.dx - d.delta.dy) * 0.008));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        // Many zoom stops on a narrow screen scale down, not overflow.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (final stop in _stops) ...[
              chip(stop),
              const SizedBox(width: 8),
            ],
            SizedBox(
              width: 52,
              child: Text(_zoomLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.amber, fontWeight: FontWeight.bold)),
            ),
          ]),
        ),
      ),
    );
  }

  /// Floating dark-glass card shared by the quick and PRO panels.
  Widget _glassCard(Widget child) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          decoration: BoxDecoration(
            color: const Color(0xB3141418),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: .12)),
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _sectionLabel(String label, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Row(children: [
        Icon(icon, color: Colors.amber, size: 15),
        const SizedBox(width: 6),
        Text(label.toUpperCase(),
            style: const TextStyle(
                color: Colors.white60,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.6)),
      ]),
    );
  }

  /// Labeled icon tile/chip for the quick panel grid.
  Widget _tile(String label, IconData icon, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          color: active ? Colors.amber : Colors.white.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color:
                  active ? Colors.amber : Colors.white.withValues(alpha: .10)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 16, color: active ? Colors.black : Colors.white70),
          const SizedBox(width: 6),
          Text(label,
              style: TextStyle(
                  color: active ? Colors.black : Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold)),
        ]),
      ),
    );
  }

  Widget _quickPanel() {
    void pick(void Function() f) {
      setState(f);
      settings.save();
    }

    Widget group(String label, IconData icon, List<Widget> tiles) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _sectionLabel(label, icon),
        Wrap(spacing: 8, runSpacing: 8, children: tiles),
      ]);
    }

    return _glassCard(Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          const Icon(Icons.tune, color: Colors.amber, size: 18),
          const SizedBox(width: 8),
          const Text('Quick settings',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.bold)),
          const Spacer(),
          GestureDetector(
            onTap: () => setState(() => _quickOpen = false),
            child: const Icon(Icons.close, color: Colors.white60, size: 20),
          ),
        ]),
        group('Aspect ratio', Icons.aspect_ratio, [
          _tile('1:1', Icons.crop_square, settings.aspectRatio == 0,
              () => pick(() => settings.aspectRatio = 0)),
          _tile('4:3', Icons.crop_3_2, settings.aspectRatio == 1,
              () => pick(() => settings.aspectRatio = 1)),
          _tile('16:9', Icons.crop_16_9, settings.aspectRatio == 2,
              () => pick(() => settings.aspectRatio = 2)),
          _tile('Full', Icons.fullscreen, settings.aspectRatio == 3,
              () => pick(() => settings.aspectRatio = 3)),
        ]),
        group('Interval', Icons.timer_outlined, [
          for (final v in [0, 3, 5, 10, 30, 60])
            _tile(
                v == 0 ? 'Off' : '${v}s',
                Icons.schedule,
                settings.intervalSec == v,
                () => pick(() {
                      settings.intervalSec = v;
                      if (v == 0) _stopInterval();
                    })),
          if (settings.intervalSec > 0 && !_videoMode)
            _tile(
                _intervalOn ? 'Stop' : 'Start',
                _intervalOn
                    ? Icons.stop_circle_outlined
                    : Icons.play_circle_outline,
                _intervalOn,
                () => setState(_toggleInterval)),
        ]),
        group('Map', Icons.map_outlined, [
          _tile('Street', Icons.map, settings.mapType == 0,
              () => pick(() => settings.mapType = 0)),
          _tile('Satellite', Icons.satellite_alt, settings.mapType == 1,
              () => pick(() => settings.mapType = 1)),
        ]),
        group('Stamp', Icons.branding_watermark_outlined, [
          _tile(
              'Auto',
              Icons.screen_rotation_alt,
              settings.stampOrientation == 0,
              () => pick(() => settings.stampOrientation = 0)),
          _tile(
              'Portrait',
              Icons.stay_current_portrait,
              settings.stampOrientation == 1,
              () => pick(() => settings.stampOrientation = 1)),
          _tile(
              'Landscape',
              Icons.stay_current_landscape,
              settings.stampOrientation == 2,
              () => pick(() => settings.stampOrientation = 2)),
          _tile('Customize', Icons.edit_outlined, false, () async {
            await Navigator.push(context,
                MaterialPageRoute(builder: (_) => const StampEditorScreen()));
            if (mounted) setState(() {});
          }),
        ]),
        if (_maxExposure > _minExposure) ...[
          _sectionLabel('Exposure', Icons.exposure),
          _exposureSlider(),
        ],
      ],
    ));
  }

  Widget _exposureSlider() {
    return Row(children: [
      const Icon(Icons.brightness_low, color: Colors.white54, size: 16),
      Expanded(
        child: GestureDetector(
          onDoubleTap: () => _setExposure(0),
          child: Slider(
            value: _exposure,
            min: _minExposure,
            max: _maxExposure,
            activeColor: Colors.amber,
            inactiveColor: Colors.white24,
            onChanged: _setExposure,
          ),
        ),
      ),
      const Icon(Icons.brightness_high, color: Colors.white54, size: 16),
      const SizedBox(width: 8),
      SizedBox(
        width: 58,
        child: Text(
            '${_exposure >= 0 ? '+' : ''}${_exposure.toStringAsFixed(1)} EV',
            style: const TextStyle(
                color: Colors.amber,
                fontSize: 12.5,
                fontWeight: FontWeight.bold)),
      ),
      IconButton(
        icon: const Icon(Icons.restart_alt, color: Colors.white70, size: 18),
        tooltip: 'Reset exposure',
        visualDensity: VisualDensity.compact,
        onPressed: () => _setExposure(0),
      ),
    ]);
  }

  /// Stock-style vertical value tile (big value, label below).
  Widget _valueTile(String value, String label,
      {bool active = false, bool auto = false, VoidCallback? onTap}) {
    final tile = Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: active
            ? Colors.amber.withValues(alpha: .16)
            : Colors.white.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: active
                ? Colors.amber.withValues(alpha: .7)
                : Colors.white.withValues(alpha: .10)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: active ? Colors.amber : Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.bold)),
        const SizedBox(height: 3),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (auto) ...[
            Container(
              width: 14,
              height: 14,
              decoration: const BoxDecoration(
                  color: Colors.white, shape: BoxShape.circle),
              child: const Center(
                child: Text('A',
                    style: TextStyle(
                        color: Colors.black,
                        fontSize: 9,
                        fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 11.5)),
          ),
        ]),
      ]),
    );
    return Expanded(
      child: onTap == null
          ? Opacity(opacity: auto ? .75 : 1, child: tile)
          : GestureDetector(onTap: onTap, child: tile),
    );
  }

  /// PRO panel, stock-camera style. Real controls only: EV offset slider,
  /// focus/exposure lock (tap preview to focus), zoom readout. The camera
  /// plugin cannot set ISO / white balance / shutter speed, so those are
  /// shown as read-only Auto tiles \u2014 never fake sliders.
  Widget _proPanel() {
    return _glassCard(Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          const Text('PRO',
              style: TextStyle(
                  color: Colors.amber,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 2)),
          const SizedBox(width: 8),
          const Text('Manual controls',
              style: TextStyle(color: Colors.white54, fontSize: 12.5)),
          const Spacer(),
          GestureDetector(
            onTap: () => setState(() => _proMode = false),
            child: const Icon(Icons.close, color: Colors.white60, size: 20),
          ),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          _valueTile(
              '${_exposure >= 0 ? '+' : ''}${_exposure.toStringAsFixed(1)}',
              'EV',
              active: _exposure != 0,
              onTap: () => _setExposure(0)),
          const SizedBox(width: 8),
          _valueTile(_focusLocked ? 'Locked' : 'Auto', 'Focus',
              active: _focusLocked,
              auto: !_focusLocked,
              onTap: () => _setFocusLock(!_focusLocked)),
          const SizedBox(width: 8),
          _valueTile(_zoomLabel, 'Zoom'),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          _valueTile('Auto', 'ISO', auto: true),
          const SizedBox(width: 8),
          _valueTile('Auto', 'WB', auto: true),
          const SizedBox(width: 8),
          _valueTile('Auto', 'Shutter', auto: true),
        ]),
        if (_maxExposure > _minExposure) ...[
          _sectionLabel('Exposure (EV)', Icons.exposure),
          _exposureSlider(),
        ],
        const SizedBox(height: 10),
        const Text(
          'Tap the preview to focus; tap Focus to lock focus & exposure. '
          'ISO, white balance and shutter are device-controlled (Auto) \u2014 '
          'this camera API cannot set them, so they are not faked here.',
          style: TextStyle(color: Colors.white54, fontSize: 11.5, height: 1.4),
        ),
      ],
    ));
  }

  Widget _modeBar() {
    Widget mode(String label, bool video) {
      final active = _videoMode == video;
      return GestureDetector(
        onTap: _recording ? null : () => _switchMode(video),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
          decoration: BoxDecoration(
            color: active ? Colors.white24 : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(label,
              style: TextStyle(
                  color: active ? Colors.amber : Colors.white60,
                  fontWeight: active ? FontWeight.bold : FontWeight.normal,
                  fontSize: 13,
                  letterSpacing: 1.4)),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 2, left: 8, right: 8),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          GestureDetector(
            onTap: () => setState(() {
              _proMode = !_proMode;
              if (_proMode) _quickOpen = false;
            }),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: _proMode ? Colors.amber : Colors.white24,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text('PRO',
                  style: TextStyle(
                      color: _proMode ? Colors.black : Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      letterSpacing: 1.4)),
            ),
          ),
          const SizedBox(width: 14),
          mode('VIDEO', true),
          const SizedBox(width: 6),
          mode('PHOTO', false),
        ]),
      ),
    );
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
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
          icon: Icon(icon, color: Colors.white),
          onPressed: () async {
            _flash = _flash == FlashMode.off
                ? FlashMode.auto
                : _flash == FlashMode.auto
                    ? FlashMode.always
                    : FlashMode.off;
            try {
              if (_recording) {
                _torch = _flash != FlashMode.off;
                await _ctrl
                    ?.setFlashMode(_torch ? FlashMode.torch : FlashMode.off);
              } else {
                await _ctrl?.setFlashMode(_flash);
              }
            } catch (_) {}
            if (mounted) setState(() {});
          }),
      TextButton(
          style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(42, 42),
              visualDensity: VisualDensity.compact),
          onPressed: () {
            settings.timer = settings.timer == 0
                ? 3
                : settings.timer == 3
                    ? 10
                    : 0;
            settings.save();
            setState(() {});
          },
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.timer_outlined,
                size: 20,
                color: settings.timer == 0 ? Colors.white : Colors.amber),
            if (settings.timer > 0)
              Text(' ${settings.timer}s',
                  style: const TextStyle(color: Colors.amber)),
          ])),
      IconButton(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
          icon: Icon(Icons.grid_on,
              color: settings.grid ? Colors.amber : Colors.white),
          onPressed: () {
            settings.grid = !settings.grid;
            settings.save();
            setState(() {});
          }),
      IconButton(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
          icon:
              Icon(Icons.tune, color: _quickOpen ? Colors.amber : Colors.white),
          onPressed: () => setState(() {
                _quickOpen = !_quickOpen;
                if (_quickOpen) _proMode = false;
              })),
      IconButton(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
          icon: const Icon(Icons.settings, color: Colors.white),
          onPressed: () async {
            await Navigator.push(context,
                MaterialPageRoute(builder: (_) => const SettingsScreen()));
            if (!mounted) return;
            if (settings.intervalSec == 0) _stopInterval();
            await _syncVolumeMode();
            await _posSub?.cancel();
            _posSub = null;
            _initLocation();
            if (!_recording && !_recBusy) _start();
            if (mounted) setState(() {});
          }),
    ]);
  }

  /// Single clean live-info chip: at most 3 lines, never garbled/overlapping.
  Widget _liveInfo() {
    Widget chip(Widget child, {Color? bg}) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: bg ?? const Color(0xA6121216),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: .12)),
            ),
            child: child,
          ),
        ),
      );
    }

    if (_loc != _Loc.ok) {
      String msg = 'Checking location\u2026', label = '';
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
      return chip(
        Row(children: [
          const Icon(Icons.location_off, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Expanded(
              child: Text(msg,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13))),
          if (act != null)
            TextButton(
                onPressed: act,
                style: TextButton.styleFrom(
                    foregroundColor: Colors.amber,
                    visualDensity: VisualDensity.compact),
                child: Text(label)),
        ]),
        bg: const Color(0xB35A1414),
      );
    }
    final p = _pos;
    if (p == null) {
      return chip(const Row(children: [
        SizedBox(
            width: 14,
            height: 14,
            child:
                CircularProgressIndicator(strokeWidth: 2, color: Colors.amber)),
        SizedBox(width: 10),
        Text('Getting GPS fix\u2026',
            style: TextStyle(color: Colors.white, fontSize: 13)),
      ]));
    }
    final w = _wx;
    final lines = <String>[
      if (_displayAddress.isNotEmpty) _displayAddress,
      fmtCoord(p.latitude, p.longitude, settings.coordFormat),
      [
        '${compassName(_heading)} ${((_heading + 360) % 360).round()}\u00b0',
        '\u00b1${p.accuracy.round()} m',
        'Alt ${(_elevation ?? p.altitude).round()} m',
        if (w != null) '${w.$1.toStringAsFixed(1)}\u00b0C',
      ].join('  \u2022  '),
    ];
    return chip(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(
        padding: EdgeInsets.only(top: 1),
        child: Icon(Icons.location_on, color: Colors.amber, size: 17),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(lines.join('\n'),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white, fontSize: 12.5, height: 1.35)),
      ),
    ]));
  }

  void _openThumb() => _openInAppGallery();

  void _openInAppGallery() {
    Navigator.push(
            context, MaterialPageRoute(builder: (_) => const GalleryScreen()))
        .then((_) => _loadThumb());
  }

  /// Stock-camera shutter: white outer ring, inner circle that morphs
  /// (photo = white disc, video = red disc, recording = red rounded square)
  /// and scales down while pressed.
  Widget _shutterButton() {
    final innerSize = _recording ? 30.0 : 58.0;
    return GestureDetector(
      onTapDown: (_) => setState(() => _shutterDown = true),
      onTapUp: (_) => setState(() => _shutterDown = false),
      onTapCancel: () => setState(() => _shutterDown = false),
      onTap: _shoot,
      child: AnimatedScale(
        scale: _shutterDown ? 0.88 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 4),
            boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 8)],
          ),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeInOut,
              width: innerSize,
              height: innerSize,
              decoration: BoxDecoration(
                color: _videoMode ? Colors.red : Colors.white,
                borderRadius:
                    BorderRadius.circular(_recording ? 9 : innerSize / 2),
              ),
              child: _capturing && !_videoMode
                  ? const Padding(
                      padding: EdgeInsets.all(16),
                      child: CircularProgressIndicator(
                          strokeWidth: 3, color: Colors.black54))
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottomBar() => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          GestureDetector(
            onTap: _openThumb,
            onLongPress: _openInAppGallery,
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
                    : _lastThumb!.toLowerCase().endsWith('.mp4')
                        ? Container(
                            color: Colors.black87,
                            child: const Icon(Icons.play_circle_fill,
                                color: Colors.white, size: 28))
                        : Image.file(File(_lastThumb!),
                            key: ValueKey(_lastThumb),
                            fit: BoxFit.cover,
                            cacheWidth: 120),
              ),
            ),
          ),
          _shutterButton(),
          IconButton(
              iconSize: 32,
              icon: const Icon(Icons.cameraswitch, color: Colors.white),
              onPressed: _recording
                  ? null
                  : () {
                      if (_cams.length > 1) {
                        _idx = _onFront
                            ? _mainBackIdx
                            : _frontIdx >= 0
                                ? _frontIdx
                                : (_idx + 1) % _cams.length;
                        _start(resetZoom: true);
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

/// Arc of focal-length ticks for the zoom dial (log scale, stock style).
class _ZoomDialPainter extends CustomPainter {
  final double zoom, minZoom, maxZoom;
  final List<double> stops;
  const _ZoomDialPainter(
      {required this.zoom,
      required this.minZoom,
      required this.maxZoom,
      required this.stops});

  double _t(double z) {
    final lo = log(minZoom), hi = log(max(maxZoom, minZoom * 1.01));
    return ((log(z.clamp(minZoom, maxZoom)) - lo) / (hi - lo))
        .clamp(0.0, 1.0)
        .toDouble();
  }

  @override
  void paint(Canvas c, Size size) {
    final center = Offset(size.width / 2, size.height + 90);
    const radius = 150.0;
    Offset at(double t, double r) {
      final a = pi * (0.75 - 0.5 * t); // 135 deg -> 90 -> 45 across the top
      return center + Offset(cos(a) * r, -sin(a) * r);
    }

    final tick = Paint()
      ..color = Colors.white54
      ..strokeWidth = 2;
    for (var i = 0; i <= 40; i++) {
      final t = i / 40;
      final len = i % 10 == 0 ? 14.0 : 8.0;
      c.drawLine(at(t, radius), at(t, radius + len), tick);
    }
    final stopPaint = Paint()..color = Colors.white;
    for (final z in stops) {
      c.drawCircle(at(_t(z), radius + 20), 3, stopPaint);
    }
    final cur = at(_t(zoom), radius + 7);
    c.drawCircle(cur, 7, Paint()..color = Colors.amber);
    c.drawCircle(
        cur,
        7,
        Paint()
          ..color = Colors.black54
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_ZoomDialPainter old) =>
      old.zoom != zoom ||
      old.minZoom != minZoom ||
      old.maxZoom != maxZoom ||
      old.stops.length != stops.length;
}
