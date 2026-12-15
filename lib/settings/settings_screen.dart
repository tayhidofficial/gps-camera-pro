import 'package:flutter/material.dart';
import '../services/settings.dart';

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
            style: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
      );

  Widget _card(List<Widget> c) => Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), child: Column(children: c));

  Widget _sw(String t, bool v, void Function(bool) f) =>
      SwitchListTile(title: Text(t), value: v, onChanged: (x) => setState(() => f(x)));

  Widget _dd<T>(String t, T v, Map<T, String> m, void Function(T) f) => ListTile(
        title: Text(t),
        trailing: DropdownButton<T>(
          value: v,
          underline: const SizedBox(),
          items: [for (final e in m.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (x) {
            if (x != null) setState(() => f(x));
          },
        ),
      );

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
                ButtonSegment(value: 0, icon: Icon(Icons.brightness_auto), label: Text('System')),
                ButtonSegment(value: 1, icon: Icon(Icons.light_mode), label: Text('Light')),
                ButtonSegment(value: 2, icon: Icon(Icons.dark_mode), label: Text('Dark')),
              ],
              selected: {s.themeMode},
              onSelectionChanged: (v) {
                setState(() => s.themeMode = v.first);
                s.changed();
              },
            ),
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
          _sw('Stamp at top', s.stampTop, (v) => s.stampTop = v),
          ListTile(title: Text('Font size  ${s.fontSize.toStringAsFixed(1)}x')),
          Slider(value: s.fontSize, min: 0.6, max: 1.6, onChanged: (v) => setState(() => s.fontSize = v)),
          ListTile(title: Text('Background transparency  ${(s.opacity * 100).round()}%')),
          Slider(value: s.opacity, min: 0.1, max: 1, onChanged: (v) => setState(() => s.opacity = v)),
        ]),
        _h('GPS'),
        _card([
          _dd<int>('Location accuracy', s.gpsAccuracy, {0: 'Best', 1: 'High', 2: 'Balanced'}, (v) => s.gpsAccuracy = v),
          _dd<int>('Update interval', s.gpsInterval, {1: '1 s', 2: '2 s', 5: '5 s', 10: '10 s'}, (v) => s.gpsInterval = v),
          _dd<int>('Coordinate format', s.coordFormat, {0: 'Decimal', 1: 'DMS'}, (v) => s.coordFormat = v),
        ]),
        _h('Camera'),
        _card([
          _dd<int>('Photo quality', s.quality, {0: 'High', 1: 'Very high', 2: 'Max'}, (v) => s.quality = v),
          _sw('Grid', s.grid, (v) => s.grid = v),
        ]),
        _h('About'),
        _card(const [
          ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('GPS Camera Pro v1.1.0'),
              subtitle: Text('Ad-free. Photos and data stay on your device (JPG).')),
        ]),
      ]),
    );
  }
}
