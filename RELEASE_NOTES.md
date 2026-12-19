## GPS Camera Pro v2.0.5

Stock-camera zoom behaviour, matched to the Realme reference.

### Fixed / improved

- **Stock zoom arc** — pinch (two-finger) zoom no longer shows the circular arc; only the small zoom readout chip updates. The large semicircular arc appears only when sliding on the 1x/2x chips: black dome with fine tick marks, focal labels (0.6, 1, 2, 5, 10, 20), current zoom in yellow at the top-center, fixed focal row below, smooth rotation under the finger, and it disappears back to the chips on release.

## GPS Camera Pro v2.0.4

One-tap updates — the welcome screen now downloads the new version directly.

### Fixed / improved

- **Direct update download** — tapping **Update** in the welcome update popup starts downloading the latest `GPSCameraPro.apk` directly (via Android's browser/download manager), instead of opening the GitHub release page. The release page is only used as a fallback if the direct download can't be opened.

## GPS Camera Pro v2.0.3

Fixes from real phone testing — smoother camera, closer maps, verified metadata.

### Fixed / improved

- **Panels + mode switch** — tapping VIDEO/PHOTO with the PRO or quick panel open dismisses the panel and switches mode.
- **First video entry fixed** — no more black screen / CameraException on first entering VIDEO; smooth entry with graceful retry.
- **Live stamp preview in VIDEO** — the stamp preview now shows in video mode too.
- **Stock zoom dial** — big arc above the 1x/2x chips (bottom-center), slides in on drag/long-press, smooth 0.6x–max zoom, auto-hides. Side dial removed.
- **Tap focus / long-press lock** — tap to focus with no blink; long-press locks AE/AF with a brightness slider by the focus ring; tap elsewhere to unlock.
- **Much closer mini-map** — satellite stamp/preview map at close-up zoom with the pin centered, so the place is identifiable.
- **Fixed watermark** — "GPS Camera Pro" always at the top-right of stamped photos; watermark customize options removed.
- **Verified EXIF** — GPS position/altitude, address, date/time with timezone offset, accuracy, direction, speed, Plus Code, weather, magnetic field, author and software all written and parse-verified.
- **No blink** — opening panels, options, modes, settings return and tap-focus no longer flash the preview.
- **Swipe-dismiss alerts** — top banners can be swiped away left or right.
- **Gallery viewer** — smoother pinch zoom and pan, double-tap zooms to the tapped point and back.
- **Open in gallery** — MediaStore content URI first (ColorOS/Realme friendly), FileProvider fallback.

## GPS Camera Pro v2.0.2

Camera-interface, stamp and startup fixes from real phone testing — closer to the stock camera, with the stamp exactly as previewed.

### Fixed / improved
- **Aspect-ratio viewport interface** — the camera viewport and its controls now follow the selected aspect ratio cleanly, instead of the preview and interface disagreeing about the frame.
- **Live stamp preview** — the stamp is previewed live on the camera screen, so what you see before capture is what gets stamped on the photo.
- **Panels in front** — camera panels now render in front of the preview and stamp, staying fully visible and tappable when opened.
- **Deduplicated settings** — repeated settings entries were removed, so each option now lives in one place only.
- **Full-width stamp, centered pin, more zoomed map** — the stamp spans the full photo width, the mini-map pin sits centered on your position, and the map is zoomed in further for clearer local detail.
- **Quick panel is camera-only** — the quick panel now holds camera options only, with non-camera items moved out of it.
- **Welcome overlap fixed** — welcome-screen elements no longer overlap each other.
- **Reliable update check** — the startup check for a newer release is more dependable, so an available update is not missed.
- **No startup blink** — the brief blink/flash during startup is gone; the welcome screen hands over to the camera cleanly.
- **Realme-style side zoom dial** — zoom now uses a side dial in the style of the Realme stock camera, alongside the lens chips.
- **Stock-camera polish** — further refinements to the camera interface to match stock-camera behaviour and feel.
- **About & Developer on the Settings main page** — About & Developer is now reachable directly from the main Settings page.
- **16:9 default aspect** — fresh installs start in 16:9 like the stock camera; your saved choice is kept.
- **Logo opens About** — tapping the app logo on the camera screen opens About & Developer.

### Install
1. Download `GPSCameraPro.apk` from the **Assets** section below.
2. Open the file and allow **Install unknown apps** if Android asks.
3. Allow **Camera** and **Location** when the app starts (microphone only for video).

## GPS Camera Pro v2.0.1

Fixes from real phone testing — smoother, faster, stock-camera feel.

### Fixed / improved
- **Gallery direct view** — tapping a photo opens a full-screen gallery-style view (swipe between photos, pinch zoom, share/delete/open-in-gallery). No popup. Open in gallery fixed.
- **GPS ready on open** — the welcome screen now gets a GPS fix (and prefetches address/weather) before the camera opens, extending professionally up to a few seconds when needed; never blocks forever offline/denied.
- **Full-screen camera** — preview fills the whole screen width with controls overlaid; opening panels no longer shrinks the preview or garbles the location overlay.
- **PRO panel** — stock-style PRO controls for exposure (EV), focus/exposure lock and zoom. ISO/white-balance/shutter remain device-auto: the camera plugin does not expose them, so they are not faked.
- **Zoom dial** — the dial arc and readout now appear above the 1x/2x chips, like the stock camera.
- **Settings redesigned** — separate pages (Camera, Theme/Customize with all template settings, Map & API, GPS, About/Developer) in a dark glass design. Developer logos are a tappable grid with no link text; GitHub logo fixed.
- **Screenshot black screen fixed** — taking a screenshot no longer reloads/blacks the camera.
- **Smaller stamp** — stamp panel is about a third smaller, competitor-style, with no truncated address or stat values, on all 10 templates.
- **Quick panel** — options professionally arranged in a clean stock-style grid.
- **Launcher icon** — full-bleed logo, no box around it.
- **Errors at the top + no more processing timeout** — alerts show at the top of the screen; photo processing no longer fails on slow GPS/network (falls back to cached position/map).
- **Instant stamping** — map tile and data are prefetched before capture and rendering is optimized, so the stamped photo is ready much faster.

## GPS Camera Pro v2.0.0

A stock-camera feel, satellite maps, and a smarter stamp.

### What's new
- **Welcome screen + new logo** — the app now opens with a branded startup screen (new camera/map-pin logo, real satellite imagery background of the Padma river, Rajshahi, with a slow flyover zoom/pan, slim neon progress bar, iPhone-style liquid-glass status card, white fonts, developer typography logo on transparent background, dynamic © year, ~2 s startup) that checks GitHub for a newer release — if an update is available you get a popup with details and Update/Cancel, and the current version opens automatically if you ignore it. Social links (GitHub/LinkedIn/ORCID/website) live in Settings → About/Developer.
- **Ultrawide + full zoom** — if your phone has an ultrawide rear camera, a 0.6x lens chip appears next to 1x / 2x (and 5x / 10x when your phone supports them). The old 8x zoom cap is gone: you get your device's full zoom range.
- **Zoom dial** — drag on the zoom control (right/up to zoom in, left/down to zoom out) for smooth exponential zoom with a live readout and a focal-stop dial, just like the stock camera. Pinch-to-zoom still works.
- **Stock-camera style UI** — top icon bar (flash, timer, grid, quick settings, settings), VIDEO | PHOTO mode carousel, gallery thumbnail / shutter / flip-camera bottom row.
- **Quick settings panel** — aspect ratio, interval shooting, street/satellite map and stamp orientation, one tap from the camera screen.
- **Aspect ratio** — 1:1, 4:3, 16:9 or Full; the stamped photo is center-cropped to the chosen ratio.
- **Interval shooting** — auto-capture every 3, 5, 10, 30 or 60 seconds with a live shot counter and next-shot countdown. Stops when you switch mode, record video, or leave the app.
- **Satellite map** — street or satellite mini-map on the stamp (Google hybrid with your own key, Esri World Imagery otherwise, no key needed).
- **Correct altitude** — altitude now shows metres above sea level (Open-Meteo elevation) instead of raw GPS ellipsoid height, on the stamp and in EXIF.
- **New stamp card** — map thumbnail on the left, details in the middle, weather / direction / altitude chips on the right, country flag next to the address, and a small "GPS Camera Pro" watermark. All stamp text is in English.
- **Instant preview, no saved toast** — the gallery thumbnail updates the moment you shoot (original first, stamped version swaps in), with a shutter flash; the "Saved" message at the bottom is gone.
- **Stock shutter button** — white ring with a morphing inner disc (white photo / red video / stop square), press animation, shutter sound in general ringer mode and haptic feedback (both toggleable in Settings).
- **Open in your gallery app** — tap the camera thumbnail or any gallery item to open the photo/video in your phone's default gallery (long-press the thumbnail for the in-app gallery).
- **Stamp Editor** — customize everything with a live preview: ten templates (Classic, Compact, Pro, Minimal, Advance, DateTime, Scan Location with big QR, Classic Plus, Reporting with Check In badge, and Navigation Compass with a drawn compass dial, AQI and full sensor grid), stamp position, panel and accent colors, opacity, font size, corner radius, mini-map size, every info field (address, flag, coordinates, Plus Code, date/time, accuracy, altitude, weather, compass, sensors, map, QR, logo, author, note, watermark) on/off, drag-to-reorder fields, custom texts and date/coordinate formats.
- **QR location code (optional)** — a QR code on the stamp that opens the photo's location in Google Maps when scanned.
- **Company logo upload** — your own logo on the stamp instead of the app logo, stored only on your device.
- **GPS accuracy color signal** — green/amber/red accuracy indicator on the camera screen and stamp.
- **Exposure + PRO mode** — exposure slider with reset, plus a PRO mode panel (focus/exposure lock, zoom readout).
- **PDF photo report** — export a PDF report from the gallery (cover page + photo pages with captions).
- **Offline maps** — Settings → Offline maps downloads street + satellite map tiles for a 2/5/10 km area around your GPS position (zoom 13–16, capped at about 600 tiles, estimated size shown before download, progress bar with cancel). Every mini-map/gallery tile is also saved automatically, so stamps keep their map with no internet in areas you have visited or downloaded. Saved size is shown in Settings with a Clear button. Area download uses the free OpenStreetMap/Esri maps; Carto/Google tiles are auto-cached as you use them.
- **Gallery map + search** — photo pins on an OpenStreetMap map view, and gallery search by place, date or file name.
- **Home-screen widget** — an Android widget that opens the camera in one tap.
- **Smaller, faster app** — compressed assets, ARM-only APK (arm/arm64), and code/resource shrinking.
- Everything from v1.5.0 stays: instant capture, video, volume/tap actions, manual address, EXIF metadata, map providers (OpenStreetMap / Carto Voyager / Google Maps) with Save + automatic connection test (Connected / Not connected status), Test connection and Remove for API keys, About & developer.

### Install
1. Download `GPSCameraPro.apk` from the **Assets** section below.
2. Open the file and allow **Install unknown apps** if Android asks.
3. Allow **Camera** and **Location** when the app starts (microphone only for video).

Requires Android 7.0 or newer on an ARM/ARM64 device (the APK does not include x86/x86_64, so most emulators cannot install it). Internet is needed for address, weather/AQI, elevation and the update check; map tiles work offline in downloaded/visited areas, and the camera itself works offline.

### Notes
- Photos, videos, settings, company logo and KML records are stored on your device only. No ads, no account, no analytics or tracking. See PRIVACY.md for the address/weather/AQI/map/update lookups that send your coordinates.
- The v1.5.0 and v1.0.0 releases remain available unchanged.
- Found a bug? Please open an issue on this repository.

### License
Free for noncommercial use under the PolyForm Noncommercial License 1.0.0.
© 2026 Md Tayhid Hasan (https://tayhidofficial.github.io) — the year shown in the app and on the landing page updates automatically.
