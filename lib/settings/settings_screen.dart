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

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  void dispose() {
    settings.save();
    super.dispose();
  }

  Widget _h(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
        child: Text(t,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.bold)),
      );

  Widget _card(List<Widget> c) => Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(children: c));

  Widget _sw(String t, bool v, void Function(bool) f) => SwitchListTile(
      title: Text(t), value: v, onChanged: (x) => setState(() => f(x)));

  Widget _dd<T>(String t, T v, Map<T, String> m, void Function(T) f) =>
      ListTile(
        title: Text(t),
        // Long labels (map provider / template) ellipsize inside a
        // bounded trailing width instead of overflowing the tile.
        trailing: ConstrainedBox(
          constraints:
              BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.52),
          child: DropdownButton<T>(
            value: v,
            isExpanded: true,
            underline: const SizedBox(),
            items: [
              for (final e in m.entries)
                DropdownMenuItem(
                    value: e.key,
                    child: Text(e.value,
                        maxLines: 1, overflow: TextOverflow.ellipsis))
            ],
            onChanged: (x) {
              if (x != null) setState(() => f(x));
            },
          ),
        ),
      );

  Future<void> _open(String url) async {
    var ok = false;
    try {
      ok =
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Could not open link')));
    }
  }

  void _privacyDialog() {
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
              onPressed: () => Navigator.pop(c), child: const Text('Close')),
          FilledButton(
              onPressed: () {
                Navigator.pop(c);
                _open(_privacyUrl);
              },
              child: const Text('Full policy')),
        ],
      ),
    );
  }

  Widget _social(
      String initials, String label, String handle, String url, Color color,
      {String? asset}) {
    return ListTile(
      leading: asset != null
          ? SizedBox(
              width: 40,
              height: 40,
              child: Image.asset(asset, fit: BoxFit.contain),
            )
          : CircleAvatar(
              backgroundColor: color,
              child: Text(initials,
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13)),
            ),
      title: Text(label),
      subtitle: Text(handle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: () => _open(url),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = settings;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        _h('Appearance'),
        _card([
          Padding(
            padding: const EdgeInsets.all(12),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SegmentedButton<int>(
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
                      value: 2,
                      icon: Icon(Icons.dark_mode),
                      label: Text('Dark')),
                ],
                selected: {s.themeMode},
                onSelectionChanged: (v) {
                  setState(() => s.themeMode = v.first);
                  s.changed();
                },
              ),
            ),
          ),
        ]),
        _h('Camera'),
        _card([
          _dd<int>('Photo quality', s.quality,
              {0: 'High', 1: 'Very high', 2: 'Max'}, (v) => s.quality = v),
          _sw('Grid', s.grid, (v) => s.grid = v),
          _sw('Shutter sound', s.shutterSound, (v) => s.shutterSound = v),
          _sw('Haptic feedback', s.haptic, (v) => s.haptic = v),
          _dd<int>(
              'Volume button action',
              s.volumeAction,
              {0: 'Capture photo', 1: 'Control volume', 2: 'Zoom control'},
              (v) => s.volumeAction = v),
          _dd<int>('Screen tap action', s.tapAction,
              {0: 'Focus', 1: 'Capture photo'}, (v) => s.tapAction = v),
          _dd<int>(
              'Aspect ratio',
              s.aspectRatio,
              {0: '1:1', 1: '4:3', 2: '16:9', 3: 'Full'},
              (v) => s.aspectRatio = v),
          _dd<int>(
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
        ]),
        _h('Address'),
        _card([
          _dd<int>('Address mode', s.addressMode,
              {0: 'Auto detect (GPS)', 1: 'Manual'}, (v) => s.addressMode = v),
          if (s.addressMode == 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: TextFormField(
                  initialValue: s.manualAddress,
                  decoration: const InputDecoration(
                      labelText: 'Manual address',
                      hintText: 'e.g. House 12, Road 5, Dhaka'),
                  onChanged: (v) => s.manualAddress = v),
            ),
        ]),
        _h('Map'),
        _card([
          _dd<int>('Map type', s.mapType, {0: 'Street', 1: 'Satellite'},
              (v) => s.mapType = v),
          _dd<int>(
              'Map provider',
              s.mapProvider,
              {
                0: 'OpenStreetMap (free)',
                1: 'Carto Voyager (free key)',
                2: 'Google Maps (own API key)'
              },
              (v) => s.mapProvider = v),
          if (s.mapProvider == 1)
            const _ApiKeySetup(key: ValueKey('carto'), provider: 1),
          if (s.mapProvider == 2)
            const _ApiKeySetup(key: ValueKey('google'), provider: 2),
        ]),
        _h('Offline maps'),
        _card([const _OfflineMaps()]),
        _h('Stamp editor'),
        _card([
          ListTile(
            leading: const Icon(Icons.design_services_outlined),
            title: const Text('Customize stamp'),
            subtitle: const Text(
                'Live preview, templates, colors, every info field, order'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const StampEditorScreen()));
              if (mounted) setState(() {});
            },
          ),
        ]),
        _h('Stamp fields'),
        _card([
          _sw('Mini map', s.showMap, (v) => s.showMap = v),
          _sw('Location data', s.showLocation, (v) {
            s.showLocation = v;
            s.showAddress = s.showCoords = v;
            s.showAltitude = s.showAccuracy = s.showPlusCode = v;
          }),
          _sw('Compass', s.showCompass, (v) => s.showCompass = v),
          _sw('Weather', s.showWeather, (v) => s.showWeather = v),
          _sw('Sensor data', s.showSensor, (v) => s.showSensor = v),
          _sw('Logo', s.showLogo, (v) => s.showLogo = v),
          _sw('QR code (Google Maps link)', s.showQr, (v) => s.showQr = v),
          _sw('Author', s.showAuthor, (v) => s.showAuthor = v),
          _sw('Note', s.showNote, (v) => s.showNote = v),
        ]),
        _h('Author & note'),
        _card([
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: TextFormField(
                initialValue: s.author,
                decoration: const InputDecoration(labelText: 'Author name'),
                onChanged: (v) => s.author = v),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            child: TextFormField(
                initialValue: s.note,
                decoration: const InputDecoration(labelText: 'Note'),
                onChanged: (v) => s.note = v),
          ),
        ]),
        _h('Stamp design'),
        _card([
          _dd<int>(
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
          _dd<int>(
              'Stamp position',
              s.stampPosition,
              {
                0: 'Bottom-left',
                1: 'Bottom-right',
                2: 'Top-left',
                3: 'Top-right'
              },
              (v) => s.stampPosition = v),
          _dd<int>(
              'Stamp orientation',
              s.stampOrientation,
              {0: 'Auto', 1: 'Portrait', 2: 'Landscape'},
              (v) => s.stampOrientation = v),
          ListTile(
            leading: s.companyLogoPath.isNotEmpty &&
                    File(s.companyLogoPath).existsSync()
                ? Image.file(File(s.companyLogoPath),
                    width: 40, height: 40, fit: BoxFit.contain)
                : const Icon(Icons.business_outlined),
            title: const Text('Company logo'),
            subtitle: Text(s.companyLogoPath.isEmpty
                ? 'Shown on the stamp instead of the app logo'
                : 'Custom logo is used on the stamp'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (s.companyLogoPath.isNotEmpty)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 38, minHeight: 38),
                  icon: const Icon(Icons.delete_outline),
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
          ),
          ListTile(title: Text('Font size  ${s.fontSize.toStringAsFixed(1)}x')),
          Slider(
              value: s.fontSize.clamp(0.6, 1.6),
              min: 0.6,
              max: 1.6,
              onChanged: (v) => setState(() => s.fontSize = v)),
          ListTile(
              title: Text('Background opacity  ${(s.opacity * 100).round()}%')),
          Slider(
              value: s.opacity.clamp(0.1, 1.0),
              min: 0.1,
              max: 1,
              onChanged: (v) => setState(() => s.opacity = v)),
        ]),
        _h('GPS'),
        _card([
          _dd<int>('Location accuracy', s.gpsAccuracy,
              {0: 'Best', 1: 'High', 2: 'Balanced'}, (v) => s.gpsAccuracy = v),
          _dd<int>(
              'Update interval',
              s.gpsInterval,
              {1: '1 s', 2: '2 s', 5: '5 s', 10: '10 s'},
              (v) => s.gpsInterval = v),
          _dd<int>('Coordinate format', s.coordFormat, {0: 'Decimal', 1: 'DMS'},
              (v) => s.coordFormat = v),
        ]),
        _h('About'),
        _card([
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('GPS Camera Pro'),
            subtitle: Text(
                'Free GPS stamp camera — No Ads. Photos and data stay on your device.'),
          ),
          ListTile(
            leading: const Icon(Icons.share_outlined),
            title: const Text('Share App'),
            onTap: () => Share.share(
                'GPS Camera Pro — free GPS stamp camera for Android, No Ads.\nDownload: $_releaseUrl'),
          ),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Privacy Policy'),
            onTap: _privacyDialog,
          ),
          const ListTile(
            leading: Icon(Icons.verified_outlined),
            title: Text('App Version'),
            trailing: Text(appVersion),
          ),
        ]),
        _h('Developer'),
        _card([
          ListTile(
            leading: ClipOval(
              child: Image.asset('assets/logos/developer.png',
                  width: 44, height: 44, fit: BoxFit.cover),
            ),
            title: const Text('Md Tayhid Hasan'),
            subtitle: const Text('@tayhidofficial'),
          ),
          _social('', 'GitHub', 'github.com/tayhidofficial', _githubUrl,
              Colors.black87,
              asset: 'assets/logos/github.png'),
          _social('in', 'LinkedIn', 'linkedin.com/in/tayhidofficial',
              _linkedinUrl, const Color(0xFF0A66C2)),
          _social('iD', 'ORCID', 'orcid.org/0009-0000-3300-8736', orcidUrl,
              const Color(0xFFA6CE39)),
          ListTile(
            leading: const CircleAvatar(
              backgroundColor: Color(0xFF0B5FA5),
              child: Icon(Icons.language, color: Colors.white, size: 20),
            ),
            title: const Text('Website'),
            subtitle: const Text('tayhidofficial.github.io',
                maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => _open(websiteUrl),
          ),
        ]),
      ]),
    );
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
    if (mounted) setState(() => _checking = false);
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
              child: const Text('Cancel')),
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Could not open link')));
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
      color = Colors.blue;
      text = 'Checking connection…';
      leading = const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2));
    } else if (_dirty) {
      color = Colors.amber.shade700;
      text = '● Unsaved changes — tap Save to apply and test.';
    } else if (_savedKey.trim().isEmpty) {
      color = Colors.grey;
      text = '○ Not set — OpenStreetMap (free) will be used.';
    } else if (_status == 1) {
      color = Colors.green.shade700;
      text = '● Connected${_when(_statusAt)}';
    } else if (_status == 2) {
      color = Colors.red.shade700;
      text =
          '● Not connected${_statusMsg.isEmpty ? '' : ' — $_statusMsg'}${_when(_statusAt)}';
    } else {
      color = Colors.blueGrey;
      text = '● Saved, not tested yet — tap Test connection.';
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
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
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          controller: _controller,
          obscureText: _obscure,
          enabled: !_checking,
          autocorrect: false,
          enableSuggestions: false,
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
              icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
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
              style: TextButton.styleFrom(foregroundColor: Colors.red),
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
              const Icon(Icons.open_in_new, size: 16),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  _isCarto
                      ? 'Get a free Carto key — carto.com/basemaps/apikey'
                      : 'Get a Google key — enable Maps Static API + billing',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      decoration: TextDecoration.underline),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Settings → Offline maps: pre-download street/satellite tiles around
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
    _cancelled = true; // stop downloading when leaving Settings
    super.dispose();
  }

  Future<void> _loadStats() async {
    await OfflineMapService.pruneIfNeeded();
    final st = await OfflineMapService.stats();
    if (mounted) setState(() => _stats = st);
  }

  void _msg(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Future<Position?> _position() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _msg('Turn on GPS/location to download maps for this area');
        return null;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        _msg('Location permission is needed to download maps for this area');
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
      _msg('Could not get your GPS position — try again outdoors');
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
              child: const Text('Cancel')),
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
    _msg(cancelled
        ? 'Download cancelled — $downloaded tiles saved'
        : failed > 0
            ? 'Saved $downloaded tiles ($skipped already saved, '
                '$failed failed — check internet and retry)'
            : 'Offline maps ready — $downloaded tiles saved'
                '${skipped > 0 ? ', $skipped already saved' : ''}');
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
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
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
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Download maps for this area so the stamp mini-map works '
            'with no internet. Tiles you use are also saved automatically.'),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: [
          for (final r in [2.0, 5.0, 10.0])
            ChoiceChip(
              label: Text('${r.toStringAsFixed(0)} km'),
              selected: _radiusKm == r,
              onSelected: _busy ? null : (_) => setState(() => _radiusKm = r),
            ),
        ]),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Street + satellite'),
          subtitle: const Text(
              'Off = only the current map type. Area download uses the '
              'free OpenStreetMap/Esri maps; Carto/Google tiles are '
              'saved automatically as you use them.'),
          value: _both,
          onChanged: _busy ? null : (v) => setState(() => _both = v),
        ),
        if (_busy && _total > 0) ...[
          LinearProgressIndicator(value: _total == 0 ? null : _done / _total),
          const SizedBox(height: 6),
          Text('Downloading $_done / $_total tiles…'),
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
              style: TextButton.styleFrom(foregroundColor: Colors.red),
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
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ]),
    );
  }
}
