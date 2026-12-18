# Privacy Policy — GPS Camera Pro

GPS Camera Pro is free with No Ads, no account, no analytics and no
tracking. Photos, videos, settings and records stay on your device; the
developer does not collect, receive or sell your personal data.

## What leaves your device, and why

To build the stamp, your coordinates (and, as with any internet request, your
IP address) are sent only for these lookups:

- **Address** — reverse geocoding via OpenStreetMap Nominatim
  (`nominatim.openstreetmap.org`); if that fails, your device's built-in
  geocoder is used as a fallback.
- **Weather, sea-level elevation and air quality (AQI)** — Open-Meteo
  (`api.open-meteo.com`, `air-quality-api.open-meteo.com`).
- **Map tiles / mini-map** — OpenStreetMap by default; Esri World Imagery for
  the satellite stamp map and OpenStreetMap tiles in the gallery map view.
  Carto Voyager or Google Static Maps are used only if you select them and add
  your own API key in Settings; that key is then sent to that provider with
  the map request, as the provider requires. If you tap "Download map for
  this area" in Settings → Offline maps, map tiles around your current GPS
  position are downloaded once from OpenStreetMap/Esri and stored on your
  device; tiles the stamp/gallery uses are also cached on the device
  automatically. Cached tiles are then used with no internet and are never
  uploaded anywhere. You can delete them any time with "Clear offline maps".
- **Update check** — the welcome screen asks GitHub
  (`api.github.com/repos/tayhidofficial/gps-camera-pro`) whether a newer
  release exists. No location or photo data is sent with this check.

These third-party services handle the requests under their own privacy
policies. If you are offline, the app still works; address, weather, AQI and
map lookups are simply skipped or served from cache.

## What stays on your device

- Photos, videos, KML/PDF exports (until you share them yourself), settings,
  downloaded/cached offline map tiles,
  author/note/watermark text, manual address, and any Carto/Google API keys
  you enter.
- A company logo you upload is copied into the app's private storage on your
  device and is only drawn onto your stamped photos; it is never uploaded.
- The optional QR code is generated on-device and encodes a Google Maps link
  to the photo's coordinates; it is only shared when you share the photo.
- The Android home-screen widget only opens the camera; it collects and sends
  nothing.

## Permissions and photo metadata

Camera, location and microphone permissions are used only for capturing
stamped photos and videos (microphone only for video). GPS, address,
date/time, weather, compass, sensor, author and note information is embedded
in the metadata (EXIF) of photos you take, on your device — so be aware that
sharing a stamped photo also shares the location shown on it and in its EXIF.

Developer: Md Tayhid Hasan (@tayhidofficial) —
[GitHub](https://github.com/tayhidofficial) ·
[LinkedIn](https://www.linkedin.com/in/tayhidofficial) ·
[ORCID](https://orcid.org/0009-0000-3300-8736)
