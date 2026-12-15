# GPS Camera Pro
GPS stamp camera (Flutter). Photo + address, lat/lon, Plus Code, compass, sensors, weather, mini map, KML export.

## APK build (phone theke GitHub diye)
1. GitHub e repo banan, ei sob file upload korun.
2. Actions tab > "Build APK" > Run workflow.
3. Shesh hole Artifacts theke `GPSCameraPro-apk` download korun.

## PC te
```
bash setup.sh && flutter pub get && dart run flutter_launcher_icons && flutter run
```

## v1.1
- App logo + launcher icon (`tool/make_logo.py` regenerates), logo on stamp
- Light / Dark / System theme
- Location permission flow + real-time GPS, address and weather refresh
- Photos saved as JPG
