# GPS Camera Pro
GPS stamp camera (Flutter). Instant photo capture with background GPS stamping, video recording, address, lat/lon, Plus Code, compass, sensors, weather, mini map, EXIF metadata, KML export.

Developer: Md Tayhid Hasan (@tayhidofficial) — [GitHub](https://github.com/tayhidofficial) · [LinkedIn](https://www.linkedin.com/in/tayhidofficial)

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

## v1.5.0
- Instant capture: shutter frees immediately, stamp processed in background from cached GPS/address/weather; original photo saved first
- 1x/2x zoom buttons + pinch-to-zoom with zoom indicator
- Video recording mode (front/rear, torch), photo/video switch
- Volume button action (capture / volume / zoom) and screen tap action (focus / capture)
- Stamp orientation: Auto / Portrait / Landscape; cleaner icon-based stamp design
- Address mode: auto-detect or manual address (saved)
- EXIF metadata embedding (GPS, address, date/time, altitude, accuracy, weather, compass, sensors, author, note)
- Map providers: OpenStreetMap (free) / Carto Voyager (free key) / Google Maps (own API key) in Settings
- About section: Share App, Privacy Policy, version, developer credit with GitHub/LinkedIn links

Landing page: https://tayhidofficial.github.io/gps-camera-pro/
