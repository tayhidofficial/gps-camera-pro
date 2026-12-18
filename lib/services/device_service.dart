import 'package:flutter/services.dart';

/// Native device helpers via the 'gps_camera_pro/device' channel
/// (implemented in MainActivity.kt, patched in by setup.sh).
class DeviceService {
  static const _ch = MethodChannel('gps_camera_pro/device');

  /// AudioManager ringer mode: 0 silent, 1 vibrate, 2 normal. Null if unknown.
  static Future<int?> ringerMode() async {
    try {
      return await _ch.invokeMethod<int>('ringerMode');
    } catch (_) {
      return null;
    }
  }

  /// Plays the system shutter click, but only in normal (general) ringer
  /// mode — enforced natively too. Falls back to a click sound if the
  /// native channel is unavailable.
  static Future<void> shutterSound() async {
    try {
      await _ch.invokeMethod('shutterSound');
    } catch (_) {
      await SystemSound.play(SystemSoundType.click);
    }
  }

  /// Opens the system image picker (no extra dependency); the chosen
  /// image is copied to app storage natively. Returns its path, or null
  /// if cancelled/unavailable.
  static Future<String?> pickImage() async {
    try {
      return await _ch.invokeMethod<String>('pickImage');
    } catch (_) {
      return null;
    }
  }

  /// Opens [path] in the phone's default gallery/viewer app.
  /// Returns false if it could not be opened (caller falls back in-app).
  static Future<bool> openInGallery(String path) async {
    final lower = path.toLowerCase();
    final mime = lower.endsWith('.mp4')
        ? 'video/mp4'
        : lower.endsWith('.png')
            ? 'image/png'
            : lower.endsWith('.webp')
                ? 'image/webp'
                : 'image/jpeg';
    try {
      final ok = await _ch
          .invokeMethod<bool>('openInGallery', {'path': path, 'mime': mime});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}
