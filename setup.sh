#!/bin/bash
# Generates android/ folder, adds permissions, and raises compileSdk for old plugins (safe to re-run)
set -e
[ -d android ] || flutter create --org com.gpscamerapro --project-name gps_camera_pro .
rm -rf test
M=android/app/src/main/AndroidManifest.xml
# Each permission ensured separately: a partially-patched manifest
# (e.g. only ACCESS_FINE_LOCATION present) still gets the rest,
# and re-runs never duplicate an entry.
for PERM in CAMERA RECORD_AUDIO ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION INTERNET; do
  if ! grep -q "android.permission.$PERM\"" $M; then
    sed -i "s|<application|<uses-permission android:name=\"android.permission.$PERM\"/>\n    <application|" $M
  fi
done
sed -i 's|android:label="[^"]*"|android:label="GPS Camera Pro"|' $M

# Native splash: deep teal (#0A2E3F, the welcome screen's base colour)
# from the very first window frame, so startup is native teal ->
# Flutter welcome with no white/black flash. `flutter create` emits a
# white launch_background + light LaunchTheme (and a black night
# variant); patch every values*/styles.xml it generated, create any
# that are missing (incl. values-v31 for the Android 12+ splash), and
# rewrite the launch drawables. Idempotent: re-runs replace the same
# items in place and never duplicate them.
python3 - "$M" <<'PYEOF'
import glob, os, re, sys

TEAL = '#0A2E3F'
BASE_ITEMS = [
    ('android:windowBackground', '@drawable/launch_background'),
    ('android:statusBarColor', TEAL),
    ('android:navigationBarColor', TEAL),
    ('android:windowLightStatusBar', 'false'),
]
V31_ITEMS = BASE_ITEMS + [('android:windowSplashScreenBackground', TEAL)]
RES = 'android/app/src/main/res'

# Solid-teal launch background (no placeholder bitmap to pop/flash).
launch_bg = (
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<!-- Deep teal matching the welcome screen: no white/black\n'
    '     flash between the native splash and the first frame. -->\n'
    '<layer-list xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <item>\n'
    '        <shape android:shape="rectangle">\n'
    '            <solid android:color="%s" />\n'
    '        </shape>\n'
    '    </item>\n'
    '</layer-list>\n' % TEAL
)
for variant in ('drawable', 'drawable-v21'):
    d = os.path.join(RES, variant)
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, 'launch_background.xml'), 'w') as f:
        f.write(launch_bg)


def patch_style(s, name, items, create=True):
    """Ensure style `name` carries exactly these items (replace or
    insert each once); create the style if the template lacks it
    (unless create=False: variant files must not shadow the base
    NormalTheme with a differently-parented copy)."""
    m = re.search(r'(<style\s+name="%s"[^>]*>)(.*?)(</style>)' % name, s, re.S)
    if not m:
        if not create or '</resources>' not in s:
            return s
        block = ('    <style name="%s" '
                 'parent="@android:style/Theme.NoTitleBar">\n' % name)
        block += ''.join('        <item name="%s">%s</item>\n' % kv
                         for kv in items)
        block += '    </style>\n'
        return s.replace('</resources>', block + '</resources>', 1)
    open_tag, body, close = m.groups()
    if name == 'LaunchTheme':
        # Dark parent: a light theme can flash white before the
        # window background draws on some OEM builds.
        if 'parent=' in open_tag:
            open_tag = re.sub(r'parent="[^"]*"',
                              'parent="@android:style/Theme.NoTitleBar"',
                              open_tag)
        else:
            open_tag = (open_tag[:-1] +
                        ' parent="@android:style/Theme.NoTitleBar">')
    for key, value in items:
        item = '<item name="%s">%s</item>' % (key, value)
        pat = r'<item\s+name="%s"[^>]*>.*?</item>' % re.escape(key)
        if re.search(pat, body, re.S):
            body = re.sub(pat, item, body, count=1, flags=re.S)
        else:
            body = body.rstrip() + '\n        ' + item + '\n    '
    return s[:m.start()] + open_tag + body + close + s[m.end():]


def items_for(path):
    m = re.search(r'values-v(\d+)', path)
    return V31_ITEMS if m and int(m.group(1)) >= 31 else BASE_ITEMS


# Base styles must exist even if the template only emitted variants.
base = os.path.join(RES, 'values', 'styles.xml')
if not os.path.exists(base):
    os.makedirs(os.path.dirname(base), exist_ok=True)
    with open(base, 'w') as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
                '</resources>\n')
# Android 12+ splash background colour (values-v31); NormalTheme
# still resolves from the base values, so only LaunchTheme is needed.
v31 = os.path.join(RES, 'values-v31', 'styles.xml')
if not os.path.exists(v31):
    os.makedirs(os.path.dirname(v31), exist_ok=True)
    with open(v31, 'w') as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
                '</resources>\n')

for path in sorted(glob.glob(os.path.join(RES, 'values*', 'styles.xml'))):
    s = open(path).read()
    items = items_for(path)
    fixed = patch_style(s, 'LaunchTheme', items)
    # NormalTheme takes over once Flutter starts; teal behind the
    # surface too, so the theme switch cannot flash either. Only
    # create it in the base values; in variant files patch it if
    # the template put one there, never shadow the base copy.
    fixed = patch_style(fixed, 'NormalTheme', BASE_ITEMS,
                        create=(path == base))
    if fixed != s:
        open(path, 'w').write(fixed)

# Manifest: activity must actually use LaunchTheme, with NormalTheme
# as the post-launch theme (flutter create emits both; ensure them).
manifest = sys.argv[1]
s = open(manifest).read()
orig = s
if '@style/LaunchTheme' not in s:
    s = re.sub(r'(<activity[^>]*android:name="\.MainActivity")',
               r'\1\n            android:theme="@style/LaunchTheme"',
               s, count=1)
if 'io.flutter.embedding.android.NormalTheme' not in s \
        and '</activity>' in s:
    meta = ('<meta-data\n'
            '                android:name="io.flutter.embedding.android.NormalTheme"\n'
            '                android:resource="@style/NormalTheme" />\n        ')
    s = s.replace('</activity>', meta + '</activity>', 1)
if s != orig:
    open(manifest, 'w').write(s)
PYEOF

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

# FileProvider (open photos/videos in the default gallery app) + file_paths.
# Idempotent: safe on already-generated projects.
mkdir -p android/app/src/main/res/xml
cat > android/app/src/main/res/xml/file_paths.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<paths>
    <files-path name="files" path="." />
    <cache-path name="cache" path="." />
    <external-files-path name="external_files" path="." />
    <external-cache-path name="external_cache" path="." />
    <external-path name="external" path="." />
</paths>
XML
python3 - "$M" <<'PYEOF'
import re, sys
path = sys.argv[1]
s = open(path).read()
provider = (
    '        <provider\n'
    '            android:name="androidx.core.content.FileProvider"\n'
    '            android:authorities="${applicationId}.fileprovider"\n'
    '            android:exported="false"\n'
    '            android:grantUriPermissions="true">\n'
    '            <meta-data\n'
    '                android:name="android.support.FILE_PROVIDER_PATHS"\n'
    '                android:resource="@xml/file_paths" />\n'
    '        </provider>\n'
)
if 'fileprovider' not in s.lower():
    if '</application>' in s:
        s = s.replace('</application>', provider + '    </application>', 1)
        open(path, 'w').write(s)
else:
    # Repair an existing provider instead of skipping it: a stale or
    # wrong authority (e.g. hardcoded package from an older build)
    # makes FileProvider.getUriForFile throw, so "Open in gallery"
    # silently did nothing. Authority must be
    # ${applicationId}.fileprovider, matching packageName +
    # ".fileprovider" in MainActivity (packageName == applicationId).
    fixed = re.sub(r'android:authorities="[^"]*\.fileprovider"',
                   'android:authorities="${applicationId}.fileprovider"', s)
    if 'android.support.FILE_PROVIDER_PATHS' not in fixed:
        fixed = fixed.replace(
            '</provider>',
            '            <meta-data\n'
            '                android:name="android.support.FILE_PROVIDER_PATHS"\n'
            '                android:resource="@xml/file_paths" />\n'
            '        </provider>', 1)
    if fixed != s:
        open(path, 'w').write(fixed)
PYEOF

# Volume-button actions + device helpers (shutter sound / ringer mode /
# open in default gallery), implemented in MainActivity.
# Volume mode 0 = capture photo, 1 = control volume (system default), 2 = zoom.
MAIN_KT=$(find android/app/src/main/kotlin -name MainActivity.kt | head -1)
if [ -n "$MAIN_KT" ]; then
  PKG=$(grep -m1 '^package ' "$MAIN_KT" | awk '{print $2}')
  cat > "$MAIN_KT" <<KOTLIN
package $PKG

import android.app.Activity
import android.content.ClipData
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.media.AudioManager
import android.media.MediaActionSound
import android.view.KeyEvent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var volumeMode = 1
    private var channel: MethodChannel? = null
    private var pickResult: MethodChannel.Result? = null
    private val shutter = MediaActionSound()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        try { shutter.load(MediaActionSound.SHUTTER_CLICK) } catch (_: Exception) {}
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gps_camera_pro/volume")
        channel?.setMethodCallHandler { call, result ->
            if (call.method == "setMode") {
                volumeMode = (call.arguments as? Int) ?: 1
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gps_camera_pro/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ringerMode" -> {
                        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        result.success(am.ringerMode)
                    }
                    "shutterSound" -> {
                        // Only in general/normal ringer mode (not silent/vibrate).
                        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        if (am.ringerMode == AudioManager.RINGER_MODE_NORMAL) {
                            try { shutter.play(MediaActionSound.SHUTTER_CLICK) } catch (_: Exception) {}
                        }
                        result.success(null)
                    }
                    "openInGallery" -> {
                        // Robust "open in default gallery": correct
                        // FileProvider authority, read grant via flag
                        // AND ClipData (some OEM galleries, e.g.
                        // ColorOS, ignore the flag alone), explicit
                        // grants to resolved viewers, chooser fallback,
                        // false on any failure so Dart can tell the user.
                        var opened = false
                        try {
                            val path = call.argument<String>("path")
                            val mime = call.argument<String>("mime")
                                ?.takeIf { it.isNotBlank() } ?: "image/jpeg"
                            val file = if (path.isNullOrBlank()) null
                                else File(path).canonicalFile
                            if (file != null && file.exists()) {
                                // Prefer a MediaStore content:// URI:
                                // ColorOS/Realme gallery often accepts
                                // a FileProvider intent but shows
                                // nothing for private app files.
                                val uri = mediaStoreUri(file, mime)
                                    ?: FileProvider.getUriForFile(
                                        this, packageName + ".fileprovider", file)
                                val view = Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, mime)
                                    addCategory(Intent.CATEGORY_DEFAULT)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    clipData = ClipData.newUri(
                                        contentResolver, file.name, uri)
                                }
                                // Grant read access to every app that can
                                // view this mime type (belt and braces
                                // for OEM galleries).
                                try {
                                    val targets = packageManager
                                        .queryIntentActivities(
                                            view, PackageManager.MATCH_DEFAULT_ONLY)
                                    for (t in targets) {
                                        try {
                                            grantUriPermission(
                                                t.activityInfo.packageName, uri,
                                                Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        } catch (_: Exception) {}
                                    }
                                } catch (_: Exception) {}
                                try {
                                    startActivity(view)
                                    opened = true
                                } catch (_: Exception) {
                                    // No default / default failed: chooser,
                                    // carrying the grant + ClipData too.
                                    val chooser = Intent.createChooser(
                                        view, "Open with").apply {
                                        addFlags(
                                            Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                        clipData = view.clipData
                                    }
                                    startActivity(chooser)
                                    opened = true
                                }
                            }
                        } catch (_: Exception) {
                            opened = false
                        }
                        result.success(opened)
                    }
                    "pickImage" -> {
                        // System image picker (company logo); no extra plugin.
                        if (pickResult != null) {
                            // A picker is already open; never strand the
                            // first Dart future by overwriting its result.
                            result.success(null)
                        } else {
                            pickResult = result
                            try {
                                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                    type = "image/*"
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                }
                                startActivityForResult(intent, 4711)
                            } catch (_: Exception) {
                                pickResult = null
                                result.success(null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Find or insert this file in MediaStore (DCIM/GPSCameraPro)
    // and return its content:// URI; null on any failure.
    private fun mediaStoreUri(file: File, mime: String): Uri? {
        if (Build.VERSION.SDK_INT < 29) return null
        return try {
            val isVideo = mime.startsWith("video/")
            val collection = if (isVideo)
                MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            else
                MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            val relPath = Environment.DIRECTORY_DCIM + "/GPSCameraPro/"
            // Reuse an existing entry for this file name.
            contentResolver.query(
                collection, arrayOf(MediaStore.MediaColumns._ID),
                MediaStore.MediaColumns.DISPLAY_NAME + "=? AND " +
                    MediaStore.MediaColumns.RELATIVE_PATH + "=?",
                arrayOf(file.name, relPath), null)?.use { c ->
                if (c.moveToFirst()) {
                    val id = c.getLong(0)
                    return android.content.ContentUris.withAppendedId(collection, id)
                }
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relPath)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(collection, values) ?: return null
            val out = contentResolver.openOutputStream(uri)
            if (out == null) {
                try { contentResolver.delete(uri, null, null) } catch (_: Exception) {}
                return null
            }
            out.use { o -> file.inputStream().use { it.copyTo(o) } }
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            uri
        } catch (_: Exception) {
            null
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 4711) return
        val result = pickResult
        pickResult = null
        val uri: Uri? = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (uri == null) {
            result?.success(null)
            return
        }
        try {
            val out = File(filesDir, "company_logo.img")
            val input = contentResolver.openInputStream(uri)
            if (input == null) {
                result?.success(null)
                return
            }
            input.use { stream ->
                out.outputStream().use { stream.copyTo(it) }
            }
            result?.success(if (out.length() > 0) out.absolutePath else null)
        } catch (_: Exception) {
            result?.success(null)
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

# Home-screen widget: app logo + "GPS Camera", tap opens the app.
# Tiny AppWidgetProvider + layout, generated here (idempotent).
mkdir -p android/app/src/main/res/layout android/app/src/main/res/drawable
cat > android/app/src/main/res/layout/widget_gps_camera.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<LinearLayout xmlns:android="http://schemas.android.com/apk/res/android"
    android:id="@+id/widget_root"
    android:layout_width="match_parent"
    android:layout_height="match_parent"
    android:background="@drawable/widget_bg"
    android:gravity="center"
    android:orientation="vertical"
    android:padding="8dp">
    <ImageView
        android:layout_width="48dp"
        android:layout_height="48dp"
        android:src="@mipmap/ic_launcher" />
    <TextView
        android:layout_width="wrap_content"
        android:layout_height="wrap_content"
        android:text="GPS Camera"
        android:textColor="#FFFFFF"
        android:textSize="13sp"
        android:textStyle="bold" />
</LinearLayout>
XML
cat > android/app/src/main/res/drawable/widget_bg.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android"
    android:shape="rectangle">
    <corners android:radius="18dp" />
    <solid android:color="#0B5FA5" />
</shape>
XML
cat > android/app/src/main/res/xml/widget_gps_camera_info.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<appwidget-provider xmlns:android="http://schemas.android.com/apk/res/android"
    android:minWidth="110dp"
    android:minHeight="80dp"
    android:targetCellWidth="2"
    android:targetCellHeight="2"
    android:updatePeriodMillis="0"
    android:initialLayout="@layout/widget_gps_camera"
    android:resizeMode="horizontal|vertical"
    android:widgetCategory="home_screen" />
XML
if [ -n "$MAIN_KT" ]; then
  WIDGET_KT="$(dirname "$MAIN_KT")/GpsCameraWidget.kt"
  cat > "$WIDGET_KT" <<KOTLIN
package $PKG

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.widget.RemoteViews

class GpsCameraWidget : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        manager: AppWidgetManager,
        ids: IntArray
    ) {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pending = PendingIntent.getActivity(
            context, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        for (id in ids) {
            val views = RemoteViews(context.packageName, R.layout.widget_gps_camera)
            views.setOnClickPendingIntent(R.id.widget_root, pending)
            manager.updateAppWidget(id, views)
        }
    }
}
KOTLIN
fi
if [ -n "$MAIN_KT" ] && ! grep -q "GpsCameraWidget" $M; then
  python3 - "$M" <<'PYEOF'
import sys
path = sys.argv[1]
s = open(path).read()
receiver = (
    '        <receiver\n'
    '            android:name=".GpsCameraWidget"\n'
    '            android:exported="false">\n'
    '            <intent-filter>\n'
    '                <action android:name="android.appwidget.action.APPWIDGET_UPDATE" />\n'
    '            </intent-filter>\n'
    '            <meta-data\n'
    '                android:name="android.appwidget.provider"\n'
    '                android:resource="@xml/widget_gps_camera_info" />\n'
    '        </receiver>\n'
)
if 'GpsCameraWidget' not in s and '</application>' in s:
    s = s.replace('</application>', receiver + '    </application>', 1)
    open(path, 'w').write(s)
PYEOF
fi

# Release size: R8 minify + resource shrinking (conservative keep rules).
cat > android/app/proguard-rules.pro <<'PRO'
# Flutter / plugins keep rules for R8 minify.
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class androidx.** { *; }
-dontwarn io.flutter.**
PRO
python3 - <<'PYEOF'
import os, re
# Ensure minify + shrink + proguard each individually (a partial
# patch from an older run is completed, never duplicated), and
# tolerate `release{` / `release  {` spacing.
def patch(path, lines):
    s = open(path).read()
    m = re.search(r'release\s*\{', s)
    if not m:
        return
    add = ''.join('            ' + ln + '\n'
                  for key, ln in lines if key not in s)
    if add:
        s = s[:m.end()] + '\n' + add.rstrip('\n') + s[m.end():]
        open(path, 'w').write(s)

kts = 'android/app/build.gradle.kts'
groovy = 'android/app/build.gradle'
if os.path.exists(kts):
    patch(kts, [
        ('isMinifyEnabled', 'isMinifyEnabled = true'),
        ('isShrinkResources', 'isShrinkResources = true'),
        ('proguard-rules.pro',
         'proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")'),
    ])
elif os.path.exists(groovy):
    patch(groovy, [
        ('minifyEnabled', 'minifyEnabled true'),
        ('shrinkResources', 'shrinkResources true'),
        ('proguard-rules.pro',
         "proguardFiles getDefaultProguardFile('proguard-android-optimize.txt'), 'proguard-rules.pro'"),
    ])
PYEOF
