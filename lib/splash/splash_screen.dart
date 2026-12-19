import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../app_info.dart';
import '../camera/camera_screen.dart';
import '../services/location_service.dart';
import '../services/settings.dart';

enum _UpdateState { checking, latest, available, unknown }

enum _GpsState { getting, ready, denied, serviceOff, unavailable }

/// One latest-release result, from whichever route answered.
class _ReleaseInfo {
  final String version;
  final String url;
  final String notes;
  final String? apkSize;

  /// Direct APK asset download URL, so tapping Update starts the
  /// download immediately instead of opening the release page.
  final String? apkUrl;
  const _ReleaseInfo(this.version,
      {required this.url, this.notes = '', this.apkSize, this.apkUrl});
}

/// Startup / welcome screen: branding, update check against the latest
/// GitHub release, and the first GPS fix (permission requested here if
/// needed), then it hands over to the camera after a professional
/// ~2 s — extended by up to ~6 s only while a first fix is still
/// coming in, and never blocked forever by GPS or the network.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  static const _blue = Color(0xFF0B5FA5);

  late final AnimationController _anim; // staggered entrance
  late final AnimationController _scene; // slow satellite flyover (24 s)
  late final AnimationController _float; // gentle logo float/pulse
  late final AnimationController _prog; // startup progress bar

  // Status lives in notifiers, not setState: a GPS/update result
  // rebuilds only the status card, never the background imagery or
  // the liquid-glass backdrop blurs (that full repaint was a visible
  // flicker on slower phones).
  final _updateState = ValueNotifier<_UpdateState>(_UpdateState.checking);
  final _gpsStatus = ValueNotifier<(_GpsState, String)>(
      (_GpsState.getting, 'Getting GPS fix…'));
  late final Listenable _statusListenable =
      Listenable.merge([_updateState, _gpsStatus]);
  _UpdateState get _state => _updateState.value;
  bool _gpsDone = false;
  bool _precached = false;
  String? _newVersion;
  String? _updateUrl;
  String? _apkUrl;
  String _releaseNotes = '';
  String? _apkSize;
  bool _navigated = false;
  final Stopwatch _clock = Stopwatch();

  @override
  void initState() {
    super.initState();
    _clock.start();
    _anim = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1100))
      ..forward();
    _scene =
        AnimationController(vsync: this, duration: const Duration(seconds: 24))
          ..repeat(reverse: true);
    _float = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 4500))
      ..repeat(reverse: true);
    _prog = AnimationController(vsync: this);
    // Progress synced to the 2 s welcome: eases to 92% while
    // checks run, completes to 100% exactly as the screen ends.
    unawaited(_prog.animateTo(0.92,
        duration: const Duration(milliseconds: 1750),
        curve: Curves.easeOutCubic));
    _startup();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_precached) return;
    _precached = true;
    // main() already warms these before runApp; precaching again
    // with the real context configuration is a cheap no-op when
    // they are decoded, and covers any cache-key mismatch.
    for (final asset in const [
      'assets/images/splash_bg.jpg',
      'assets/logos/logo.png',
      'assets/logos/developer.png',
    ]) {
      unawaited(_precache(asset));
    }
  }

  Future<void> _precache(String asset) async {
    try {
      await precacheImage(AssetImage(asset), context);
    } catch (_) {
      // The gradient + fade-in frame builders cover a slow or
      // failed decode; never let it disturb startup.
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    _scene.dispose();
    _float.dispose();
    _prog.dispose();
    _updateState.dispose();
    _gpsStatus.dispose();
    super.dispose();
  }

  // Normal welcome is ~2.0 s (1750 ms + 250 ms progress finish).
  // A first GPS fix may extend it by up to ~6 s, never more. The
  // update check runs in parallel and may extend it only to the
  // grace deadline below; a slow network never blocks startup.
  static const _welcomeMs = 1750;
  static const _gpsDeadlineMs = _welcomeMs + 6000;
  static const _updateGraceDeadlineMs = _welcomeMs + 2500;

  Future<void> _startup() async {
    // Settings are already loaded in main(). Start obtaining the
    // first GPS fix (and permission, if needed) right away, in
    // parallel with the update check, so the camera opens with a
    // position already in hand instead of "Getting GPS fix…".
    // The update check is NOT awaited here: with a realistic 8 s
    // network timeout, awaiting it would hold the welcome hostage
    // on slow connections (the old 1.6 s timeout was why the check
    // "failed despite internet" — it simply timed out).
    final gps = _obtainGps();
    final update = _checkForUpdate();
    if (!mounted) return;
    // Professional timing: 2.0 s total, online or offline.
    final elapsed = _clock.elapsedMilliseconds;
    final wait = elapsed < _welcomeMs ? _welcomeMs - elapsed : 0;
    if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
    if (!mounted) return;
    if (!_gpsDone) {
      // Still fixing: hold the welcome a little longer (progress
      // creeps to a 95% cap, never finishing early) up to the ~6 s
      // extension limit, then proceed regardless — GPS keeps
      // warming up in the background and caches its fix for the
      // camera whenever it lands.
      final remaining = _gpsDeadlineMs - _clock.elapsedMilliseconds;
      if (remaining > 0) {
        unawaited(_prog.animateTo(0.95,
            duration: Duration(milliseconds: remaining),
            curve: Curves.easeOut));
        try {
          await gps.timeout(Duration(milliseconds: remaining));
        } on TimeoutException {
          _setGps(_GpsState.unavailable, 'GPS still fixing…');
        }
      }
    }
    if (!mounted) return;
    if (_state == _UpdateState.checking) {
      // Still checking: give it a short, bounded grace (progress
      // creeps toward 98%, never finishing early) so a merely slow
      // connection still shows "latest"/the update popup instead
      // of leaving on "Checking…". Past the deadline we open the
      // camera anyway — the check keeps running harmlessly in the
      // background and its result is dropped with this screen.
      final remaining = _updateGraceDeadlineMs - _clock.elapsedMilliseconds;
      if (remaining > 0) {
        unawaited(_prog.animateTo(0.98,
            duration: Duration(milliseconds: remaining),
            curve: Curves.easeOut));
        try {
          await update.timeout(Duration(milliseconds: remaining));
        } on TimeoutException {
          // Proceed; not a failure, so no "couldn't check" claim.
        }
      }
    }
    if (!mounted) return;
    try {
      await _prog.animateTo(1,
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    } catch (_) {
      return; // ticker cancelled by dispose
    }
    if (!mounted) return;
    if (_state == _UpdateState.available) {
      await _showUpdatePopup();
    }
    // Update or not, the current version always opens automatically.
    _goToCamera();
  }

  void _setGps(_GpsState state, String text) {
    _gpsDone = state != _GpsState.getting;
    // Notifier only: repaints the status card, not the whole scene.
    if (mounted) _gpsStatus.value = (state, text);
  }

  /// Actively obtain the first position during the welcome: check
  /// the location service and permission, request permission with
  /// the system dialog if it is merely denied (not denied forever),
  /// then wait for a fix. Every outcome is terminal for the splash
  /// wait — denied, service off and offline all proceed to the
  /// camera, which keeps its own rationale/settings flow.
  Future<void> _obtainGps() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _setGps(_GpsState.serviceOff, 'Location is turned off');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        // Professional first-run flow: ask here, over the welcome,
        // instead of surprising the user on the camera screen.
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        _setGps(_GpsState.denied, 'Location permission denied');
        return;
      }
      if (perm == LocationPermission.unableToDetermine) {
        _setGps(_GpsState.unavailable, 'Location unavailable');
        return;
      }
      // A very recent last-known fix is good enough to open with;
      // the camera's stream refines it immediately.
      final last = await Geolocator.getLastKnownPosition();
      if (last != null &&
          DateTime.now().difference(last.timestamp).inSeconds <= 30) {
        _gpsReady(last);
        return;
      }
      final acc = [
        LocationAccuracy.best,
        LocationAccuracy.high,
        LocationAccuracy.medium
      ][settings.gpsAccuracy.clamp(0, 2)];
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
            accuracy: acc, timeLimit: const Duration(seconds: 6)),
      );
      _gpsReady(pos);
    } on TimeoutException {
      // No fresh fix in time: seed the camera with the last known
      // position if there is a reasonably recent one, then proceed.
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null &&
            DateTime.now().difference(last.timestamp).inMinutes <= 5) {
          _gpsReady(last);
          return;
        }
      } catch (_) {}
      _setGps(_GpsState.unavailable, 'GPS still fixing…');
    } catch (_) {
      _setGps(_GpsState.unavailable, 'Location unavailable');
    }
  }

  void _gpsReady(Position pos) {
    // Cache the fix and prefetch address/weather/elevation in the
    // background so the camera can seed from them instantly.
    LocationService.prefetch(pos);
    _setGps(_GpsState.ready, 'GPS ready • ±${pos.accuracy.round()}m');
  }

  // GitHub rejects requests without a User-Agent (403) and allows
  // only 60 unauthenticated API requests/hour per IP — easily
  // exhausted behind carrier NAT — so identify the app properly
  // and be ready to fall back to non-API routes (below).
  static const _ghHeaders = {
    'User-Agent': 'GPSCameraPro/$appVersion',
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
  };
  // 8 s per request: cold DNS + TLS + mobile data routinely needs
  // more than the old 1.6 s, which timed out despite good internet.
  static const _netTimeout = Duration(seconds: 8);
  static const _atomUrl =
      'https://github.com/tayhidofficial/gps-camera-pro/releases.atom';

  Future<void> _checkForUpdate() async {
    _ReleaseInfo? info;
    try {
      info = await _fetchLatestRelease();
    } catch (_) {
      info = null;
    }
    if (!mounted) return;
    if (info == null) {
      // Only a real failure of every route lands here.
      _updateState.value = _UpdateState.unknown;
    } else if (_isNewer(info.version, appVersion)) {
      _newVersion = info.version;
      _updateUrl = info.url;
      _apkUrl = info.apkUrl;
      _releaseNotes = info.notes;
      _apkSize = info.apkSize;
      _updateState.value = _UpdateState.available;
    } else {
      _updateState.value = _UpdateState.latest;
    }
  }

  /// Latest release via the GitHub API, with ONE retry on transient
  /// failure (timeout, socket/TLS error, 5xx). Rate-limit (403/429)
  /// and other 4xx are not retried — an immediate retry cannot help
  /// and burns the hourly quota — they go straight to the fallbacks:
  /// the releases Atom feed, then the releases/latest redirect.
  /// Redirects on the API/feed GETs are followed by the http client.
  Future<_ReleaseInfo?> _fetchLatestRelease() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
      try {
        final res = await http
            .get(Uri.parse(latestReleaseApiUrl), headers: _ghHeaders)
            .timeout(_netTimeout);
        if (res.statusCode == 200) {
          final info = _parseApiRelease(res.body);
          if (info != null) return info;
          break; // malformed body: retrying won't fix it
        }
        if (res.statusCode < 500) break; // 403/429/404…: use fallback
        // 5xx: transient, fall through to the single retry.
      } catch (_) {
        // Timeout / no route / TLS hiccup: transient, retry once.
      }
    }
    return await _fetchFromAtom() ?? await _fetchFromRedirect();
  }

  _ReleaseInfo? _parseApiRelease(String body) {
    try {
      final j = jsonDecode(body);
      if (j is! Map) return null;
      final version = _cleanVersion(j['tag_name']);
      if (version == null) return null;
      String? apkSize;
      String? apkUrl;
      final assets = j['assets'] is List ? j['assets'] as List : const [];
      for (final a in assets) {
        if (a is! Map) continue;
        final name = a['name'] is String ? a['name'] as String : '';
        if (name.endsWith('.apk')) {
          if (a['size'] is num) {
            final mb = (a['size'] as num) / 1048576;
            if (mb > 0) apkSize = '${mb.toStringAsFixed(1)} MB';
          }
          final dl = a['browser_download_url'];
          if (dl is String && dl.startsWith('https://')) apkUrl = dl;
        }
      }
      final htmlUrl = j['html_url'];
      return _ReleaseInfo(
        version,
        url: htmlUrl is String && htmlUrl.startsWith('https://')
            ? htmlUrl
            : releaseUrl,
        notes: (j['body'] is String ? j['body'] as String : '').trim(),
        apkSize: apkSize,
        apkUrl: apkUrl,
      );
    } catch (_) {
      return null;
    }
  }

  /// Fallback 1: the public Atom feed (no API rate limit). Its
  /// first entry is the newest release; the tag is in its link.
  Future<_ReleaseInfo?> _fetchFromAtom() async {
    try {
      final res = await http.get(Uri.parse(_atomUrl), headers: {
        ..._ghHeaders,
        'Accept': 'application/atom+xml',
      }).timeout(_netTimeout);
      if (res.statusCode != 200) return null;
      final m = RegExp(r'/releases/tag/([^"<\s]+)').firstMatch(res.body);
      if (m == null) return null;
      final version = _cleanVersion(Uri.decodeComponent(m.group(1)!));
      if (version == null) return null;
      return _ReleaseInfo(version,
          url: releaseUrl, apkUrl: _directApkUrl(version));
    } catch (_) {
      return null;
    }
  }

  /// Fallback 2: releases/latest answers 302 to …/releases/tag/vX.Y.Z.
  /// Read the Location header without following it (following would
  /// download the whole HTML page just to learn the version).
  Future<_ReleaseInfo?> _fetchFromRedirect() async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(releaseUrl))
        ..headers.addAll(_ghHeaders)
        ..followRedirects = false;
      final res = await client.send(req).timeout(_netTimeout);
      final location = res.headers['location'];
      try {
        await res.stream.drain<void>().timeout(const Duration(seconds: 2));
      } catch (_) {
        // Body is irrelevant; the header already told us the tag.
      }
      if (location == null) return null;
      final m = RegExp(r'/releases/tag/([^/?#\s]+)').firstMatch(location);
      if (m == null) return null;
      final version = _cleanVersion(Uri.decodeComponent(m.group(1)!));
      if (version == null) return null;
      return _ReleaseInfo(version,
          url: releaseUrl, apkUrl: _directApkUrl(version));
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Direct asset URL for a release tag (asset name is stable).
  static String _directApkUrl(String version) =>
      'https://github.com/tayhidofficial/gps-camera-pro/releases/'
      'download/v$version/GPSCameraPro.apk';

  /// 'v2.0.2' / ' 2.0.2 ' / 'v2.1' -> clean semver, else null.
  String? _cleanVersion(Object? raw) {
    if (raw is! String) return null;
    var v = raw.trim();
    if (v.startsWith('v') || v.startsWith('V')) v = v.substring(1).trim();
    if (!RegExp(r'^\d+(\.\d+){0,3}([-+][0-9A-Za-z.-]+)?$').hasMatch(v)) {
      return null;
    }
    return v;
  }

  bool _isNewer(String candidate, String current) {
    List<int> parts(String v) => v
        .split(RegExp(r'[-+]'))
        .first
        .split('.')
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final a = parts(candidate), b = parts(current);
    for (var i = 0; i < max(a.length, b.length); i++) {
      final x = i < a.length ? a[i] : 0;
      final y = i < b.length ? b[i] : 0;
      if (x != y) return x > y;
    }
    return false;
  }

  /// Update popup with details. Never blocks the app: Cancel, tapping
  /// outside, or simply not answering (8 s countdown) all continue
  /// into the current version automatically.
  Future<void> _showUpdatePopup() async {
    final notes = _releaseNotes
        .replaceAll(RegExp(r'[#>*`]'), '')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    final excerpt = notes.length > 700 ? '${notes.substring(0, 700)}…' : notes;
    final countdown = ValueNotifier<int>(8);
    BuildContext? dialogCtx;
    // Created once, outside the builder: a dialog builder may run several
    // times and must not spawn extra countdown timers.
    final timer = Timer.periodic(const Duration(seconds: 1), (t) {
      countdown.value--;
      if (countdown.value <= 0) {
        t.cancel();
        final ctx = dialogCtx;
        if (ctx != null && ctx.mounted) Navigator.of(ctx).pop('timeout');
      }
    });
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        dialogCtx = ctx;
        return AlertDialog(
          icon: const Icon(Icons.system_update, color: _blue, size: 36),
          title: const Text('Update available'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'GPS Camera Pro v$_newVersion is available.\n'
                  'You are using v$appVersion.'
                  '${_apkSize == null ? '' : '\nDownload size: $_apkSize'}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (excerpt.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text("What's new",
                      style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text(excerpt, style: const TextStyle(fontSize: 13)),
                ],
                const SizedBox(height: 12),
                ValueListenableBuilder<int>(
                  valueListenable: countdown,
                  builder: (_, v, __) => Text(
                    'Opening current version in $v s…',
                    style: const TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('cancel'),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(ctx).pop('update'),
              icon: const Icon(Icons.download),
              label: const Text('Update'),
            ),
          ],
        );
      },
    );
    timer.cancel();
    // Let the dialog exit animation finish before disposing the notifier
    // its ValueListenableBuilder is still listening to.
    Future<void>.delayed(const Duration(milliseconds: 400), countdown.dispose);
    if (choice == 'update') {
      // Start downloading the latest APK directly; only fall back to
      // the release page if the direct download cannot be opened.
      final direct =
          _apkUrl ?? (_newVersion == null ? null : _directApkUrl(_newVersion!));
      if (direct == null || !await _open(direct)) {
        await _open(_updateUrl ?? releaseUrl);
      }
    }
  }

  void _goToCamera() {
    if (!mounted || _navigated) return;
    _navigated = true;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const CameraScreen()),
    );
  }

  Future<bool> _open(String url) async {
    try {
      return await launchUrl(Uri.parse(url),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// Gentle staggered fade/slide-in for one block of the screen.
  Widget _enter(Widget child, double start) =>
      _Enter(parent: _anim, start: start, child: child);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // Deep river-teal, never black: even before the imagery
      // decodes (or if the asset ever fails) the welcome sits on a
      // visible branded background, not a black screen.
      backgroundColor: const Color(0xFF0A2E3F),
      body: Stack(
        children: [
          // Background scene in its own repaint boundary: status /
          // progress updates never repaint the imagery or veil.
          Positioned.fill(
            child: RepaintBoundary(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFF0B5FA5), Color(0xFF0A2E3F)],
                      ),
                    ),
                  ),
                  // Real satellite imagery (Padma river, Rajshahi)
                  // with a very slow flyover: gentle zoom + slight
                  // pan, ping-pong. Oversized (scale >= 1.12) so
                  // panning never shows an edge. Fades in over the
                  // teal gradient instead of popping (no flash).
                  AnimatedBuilder(
                    animation: _scene,
                    builder: (context, child) {
                      final t = Curves.easeInOut.transform(_scene.value);
                      return Transform.scale(
                        scale: 1.12 + 0.10 * t,
                        child: Transform.translate(
                          offset: Offset((t - 0.5) * 24, (t - 0.5) * -36),
                          child: child,
                        ),
                      );
                    },
                    child: Image.asset(
                      'assets/images/splash_bg.jpg',
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      frameBuilder: _fadeFrame,
                      // If the imagery ever fails to load, keep the
                      // teal gradient underneath instead of black.
                      errorBuilder: (_, __, ___) => const SizedBox.expand(),
                    ),
                  ),
                  // Dark glass veil so white text pops while the
                  // river, road and plants stay visible underneath.
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.42),
                          Colors.black.withValues(alpha: 0.22),
                          Colors.black.withValues(alpha: 0.52),
                        ],
                        stops: const [0, 0.45, 1],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 30, 28, 18),
                      child: Column(
                        children: [
                          _enter(_logo(), 0),
                          const SizedBox(height: 18),
                          _enter(
                            const Text(
                              'GPS Camera Pro',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 35,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: 0.4,
                                shadows: [
                                  Shadow(
                                      color: Color(0xCC000000), blurRadius: 16),
                                ],
                              ),
                            ),
                            0.08,
                          ),
                          const SizedBox(height: 10),
                          _enter(
                            _liquidGlass(
                              radius: 999,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 18, vertical: 6),
                              child: const Text(
                                'Version $appVersion',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                  shadows: [
                                    Shadow(
                                        color: Color(0xCC000000),
                                        blurRadius: 8),
                                  ],
                                ),
                              ),
                            ),
                            0.16,
                          ),
                          const SizedBox(height: 14),
                          _enter(
                            const Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(text: 'Free • Open Source • '),
                                  TextSpan(
                                    text: 'No Ads',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFFA3E635),
                                    ),
                                  ),
                                ],
                              ),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                                letterSpacing: 0.6,
                                shadows: [
                                  Shadow(
                                      color: Color(0xCC000000), blurRadius: 10),
                                ],
                              ),
                            ),
                            0.22,
                          ),
                          const SizedBox(height: 8),
                          _enter(
                            const Text(
                              'Location-based Photography &\nField Documentation',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 16,
                                height: 1.35,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.3,
                                shadows: [
                                  Shadow(
                                      color: Color(0xCC000000), blurRadius: 10),
                                ],
                              ),
                            ),
                            0.28,
                          ),
                          const SizedBox(height: 22),
                          // Only this card rebuilds on GPS/update
                          // results; the rest of the scene is stable.
                          _enter(
                            ListenableBuilder(
                              listenable: _statusListenable,
                              builder: (_, __) =>
                                  RepaintBoundary(child: _statusCard()),
                            ),
                            0.36,
                          ),
                          const SizedBox(height: 22),
                          _enter(
                            RepaintBoundary(child: _progressBar()),
                            0.44,
                          ),
                          // Developed-by sits low on the screen, with
                          // a guaranteed minimum gap on short screens
                          // (Spacer collapses to 0, the gap remains).
                          const SizedBox(height: 16),
                          const Spacer(),
                          _enter(_developedBy(), 0.55),
                          const SizedBox(height: 10),
                          _enter(
                            Text(
                              '© ${DateTime.now().year} Md Tayhid Hasan',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  shadows: [
                                    Shadow(
                                        color: Color(0xCC000000), blurRadius: 8)
                                  ]),
                            ),
                            0.65,
                          ),
                          const SizedBox(height: 6),
                          // Imagery attribution IN the column flow,
                          // below the © line — never an overlay, so
                          // the two can never overlap at any screen
                          // height; on short screens they scroll
                          // together inside the SafeArea.
                          _enter(
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.35),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'Imagery © Esri, Maxar, Earthstar Geographics',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    color: Colors.white70, fontSize: 9.5),
                              ),
                            ),
                            0.72,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Fade an image in over the branded background when its first
  /// frame decodes, instead of popping in (startup flicker). When
  /// precaching already decoded it, show it immediately.
  Widget _fadeFrame(BuildContext context, Widget child, int? frame,
      bool wasSynchronouslyLoaded) {
    if (wasSynchronouslyLoaded) return child;
    return AnimatedOpacity(
      opacity: frame == null ? 0 : 1,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
      child: child,
    );
  }

  Widget _progressBar() {
    return AnimatedBuilder(
      animation: Listenable.merge([_prog, _float]),
      builder: (context, _) {
        final v = _prog.value.clamp(0.0, 1.0);
        final pulse = 0.35 + 0.25 * Curves.easeInOut.transform(_float.value);
        return Column(
          children: [
            Container(
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                    color: Colors.white.withValues(alpha: 0.25), width: 0.5),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: v,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [
                          Color(0xFF22D3EE),
                          Color(0xFF2ECC71),
                          Color(0xFFA3E635),
                        ],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color:
                              const Color(0xFF22D3EE).withValues(alpha: pulse),
                          blurRadius: 16,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              v >= 1 ? 'Ready' : 'Loading… ${(v * 100).round()}%',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                shadows: [Shadow(color: Color(0xCC000000), blurRadius: 8)],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _developedBy() {
    return Column(
      children: [
        const Text(
          'Developed by',
          style: TextStyle(
            color: Colors.white70,
            fontSize: 13,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
            shadows: [Shadow(color: Color(0xCC000000), blurRadius: 8)],
          ),
        ),
        const SizedBox(height: 10),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Typography logo, transparent background — plain
              // image only: no box, ring, tint or hologram effect.
              Image.asset(
                'assets/logos/developer.png',
                width: 64,
                height: 64,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                frameBuilder: _fadeFrame,
              ),
              const SizedBox(width: 12),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Md Tayhid Hasan',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: 0.3,
                      shadows: [
                        Shadow(color: Color(0xCC000000), blurRadius: 10),
                      ],
                    ),
                  ),
                  Text(
                    '@tayhidofficial',
                    style: TextStyle(
                      color: Color(0xFF67E8F9),
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      shadows: [
                        Shadow(color: Color(0xCC000000), blurRadius: 8),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _logo() {
    return AnimatedBuilder(
      animation: _float,
      builder: (context, child) {
        final k = Curves.easeInOut.transform(_float.value);
        return Transform.translate(
          offset: Offset(0, -5 * k),
          child: Transform.scale(scale: 1 + 0.015 * k, child: child),
        );
      },
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
              color: const Color(0xFF22D3EE).withValues(alpha: 0.55),
              width: 1.5),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF22D3EE).withValues(alpha: 0.35),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
            BoxShadow(
              color: _blue.withValues(alpha: 0.35),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: Image.asset(
            'assets/logos/logo.png',
            width: 128,
            height: 128,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            frameBuilder: _fadeFrame,
          ),
        ),
      ),
    );
  }

  /// iPhone-style Liquid Glass: very transparent fill over a strong
  /// backdrop blur, specular gradient edge, top inner highlight and
  /// a soft diagonal sheen, so the imagery glows through the glass.
  Widget _liquidGlass({
    required Widget child,
    double radius = 26,
    EdgeInsetsGeometry padding = const EdgeInsets.all(16),
    Color? tint,
    bool expand = false,
  }) {
    final inner = radius > 2 ? radius - 1.2 : radius;
    return Container(
      width: expand ? double.infinity : null,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
          BoxShadow(
            color: const Color(0xFF22D3EE).withValues(alpha: 0.12),
            blurRadius: 18,
          ),
        ],
      ),
      // Specular edge: 1.2 px gradient frame, bright at top-left,
      // fading to a faint cyan at bottom-right like bent glass.
      child: Container(
        padding: const EdgeInsets.all(1.2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.85),
              Colors.white.withValues(alpha: 0.18),
              const Color(0xFF22D3EE).withValues(alpha: 0.35),
              Colors.white.withValues(alpha: 0.45),
            ],
            stops: const [0, 0.35, 0.75, 1],
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(inner),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: Stack(
              children: [
                // Barely-there fill + saturation tint + sheen.
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.white.withValues(alpha: 0.16),
                          (tint ?? Colors.white).withValues(alpha: 0.07),
                          const Color(0xFF22D3EE).withValues(alpha: 0.05),
                          Colors.white.withValues(alpha: 0.03),
                        ],
                        stops: const [0, 0.4, 0.75, 1],
                      ),
                    ),
                  ),
                ),
                // Top inner highlight, like light catching the rim.
                Positioned(
                  top: 0,
                  left: radius * 0.7,
                  right: radius * 0.7,
                  height: 1.6,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.white.withValues(alpha: 0),
                          Colors.white.withValues(alpha: 0.9),
                          Colors.white.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(padding: padding, child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _statusCard() {
    final (icon, color, message) = switch (_state) {
      _UpdateState.checking => (
          Icons.sync,
          const Color(0xFF67E8F9),
          'Checking for updates…',
        ),
      _UpdateState.latest => (
          Icons.check_circle,
          const Color(0xFF4ADE80),
          'You are using the latest version',
        ),
      _UpdateState.available => (
          Icons.system_update,
          const Color(0xFFFBBF24),
          'New version v$_newVersion available',
        ),
      _UpdateState.unknown => (
          Icons.cloud_off,
          Colors.white70,
          "Couldn't check for updates",
        ),
    };
    // Liquid Glass card: imagery shows through, text stays crisp.
    return _liquidGlass(
      expand: true,
      radius: 26,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_state == _UpdateState.checking)
                const SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(
                      strokeWidth: 3, color: Color(0xFF67E8F9)),
                )
              else
                Icon(icon, color: color, size: 30, shadows: const [
                  Shadow(color: Color(0xCC000000), blurRadius: 8),
                ]),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Application Status',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        fontSize: 16,
                        letterSpacing: 0.3,
                        shadows: [
                          Shadow(color: Color(0xCC000000), blurRadius: 10),
                        ],
                      ),
                    ),
                    Text('Version: $appVersion',
                        style: TextStyle(
                          color: Colors.white70,
                          shadows: [
                            Shadow(color: Color(0xCC000000), blurRadius: 8),
                          ],
                        )),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _liquidGlass(
            radius: 999,
            tint: color,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                message,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w700,
                  shadows: const [
                    Shadow(color: Color(0xCC000000), blurRadius: 8),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          _gpsPill(),
        ],
      ),
    );
  }

  /// Live GPS line inside the status card: "Getting GPS fix…" while
  /// the first position comes in during the welcome, then
  /// "GPS ready • ±Xm" — or a calm denied/off note; the camera
  /// always opens either way.
  Widget _gpsPill() {
    final (gpsState, gpsText) = _gpsStatus.value;
    final (icon, color) = switch (gpsState) {
      _GpsState.getting => (Icons.gps_not_fixed, const Color(0xFF67E8F9)),
      _GpsState.ready => (Icons.gps_fixed, const Color(0xFF4ADE80)),
      _GpsState.denied => (Icons.location_disabled, const Color(0xFFFBBF24)),
      _GpsState.serviceOff => (Icons.location_off, const Color(0xFFFBBF24)),
      _GpsState.unavailable => (Icons.gps_off, Colors.white70),
    };
    return _liquidGlass(
      radius: 999,
      tint: color,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (gpsState == _GpsState.getting)
              const SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(
                    strokeWidth: 2.2, color: Color(0xFF67E8F9)),
              )
            else
              Icon(icon, color: color, size: 16, shadows: const [
                Shadow(color: Color(0xCC000000), blurRadius: 8),
              ]),
            const SizedBox(width: 7),
            Text(
              gpsText,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w700,
                shadows: const [
                  Shadow(color: Color(0xCC000000), blurRadius: 8),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Staggered entrance wrapper; owns (and disposes) its CurvedAnimation so
/// rebuilds of the splash screen do not leak animation listeners.
class _Enter extends StatefulWidget {
  final Animation<double> parent;
  final double start;
  final Widget child;
  const _Enter(
      {required this.parent, required this.start, required this.child});

  @override
  State<_Enter> createState() => _EnterState();
}

class _EnterState extends State<_Enter> {
  late final CurvedAnimation _a = CurvedAnimation(
    parent: widget.parent,
    curve: Interval(widget.start, min(1.0, widget.start + 0.55),
        curve: Curves.easeOut),
  );

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _a,
        child: SlideTransition(
          position:
              Tween<Offset>(begin: const Offset(0, 0.05), end: Offset.zero)
                  .animate(_a),
          child: widget.child,
        ),
      );
}
