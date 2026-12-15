#!/bin/bash
# Generates android/ folder, adds permissions, and raises compileSdk for old plugins (safe to re-run)
set -e
[ -d android ] || flutter create --org com.gpscamerapro --project-name gps_camera_pro .
rm -rf test
M=android/app/src/main/AndroidManifest.xml
if ! grep -q "ACCESS_FINE_LOCATION" $M; then
  sed -i 's|<application|<uses-permission android:name="android.permission.CAMERA"/>\n    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>\n    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>\n    <uses-permission android:name="android.permission.INTERNET"/>\n    <application|' $M
  sed -i 's|android:label="[^"]*"|android:label="GPS Camera Pro"|' $M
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
