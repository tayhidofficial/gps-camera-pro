import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../app_info.dart';
import '../services/device_service.dart';
import '../services/map_api_service.dart';
import '../services/offline_map_service.dart';
import '../services/settings.dart';
import 'stamp_editor_screen.dart';

const _releaseUrl = releaseUrl;
const _privacyUrl = privacyUrl;
const _githubUrl = githubUrl;
const _linkedinUrl = linkedinUrl;

// Settings always uses the dark glass design (settings-preview-1/2),
// regardless of the app theme chosen inside it.
const _bg = Color(0xFF0D1620);
const _panel = Color(0xFF16232F);
const _cyan = Color(0xFF00D4F5);
const _green = Color(0xFF22C55E);
const _muted = Color(0xFF9FB3C8);
const _value = Color(0xFFA8C8E0);
const _glassFill = Color(0x14FFFFFF); // white 8%
const _glassBorder = Color(0x24FFFFFF); // white 14%

/// Top-of-screen message (errors/info in Settings never use a bottom
/// SnackBar). Local overlay until/unless helpers.dart grows a shared
/// showTopMessage.
OverlayEntry? _topEntry;
Timer? _topTimer;
void _showTopMessage(BuildContext context, String message,
    {bool error = false}) {
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return;
  _topTimer?.cancel();
  _topEntry?.remove();
  final entry = OverlayEntry(
    builder: (c) => Positioned(
      top: MediaQuery.paddingOf(c).top + 12,
      left: 16,
      right: 16,
      child: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: BoxDecoration(
            color: const Color(0xF21B2836),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
                color: error ? const Color(0xFFF87171) : _cyan, width: 1),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 18,
                  offset: Offset(0, 6))
            ],
          ),
          child: Row(children: [
            Icon(error ? Icons.error_outline : Icons.check_circle_outline,
                color: error ? const Color(0xFFF87171) : _green, size: 20),
            const SizedBox(width: 10),
            Expanded(
                child: Text(message,
                    style: const TextStyle(color: Colors.white, fontSize: 14))),
          ]),
        ),
      ),
    ),
  );
  _topEntry = entry;
  overlay.insert(entry);
  _topTimer = Timer(const Duration(milliseconds: 3200), () {
    if (_topEntry == entry) {
      entry.remove();
      _topEntry = null;
    }
  });
}

ThemeData _settingsTheme() => ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: _bg,
      colorScheme: const ColorScheme.dark(
        primary: _cyan,
        onPrimary: Color(0xFF06222B),
        secondary: _green,
        surface: _panel,
        onSurface: Colors.white,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: _bg,
        foregroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
            color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected)
                ? Colors.white
                : const Color(0xFFCBD5E1)),
        trackColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected)
                ? _green
                : const Color(0xFF3A4756)),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      sliderTheme: const SliderThemeData(
        activeTrackColor: _cyan,
        thumbColor: _cyan,
        inactiveTrackColor: Color(0x33FFFFFF),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0x0DFFFFFF),
        labelStyle: const TextStyle(color: _muted),
        hintStyle: const TextStyle(color: Color(0xFF6E8299)),
        helperStyle: const TextStyle(color: _muted),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _glassBorder)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _glassBorder)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _cyan)),
      ),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
              backgroundColor: _cyan,
              foregroundColor: const Color(0xFF06222B),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)))),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
              foregroundColor: _value,
              side: const BorderSide(color: _glassBorder),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)))),
      dialogTheme: DialogThemeData(
        backgroundColor: _panel,
        titleTextStyle: const TextStyle(
            color: Colors.white, fontSize: 19, fontWeight: FontWeight.bold),
        contentTextStyle: const TextStyle(color: _muted, fontSize: 14.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: _glassFill,
        selectedColor: _cyan,
        labelStyle: const TextStyle(color: Colors.white),
        secondaryLabelStyle: const TextStyle(color: Color(0xFF06222B)),
        side: const BorderSide(color: _glassBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );

/// Shared dark-glass building blocks for every Settings page.
mixin _SettingsUi<T extends StatefulWidget> on State<T> {
  @override
  void dispose() {
    settings.save();
    super.dispose();
  }

  Widget shell(String title, List<Widget> children) => Theme(
        data: _settingsTheme(),
        child: Scaffold(
          backgroundColor: _bg,
          appBar: AppBar(title: Text(title)),
          body: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              children: children),
        ),
      );

  Widget h(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 9),
        child: Text(t.toUpperCase(),
            style: const TextStyle(
                color: _cyan,
                fontSize: 13,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.8)),
      );

  Widget glass(Widget child,
          {EdgeInsetsGeometry padding =
              const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          VoidCallback? onTap}) =>
      Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: _glassFill,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: _glassBorder),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(padding: padding, child: child),
          ),
        ),
      );

  Widget sw(String t, bool v, void Function(bool) f) => glass(
        Row(children: [
          Expanded(
              child: Text(t,
                  style: const TextStyle(color: Colors.white, fontSize: 16))),
          Switch(value: v, onChanged: (x) => setState(() => f(x))),
        ]),
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
        onTap: () => setState(() => f(!v)),
      );

  Widget dd<T2>(String t, T2 v, Map<T2, String> m, void Function(T2) f) =>
      glass(
        Row(children: [
          Expanded(
              child: Text(t,
                  style: const TextStyle(color: Colors.white, fontSize: 16))),
          ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.5),
            child: DropdownButton<T2>(
              value: v,
              isExpanded: true,
              alignment: Alignment.centerRight,
              underline: const SizedBox(),
              dropdownColor: _panel,
              borderRadius: BorderRadius.circular(16),
              icon: const Icon(Icons.arrow_drop_down, color: _muted),
              style: const TextStyle(color: _value, fontSize: 15),
              selectedItemBuilder: (c) => [
                for (final e in m.entries)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(e.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _value, fontSize: 15)),
                  )
              ],
              items: [
                for (final e in m.entries)
                  DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white)))
              ],
              onChanged: (x) {
                if (x != null) setState(() => f(x));
              },
            ),
          ),
        ]),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      );

  Widget field(String label, String initial, void Function(String) f,
          {String? hint}) =>
      glass(
        TextFormField(
          initialValue: initial,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(labelText: label, hintText: hint),
          onChanged: f,
        ),
        padding: const EdgeInsets.all(12),
      );

  Widget actionRow(IconData icon, String title,
          {String? subtitle, String? trailing, VoidCallback? onTap}) =>
      glass(
        Row(children: [
          Icon(icon, color: _cyan, size: 22),
          const SizedBox(width: 14),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(color: Colors.white, fontSize: 16)),
              if (subtitle != null)
                Text(subtitle,
                    style: const TextStyle(color: _muted, fontSize: 13)),
            ]),
          ),
          if (trailing != null)
            Text(trailing, style: const TextStyle(color: _value, fontSize: 15))
          else if (onTap != null)
            const Icon(Icons.chevron_right, color: _muted),
        ]),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        onTap: onTap,
      );

  Future<void> openLink(String url) async {
    var ok = false;
    try {
      ok =
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) {
      _showTopMessage(context, 'Could not open link', error: true);
    }
  }

  void privacyDialog() {
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Privacy Policy'),
        content: const SingleChildScrollView(
          child: Text(
              'GPS Camera Pro is free with No Ads. Photos, videos, settings and records '
              'stay on your device.\n\n'
              'Your coordinates are sent only to look up the address (OpenStreetMap '
              'Nominatim, or your device geocoder as a fallback), weather, elevation '
              'and air quality/AQI (Open-Meteo), and map tiles (OpenStreetMap/Esri, '
              'or Carto/Google if you add your own key). The welcome screen also '
              'checks GitHub for a newer release (no location is sent). '
              'No ads, no account, no analytics or tracking, and the developer '
              'does not collect or sell your data; lookup providers receive your '
              'coordinates and IP address under their own policies.\n\n'
              'Your company logo, API keys, settings, photos, videos, records and '
              'offline map tiles (downloaded once, then used with no internet) '
              'are stored on your device only. The home-screen widget only opens '
              'the camera.\n\n'
              'Location, camera and microphone permissions are used only for capturing '
              'stamped photos and videos.'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Close', style: TextStyle(color: _muted))),
          FilledButton(
              onPressed: () {
                Navigator.pop(c);
                openLink(_privacyUrl);
              },
              child: const Text('Full policy')),
        ],
      ),
    );
  }
}

/// Settings home: category tiles, each opening its own page.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with _SettingsUi {
  Widget _category(IconData icon, String title, String subtitle, Widget page) =>
      glass(
        Row(children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: _cyan.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: _cyan.withValues(alpha: 0.35)),
            ),
            child: Icon(icon, color: _cyan, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(subtitle,
                  style: const TextStyle(color: _muted, fontSize: 13)),
            ]),
          ),
          const Icon(Icons.chevron_right, color: _muted),
        ]),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        onTap: () async {
          await Navigator.push(
              context, MaterialPageRoute(builder: (_) => page));
          settings.save();
          if (mounted) setState(() {});
        },
      );

  @override
  Widget build(BuildContext context) => shell('Settings', [
        const SizedBox(height: 8),
        _category(
            Icons.photo_camera_outlined,
            'Camera',
            'Quality, grid, shutter, actions, interval',
            const _CameraSettingsPage()),
        _category(
            Icons.palette_outlined,
            'Theme & Customize',
            'Theme, stamp editor, fields, design, author',
            const _CustomizeSettingsPage()),
        _category(Icons.map_outlined, 'Map & API',
            'Map provider, API keys, offline maps', const _MapSettingsPage()),
        _category(Icons.gps_fixed, 'GPS', 'Accuracy, coordinates, address',
            const _GpsSettingsPage()),
        _category(Icons.info_outline, 'About & Developer',
            'Version, share, privacy, developer', const _AboutSettingsPage()),
      ]);
}

class _CameraSettingsPage extends StatefulWidget {
  const _CameraSettingsPage();
  @override
  State<_CameraSettingsPage> createState() => _CameraSettingsPageState();
}

class _CameraSettingsPageState extends State<_CameraSettingsPage>
    with _SettingsUi {
  @override
  Widget build(BuildContext context) {
    final s = settings;
    return shell('Camera', [
      h('Camera'),
      dd<int>('Photo quality', s.quality, {0: 'High', 1: 'Very high', 2: 'Max'},
          (v) => s.quality = v),
      sw('Grid', s.grid, (v) => s.grid = v),
      sw('Shutter sound', s.shutterSound, (v) => s.shutterSound = v),
      sw('Haptic feedback', s.haptic, (v) => s.haptic = v),
      dd<int>(
          'Volume button action',
          s.volumeAction,
          {0: 'Capture photo', 1: 'Control volume', 2: 'Zoom control'},
          (v) => s.volumeAction = v),
      dd<int>('Screen tap action', s.tapAction,
          {0: 'Focus', 1: 'Capture photo'}, (v) => s.tapAction = v),
      dd<int>('Aspect ratio', s.aspectRatio,
          {0: '1:1', 1: '4:3', 2: '16:9', 3: 'Full'}, (v) => s.aspectRatio = v),
      dd<int>(
          'Interval shooting',
          s.intervalSec,
          {
            0: 'Off',
            3: 'Every 3 s',
            5: 'Every 5 s',
            10: 'Every 10 s',
            30: 'Every 30 s',
            60: 'Every 60 s'
          },
          (v) => s.intervalSec = v),
    ]);
  }
}

class _CustomizeSettingsPage extends StatefulWidget {
  const _CustomizeSettingsPage();
  @override
  State<_CustomizeSettingsPage> createState() => _CustomizeSettingsPageState();
}

class _CustomizeSettingsPageState extends State<_CustomizeSettingsPage>
    with _SettingsUi {
  Widget _slider(String label, String value, double v, double min, double max,
          void Function(double) f) =>
      glass(
        Column(children: [
          Row(children: [
            Expanded(
                child: Text(label,
                    style: const TextStyle(color: Colors.white, fontSize: 16))),
            Text(value, style: const TextStyle(color: _value, fontSize: 15)),
          ]),
          Slider(
              value: v.clamp(min, max),
              min: min,
              max: max,
              onChanged: (x) => setState(() => f(x))),
        ]),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      );

  @override
  Widget build(BuildContext context) {
    final s = settings;
    return shell('Theme & Customize', [
      h('Appearance'),
      glass(
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SegmentedButton<int>(
              style: SegmentedButton.styleFrom(
                backgroundColor: const Color(0x0DFFFFFF),
                foregroundColor: _muted,
                selectedBackgroundColor: _cyan,
                selectedForegroundColor: const Color(0xFF06222B),
                side: const BorderSide(color: _glassBorder),
              ),
              segments: const [
                ButtonSegment(
                    value: 0,
                    icon: Icon(Icons.brightness_auto),
                    label: Text('System')),
                ButtonSegment(
                    value: 1,
                    icon: Icon(Icons.light_mode),
                    label: Text('Light')),
                ButtonSegment(
                    value: 2, icon: Icon(Icons.dark_mode), label: Text('Dark')),
              ],
              selected: {s.themeMode},
              onSelectionChanged: (v) {
                setState(() => s.themeMode = v.first);
                s.changed();
              },
            ),
          ),
        ),
        padding: const EdgeInsets.all(12),
      ),
      h('Stamp editor'),
      actionRow(Icons.design_services_outlined, 'Customize stamp',
          subtitle: 'Live preview, templates, colors, every info field, order',
          onTap: () async {
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => const StampEditorScreen()));
        if (mounted) setState(() {});
      }),
      h('Stamp fields'),
      sw('Mini map', s.showMap, (v) => s.showMap = v),
      sw('Location data', s.showLocation, (v) {
        s.showLocation = v;
        s.showAddress = s.showCoords = v;
        s.showAltitude = s.showAccuracy = s.showPlusCode = v;
      }),
      sw('Compass', s.showCompass, (v) => s.showCompass = v),
      sw('Weather', s.showWeather, (v) => s.showWeather = v),
      sw('Sensor data', s.showSensor, (v) => s.showSensor = v),
      sw('Logo', s.showLogo, (v) => s.showLogo = v),
      sw('QR code (Google Maps link)', s.showQr, (v) => s.showQr = v),
      sw('Author', s.showAuthor, (v) => s.showAuthor = v),
      sw('Note', s.showNote, (v) => s.showNote = v),
      h('Author & note'),
      field('Author name', s.author, (v) => s.author = v),
      field('Note', s.note, (v) => s.note = v),
      h('Stamp design'),
      dd<int>(
          'Stamp template',
          s.stampTemplate,
          {
            0: 'Classic',
            1: 'Compact',
            2: 'Pro',
            3: 'Minimal',
            4: 'Advance',
            5: 'DateTime',
            6: 'Scan Location',
            7: 'Classic Plus',
            8: 'Reporting',
            9: 'Navigation Compass'
          },
          (v) => s.stampTemplate = v),
      dd<int>(
          'Stamp position',
          s.stampPosition,
          {0: 'Bottom-left', 1: 'Bottom-right', 2: 'Top-left', 3: 'Top-right'},
          (v) => s.stampPosition = v),
      dd<int>(
          'Stamp orientation',
          s.stampOrientation,
          {0: 'Auto', 1: 'Portrait', 2: 'Landscape'},
          (v) => s.stampOrientation = v),
      glass(
        Row(children: [
          if (s.companyLogoPath.isNotEmpty &&
              File(s.companyLogoPath).existsSync())
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.file(File(s.companyLogoPath),
                  width: 40, height: 40, fit: BoxFit.contain),
            )
          else
            const Icon(Icons.business_outlined, color: _cyan, size: 24),
          const SizedBox(width: 14),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Company logo',
                  style: TextStyle(color: Colors.white, fontSize: 16)),
              Text(
                  s.companyLogoPath.isEmpty
                      ? 'Shown on the stamp instead of the app logo'
                      : 'Custom logo is used on the stamp',
                  style: const TextStyle(color: _muted, fontSize: 13)),
            ]),
          ),
          if (s.companyLogoPath.isNotEmpty)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.delete_outline, color: Color(0xFFF87171)),
              tooltip: 'Remove company logo',
              onPressed: () => setState(() => s.companyLogoPath = ''),
            ),
          FilledButton(
            style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                visualDensity: VisualDensity.compact),
            onPressed: () async {
              final path = await DeviceService.pickImage();
              if (path != null && mounted) {
                setState(() => s.companyLogoPath = path);
              }
            },
            child: Text(s.companyLogoPath.isEmpty ? 'Upload' : 'Change'),
          ),
        ]),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      _slider('Font size', '${s.fontSize.toStringAsFixed(1)}x', s.fontSize, 0.6,
          1.6, (v) => s.fontSize = v),
      _slider('Background opacity', '${(s.opacity * 100).round()}%', s.opacity,
          0.1, 1.0, (v) => s.opacity = v),
    ]);
  }
}

class _MapSettingsPage extends StatefulWidget {
  const _MapSettingsPage();
  @override
  State<_MapSettingsPage> createState() => _MapSettingsPageState();
}

class _MapSettingsPageState extends State<_MapSettingsPage> with _SettingsUi {
  @override
  Widget build(BuildContext context) {
    final s = settings;
    return shell('Map & API', [
      h('Map'),
      dd<int>('Map type', s.mapType, {0: 'Street', 1: 'Satellite'},
          (v) => s.mapType = v),
      dd<int>(
          'Map provider',
          s.mapProvider,
          {
            0: 'OpenStreetMap (free)',
            1: 'Carto Voyager (free key)',
            2: 'Google Maps (own API key)'
          },
          (v) => s.mapProvider = v),
      if (s.mapProvider == 1)
        glass(const _ApiKeySetup(key: ValueKey('carto'), provider: 1),
            padding: EdgeInsets.zero),
      if (s.mapProvider == 2)
        glass(const _ApiKeySetup(key: ValueKey('google'), provider: 2),
            padding: EdgeInsets.zero),
      h('Offline maps'),
      glass(const _OfflineMaps(), padding: EdgeInsets.zero),
    ]);
  }
}

class _GpsSettingsPage extends StatefulWidget {
  const _GpsSettingsPage();
  @override
  State<_GpsSettingsPage> createState() => _GpsSettingsPageState();
}

class _GpsSettingsPageState extends State<_GpsSettingsPage> with _SettingsUi {
  @override
  Widget build(BuildContext context) {
    final s = settings;
    return shell('GPS', [
      h('GPS'),
      dd<int>('Location accuracy', s.gpsAccuracy,
          {0: 'Best', 1: 'High', 2: 'Balanced'}, (v) => s.gpsAccuracy = v),
      dd<int>('Update interval', s.gpsInterval,
          {1: '1 s', 2: '2 s', 5: '5 s', 10: '10 s'}, (v) => s.gpsInterval = v),
      dd<int>('Coordinate format', s.coordFormat, {0: 'Decimal', 1: 'DMS'},
          (v) => s.coordFormat = v),
      h('Address'),
      dd<int>('Address mode', s.addressMode,
          {0: 'Auto detect (GPS)', 1: 'Manual'}, (v) => s.addressMode = v),
      if (s.addressMode == 1)
        field('Manual address', s.manualAddress, (v) => s.manualAddress = v,
            hint: 'e.g. House 12, Road 5, Dhaka'),
    ]);
  }
}

class _AboutSettingsPage extends StatefulWidget {
  const _AboutSettingsPage();
  @override
  State<_AboutSettingsPage> createState() => _AboutSettingsPageState();
}

class _AboutSettingsPageState extends State<_AboutSettingsPage>
    with _SettingsUi {
  /// Logo tile: logo in a circle, label under it, no URL text shown.
  Widget _logoTile(String label, Widget circle, String url) => Expanded(
        child: glass(
          Column(children: [
            circle,
            const SizedBox(height: 8),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 12.5)),
          ]),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
          onTap: () => openLink(url),
        ),
      );

  Widget _circle(Color color, Widget child, {bool border = false}) => Container(
        width: 54,
        height: 54,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: border ? Border.all(color: _glassBorder) : null,
        ),
        alignment: Alignment.center,
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    return shell('About & Developer', [
      h('About'),
      actionRow(Icons.info_outline, 'GPS Camera Pro',
          subtitle:
              'Free GPS stamp camera — No Ads. Photos and data stay on your device.',
          trailing: 'v$appVersion'),
      actionRow(Icons.share_outlined, 'Share App',
          onTap: () => Share.share(
              'GPS Camera Pro — free GPS stamp camera for Android, No Ads.\nDownload: $_releaseUrl')),
      actionRow(Icons.privacy_tip_outlined, 'Privacy Policy',
          onTap: privacyDialog),
      actionRow(Icons.verified_outlined, 'App Version', trailing: appVersion),
      h('Developer'),
      glass(
        Row(children: [
          Image.asset('assets/logos/developer.png',
              width: 76, height: 76, fit: BoxFit.contain),
          const SizedBox(width: 14),
          const Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Md Tayhid Hasan',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.bold)),
              SizedBox(height: 3),
              Text('@tayhidofficial',
                  style: TextStyle(color: _cyan, fontSize: 14.5)),
            ]),
          ),
        ]),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _logoTile(
            'GitHub',
            _circle(
                const Color(0xFF1B2836),
                Padding(
                  padding: const EdgeInsets.all(11),
                  child: Image.asset('assets/logos/github.png',
                      fit: BoxFit.contain),
                ),
                border: true),
            _githubUrl),
        const SizedBox(width: 10),
        _logoTile(
            'LinkedIn',
            _circle(
                const Color(0xFF0A66C2),
                const Text('in',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.bold))),
            _linkedinUrl),
        const SizedBox(width: 10),
        _logoTile(
            'ORCID',
            _circle(
                const Color(0xFFA6CE39),
                const Text('iD',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.bold))),
            orcidUrl),
        const SizedBox(width: 10),
        _logoTile(
            'Portfolio',
            _circle(const Color(0xFF0B5FA5),
                const Icon(Icons.language, color: Colors.white, size: 26)),
            websiteUrl),
      ]),
    ]);
  }
}

/// API-key setup for one map provider (1 = Carto, 2 = Google):
/// paste key → Save → automatic connection test → ● Connected /
/// ● Not connected status (persisted), with Test again and Remove.
/// Only the SAVED key is ever used by the stamp; unsaved edits do
/// nothing until Save is tapped.
class _ApiKeySetup extends StatefulWidget {
  final int provider;
  const _ApiKeySetup({super.key, required this.provider});
  @override
  State<_ApiKeySetup> createState() => _ApiKeySetupState();
}

class _ApiKeySetupState extends State<_ApiKeySetup> {
  late final TextEditingController _controller;
  bool _obscure = true;
  bool _checking = false;

  bool get _isCarto => widget.provider == 1;
  String get _name => _isCarto ? 'Carto' : 'Google Maps';
  String get _savedKey => _isCarto ? settings.cartoKey : settings.googleKey;
  int get _status => _isCarto ? settings.cartoStatus : settings.googleStatus;
  int get _statusAt =>
      _isCarto ? settings.cartoStatusAt : settings.googleStatusAt;
  String get _statusMsg =>
      _isCarto ? settings.cartoStatusMsg : settings.googleStatusMsg;
  bool get _dirty => _controller.text.trim() != _savedKey.trim();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _savedKey);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _setKey(String key, int status, String msg, int at) {
    if (_isCarto) {
      settings.cartoKey = key;
      settings.cartoStatus = status;
      settings.cartoStatusMsg = msg;
      settings.cartoStatusAt = at;
    } else {
      settings.googleKey = key;
      settings.googleStatus = status;
      settings.googleStatusMsg = msg;
      settings.googleStatusAt = at;
    }
  }

  Future<void> _save() async {
    final key = _controller.text.trim();
    _controller.text = key;
    _setKey(key, 0, '', 0);
    await settings.save();
    if (!mounted) return;
    setState(() {});
    if (key.isNotEmpty) await _test();
  }

  Future<void> _test() async {
    final key = _savedKey.trim();
    if (key.isEmpty || _checking) return;
    setState(() => _checking = true);
    final result = _isCarto
        ? await MapApiService.testCarto(key)
        : await MapApiService.testGoogle(key);
    // Key may have been removed while the test was running.
    if (_savedKey.trim() == key) {
      _setKey(key, result.ok ? 1 : 2, result.message,
          DateTime.now().millisecondsSinceEpoch);
      await settings.save();
    }
    if (mounted) {
      setState(() => _checking = false);
      if (!result.ok) {
        _showTopMessage(context, '$_name not connected — ${result.message}',
            error: true);
      }
    }
  }

  Future<void> _remove() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Remove $_name API key?'),
        content: const Text(
            'The stamp mini-map will fall back to free OpenStreetMap.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel', style: TextStyle(color: _muted))),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Remove')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    _controller.clear();
    _setKey('', 0, '', 0);
    await settings.save();
    if (mounted) setState(() {});
  }

  Future<void> _open(String url) async {
    var ok = false;
    try {
      ok =
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) {
      _showTopMessage(context, 'Could not open link', error: true);
    }
  }

  String _when(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return ' · tested ${d.day} ${months[d.month - 1]} $hh:$mm';
  }

  Widget _statusLine() {
    final Color color;
    final String text;
    Widget? leading;
    if (_checking) {
      color = _cyan;
      text = 'Checking connection…';
      leading = const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: _cyan));
    } else if (_dirty) {
      color = const Color(0xFFFBBF24);
      text = '● Unsaved changes — tap Save to apply and test.';
    } else if (_savedKey.trim().isEmpty) {
      color = _muted;
      text = '○ Not set — OpenStreetMap (free) will be used.';
    } else if (_status == 1) {
      color = const Color(0xFF4ADE80);
      text = '● Connected${_when(_statusAt)}';
    } else if (_status == 2) {
      color = const Color(0xFFF87171);
      text =
          '● Not connected${_statusMsg.isEmpty ? '' : ' — $_statusMsg'}${_when(_statusAt)}';
    } else {
      color = _value;
      text = '● Saved, not tested yet — tap Test connection.';
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(children: [
        if (leading != null) ...[leading, const SizedBox(width: 10)],
        Expanded(
            child: Text(text,
                style: TextStyle(color: color, fontWeight: FontWeight.w600))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSaved = _savedKey.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          controller: _controller,
          obscureText: _obscure,
          enabled: !_checking,
          autocorrect: false,
          enableSuggestions: false,
          style: const TextStyle(color: Colors.white),
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (_dirty && !_checking) _save();
          },
          decoration: InputDecoration(
            labelText: _isCarto ? 'Carto API key' : 'Google Maps API key',
            hintText: _isCarto
                ? 'Paste your free Carto key'
                : 'Paste your Static Maps API key',
            helperText: _isCarto
                ? 'Free by email, no card. Stored on this device only.'
                : 'Uses your own Google billing. Stored on this device only.',
            suffixIcon: IconButton(
              icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off,
                  color: _muted),
              tooltip: _obscure ? 'Show key' : 'Hide key',
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
        ),
        const SizedBox(height: 10),
        _statusLine(),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            onPressed: (_dirty && !_checking) ? _save : null,
            icon: const Icon(Icons.save_outlined, size: 18),
            label: const Text('Save'),
          ),
          OutlinedButton.icon(
            onPressed: (hasSaved && !_dirty && !_checking) ? _test : null,
            icon: const Icon(Icons.wifi_tethering, size: 18),
            label: const Text('Test connection'),
          ),
          if (hasSaved)
            TextButton.icon(
              onPressed: _checking ? null : _remove,
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('Remove'),
              style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFF87171)),
            ),
        ]),
        const SizedBox(height: 4),
        InkWell(
          onTap: () => _open(_isCarto
              ? 'https://carto.com/basemaps/apikey'
              : 'https://console.cloud.google.com/google/maps-apis/credentials'),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.open_in_new, size: 16, color: _cyan),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  _isCarto
                      ? 'Get a free Carto key'
                      : 'Get a Google key — enable Maps Static API + billing',
                  style: const TextStyle(
                      color: _cyan, decoration: TextDecoration.underline),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Map & API → Offline maps: pre-download street/satellite tiles around
/// the current GPS position so stamp mini-maps work with no internet.
/// Bulk download covers the free OpenStreetMap/Esri layers only;
/// Carto/Google tiles are auto-cached as they are used (their terms do
/// not allow bulk offline download).
class _OfflineMaps extends StatefulWidget {
  const _OfflineMaps();
  @override
  State<_OfflineMaps> createState() => _OfflineMapsState();
}

class _OfflineMapsState extends State<_OfflineMaps> {
  double _radiusKm = 5;
  bool _both = true;
  bool _busy = false;
  bool _cancelled = false;
  int _done = 0, _total = 0;
  (int, int)? _stats; // (tiles, bytes)

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  @override
  void dispose() {
    _cancelled = true; // stop downloading when leaving this page
    super.dispose();
  }

  Future<void> _loadStats() async {
    await OfflineMapService.pruneIfNeeded();
    final st = await OfflineMapService.stats();
    if (mounted) setState(() => _stats = st);
  }

  void _msg(String m, {bool error = false}) {
    if (mounted) _showTopMessage(context, m, error: error);
  }

  Future<Position?> _position() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _msg('Turn on GPS/location to download maps for this area',
            error: true);
        return null;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        _msg('Location permission is needed to download maps for this area',
            error: true);
        return null;
      }
      return await Geolocator.getCurrentPosition(
              locationSettings:
                  const LocationSettings(accuracy: LocationAccuracy.high))
          .timeout(const Duration(seconds: 15),
              onTimeout: () async =>
                  await Geolocator.getLastKnownPosition() ??
                  (throw Exception('no fix')));
    } catch (_) {
      _msg('Could not get your GPS position — try again outdoors', error: true);
      return null;
    }
  }

  Future<void> _download() async {
    setState(() => _busy = true);
    final pos = await _position();
    if (!mounted) return;
    if (pos == null) {
      setState(() => _busy = false);
      return;
    }
    final layers = _both
        ? const ['osm_0', 'esri_1']
        : [settings.mapType == 1 ? 'esri_1' : 'osm_0'];
    final plan =
        OfflineMapService.plan(pos.latitude, pos.longitude, _radiusKm, layers);
    final layerText = _both
        ? 'Street + satellite'
        : (layers.first == 'esri_1' ? 'Satellite' : 'Street');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Download offline maps?'),
        content: Text(
            '$layerText map within ${plan.radiusKm.toStringAsFixed(plan.radiusKm < 1 ? 1 : 0)} km of '
            'you, zoom ${OfflineMapService.minZoom}–${plan.topZoom}.\n\n'
            '${plan.jobs.length} tiles, about '
            '${OfflineMapService.formatBytes(plan.estBytes)} download. '
            'Tiles already saved are skipped. Internet is needed once; '
            'after that the stamp mini-map works offline here.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel', style: TextStyle(color: _muted))),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Download')),
        ],
      ),
    );
    if (!mounted) return;
    if (ok != true) {
      setState(() => _busy = false);
      return;
    }
    setState(() {
      _cancelled = false;
      _done = 0;
      _total = plan.jobs.length;
    });
    final (downloaded, skipped, failed, cancelled) =
        await OfflineMapService.download(
      plan,
      onProgress: (done, total) {
        if (mounted) {
          setState(() {
            _done = done;
            _total = total;
          });
        }
      },
      isCancelled: () => _cancelled,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    await _loadStats();
    _msg(
        cancelled
            ? 'Download cancelled — $downloaded tiles saved'
            : failed > 0
                ? 'Saved $downloaded tiles ($skipped already saved, '
                    '$failed failed — check internet and retry)'
                : 'Offline maps ready — $downloaded tiles saved'
                    '${skipped > 0 ? ', $skipped already saved' : ''}',
        error: failed > 0 && !cancelled);
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Clear offline maps?'),
        content: const Text(
            'All downloaded and auto-cached map tiles will be deleted. '
            'Stamp mini-maps will need internet again until tiles are '
            'downloaded or cached again.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel', style: TextStyle(color: _muted))),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFF87171),
                  foregroundColor: const Color(0xFF2B0606)),
              child: const Text('Clear')),
        ],
      ),
    );
    if (ok != true) return;
    await OfflineMapService.clear();
    await _loadStats();
    _msg('Offline maps cleared');
  }

  @override
  Widget build(BuildContext context) {
    final st = _stats;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text(
            'Download maps for this area so the stamp mini-map works '
            'with no internet. Tiles you use are also saved automatically.',
            style: TextStyle(color: Colors.white, fontSize: 15)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: [
          for (final r in [2.0, 5.0, 10.0])
            ChoiceChip(
              label: Text('${r.toStringAsFixed(0)} km'),
              selected: _radiusKm == r,
              checkmarkColor: const Color(0xFF06222B),
              onSelected: _busy ? null : (_) => setState(() => _radiusKm = r),
            ),
        ]),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Street + satellite',
              style: TextStyle(color: Colors.white)),
          subtitle: const Text(
              'Off = only the current map type. Area download uses the '
              'free OpenStreetMap/Esri maps; Carto/Google tiles are '
              'saved automatically as you use them.',
              style: TextStyle(color: _muted)),
          value: _both,
          onChanged: _busy ? null : (v) => setState(() => _both = v),
        ),
        if (_busy && _total > 0) ...[
          LinearProgressIndicator(
              value: _total == 0 ? null : _done / _total,
              color: _cyan,
              backgroundColor: const Color(0x33FFFFFF)),
          const SizedBox(height: 6),
          Text('Downloading $_done / $_total tiles…',
              style: const TextStyle(color: _muted)),
          const SizedBox(height: 6),
        ],
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            onPressed: _busy ? null : _download,
            icon: const Icon(Icons.download_for_offline_outlined, size: 18),
            label: const Text('Download map for this area'),
          ),
          if (_busy && _total > 0)
            OutlinedButton.icon(
              onPressed: () => setState(() => _cancelled = true),
              icon: const Icon(Icons.stop_circle_outlined, size: 18),
              label: const Text('Cancel'),
            ),
          if (!_busy && st != null && st.$1 > 0)
            TextButton.icon(
              onPressed: _clear,
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('Clear offline maps'),
              style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFF87171)),
            ),
        ]),
        const SizedBox(height: 8),
        Text(
          st == null
              ? 'Checking saved maps…'
              : st.$1 == 0
                  ? 'No offline maps saved yet.'
                  : 'Saved on this phone: ${st.$1} tiles · '
                      '${OfflineMapService.formatBytes(st.$2)}',
          style: const TextStyle(color: _muted, fontSize: 13),
        ),
      ]),
    );
  }
}
