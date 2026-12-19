# GPS Camera Pro

**Every photo, stamped with where & when.**

GPS Camera Pro is a free, open-source GPS stamp camera for Android, built for field documentation, site reporting, research and travel. It bakes proof of place into every shot — address with country flag, coordinates, Plus Code, date & time, sea-level altitude, weather, compass, sensors and a live street/satellite mini-map — while feeling like your phone's stock camera.

**Free • Open Source • No Ads** — no account, no tracking, and your photos never leave your device.

[![Latest release](https://img.shields.io/badge/release-v2.0.2-blue)](https://github.com/tayhidofficial/gps-camera-pro/releases/tag/v2.0.2)
[![Download APK](https://img.shields.io/badge/Download-APK-green)](https://github.com/tayhidofficial/gps-camera-pro/releases/download/v2.0.2/GPSCameraPro.apk)
[![Website](https://img.shields.io/badge/Website-Landing%20page-orange)](https://tayhidofficial.github.io/gps-camera-pro/)
[![License](https://img.shields.io/badge/license-PolyForm%20Noncommercial-lightgrey)](LICENSE.md)

- 🌐 **Landing page:** https://tayhidofficial.github.io/gps-camera-pro/
- ⬇️ **Download (v2.0.2):** [GPSCameraPro.apk](https://github.com/tayhidofficial/gps-camera-pro/releases/download/v2.0.2/GPSCameraPro.apk) · [All releases](https://github.com/tayhidofficial/gps-camera-pro/releases)
- 🔒 **Privacy:** [PRIVACY.md](PRIVACY.md)

## What's new in v2.0.2

Camera-interface, stamp and startup fixes from real phone testing — closer to the stock camera, with the stamp exactly as previewed.

1. **Aspect-ratio viewport interface** — the camera viewport and its controls now follow the selected aspect ratio cleanly.
2. **Live stamp preview** — the stamp is previewed live on the camera screen; what you see before capture is what gets stamped.
3. **Panels in front** — camera panels render in front of the preview and stamp, staying fully visible and tappable.
4. **Deduplicated settings** — repeated settings entries removed; each option lives in one place only.
5. **Full-width stamp, centered pin, more zoomed map** — clearer local detail on the mini-map.
6. **Quick panel is camera-only** — non-camera items moved out of the quick panel.
7. **Welcome overlap fixed** — welcome-screen elements no longer overlap.
8. **Reliable update check** — the startup check for a newer release is more dependable.
9. **No startup blink** — the welcome screen hands over to the camera cleanly.
10. **Realme-style side zoom dial** — zoom uses a side dial in the style of the Realme stock camera, alongside the lens chips.
11. **Stock-camera polish** — further refinements to match stock-camera behaviour and feel.
12. **About & Developer on the Settings main page** — reachable directly from the main Settings page.
13. **16:9 default aspect** — fresh installs start in 16:9 like the stock camera; your saved choice is kept.
14. **Logo opens About** — tapping the app logo on the camera screen opens About & Developer.

## Features

### 📷 Camera
- Stock-camera style interface: top icon bar (flash, timer, grid, quick settings, settings), VIDEO | PHOTO carousel, gallery thumbnail / shutter / flip-camera bottom row
- Instant capture — the shutter frees immediately, the original photo is saved first, and the GPS stamp is processed in the background from cached location data
- Ultrawide **0.6x** lens chip (when your phone has an extra rear camera), 1x / 2x / 5x / 10x stops, full device zoom with no artificial cap, Realme-style side zoom dial with live readout, and pinch-to-zoom
- Aspect ratio 1:1 / 4:3 / 16:9 / Full, with the viewport and controls following the selected ratio
- Interval shooting every 3 / 5 / 10 / 30 / 60 seconds with shot counter and countdown
- Video recording (front/rear camera, torch), photo/video switch
- Exposure slider with reset, plus a PRO panel (exposure, focus/exposure lock, zoom readout — ISO/white-balance/shutter stay device-auto, never faked)
- Volume-button action (capture / volume / zoom) and screen-tap action (focus / capture)
- Stock shutter button with press/morph animation, shutter sound in general ringer mode and haptic feedback (both toggleable)
- GPS accuracy color signal — green / amber / red — so you know your fix quality before you shoot
- Welcome screen that loads your GPS fix, address and weather before the camera opens, and checks GitHub for updates (never blocks you offline)

### 🏷️ Stamp, templates & editor
- **10 stamp templates:** Classic, Compact, Pro, Minimal, Advance, DateTime, Scan Location (big QR), Classic Plus, Reporting (green Check-In badge), and Navigation Compass (drawn compass dial, facing direction, azimuth & AQI)
- **Stamp Editor with live preview** — template, stamp position (four corners), panel/accent colors, opacity, font size, corner radius, mini-map size, every info field on/off (address, country flag, coordinates, Plus Code, date/time, accuracy, altitude, weather, compass, sensors, map, QR, logo, author, note, watermark), drag-to-reorder fields, custom author/note/watermark text, date & coordinate formats, reset to default
- Address with country flag, latitude/longitude, Plus Code, date & time with time zone — all stamp text in English
- **Correct altitude** — metres above sea level (Open-Meteo elevation), not raw GPS ellipsoid height, on the stamp and in EXIF
- Weather, humidity, wind, pressure, air quality (AQI), compass heading, magnetic field and sensor data
- Optional **QR code** on the stamp that opens the photo's location in Google Maps when scanned
- **Company logo upload** — your own logo on the stamp instead of the app logo, stored only on your device
- Manual address mode (saved, overrides auto-detect) and stamp orientation Auto / Portrait / Landscape
- **EXIF metadata** embedded in every JPEG: GPS, address, Plus Code, date/time, altitude, accuracy, weather, compass, sensors, author and note

### 🗺️ Maps, offline & API providers
- Street or **satellite** mini-map on the stamp (Esri World Imagery by default for satellite — no key needed)
- Map providers: **OpenStreetMap** (free default), **Carto Voyager** (free key), or **Google Maps** (your own Static Maps API key)
- API key setup done right: paste your key, tap **Save**, and an automatic connection test shows **● Connected / ● Not connected** with the reason — plus Test connection and Remove
- **Offline maps:** download street + satellite tiles for a 2 / 5 / 10 km area around you (zoom 13–16, size shown before download, progress with cancel); every tile the stamp/gallery uses is also auto-cached, so mini-maps keep working with no internet in visited or downloaded areas. Cache size is shown in Settings with a Clear button

### 🖼️ Gallery, reports & sharing
- Direct full-screen photo view — swipe between photos, pinch to zoom, share/delete, or open in your phone's default gallery app
- **Gallery map view** — every photo pinned on an OpenStreetMap map
- **Gallery search** by place, date, note or file name
- **PDF photo report** export (cover page + photo pages with captions) and **KML** export for Google Earth / GIS tools
- Android **home-screen widget** — one tap opens the camera
- Light / Dark / System theme, and a clean, fast, small app (ARM-only APK with code/resource shrinking)

## Install

1. Download **[GPSCameraPro.apk](https://github.com/tayhidofficial/gps-camera-pro/releases/download/v2.0.2/GPSCameraPro.apk)** (latest release: [v2.0.2](https://github.com/tayhidofficial/gps-camera-pro/releases/tag/v2.0.2)).
2. Open the file and allow **Install unknown apps** if Android asks.
3. Allow **Camera** and **Location** when the app starts (microphone only for video).

Requires **Android 7.0 or newer** on an ARM/ARM64 device (the APK does not include x86/x86_64, so most emulators cannot install it). Internet is needed for address, weather/AQI, elevation and the update check; map tiles work offline in downloaded/visited areas, and the camera itself works offline.

## Privacy

GPS Camera Pro has **No Ads, no account, no analytics and no tracking**. Photos, videos, settings, your company logo and API keys are stored only on your device — nothing is uploaded to the developer.

Your coordinates are sent only for the lookups that build the stamp: address (OpenStreetMap Nominatim), weather/elevation/AQI (Open-Meteo), and map tiles (OpenStreetMap/Esri, or Carto/Google only if you add your own key). The welcome screen asks GitHub whether a newer release exists; no location or photo data is sent with that check.

Full details: [PRIVACY.md](PRIVACY.md). Note that stamped photos and EXIF metadata contain your location — share them with that in mind.

## Developer

**Md Tayhid Hasan** (@tayhidofficial)

Student developer from Bangladesh with a passion for technology, research, and open-source innovation.
I build free tools that help people with field documentation, data collection, and digital workflows.
Creator of GPS Camera Pro, an open-source GPS camera application designed for practical field use.
Combining my background in Botany and Computer Science & Technology to create meaningful solutions.
I enjoy exploring software development, GIS, research, and technology-driven projects.
Open to feedback, collaboration, and ideas from the developer community.

- GitHub: https://github.com/tayhidofficial
- LinkedIn: https://www.linkedin.com/in/tayhidofficial
- ORCID: https://orcid.org/0009-0000-3300-8736
- Portfolio: https://tayhidofficial.github.io

Found a bug or have an idea? Please [open an issue](https://github.com/tayhidofficial/gps-camera-pro/issues).

## License

Free for noncommercial use under the [PolyForm Noncommercial License 1.0.0](LICENSE.md).

© Md Tayhid Hasan — the year shown in the app and on the landing page updates automatically.
