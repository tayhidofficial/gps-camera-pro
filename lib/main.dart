import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'splash/splash_screen.dart';
import 'services/settings.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Load settings and warm the welcome imagery in parallel, so the
  // first Flutter frame already has the background/logo/developer
  // images decoded: native teal splash -> finished welcome, with no
  // black/white flash and no image pop-in. The precache is bounded
  // (900 ms) so a slow decode can never hold startup hostage; the
  // splash fade-in frame builders cover anything still loading.
  await Future.wait([
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
    settings.load(),
    _precacheWelcomeAssets(),
  ]);
  runApp(const GpsCameraApp());
}

/// Decode the welcome assets into the image cache before runApp.
/// There is no BuildContext yet, so resolve each AssetImage with
/// the display's devicePixelRatio — the same configuration the
/// splash's Image.asset widgets will use, hence the same cache key.
Future<void> _precacheWelcomeAssets() async {
  final views = WidgetsBinding.instance.platformDispatcher.views;
  final config = ImageConfiguration(
      devicePixelRatio: views.isEmpty ? 1.0 : views.first.devicePixelRatio);
  await Future.wait(const [
    'assets/images/splash_bg.jpg',
    'assets/logos/logo.png',
    'assets/logos/developer.png',
  ].map((asset) async {
    final stream = AssetImage(asset).resolve(config);
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    final listener =
        ImageStreamListener((_, __) => finish(), onError: (_, __) => finish());
    stream.addListener(listener);
    try {
      await done.future.timeout(const Duration(milliseconds: 900));
    } catch (_) {
      // Timed out or failed: proceed anyway, splash fades it in.
    } finally {
      stream.removeListener(listener);
    }
  }));
}

class GpsCameraApp extends StatelessWidget {
  const GpsCameraApp({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: settings,
        builder: (_, __) => MaterialApp(
          title: 'GPS Camera Pro',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: const [
            ThemeMode.system,
            ThemeMode.light,
            ThemeMode.dark
          ][settings.themeMode.clamp(0, 2)],
          home: const SplashScreen(),
        ),
      );
}
