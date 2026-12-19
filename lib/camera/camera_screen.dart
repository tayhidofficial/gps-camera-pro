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
import 'package:intl/intl.dart' hide TextDirection;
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
import 'live_stamp_preview.dart';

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
  // Controller lifecycle: starts are serialized through [_startChain]
  // (see _start), and these track what the live controller was built
  // with so mode/settings changes can keep the texture alive instead
  // of reinitializing (the main source of preview blink).
  bool _starting = false, _camError = false, _ctrlAudio = false;
  int _ctrlQuality = -1, _ctrlIdx = -1;
  Future<void> _startChain = Future.value();
  // Fine-grained notifiers so zoom/exposure/heading/clock/GPS updates
  // repaint only their own overlay, never the whole screen/preview.
  final _zoomN = ValueNotifier<double>(1);
  final _exposureN = ValueNotifier<double>(0);
  final _headingN = ValueNotifier<double>(0);
  final _stampN = ValueNotifier<int>(0);
  final _posN = ValueNotifier<Position?>(null);
  final _recSecN = ValueNotifier<int>(0);
  DateTime? _headingAt;
  // Bottom zoom-arc geometry (global), for mapping slides that
  // start on the zoom chips and move onto the arc.
  Offset _arcCenter = Offset.zero;
  double _arcRadius = 1;
  Size _vpSize = Size.zero;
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
  Offset? _focusReticle; // in viewport coordinates
  Timer? _reticleTimer, _dialHideTimer, _clockTimer;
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
    // Stamp editor / settings changes repaint the live stamp preview.
    settings.addListener(_onSettingsChanged);
    // Keep the stamp clock (and date) live, once a second, in PHOTO
    // and VIDEO alike. Only the stamp overlay listens, so this never
    // rebuilds (or blinks) the preview.
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _bumpStamp();
    });
    // Seed from the last known position so the camera opens GPS-ready
    // (instant shutter + live chip) while a fresh fix streams in.
    try {
      final cached = LocationService.cachedPosition;
      if (cached != null) {
        _pos = cached;
        _posN.value = cached;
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
      _setEffectiveZoom(_effectiveZoom + (up ? 0.25 : -0.25));
    }
  }

  void _bumpStamp() => _stampN.value++;
  void _syncZoom() => _zoomN.value = _effectiveZoom;

  Future<void> _init() async {
    _compSub = FlutterCompass.events?.listen((e) {
      final h = e.heading;
      if (h == null || !mounted) return;
      _heading = h;
      // Throttle stamp repaints to ~5/s; the preview is untouched.
      final now = DateTime.now();
      if (_headingAt == null ||
          now.difference(_headingAt!).inMilliseconds >= 200) {
        _headingAt = now;
        _headingN.value = h;
      }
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
      if (_cams.isEmpty) {
        if (mounted) setState(() => _camError = true);
        _msg('No camera was found on this device.');
        return;
      }
      await _start();
    } catch (e) {
      if (mounted) setState(() => _camError = true);
      _msg('Camera could not start. Close other camera apps and tap Retry.');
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

  /// Desired preset. Video is capped at veryHigh: ResolutionPreset.max
  /// can exceed the encoder size on some devices (Realme included)
  /// and initialize()/recording then throws IllegalArgumentException.
  ResolutionPreset _desiredPreset(bool video) {
    const q = [
      ResolutionPreset.high,
      ResolutionPreset.veryHigh,
      ResolutionPreset.max
    ];
    var preset = q[settings.quality.clamp(0, 2)];
    if (video && preset == ResolutionPreset.max) {
      preset = ResolutionPreset.veryHigh;
    }
    return preset;
  }

  /// Queue a controller (re)start. Starts are SERIALIZED: mode switch,
  /// lens switch, settings return and lifecycle resume can all ask at
  /// once (e.g. the microphone permission dialog pauses/resumes the
  /// app while _switchMode is mid-flight, so a photo start and a
  /// video start used to initialize the same camera concurrently --
  /// one threw CameraException/IllegalArgumentException, the winner
  /// was disposed as "superseded", and the preview was left black
  /// with a spinner). Now they run one at a time and only the newest
  /// generation actually initializes.
  Future<void> _start({double? zoom, bool resetZoom = false}) {
    final gen = ++_startGen;
    final idx = _idx, video = _videoMode;
    final run = _startChain
        .then((_) => _startImpl(
            gen: gen, idx: idx, video: video, zoom: zoom, resetZoom: resetZoom))
        .catchError((Object e) {
      // Last-resort guard: a start must never die silently and leave
      // black + spinner (or an unhandled async error).
      if (mounted && gen == _startGen) {
        setState(() {
          _starting = false;
          _camError = _ctrl == null;
        });
        if (_ctrl == null) {
          _msg(
              'Camera could not start. Close other camera apps and tap Retry.');
        }
      }
    });
    _startChain = run;
    return run;
  }

  Future<void> _startImpl(
      {required int gen,
      required int idx,
      required bool video,
      double? zoom,
      bool resetZoom = false}) async {
    if (_cams.isEmpty || gen != _startGen) return; // superseded/cancelled
    if (mounted) {
      setState(() {
        _starting = true;
        _camError = false;
      });
    }
    final old = _ctrl;
    _ctrl = null;
    _ctrlAudio = false;
    _ctrlQuality = -1;
    _ctrlIdx = -1;
    try {
      await old?.dispose();
    } catch (_) {}
    if (gen != _startGen) return; // a newer start is queued behind us
    final safeIdx = idx.clamp(0, _cams.length - 1);
    _idx = safeIdx;
    final first = _desiredPreset(video);
    var c = await _tryInit(gen, safeIdx, video, first, zoom, resetZoom);
    if (c == null && gen == _startGen) {
      // Safe fallback preset, retried once.
      final fallback = first == ResolutionPreset.high
          ? ResolutionPreset.medium
          : ResolutionPreset.high;
      c = await _tryInit(gen, safeIdx, video, fallback, zoom, resetZoom);
    }
    if (gen != _startGen) {
      try {
        await c?.dispose();
      } catch (_) {}
      return;
    }
    if (c != null) {
      _ctrl = c;
      _syncZoom();
      if (mounted) {
        setState(() {
          _starting = false;
          _camError = false;
        });
      } else {
        _starting = false;
      }
      return;
    }
    // Both attempts failed. Never surface the raw exception; recover
    // the preview instead of leaving black + spinner.
    if (video && mounted) {
      setState(() => _videoMode = false);
      _msg('Video could not start on this device. Switched back to Photo.');
      final rec = await _tryInit(
          gen, safeIdx, false, ResolutionPreset.high, zoom, resetZoom);
      if (gen != _startGen) {
        try {
          await rec?.dispose();
        } catch (_) {}
        return;
      }
      if (rec != null) {
        _ctrl = rec;
        _syncZoom();
        if (mounted) {
          setState(() {
            _starting = false;
            _camError = false;
          });
        }
        return;
      }
    } else {
      _msg('Camera could not start. Close other camera apps and tap Retry.');
    }
    if (mounted) {
      setState(() {
        _starting = false;
        _camError = true;
      });
    }
  }

  /// One initialize attempt; returns null (after disposing) on any
  /// failure or if superseded, so the caller can fall back/recover.
  Future<CameraController?> _tryInit(int gen, int idx, bool video,
      ResolutionPreset preset, double? zoom, bool resetZoom) async {
    CameraController? c;
    try {
      c = CameraController(_cams[idx], preset, enableAudio: video);
      final cc = c;
      await cc.initialize();
      if (!mounted || gen != _startGen) {
        await cc.dispose();
        return null;
      }
      try {
        _minExposure = await cc.getMinExposureOffset();
        _maxExposure = await cc.getMaxExposureOffset();
        if (_maxExposure >= _minExposure) {
          _exposure = _exposure.clamp(_minExposure, _maxExposure).toDouble();
          _exposureN.value = _exposure;
          if (_exposure != 0) await cc.setExposureOffset(_exposure);
        }
      } catch (_) {}
      try {
        _minZoom = await cc.getMinZoomLevel();
        _maxZoom = await cc.getMaxZoomLevel(); // full device zoom, no cap
        if (_maxZoom < _minZoom) _maxZoom = _minZoom;
        final want = resetZoom ? _minZoom : (zoom ?? _zoom);
        _zoom = want.clamp(_minZoom, _maxZoom).toDouble();
        if (_zoom != _minZoom) await cc.setZoomLevel(_zoom);
      } catch (_) {}
      try {
        // In video preview the flash is OFF (torch only while actually
        // recording): FlashMode.auto/always are photo modes and throw
        // on some devices when set on a video controller. Front
        // cameras without flash likewise must not kill the preview.
        await cc.setFlashMode(video ? FlashMode.off : _flash);
      } catch (_) {}
      if (_focusLocked) {
        try {
          await cc.setFocusMode(FocusMode.locked);
          await cc.setExposureMode(ExposureMode.locked);
        } catch (_) {}
      }
      if (!mounted || gen != _startGen) {
        await cc.dispose();
        return null;
      }
      _ctrlAudio = video;
      _ctrlQuality = settings.quality.clamp(0, 2);
      _ctrlIdx = idx;
      return cc;
    } catch (e) {
      try {
        await c?.dispose();
      } catch (_) {}
      return null;
    }
  }

  void _setZoom(double z) {
    if (!mounted || _maxZoom < _minZoom) return;
    final v = z.clamp(_minZoom, _maxZoom).toDouble();
    _zoom = v;
    _syncZoom(); // only the zoom chips/arc repaint
    _ctrl?.setZoomLevel(v).catchError((_) {});
  }

  void _onSettingsChanged() {
    _bumpStamp();
    if (mounted) setState(() {});
  }

  bool get _panelOpen => _quickOpen || _proMode;

  /// Zoom as the user sees it: the ultrawide lens is 0.6x.
  double get _effectiveZoom => _onUltra ? 0.6 : _zoom;
  double get _dialMinZoom => (_ultraIdx >= 0 && !_onFront) ? 0.6 : _minZoom;
  double get _dialMaxZoom => max(_maxZoom, _dialMinZoom * 1.01);

  /// Set zoom on the effective (0.6x..max) scale, switching between the
  /// ultrawide and main lens when crossing ~0.85x.
  void _setEffectiveZoom(double z) {
    if (_recording) return;
    final v = z.clamp(_dialMinZoom, _dialMaxZoom).toDouble();
    if (_ultraIdx >= 0 && !_onFront) {
      if (!_onUltra && v < 0.85) {
        _idx = _ultraIdx;
        _syncZoom();
        _start(resetZoom: true);
        return;
      }
      if (_onUltra && v >= 0.9) {
        _idx = _mainBackIdx;
        _syncZoom();
        _start(zoom: max(v, 1.0));
        return;
      }
      if (_onUltra) return; // ultrawide is fixed-focus wide
    }
    _setZoom(v);
  }

  void _showDial() {
    _dialHideTimer?.cancel();
    if (!_dialActive && mounted) setState(() => _dialActive = true);
  }

  /// The arc disappears back to the chips shortly after the finger
  /// is released (long enough to read the final value, short enough
  /// that it never sits over the controls).
  void _scheduleDialHide() {
    _dialHideTimer?.cancel();
    _dialHideTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted && _dialActive) setState(() => _dialActive = false);
    });
  }

  /// Hide the arc at once. Pinch zoom never shows it (stock rule:
  /// two fingers only move the small readout chip), so a pinch that
  /// starts while the arc is still fading out dismisses it.
  void _hideDialNow() {
    _dialHideTimer?.cancel();
    if (_dialActive && mounted) setState(() => _dialActive = false);
  }

  void _setExposure(double v) {
    if (!mounted || _maxExposure < _minExposure) return;
    final val = v.clamp(_minExposure, _maxExposure).toDouble();
    _exposure = val;
    _exposureN.value = val; // only the exposure sliders repaint
    _ctrl?.setExposureOffset(val).catchError((_) {});
  }

  Future<void> _setFocusLock(bool lock) async {
    if (!mounted) return;
    if (lock) {
      _reticleTimer?.cancel(); // ring + slider stay while locked
    }
    setState(() {
      _focusLocked = lock;
      if (lock) {
        // Locked from the PRO panel: ring/slider at frame center.
        _focusReticle ??= Offset(_vpSize.width / 2, _vpSize.height / 2);
      } else {
        _focusReticle = null; // hides ring + brightness slider
      }
    });
    try {
      await _ctrl?.setFocusMode(lock ? FocusMode.locked : FocusMode.auto);
      await _ctrl
          ?.setExposureMode(lock ? ExposureMode.locked : ExposureMode.auto);
    } catch (_) {
      if (mounted) setState(() => _focusLocked = !lock); // revert on failure
    }
  }

  String get _zoomLabel {
    final z = _effectiveZoom;
    final t = z.toStringAsFixed(1);
    return '${t.endsWith('.0') ? t.substring(0, t.length - 2) : t}x';
  }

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
      _syncZoom();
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
    _ctrlAudio = false;
    _ctrlQuality = -1;
    _ctrlIdx = -1;
    _starting = false;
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
    _posN.value = p;
    LocationService.rememberPosition(p);
    _refresh(p);
    _prefetchTile(p);
    _bumpStamp(); // stamp + GPS chip repaint; preview untouched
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
        _bumpStamp();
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
          _bumpStamp();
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
        _bumpStamp();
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
          _bumpStamp();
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
      _msg('Could not take photo. Please try again.');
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
      _msg('Photo processing failed. Please try again.');
    } finally {
      if (mounted) setState(() => _processing = max(0, _processing - 1));
    }
  }

  // ---------- video ----------
  Future<void> _switchMode(bool video) async {
    if (_recording || _recBusy) return;
    // Tapping VIDEO/PHOTO always dismisses an open quick/PRO panel,
    // even when tapping the mode already active.
    if (_panelOpen && mounted) {
      setState(() {
        _quickOpen = false;
        _proMode = false;
      });
    }
    if (_videoMode == video) return;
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
    final c = _ctrl;
    if (c != null && c.value.isInitialized && (!video || _ctrlAudio)) {
      // Keep the same controller/texture: no reinit, no blink. (The
      // first VIDEO entry builds an audio controller; after that,
      // PHOTO<->VIDEO is instant. Photo on an audio controller is
      // fine.) Only the flash mode differs between modes.
      try {
        await c.setFlashMode(video ? FlashMode.off : _flash);
      } catch (_) {}
      return;
    }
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
          // iOS-only hint; never let it abort recording on Android.
          try {
            await c.prepareForVideoRecording();
          } catch (_) {}
          await c.startVideoRecording();
          // Torch AFTER recording starts (setting it beforehand throws
          // IllegalArgumentException on some devices), and a torch
          // failure must not fail the recording.
          if (_flash != FlashMode.off) {
            try {
              await c.setFlashMode(FlashMode.torch);
              _torch = true;
            } catch (_) {
              _torch = false;
            }
          }
          _captureFeedback(sound: false);
          _recSeconds = 0;
          _recSecN.value = 0;
          _recTimer?.cancel();
          _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
            _recSecN.value = ++_recSeconds; // HUD chip only
          });
          if (mounted) setState(() => _recording = true);
        } catch (e) {
          _recTimer?.cancel();
          if (_torch) {
            _torch = false;
            try {
              await c.setFlashMode(FlashMode.off);
            } catch (_) {}
          }
          _msg('Could not start recording. Please try again.');
        }
        return;
      }
      _recTimer?.cancel();
      try {
        final file = await c.stopVideoRecording();
        if (_torch) {
          _torch = false;
          try {
            await c.setFlashMode(FlashMode.off); // video preview: flash off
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
        _msg('Could not save video. Please try again.');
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

  void _dismissBanner(OverlayEntry entry) {
    _bannerTimer?.cancel();
    if (_banner == entry) {
      _banner = null;
      entry.remove();
    }
  }

  /// Errors/warnings as a banner at the TOP of the screen (overlay entry,
  /// auto-dismisses, replaces any banner already showing). Swipe up,
  /// tap the close icon, or wait -- all dismiss it.
  void _msg(String m) {
    if (!mounted) return;
    _bannerTimer?.cancel();
    _banner?.remove();
    _banner = null;
    final top = MediaQuery.paddingOf(context).top;
    late final OverlayEntry entry;
    entry = OverlayEntry(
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
            child: Dismissible(
              key: ValueKey(entry),
              direction: DismissDirection.horizontal,
              onDismissed: (_) => _dismissBanner(entry),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 11),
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
                      const SizedBox(width: 6),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _dismissBanner(entry),
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(Icons.close,
                              color: Colors.white70, size: 18),
                        ),
                      ),
                    ]),
                  ),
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
    _bannerTimer =
        Timer(const Duration(milliseconds: 3600), () => _dismissBanner(entry));
  }

  /// [o] is already normalized (0..1) in preview coordinates.
  Future<void> _focus(Offset o) async {
    try {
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
    _reticleTimer?.cancel();
    _dialHideTimer?.cancel();
    _clockTimer?.cancel();
    settings.removeListener(_onSettingsChanged);
    _banner?.remove();
    _banner = null;
    _zoomN.dispose();
    _exposureN.dispose();
    _headingN.dispose();
    _stampN.dispose();
    _posN.dispose();
    _recSecN.dispose();
    _ctrl?.dispose();
    super.dispose();
  }

  // ---------- UI ----------
  // Stock-camera layout: an aspect-ratio viewport (black bars outside
  // it) with every control overlaid above/outside. Z-order, back to
  // front: viewport (preview in a RepaintBoundary, grid, live stamp,
  // GPS banner) -> scrims -> HUD chips -> countdown -> quick/PRO
  // panels -> top bar -> bottom controls (zoom chips, modes, shutter)
  // -> bottom zoom arc. Panels sit UNDER the top/bottom bars, so
  // VIDEO/PHOTO/PRO and the quick toggle stay tappable while a panel
  // is open (tapping a mode dismisses the panel and switches). The
  // stamp preview fades out while a panel is open. Panels and the
  // arc stay mounted and only fade/slide, so opening them never
  // rebuilds or blinks the preview texture.
  @override
  Widget build(BuildContext context) {
    final c = _ctrl;
    final ready = !_camDenied && c != null && c.value.isInitialized;
    final size = MediaQuery.sizeOf(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final viewport = _viewportRect(size);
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
          Center(
            child: _camError && !_starting
                ? Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.no_photography,
                        color: Colors.white70, size: 56),
                    const SizedBox(height: 12),
                    const Text('Camera could not start',
                        style: TextStyle(color: Colors.white)),
                    const SizedBox(height: 12),
                    FilledButton(
                        onPressed: () {
                          setState(() => _camError = false);
                          _initCamera();
                        },
                        child: const Text('Retry')),
                  ])
                : const CircularProgressIndicator(),
          )
        else ...[
          _viewport(c, viewport),
          // Scrims keep the top/bottom controls readable over bright
          // scenes (and over the Full-screen viewport).
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topPad + 104,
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
            height: 216,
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
            top: topPad + 54,
            left: 12,
            right: 12,
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              ValueListenableBuilder<Position?>(
                valueListenable: _posN,
                builder: (context, pos, child) => _accuracyChip(),
              ),
              if (_recording)
                ValueListenableBuilder<int>(
                  valueListenable: _recSecN,
                  builder: (context, secs, child) => _hudChip(
                    color: Colors.red.shade900,
                    icon: Icons.fiber_manual_record,
                    label:
                        '${(secs ~/ 60).toString().padLeft(2, '0')}:${(secs % 60).toString().padLeft(2, '0')}',
                  ),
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
          // Quick / PRO panels: mounted always, fade/slide only,
          // UNDER the bars below so modes stay tappable over them.
          _panelLayer(size, topPad, _quickPanel(), _quickOpen),
          _panelLayer(
              size,
              topPad,
              AnimatedBuilder(
                animation: Listenable.merge([_zoomN, _exposureN]),
                builder: (context, child) => _proPanel(),
              ),
              _proMode),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(bottom: false, child: _topBar()),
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
          // Bottom-center semicircular zoom arc. Always mounted at
          // a fixed rect (no layout shift); it fades/slides in ONLY
          // while sliding on the zoom chips -- pinch and chip taps
          // never show it.
          _zoomDial(size, bottomPad),
        ],
      ]),
    );
  }

  /// One quick/PRO panel layer: fixed position, fade/slide in/out,
  /// pointer- and semantics-inert while closed.
  Widget _panelLayer(Size size, double topPad, Widget panel, bool open) {
    return Positioned(
      top: topPad + 96,
      left: 12,
      right: 12,
      child: IgnorePointer(
        ignoring: !open,
        child: ExcludeSemantics(
          excluding: !open,
          child: AnimatedSlide(
            offset: open ? Offset.zero : const Offset(0, -0.05),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            child: AnimatedOpacity(
              opacity: open ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: size.height * 0.56),
                child: SingleChildScrollView(child: panel),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The framing rectangle for the chosen aspect ratio, centered on
  /// screen with black bars outside it. Ratios match the capture crop
  /// in StampService exactly (portrait: 1:1, 3:4, 9:16, Full; wide
  /// forms when the screen itself is landscape), so the viewport shows
  /// precisely what the stamped photo will contain.
  Rect _viewportRect(Size screen) {
    if (settings.aspectRatio == 3) return Offset.zero & screen;
    var ratio = switch (settings.aspectRatio) {
      0 => 1.0,
      1 => 3 / 4,
      _ => 9 / 16,
    };
    if (screen.width > screen.height) ratio = 1 / ratio;
    var w = screen.width;
    var h = w / ratio;
    if (h > screen.height) {
      h = screen.height;
      w = h * ratio;
    }
    return Rect.fromCenter(
        center: Offset(screen.width / 2, screen.height / 2),
        width: w,
        height: h);
  }

  /// Preview + grid + live stamp + GPS banner, clipped to [rect].
  /// The preview COVERS the rect (center-cropped, never stretched);
  /// tap-focus and pinch are mapped inside the rect, accounting for
  /// the cover crop so the focus point lands where the finger is.
  Widget _viewport(CameraController c, Rect rect) {
    _vpSize = rect.size;
    final pa = 1 / c.value.aspectRatio; // portrait preview w/h
    final double pw, ph;
    if (rect.width / rect.height > pa) {
      pw = rect.width;
      ph = rect.width / pa;
    } else {
      ph = rect.height;
      pw = rect.height * pa;
    }
    // Map rect coords -> preview coords through the cover crop
    // (preview is centered, may overflow; front preview is mirrored).
    Offset norm(Offset p) {
      var fx = (p.dx + (pw - rect.width) / 2) / pw;
      final fy = (p.dy + (ph - rect.height) / 2) / ph;
      if (_onFront) fx = 1 - fx;
      return Offset(fx.clamp(0.0, 1.0), fy.clamp(0.0, 1.0));
    }

    return Positioned.fromRect(
      rect: rect,
      child: ClipRect(
        child: Stack(fit: StackFit.expand, children: [
          // RepaintBoundary + stable key: overlay rebuilds (panels,
          // focus ring, stamp, chips) never repaint or recreate the
          // preview texture, so there is no blink.
          Center(
            child: SizedBox(
              width: pw,
              height: ph,
              child: RepaintBoundary(
                child: CameraPreview(c, key: ValueKey<CameraController>(c)),
              ),
            ),
          ),
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (t) {
                _tapPos = t.localPosition;
              },
              onTap: () {
                final p = _tapPos;
                if (p == null) return;
                if (settings.tapAction == 1 && !_focusLocked) {
                  _shoot();
                  return;
                }
                // Tap focus only: no overlay flash, no preview rebuild.
                // While AE/AF-locked, tapping elsewhere unlocks (and
                // focuses there, hiding the brightness slider).
                if (_focusLocked) _setFocusLock(false);
                _focus(norm(p));
                _showReticle(p);
              },
              onLongPressStart: (d) {
                // Long-press: AE/AF lock at this point, with the lock
                // ring + vertical brightness slider beside it.
                final p = d.localPosition;
                _focus(norm(p));
                _showReticle(p, persistent: true);
                _setFocusLock(true);
                if (settings.haptic) HapticFeedback.selectionClick();
              },
              onScaleStart: (_) {
                _baseZoom = _effectiveZoom;
              },
              onScaleUpdate: (d) {
                if (d.pointerCount >= 2) {
                  // Pinch zoom: NO arc dial, ever. Only the small
                  // zoom readout chip in the chip row updates.
                  _hideDialNow();
                  _setEffectiveZoom(_baseZoom * d.scale);
                }
              },
              child: const SizedBox.expand(),
            ),
          ),
          if (settings.grid)
            Positioned.fill(
                child: IgnorePointer(
                    child: RepaintBoundary(
                        child: CustomPaint(painter: _GridPainter())))),
          // Live stamp preview in PHOTO and VIDEO (and while
          // recording; it is IgnorePointer so recording controls stay
          // fully usable). Rebuilds only on stamp/heading/GPS ticks.
          Positioned.fill(
            child: AnimatedBuilder(
              animation: Listenable.merge([_stampN, _headingN, _posN]),
              builder: (context, child) {
                final stampData = _pos == null ? null : _liveStampData();
                return Stack(fit: StackFit.expand, children: [
                  if (stampData != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: _panelOpen ? 0 : 1,
                          duration: const Duration(milliseconds: 180),
                          child: RepaintBoundary(
                            child: LiveStampPreview(
                              data: stampData,
                              settings: settings,
                              viewport: rect.size,
                              topInset: _stampTopInset(rect),
                              bottomInset: _stampBottomInset(rect),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_loc != _Loc.ok || _pos == null) _gpsBanner(rect),
                ]);
              },
            ),
          ),
          if (_focusReticle != null) _focusRing(),
          if (_focusLocked &&
              _focusReticle != null &&
              _maxExposure > _minExposure)
            _focusExposureSlider(rect),
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _shutterFlash ? 0.85 : 0,
                duration: const Duration(milliseconds: 90),
                child: const ColoredBox(color: Colors.white),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  /// Focus ring; while AE/AF-locked it gains a lock badge + label
  /// and stays until the user taps elsewhere.
  Widget _focusRing() {
    final p = _focusReticle!;
    return Positioned(
      left: p.dx - 34,
      top: p.dy - 34,
      child: IgnorePointer(
        child: Stack(clipBehavior: Clip.none, children: [
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.amber, width: 1.6),
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          if (_focusLocked) ...[
            Positioned(
              right: -9,
              top: -9,
              child: Container(
                width: 20,
                height: 20,
                decoration: const BoxDecoration(
                    color: Colors.amber, shape: BoxShape.circle),
                child: const Icon(Icons.lock, color: Colors.black, size: 12),
              ),
            ),
            const Positioned(
              left: -24,
              right: -24,
              bottom: -22,
              child: Text('AE/AF LOCK',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: Colors.amber,
                      fontSize: 9,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                      shadows: [Shadow(color: Colors.black87, blurRadius: 4)])),
            ),
          ],
        ]),
      ),
    );
  }

  /// Stock-style vertical brightness (exposure offset) slider beside
  /// the locked focus ring, wired to the real exposure offset.
  Widget _focusExposureSlider(Rect rect) {
    final p = _focusReticle!;
    const w = 44.0, trackH = 112.0, totalH = 168.0;
    final left = p.dx > rect.width - 118
        ? (p.dx - 34 - w - 10).clamp(6.0, rect.width - w - 6)
        : (p.dx + 44).clamp(6.0, rect.width - w - 6);
    final top =
        (p.dy - totalH / 2).clamp(6.0, max(6.0, rect.height - totalH - 6));
    return Positioned(
      left: left.toDouble(),
      top: top.toDouble(),
      width: w,
      height: totalH,
      child: ValueListenableBuilder<double>(
        valueListenable: _exposureN,
        builder: (context, ev, child) {
          final range = _maxExposure - _minExposure;
          final frac = range <= 0
              ? 0.5
              : ((ev - _minExposure) / range).clamp(0.0, 1.0).toDouble();
          return Container(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .38),
              borderRadius: BorderRadius.circular(26),
            ),
            child: Column(children: [
              const SizedBox(height: 7),
              const Icon(Icons.brightness_high, color: Colors.amber, size: 17),
              SizedBox(
                height: trackH,
                width: w,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _setExposure(_minExposure +
                      (1 - (d.localPosition.dy / trackH).clamp(0.0, 1.0)) *
                          range),
                  onVerticalDragUpdate: (d) =>
                      _setExposure(_exposure - d.delta.dy * range / trackH),
                  child: Stack(children: [
                    Center(
                      child: Container(
                        width: 4,
                        height: trackH,
                        decoration: BoxDecoration(
                          color: Colors.white38,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Positioned(
                      left: w / 2 - 10,
                      top: (1 - frac) * (trackH - 20),
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: Colors.amber,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.black54, width: 1.5),
                        ),
                        child: const Icon(Icons.brightness_medium,
                            color: Colors.black, size: 12),
                      ),
                    ),
                  ]),
                ),
              ),
              const Icon(Icons.brightness_low, color: Colors.white70, size: 15),
              Text('${ev >= 0 ? '+' : ''}${ev.toStringAsFixed(1)}',
                  style: const TextStyle(
                      color: Colors.amber,
                      fontSize: 10,
                      fontWeight: FontWeight.bold)),
            ]),
          );
        },
      ),
    );
  }

  /// How far the viewport extends under the top bar/HUD and under
  /// the bottom controls; the stamp preview is lifted by this much
  /// so it is never hidden behind them (0 = exact rendered position).
  double _stampTopInset(Rect rect) {
    final controlsBottom = MediaQuery.paddingOf(context).top + 92;
    return max(0.0, controlsBottom - rect.top);
  }

  double _stampBottomInset(Rect rect) {
    final mq = MediaQuery.of(context);
    final controlsTop = mq.size.height - 196 - mq.padding.bottom;
    return max(0.0, rect.bottom - controlsTop);
  }

  void _showReticle(Offset p, {bool persistent = false}) {
    setState(() => _focusReticle = p);
    _reticleTimer?.cancel();
    if (!persistent) {
      _reticleTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted && !_focusLocked) {
          setState(() => _focusReticle = null);
        }
      });
    }
  }

  /// Real current data for the live stamp preview, built exactly the
  /// way a capture snapshot is (same address/weather/elevation/AQI).
  StampData _liveStampData() {
    final p = _pos!;
    return LocationService.build(p,
        heading: _heading,
        mag: _mag,
        address: _displayAddress,
        wx: _wx,
        author: settings.author,
        note: settings.note,
        country: _country,
        countryCode: _countryCode,
        elevation: _elevation ??
            LocationService.cachedElevation(p.latitude, p.longitude),
        aqi: _aqi,
        capturedAt: DateTime.now());
  }

  /// Small GPS-off / no-fix banner pinned inside the viewport, on the
  /// end opposite the stamp so it never covers stamp data.
  Widget _gpsBanner(Rect rect) {
    String msg = 'Checking location\u2026', label = '';
    VoidCallback? act;
    var spinner = true;
    if (_loc == _Loc.serviceOff) {
      msg = 'GPS is turned off';
      label = 'Turn on';
      act = Geolocator.openLocationSettings;
      spinner = false;
    } else if (_loc == _Loc.deniedForever) {
      msg = 'Location permission is blocked';
      label = 'Open settings';
      act = Geolocator.openAppSettings;
      spinner = false;
    } else if (_loc == _Loc.denied) {
      msg = 'Location permission is needed for stamps';
      label = 'Allow';
      act = () => _initLocation(ask: true);
      spinner = false;
    } else if (_loc == _Loc.ok) {
      msg = 'Getting GPS fix\u2026';
    }
    final stampAtTop = settings.stampPosition >= 2;
    // Keep clear of the top bar/HUD and the bottom controls when the
    // viewport reaches the screen edges (Full / 9:16).
    final mq = MediaQuery.of(context);
    final topInset = max(10.0, mq.padding.top + 96 - rect.top);
    final bottomInset = max(10.0, 196 - (mq.size.height - rect.bottom));
    return Positioned(
      left: 12,
      right: 12,
      top: stampAtTop ? null : topInset,
      bottom: stampAtTop ? bottomInset : null,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xB35A1414),
              borderRadius: BorderRadius.circular(14),
              border:
                  Border.all(color: Colors.redAccent.withValues(alpha: .45)),
            ),
            child: Row(children: [
              if (spinner)
                const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.amber))
              else
                const Icon(Icons.location_off, color: Colors.white, size: 18),
              const SizedBox(width: 9),
              Expanded(
                  child: Text(msg,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white, fontSize: 13))),
              if (act != null)
                TextButton(
                    onPressed: act,
                    style: TextButton.styleFrom(
                        foregroundColor: Colors.amber,
                        visualDensity: VisualDensity.compact),
                    child: Text(label)),
            ]),
          ),
        ),
      ),
    );
  }

  /// One slide step on the zoom arc / chip row. Relative (delta)
  /// mapping only, so the zoom never jumps when the finger moves
  /// from the chips up onto the arc: below the band, horizontal
  /// slide distance zooms exponentially (right = in); on the band,
  /// the tangential part of the movement rotates the dial, which
  /// is the same sensitivity at the apex, so crossing onto the arc
  /// feels continuous.
  void _arcDragStep(Offset global, Offset delta) {
    _dialHideTimer?.cancel();
    final rel = global - _arcCenter;
    final dist = rel.distance;
    final double dLog;
    if (rel.dy <= 8 && dist >= 40 && dist <= _arcRadius + 40) {
      // On the band: angular movement around the arc center.
      final theta = atan2(rel.dx, -rel.dy);
      final tangential = delta.dx * cos(theta) + delta.dy * sin(theta);
      dLog = (tangential / dist) / _ZoomArcPainter.anglePerLog;
    } else {
      // On / below the chips: plain horizontal slide.
      dLog = delta.dx * 0.0095;
    }
    if (dLog != 0) _setEffectiveZoom(_effectiveZoom * exp(dLog));
  }

  /// Focal values labeled on the arc itself: the chip stops plus
  /// 20 when the device really reaches it.
  List<double> get _arcStops => [
        for (final st in _stops) st.$2,
        if (_dialMaxZoom >= 19.9) 20.0,
      ];

  /// Realme-stock zoom arc: a thin translucent semicircular band
  /// rising from bottom-center over the shutter area (preview
  /// visible through its transparent center), ticks + focal
  /// labels on the band rotating under the finger, the current
  /// zoom in yellow inside the apex,
  /// top-center, and a fixed focal row below it where the chips
  /// sit. It appears ONLY while sliding on the 1x/2x chips (or
  /// dragging the arc itself while it is still up) -- never on
  /// pinch, never on a chip tap, never on long-press. Always
  /// mounted at a fixed rect (no layout shift); fades/slides in
  /// and disappears back to the chips on release.
  Widget _zoomDial(Size screen, double bottomPad) {
    final width = min(screen.width - 20, 396.0);
    final radius = width / 2 - 4;
    final height = radius + _ZoomArcPainter.focalRowH;
    final left = (screen.width - width) / 2;
    // The fixed focal row sits where the zoom chips are; the arc
    // band rises above it over the preview / shutter area.
    final bottom = bottomPad + 124;
    _arcRadius = radius;
    _arcCenter = Offset(
        screen.width / 2, screen.height - bottom - _ZoomArcPainter.focalRowH);
    return Positioned(
      left: left,
      bottom: bottom,
      width: width,
      height: height,
      child: IgnorePointer(
        ignoring: !_dialActive,
        child: AnimatedSlide(
          offset: _dialActive ? Offset.zero : const Offset(0, 0.10),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          child: AnimatedOpacity(
            opacity: _dialActive ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: ValueListenableBuilder<double>(
              valueListenable: _zoomN,
              builder: (context, z, child) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                // Dragging the arc rotates it under the finger. No
                // tap-to-jump: position alone never sets the zoom,
                // so touching the arc cannot make it jump.
                onPanStart: (_) {
                  _dialHideTimer?.cancel();
                  _showDial();
                },
                onPanUpdate: (d) => _arcDragStep(d.globalPosition, d.delta),
                onPanEnd: (_) => _scheduleDialHide(),
                onPanCancel: _scheduleDialHide,
                child: CustomPaint(
                  size: Size(width, height),
                  painter: _ZoomArcPainter(
                    zoom: _effectiveZoom,
                    minZoom: _dialMinZoom,
                    maxZoom: _dialMaxZoom,
                    stops: _arcStops,
                    fixedStops: [for (final st in _stops) st.$2],
                    label: _zoomLabel,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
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

  /// Idle zoom pill (boss's stock reference): a translucent dark
  /// glass bar with the neighbouring focal stops in white at the
  /// ends and the CURRENT zoom in yellow inside a solid black
  /// circle overlapping the pill's centre. Pinch updates the
  /// circle live (no arc); tapping an end stop jumps to that
  /// lens, tapping the circle jumps to 1x, and sliding on the
  /// pill is the only way the arc band appears. On release the
  /// arc fades and the pill scales/fades back in.
  Widget _zoomBar() {
    return ValueListenableBuilder<double>(
      valueListenable: _zoomN,
      builder: (context, zoom, child) {
        final z = _effectiveZoom;
        // Neighbouring stops around the current zoom, stock-style:
        // at 1.3x the pill reads 0.6 | (1.3x) | 2.
        (String, double, int)? stopFor(double v) {
          for (final st in _stops) {
            if ((st.$2 - v).abs() < 0.01) return st;
          }
          return null;
        }

        final hasUltra = _ultraIdx >= 0 && !_onFront;
        final (double, double) ends = z < 2
            ? (hasUltra ? 0.6 : 1.0, _maxZoom >= 2 ? 2.0 : z)
            : z < 5
                ? (1.0, _maxZoom >= 5 ? 5.0 : 2.0)
                : (2.0, _maxZoom >= 10 ? 10.0 : 5.0);
        final left = stopFor(ends.$1);
        final right = stopFor(ends.$2);
        final label = _zoomLabel.replaceAll('x', '×');

        Widget endLabel((String, double, int)? stop, Alignment align) {
          if (stop == null) return const SizedBox(width: 56);
          final text = stop.$1.replaceAll('x', '');
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _goStop(stop),
            child: Container(
              width: 48,
              height: 44,
              alignment: align,
              child: Text(text,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w500)),
            ),
          );
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) {
            _dialHideTimer?.cancel();
            _showDial();
          },
          onHorizontalDragUpdate: (d) =>
              _arcDragStep(d.globalPosition, d.delta),
          onHorizontalDragEnd: (_) => _scheduleDialHide(),
          onHorizontalDragCancel: _scheduleDialHide,
          child: AnimatedOpacity(
            opacity: _dialActive ? 0 : 1,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            child: AnimatedScale(
              scale: _dialActive ? 0.96 : 1,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutBack,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Center(
                  child: SizedBox(
                    // Capsule hugs the stops: ends sit just past
                    // 0.6 / 2 (~15% / ~85%), like the stock pill.
                    width: min(202.0, MediaQuery.sizeOf(context).width - 48),
                    height: 68,
                    child: Stack(alignment: Alignment.center, children: [
                      // Glass pill bar.
                      ClipRRect(
                        borderRadius: BorderRadius.circular(26),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                          child: Container(
                            width: min(
                                202.0, MediaQuery.sizeOf(context).width - 48),
                            height: 52,
                            // 6 + half the 48-wide tap box puts the
                            // label centre ~30px from each end, so
                            // the capsule ends just past the labels.
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: .12),
                              borderRadius: BorderRadius.circular(22),
                            ),
                            child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  endLabel(left, Alignment.center),
                                  endLabel(right, Alignment.center),
                                ]),
                          ),
                        ),
                      ),
                      // Current zoom: yellow in a solid black circle
                      // overlapping the pill. Pops on every value
                      // change (pinch included); tap = back to 1x.
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          final one = stopFor(max(1.0, _minZoom));
                          if (one != null) _goStop(one);
                        },
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          transitionBuilder: (child, anim) => ScaleTransition(
                            scale: Tween<double>(begin: .88, end: 1).animate(
                                CurvedAnimation(
                                    parent: anim, curve: Curves.easeOutBack)),
                            child: child,
                          ),
                          child: Container(
                            key: ValueKey(label),
                            width: 62,
                            height: 62,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: .88),
                              shape: BoxShape.circle,
                            ),
                            child: Text(label,
                                maxLines: 1,
                                style: const TextStyle(
                                    color: Color(0xFFFFB800),
                                    fontSize: 17.5,
                                    fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        );
      },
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

  /// Quick panel: aspect ratio + interval only. No stamp items, no
  /// map type, no exposure (exposure lives in PRO only); flash, grid
  /// and timer already live in the top bar, so they are not duplicated.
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
          _tile('3:4', Icons.crop_portrait, settings.aspectRatio == 1,
              () => pick(() => settings.aspectRatio = 1)),
          _tile('9:16', Icons.crop_portrait, settings.aspectRatio == 2,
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
      ],
    ));
  }

  Widget _exposureSlider() {
    return ValueListenableBuilder<double>(
      valueListenable: _exposureN,
      builder: (context, ev, child) => Row(children: [
        const Icon(Icons.brightness_low, color: Colors.white54, size: 16),
        Expanded(
          child: GestureDetector(
            onDoubleTap: () => _setExposure(0),
            child: Slider(
              value: ev.clamp(_minExposure, _maxExposure).toDouble(),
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
          child: Text('${ev >= 0 ? '+' : ''}${ev.toStringAsFixed(1)} EV',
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
      ]),
    );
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

  /// Stock mode carousel: PRO | VIDEO | PHOTO, active mode amber with
  /// a dot underneath. PRO opens the manual panel over the preview.
  /// This bar is painted ABOVE the panels, so it is always tappable.
  Widget _modeBar() {
    Widget mode(String label, bool active, VoidCallback? onTap) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(label,
                style: TextStyle(
                    color: active ? Colors.amber : Colors.white70,
                    fontWeight: active ? FontWeight.bold : FontWeight.w500,
                    fontSize: 13,
                    letterSpacing: 1.6,
                    shadows: const [
                      Shadow(color: Colors.black87, blurRadius: 6)
                    ])),
            const SizedBox(height: 4),
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                color: active ? Colors.amber : Colors.transparent,
                shape: BoxShape.circle,
              ),
            ),
          ]),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 4),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        mode(
            'PRO',
            _proMode,
            () => setState(() {
                  _proMode = !_proMode;
                  if (_proMode) _quickOpen = false;
                })),
        // VIDEO/PHOTO stay tappable above an open panel: the tap
        // dismisses the panel AND switches mode (even tapping the
        // current mode just dismisses). While recording, a tap only
        // dismisses the panel.
        mode(
            'VIDEO',
            _videoMode && !_proMode,
            _recording
                ? () => setState(() {
                      _quickOpen = false;
                      _proMode = false;
                    })
                : () => _switchMode(true)),
        mode(
            'PHOTO',
            !_videoMode && !_proMode,
            _recording
                ? () => setState(() {
                      _quickOpen = false;
                      _proMode = false;
                    })
                : () => _switchMode(false)),
      ]),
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
        // App logo opens About & Developer (same section as Settings).
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const AboutDeveloperPage())),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset('assets/logos/logo.png',
                    width: 30, height: 30)),
          ),
        ),
      ),
      const Spacer(),
      IconButton(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
          icon: Icon(icon,
              color: Colors.white,
              shadows: [Shadow(color: Colors.black87, blurRadius: 6)]),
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
              } else if (_videoMode) {
                // Video preview: flash stays off; auto/always mean
                // "torch while recording" (set in _toggleRecord).
                await _ctrl?.setFlashMode(FlashMode.off);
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
                color: settings.timer == 0 ? Colors.white : Colors.amber,
                shadows: [Shadow(color: Colors.black87, blurRadius: 6)]),
            if (settings.timer > 0)
              Text(' ${settings.timer}s',
                  style: const TextStyle(color: Colors.amber)),
          ])),
      IconButton(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
          icon: Icon(Icons.grid_on,
              color: settings.grid ? Colors.amber : Colors.white,
              shadows: [Shadow(color: Colors.black87, blurRadius: 6)]),
          onPressed: () {
            settings.grid = !settings.grid;
            settings.save();
            setState(() {});
          }),
      IconButton(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
          icon: Icon(Icons.tune,
              color: _quickOpen ? Colors.amber : Colors.white,
              shadows: [Shadow(color: Colors.black87, blurRadius: 6)]),
          onPressed: () => setState(() {
                _quickOpen = !_quickOpen;
                if (_quickOpen) _proMode = false;
              })),
      IconButton(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
          icon: const Icon(Icons.settings,
              color: Colors.white,
              shadows: [Shadow(color: Colors.black87, blurRadius: 6)]),
          onPressed: () async {
            await Navigator.push(context,
                MaterialPageRoute(builder: (_) => const SettingsScreen()));
            if (!mounted) return;
            if (settings.intervalSec == 0) _stopInterval();
            await _syncVolumeMode();
            await _posSub?.cancel();
            _posSub = null;
            _initLocation();
            // No blink on settings return: keep the live controller
            // unless something that needs a rebuild actually changed
            // (quality, lens, or video-without-audio).
            final c = _ctrl;
            final needRestart = !_recording &&
                !_recBusy &&
                (c == null ||
                    !c.value.isInitialized ||
                    _ctrlQuality != settings.quality.clamp(0, 2) ||
                    _ctrlIdx != _idx ||
                    (_videoMode && !_ctrlAudio));
            if (needRestart) _start();
            if (mounted) setState(() {});
          }),
    ]);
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

  /// Shutter row: gallery thumb left, shutter dead-center, flip right,
  /// each in an equal slot so the shutter never drifts off-center.
  Widget _bottomBar() => Padding(
        padding: const EdgeInsets.only(bottom: 14, top: 2),
        child: Row(children: [
          Expanded(
            child: Center(
              child: GestureDetector(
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
            ),
          ),
          _shutterButton(),
          Expanded(
            child: Center(
              child: IconButton(
                  iconSize: 32,
                  icon: const Icon(Icons.cameraswitch,
                      color: Colors.white,
                      shadows: [Shadow(color: Colors.black87, blurRadius: 6)]),
                  onPressed: _recording
                      ? null
                      : () {
                          if (_cams.length > 1) {
                            _idx = _onFront
                                ? _mainBackIdx
                                : _frontIdx >= 0
                                    ? _frontIdx
                                    : (_idx + 1) % _cams.length;
                            _syncZoom();
                            _start(resetZoom: true);
                          }
                        }),
            ),
          ),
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

/// Realme-stock zoom arc painter: a THIN translucent black arc
/// BAND (not a filled dome -- the preview stays visible through
/// the transparent center) with tick marks on the band and focal
/// labels on the band at one fixed radius, so labels ride the
/// band at every angle and never sink toward the center. The dial
/// ROTATES under the finger -- tick/label angles are measured from
/// the current zoom, so the current value always sits at the fixed
/// yellow indicator at the top-center, lower focals to the left,
/// higher to the right, scrolling smoothly as the zoom changes
/// (log scale). Below the arc is the fixed focal row
/// (0.6  1  2  5  10) in the place of the chips. Fixed geometry:
/// the band never shrinks or rescales while sliding.
class _ZoomArcPainter extends CustomPainter {
  final double zoom, minZoom, maxZoom;

  /// Focal values labeled on the rotating arc (may include 20).
  final List<double> stops;

  /// Focal values in the fixed row below the arc.
  final List<double> fixedStops;

  /// Current zoom text, e.g. '2.2x', shown yellow inside the apex.
  final String label;
  const _ZoomArcPainter(
      {required this.zoom,
      required this.minZoom,
      required this.maxZoom,
      required this.stops,
      required this.fixedStops,
      required this.label});

  /// Height of the fixed focal row below the arc diameter.
  static const double focalRowH = 36;

  /// Dial rotation per e-fold of zoom. At the apex this matches
  /// the chip-slide sensitivity, so chip slide and arc drag feel
  /// like one continuous control.
  static const double anglePerLog = 0.62;

  static const _yellow = Color(0xFFFFB800);

  /// Angle of focal value [z] on the rotating dial: 0 (apex) when
  /// [z] is the current zoom, negative (left) below it, positive
  /// (right) above it.
  double _theta(double z) =>
      anglePerLog * (log(z.clamp(minZoom, maxZoom)) - log(zoom));

  static String _focal(double z) =>
      z == z.roundToDouble() ? '${z.round()}' : z.toStringAsFixed(1);

  void _text(Canvas c, String text, Offset center, TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, center - Offset(tp.width / 2, tp.height / 2));
  }

  /// Width of the arc band (stock: a thin curved strip, the
  /// center inside it stays transparent).
  static const double bandW = 40;

  @override
  void paint(Canvas c, Size size) {
    final radius = size.width / 2 - 4; // outer edge of the band
    final center = Offset(size.width / 2, radius);
    Offset at(double theta, double r) =>
        center + Offset(sin(theta) * r, -cos(theta) * r);
    final bandRect =
        Rect.fromCircle(center: center, radius: radius - bandW / 2);

    // Translucent black arc BAND only -- no filled dome, so the
    // camera preview shows through the middle of the arc.
    c.drawArc(
        bandRect,
        pi,
        pi,
        false,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.58)
          ..style = PaintingStyle.stroke
          ..strokeWidth = bandW);
    // Hairline edges so the band reads against bright scenes.
    for (final r in [radius, radius - bandW]) {
      c.drawArc(
          Rect.fromCircle(center: center, radius: r),
          pi,
          pi,
          false,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.12)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1);
    }

    // Tick marks ON the band, radial, along the whole visible
    // arc, rotating with the dial. One tick every ~4.6% of zoom;
    // longer every 5th / 10th. Ticks occupy the outer part of
    // the band; labels sit inside them (below).
    const step = 0.04;
    final kMin = (log(minZoom) / step).ceil();
    final kMax = (log(max(maxZoom, minZoom * 1.01)) / step).floor();
    final tick = Paint()
      ..color = Colors.white.withValues(alpha: 0.55)
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    final majorTick = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    for (var k = kMin; k <= kMax; k++) {
      final theta = anglePerLog * (k * step - log(zoom));
      if (theta.abs() > 1.52) continue; // past the band's ends
      final len = k % 10 == 0 ? 13.0 : (k % 5 == 0 ? 9.0 : 6.0);
      c.drawLine(at(theta, radius - 3 - len), at(theta, radius - 3),
          k % 5 == 0 ? majorTick : tick);
    }

    // Focal labels ON the band at ONE fixed radius (inner part
    // of the band, just inside the ticks), upright. Same radius
    // at every angle, so a label always sits on the band -- it
    // never sinks toward the center as it scrolls to the side.
    // Labels past the band ends are clipped, not drawn inside.
    for (final z in stops) {
      final theta = _theta(z);
      if (theta.abs() > 1.45) continue; // scrolled off the band
      final near = (log(z) - log(zoom)).abs() < 0.04;
      _text(
          c,
          _focal(z),
          at(theta, radius - bandW + 13),
          TextStyle(
              color: near ? _yellow : Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600));
    }

    // Fixed yellow indicator in the tick zone at the apex (stops
    // short of the label zone so it never strikes through a
    // focal label sitting at the apex).
    c.drawLine(
        at(0, radius - 18),
        at(0, radius - 2),
        Paint()
          ..color = _yellow
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round);
    // Current zoom in yellow at the top-center, just inside the
    // apex (transparent center), on a small dark pill so it
    // stays readable over the preview.
    final tp = TextPainter(
      text: TextSpan(
          text: label,
          style: const TextStyle(
              color: _yellow, fontSize: 24, fontWeight: FontWeight.w700)),
      textDirection: TextDirection.ltr,
    )..layout();
    final labelCenter = Offset(center.dx, bandW + 26);
    c.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromCenter(
                center: labelCenter,
                width: tp.width + 26,
                height: tp.height + 10),
            const Radius.circular(20)),
        Paint()..color = Colors.black.withValues(alpha: 0.45));
    tp.paint(c, labelCenter - Offset(tp.width / 2, tp.height / 2));

    // Fixed focal row below the arc, where the chips sit, on a
    // translucent dark strip.
    if (fixedStops.isNotEmpty) {
      final rowY = radius + focalRowH / 2;
      final span = min(size.width - 120, fixedStops.length * 44.0);
      c.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(
                  center: Offset(center.dx, rowY),
                  width: span + 44,
                  height: focalRowH - 4),
              const Radius.circular(18)),
          Paint()..color = Colors.black.withValues(alpha: 0.38));
      for (var i = 0; i < fixedStops.length; i++) {
        final z = fixedStops[i];
        final x = fixedStops.length == 1
            ? center.dx
            : center.dx - span / 2 + span * i / (fixedStops.length - 1);
        final near = (log(z) - log(zoom)).abs() < 0.04;
        _text(
            c,
            _focal(z),
            Offset(x, rowY),
            TextStyle(
                color: near ? _yellow : Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600));
      }
    }
  }

  @override
  bool shouldRepaint(_ZoomArcPainter old) {
    if (old.zoom != zoom ||
        old.minZoom != minZoom ||
        old.maxZoom != maxZoom ||
        old.label != label ||
        old.stops.length != stops.length ||
        old.fixedStops.length != fixedStops.length) {
      return true;
    }
    for (var i = 0; i < stops.length; i++) {
      if (old.stops[i] != stops[i]) return true;
    }
    for (var i = 0; i < fixedStops.length; i++) {
      if (old.fixedStops[i] != fixedStops[i]) return true;
    }
    return false;
  }
}
