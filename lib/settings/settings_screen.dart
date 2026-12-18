import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/settings.dart';

const appVersion = '1.5.0';
const _releaseUrl =
    'https://github.com/tayhidofficial/gps-camera-pro/releases/latest';
const _privacyUrl =
    'https://github.com/tayhidofficial/gps-camera-pro/blob/main/PRIVACY.md';
const _githubUrl = 'https://github.com/tayhidofficial';
const _linkedinUrl = 'https://www.linkedin.com/in/tayhidofficial';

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
        trailing: DropdownButton<T>(
          value: v,
          underline: const SizedBox(),
          items: [
            for (final e in m.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value))
          ],
          onChanged: (x) {
            if (x != null) setState(() => f(x));
          },
        ),
      );

  Future<void> _open(String url) async {
    final ok =
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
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
              'GPS Camera Pro is free and ad-free. Photos, videos, settings and records '
              'stay on your device.\n\n'
              'Your coordinates are sent only to look up the address (reverse geocoding), '
              'weather (Open-Meteo) and the mini-map tile (OpenStreetMap, or Carto/Google if you add your own key) shown on the stamp. '
              'No account is needed, and no personal data is collected, sold or shared by the app.\n\n'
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
      String initials, String label, String handle, String url, Color color) {
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: color,
        child: Text(initials,
            style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 13)),
      ),
      title: Text(label),
      subtitle: Text(handle),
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
                    value: 2, icon: Icon(Icons.dark_mode), label: Text('Dark')),
              ],
              selected: {s.themeMode},
              onSelectionChanged: (v) {
                setState(() => s.themeMode = v.first);
                s.changed();
              },
            ),
          ),
        ]),
        _h('Camera'),
        _card([
          _dd<int>('Photo quality', s.quality,
              {0: 'High', 1: 'Very high', 2: 'Max'}, (v) => s.quality = v),
          _sw('Grid', s.grid, (v) => s.grid = v),
          _dd<int>(
              'Volume button action',
              s.volumeAction,
              {0: 'Capture photo', 1: 'Control volume', 2: 'Zoom control'},
              (v) => s.volumeAction = v),
          _dd<int>('Screen tap action', s.tapAction,
              {0: 'Focus', 1: 'Capture photo'}, (v) => s.tapAction = v),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: TextFormField(
                  initialValue: s.cartoKey,
                  decoration: const InputDecoration(
                      labelText: 'Carto API key',
                      hintText: 'Free key from carto.com/basemaps/apikey',
                      helperText:
                          'Free by email, no card. Empty = OpenStreetMap.'),
                  onChanged: (v) => s.cartoKey = v),
            ),
          if (s.mapProvider == 2)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: TextFormField(
                  initialValue: s.googleKey,
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: 'Google Maps API key',
                      hintText: 'Your Static Maps API key',
                      helperText:
                          'Uses your own Google billing. Empty = OpenStreetMap.'),
                  onChanged: (v) => s.googleKey = v),
            ),
        ]),
        _h('Stamp fields'),
        _card([
          _sw('Mini map', s.showMap, (v) => s.showMap = v),
          _sw('Location data', s.showLocation, (v) => s.showLocation = v),
          _sw('Compass', s.showCompass, (v) => s.showCompass = v),
          _sw('Weather', s.showWeather, (v) => s.showWeather = v),
          _sw('Sensor data', s.showSensor, (v) => s.showSensor = v),
          _sw('Logo', s.showLogo, (v) => s.showLogo = v),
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
              'Stamp orientation',
              s.stampOrientation,
              {0: 'Auto', 1: 'Portrait', 2: 'Landscape'},
              (v) => s.stampOrientation = v),
          _sw('Stamp at top', s.stampTop, (v) => s.stampTop = v),
          ListTile(title: Text('Font size  ${s.fontSize.toStringAsFixed(1)}x')),
          Slider(
              value: s.fontSize,
              min: 0.6,
              max: 1.6,
              onChanged: (v) => setState(() => s.fontSize = v)),
          ListTile(
              title: Text(
                  'Background transparency  ${(s.opacity * 100).round()}%')),
          Slider(
              value: s.opacity,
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
                'Free, ad-free GPS stamp camera. Photos and data stay on your device.'),
          ),
          ListTile(
            leading: const Icon(Icons.share_outlined),
            title: const Text('Share App'),
            onTap: () => Share.share(
                'GPS Camera Pro — free, ad-free GPS stamp camera for Android.\nDownload: $_releaseUrl'),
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
          const ListTile(
            leading: CircleAvatar(child: Icon(Icons.person)),
            title: Text('Md Tayhid Hasan'),
            subtitle: Text('@tayhidofficial'),
          ),
          _social('GH', 'GitHub', 'github.com/tayhidofficial', _githubUrl,
              Colors.black87),
          _social('in', 'LinkedIn', 'linkedin.com/in/tayhidofficial',
              _linkedinUrl, const Color(0xFF0A66C2)),
        ]),
      ]),
    );
  }
}
