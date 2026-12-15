# GPS Camera Pro

GPS Camera Pro is a Flutter camera app for Android that adds a location and trip-information stamp to your photos. Capture a photo with GPS details, review it in the in-app gallery, and export saved locations as a KML file.

## Features

- Live camera preview with flash, zoom, focus, grid, and optional capture timer
- Photo stamps with coordinates, address, Plus Code, altitude, date and time
- Optional compass, magnetic sensor, weather, and map tile on the stamp
- Decimal or DMS coordinate formats; adjustable stamp position, size, and transparency
- Light, dark, or system theme
- In-app photo gallery with selection, sharing, and deletion
- KML export for all photos or selected photos
- JPG output saved on your device; no account required

## Get an Android APK

You can download a build from the repository's [Actions](https://github.com/tayhidofficial/gps-camera-pro/actions) page:

1. Open the latest successful **Build APK** workflow run.
2. Under **Artifacts**, download `GPSCameraPro-apk` and extract the APK.
3. Install the APK on your Android device. Android may ask you to allow installation from your browser or file manager.

To build it yourself, see [Build from source](#build-from-source).

## Build from source

### Requirements

- Flutter stable SDK (Dart 3 or later)
- Android SDK and a connected Android device or emulator
- Bash to run `setup.sh` (on Windows, use Git Bash or WSL with Flutter and Android SDK available)

From the project directory, run:

```bash
bash setup.sh
flutter pub get
dart run flutter_launcher_icons
flutter run
```

To build a release APK locally:

```bash
flutter build apk --release
```

The APK is written to `build/app/outputs/flutter-apk/app-release.apk`.

### Build with GitHub Actions

The **Build APK** workflow runs on pushes to `main` and on version tags. To start a build manually, open **Actions → Build APK → Run workflow**. The workflow uploads an artifact named `GPSCameraPro-apk`. Pushing a tag beginning with `v` also creates a GitHub Release with the APK attached.

## Permissions and data

Camera permission is needed to take photos, and location permission is needed for GPS stamps. Location coordinates are used to look up an address and current weather, and to request the map tile when the map stamp is enabled. Weather is provided by [Open-Meteo](https://open-meteo.com/); map tiles are from [OpenStreetMap](https://www.openstreetmap.org/copyright). These network features require an internet connection and may be unavailable if their services cannot be reached.

Photos and the app's saved gallery are stored on your device. The app does not upload your photos to a server. If you choose to share a photo or KML export, it is shared through Android's share interface.

## License

This project is distributed under the [PolyForm Noncommercial License 1.0.0](LICENSE.md). Review the license before using, modifying, or distributing the project.
