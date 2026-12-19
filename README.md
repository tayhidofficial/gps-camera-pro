# GPS Camera Pro
GPS stamp camera for Android — current version **v2.0.2**. Free, open source, No Ads, no account, no tracking. Instant photo capture with background GPS stamping, video recording, ultrawide/zoom dial, address, lat/lon, Plus Code, compass, sensors, weather/AQI, street/satellite mini map, 10 stamp templates with a live Stamp Editor, QR location code, company logo, EXIF metadata, KML + PDF reports, gallery map/search and a home-screen widget.

- Download: [GPSCameraPro.apk (v2.0.2)](https://github.com/tayhidofficial/gps-camera-pro/releases/download/v2.0.2/GPSCameraPro.apk) · [All releases](https://github.com/tayhidofficial/gps-camera-pro/releases)
- Landing page: https://tayhidofficial.github.io/gps-camera-pro/
- Privacy: [PRIVACY.md](PRIVACY.md)

Developer: Md Tayhid Hasan (@tayhidofficial) — [GitHub](https://github.com/tayhidofficial) · [LinkedIn](https://www.linkedin.com/in/tayhidofficial) · [ORCID](https://orcid.org/0009-0000-3300-8736) · [Portfolio](https://tayhidofficial.github.io)

## APK build (phone theke GitHub diye)
1. GitHub e repo banan, ei sob file upload korun.
2. Actions tab > "Build APK" > Run workflow.
3. Shesh hole Artifacts theke `GPSCameraPro-apk` download korun.

## PC te
```
bash setup.sh && flutter pub get && dart run flutter_launcher_icons && flutter run
```

## v2.0.2
- Aspect-ratio viewport interface: the preview and controls now follow the selected aspect ratio cleanly
- Live stamp preview on the camera screen, with panels brought to the front so they stay usable above the preview
- Full-width stamp with a centered map pin and a more zoomed-in mini map
- Settings deduplicated; About & Developer now sits on the Settings main page
- Quick panel is camera-only; welcome-screen overlap fixed and startup blink removed
- More reliable update check
- Realme-style side zoom dial and further stock-camera polish

## v2.0.1
- Gallery tap opens direct full-screen view (swipe/pinch, no popup); Open in gallery fixed
- GPS fix + address/weather prefetch during welcome screen; camera opens GPS-ready
- Full-screen camera preview with overlay controls; panels no longer shrink preview
- Stock-style PRO panel (real EV/focus-lock/zoom; ISO/WB/shutter stay device-auto, not faked), zoom dial above chips, quick panel grid
- Settings split into pages (Camera / Theme-Customize / Map & API / GPS / About-Developer), dark glass design, developer logo grid
- Screenshot black-screen reload fixed; launcher icon full-bleed (no box)
- Stamp ~1/3 smaller with no truncated text; stamping much faster (prefetch + optimized render)
- Error alerts at top; photo processing timeout root-fixed with cached fallbacks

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
- Map providers: OpenStreetMap (free) / Carto Voyager (free key) / Google Maps (own API key) in Settings — paste key, Save, automatic connection test shows Connected / Not connected, with Test connection and Remove
- About section: Share App, Privacy Policy, version, developer credit with GitHub/LinkedIn/ORCID/website links

## v2.0.0
- Welcome/startup screen with new app logo, real satellite imagery background (Padma river, Rajshahi) with a slow flyover zoom/pan, slim neon loading progress bar, iPhone-style liquid-glass status card, white fonts, developer typography logo on transparent background, dynamic © year, ~2 s professional timing and GitHub update check (auto-continues to camera; update popup with Update/Cancel when a newer release exists)
- Ultrawide 0.6x lens chip (when the phone has an extra rear camera), 1x/2x/5x/10x stops, full device zoom (no 8x cap)
- Zoom dial: drag on the zoom control for smooth exponential zoom with live readout; pinch-to-zoom retained
- Stock-camera style UI: top icon bar, quick-settings panel, VIDEO | PHOTO carousel, gallery/shutter/flip bottom row
- Aspect ratio 1:1 / 4:3 / 16:9 / Full (center-crop applied to the stamped photo)
- Interval shooting every 3/5/10/30/60 s with shot counter and countdown
- Satellite mini-map (Google hybrid with own key, Esri World Imagery otherwise) or street map
- Offline maps: Settings → Offline maps downloads street + satellite tiles for a 2/5/10 km area around you (zoom 13–16, max ~600 tiles, size shown first, progress + cancel); every tile the stamp/gallery uses is also auto-cached on the phone, so mini-maps keep working with no internet in visited/downloaded areas; cache size shown with a Clear button
- Altitude corrected to metres above sea level (Open-Meteo elevation), stamp + EXIF
- New stamp card: map left, details middle, weather/direction/altitude chips right, country flag, watermark; all stamp text in English
- Instant thumbnail preview after capture (original, then stamped), shutter flash, no "saved" toast
- Stock shutter button with press/morph animation; shutter sound in general ringer mode + haptic feedback (Settings toggles)
- Tap thumbnail/gallery item to open photo/video in the phone's default gallery app (FileProvider)
- Stamp Editor with live preview: 10 templates (Classic / Compact / Pro / Minimal / Advance / DateTime / Scan Location / Classic Plus / Reporting / Navigation Compass with compass dial + AQI), stamp position, panel/accent colors, opacity, font size, corner radius, mini-map size, every info field on/off, drag-to-reorder fields, custom author/note/watermark text, date & coordinate formats, reset to default
- Optional QR code on the stamp that opens the location in Google Maps
- Company logo upload — your own logo on the stamp instead of the app logo
- GPS accuracy color signal (green/amber/red) on the camera screen and stamp
- Exposure slider with reset, plus a PRO mode panel (focus/exposure lock, zoom readout)
- PDF photo report export from the gallery (cover page + photo pages with captions)
- Gallery map view (photo pins on OpenStreetMap) and gallery search by place, date or file name
- Android home-screen widget — one tap opens the camera
- Smaller, faster app: compressed assets, ARM-only APK, code/resource shrinking
