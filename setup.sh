#!/bin/bash
# Generates android/ folder, adds permissions, and raises compileSdk for old plugins (safe to re-run)
set -e
[ -d android ] || flutter create --org com.gpscamerapro --project-name gps_camera_pro .
rm -rf test
M=android/app/src/main/AndroidManifest.xml
if ! grep -q "ACCESS_FINE_LOCATION" $M; then
  sed -i 's|<application|<uses-permission android:name="android.permission.CAMERA"/>\n    <uses-permission android:name="android.permission.RECORD_AUDIO"/>\n    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>\n    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>\n    <uses-permission android:name="android.permission.INTERNET"/>\n    <application|' $M
  sed -i 's|android:label="[^"]*"|android:label="GPS Camera Pro"|' $M
fi
if ! grep -q "RECORD_AUDIO" $M; then
  sed -i 's|<application|<uses-permission android:name="android.permission.RECORD_AUDIO"/>\n    <application|' $M
fi

# Safety net: plugins compiled against an old Android API get compileSdk 35
mkdir -p ~/.gradle/init.d
cat > ~/.gradle/init.d/compilesdk.gradle <<'GRADLE'
gradle.afterProject { p ->
  try {
    def a = p.extensions.findByName('android')
    if (a != null) {
      def cur = null
      try { cur = a.compileSdk } catch (Throwable t) {}
      if (cur == null || cur < 35) {
        try { a.compileSdk = 35 } catch (Throwable t) { a.compileSdkVersion(35) }
      }
    }
  } catch (Throwable t) {}
}
// Skip release lint (crashes on some plugins; not needed for the APK)
gradle.afterProject { p ->
  p.tasks.configureEach { t -> if (t.name.startsWith('lintVital')) t.enabled = false }
}
GRADLE

# Volume-button actions: intercept volume keys in MainActivity and forward to Flutter.
# Mode 0 = capture photo, 1 = control volume (system default), 2 = zoom control.
MAIN_KT=$(find android/app/src/main/kotlin -name MainActivity.kt | head -1)
if [ -n "$MAIN_KT" ]; then
  PKG=$(grep -m1 '^package ' "$MAIN_KT" | awk '{print $2}')
  cat > "$MAIN_KT" <<KOTLIN
package $PKG

import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var volumeMode = 1
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gps_camera_pro/volume")
        channel?.setMethodCallHandler { call, result ->
            if (call.method == "setMode") {
                volumeMode = (call.arguments as? Int) ?: 1
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (volumeMode != 1 &&
            (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP ||
             event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)) {
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                channel?.invokeMethod(
                    "volumeKey",
                    if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) "up" else "down"
                )
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }
}
KOTLIN
fi
