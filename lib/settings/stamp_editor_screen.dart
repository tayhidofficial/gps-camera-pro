import 'dart:io';
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/device_service.dart';
import '../services/settings.dart';

/// Full stamp customization: live preview + every field/design control.
/// Changes save automatically and apply to the next photo.
class StampEditorScreen extends StatefulWidget {
  const StampEditorScreen({super.key});
  @override
  State<StampEditorScreen> createState() => _StampEditorScreenState();
}

class _StampEditorScreenState extends State<StampEditorScreen> {
  final _author = TextEditingController(text: settings.author);
  final _note = TextEditingController(text: settings.note);
  final _watermark = TextEditingController(text: settings.watermarkText);

  static const _templates = <(int, String, IconData, String)>[
    (0, 'Classic', Icons.view_agenda_outlined, 'Balanced map + info card'),
    (1, 'Compact', Icons.compress, 'Small, fewer rows'),
    (2, 'Pro', Icons.workspace_premium_outlined, 'Full data with chips'),
    (3, 'Minimal', Icons.remove, 'Only the essentials'),
    (
      4,
      'Advance',
      Icons.dashboard_outlined,
      'Map, stats column, wind/humidity row'
    ),
    (5, 'DateTime', Icons.schedule, 'Huge time with date and address'),
    (6, 'Scan Location', Icons.qr_code_2, 'Big QR code opens the spot'),
    (7, 'Classic Plus', Icons.map_outlined, 'Full-height map, clean panel'),
    (
      8,
      'Reporting',
      Icons.assignment_turned_in_outlined,
      'Green Check In badge + map'
    ),
    (
      9,
      'Navigation Compass',
      Icons.explore_outlined,
      'Compass dial, AQI, full sensor grid'
    ),
  ];

  static const _fieldLabels = {
    'address': 'Address',
    'coords': 'Coordinates',
    'pluscode': 'Plus Code',
    'datetime': 'Date & time',
    'accuracy': 'Accuracy',
    'altitude': 'Altitude',
    'compass': 'Compass',
    'sensor': 'Sensor (magnetic + speed)',
    'weather': 'Weather',
    'author': 'Author',
    'note': 'Note',
  };

  @override
  void dispose() {
    settings.save();
    _author.dispose();
    _note.dispose();
    _watermark.dispose();
    super.dispose();
  }

  void _set(void Function() f, {bool save = true}) {
    setState(f);
    if (save) settings.save();
    settings.changed();
  }

  /// Sample data so the preview shows real stamp text.
  StampData get _sample => StampData()
    ..lat = 24.031856
    ..lon = 89.098959
    ..alt = 15
    ..altIsSeaLevel = true
    ..acc = 6
    ..heading = 135
    ..mag = 42.5
    ..speed = 0
    ..address = 'Bilkada, Rajshahi, Bangladesh'
    ..country = 'Bangladesh'
    ..countryCode = 'BD'
    ..time = '03:15:00 PM'
    ..tz = 'BST'
    ..offset = '+06:00'
    ..author = settings.author.isEmpty ? 'Md Tayhid Hasan' : settings.author
    ..note = settings.note.isEmpty ? 'Site visit' : settings.note
    ..temp = 28
    ..hum = 62
    ..pres = 1012
    ..wind = 9
    ..windDir = 140
    ..aqi = 338;

  Widget _preview() {
    final s = settings;
    final accent = Color(Settings.stampAccentColors[
        s.accentColor.clamp(0, Settings.stampAccentColors.length - 1)]);
    final light = s.panelTheme == 1;
    final text = light ? const Color(0xFF14202B) : Colors.white;
    final rows = _sample.rows(s);
    final compact = s.stampTemplate == 1;
    final font = (compact ? 9.5 : 11.0) * s.fontSize;
    final mapS =
        [34.0, 46.0, 60.0][s.mapSizePref.clamp(0, 2)] * (compact ? 0.8 : 1.0);
    final chips = <(IconData, String)>[
      if (s.stampTemplate == 2 && s.showAccuracy) (Icons.gps_fixed, '±6 m'),
      if (s.showWeather) (Icons.thermostat, '28°C'),
      if (s.showCompass) (Icons.explore, 'SE 135°'),
      if (s.showAltitude) (Icons.terrain, '15 m'),
    ];
    if (s.stampTemplate == 1 || s.stampTemplate == 3) chips.clear();

    final panel = s.stampTemplate >= 4
        ? _newTemplatePanel(s, accent, text)
        : Container(
            width: 330,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: s.panelTheme == 4
                  ? Colors.transparent
                  : Color(Settings.stampPanelColors[s.panelTheme.clamp(0, 4)])
                      .withValues(alpha: s.opacity),
              borderRadius: BorderRadius.circular(s.cornerRadius * 0.55),
              border: Border.all(color: accent.withValues(alpha: 0.35)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (s.showMap) ...[
                Container(
                  width: mapS,
                  height: mapS,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    gradient: const LinearGradient(colors: [
                      Color(0xFFBFE3D0),
                      Color(0xFF8FC7A8),
                      Color(0xFF6FB3C9)
                    ]),
                  ),
                  child: const Icon(Icons.location_on,
                      color: Colors.red, size: 20),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final r in rows)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1),
                        child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(r.$1, size: font + 2, color: accent),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(r.$2,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: text,
                                        fontSize: font,
                                        height: 1.25)),
                              ),
                            ]),
                      ),
                    if (rows.isEmpty)
                      Text('No fields selected',
                          style: TextStyle(color: text, fontSize: font)),
                  ],
                ),
              ),
              if (chips.isNotEmpty || s.showQr) ...[
                const SizedBox(width: 8),
                Column(mainAxisSize: MainAxisSize.min, children: [
                  for (final c in chips)
                    Container(
                      width: 62,
                      margin: const EdgeInsets.only(bottom: 5),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 4),
                      decoration: BoxDecoration(
                        color: (light ? Colors.black : Colors.white)
                            .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Row(children: [
                        Icon(c.$1, size: 13, color: accent),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(c.$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: text,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.bold)),
                        ),
                      ]),
                    ),
                  if (s.showQr)
                    Container(
                      width: 62,
                      height: 62,
                      color: Colors.white,
                      child: const Icon(Icons.qr_code_2,
                          size: 56, color: Colors.black),
                    ),
                ]),
              ],
            ]),
          );

    final wmLabel = s.showWatermark ? s.watermarkText.trim() : '';
    final watermark = (wmLabel.isEmpty && !s.showLogo)
        ? const SizedBox.shrink()
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (s.showLogo) ...[
                s.companyLogoPath.isNotEmpty &&
                        File(s.companyLogoPath).existsSync()
                    ? Image.file(File(s.companyLogoPath),
                        width: 18, height: 18, fit: BoxFit.contain)
                    : Image.asset('assets/logos/logo.png',
                        width: 18, height: 18),
                if (wmLabel.isNotEmpty) const SizedBox(width: 6),
              ],
              if (wmLabel.isNotEmpty)
                Flexible(
                  child: Text(wmLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.bold)),
                ),
            ]),
          );

    final left = s.stampPosition == 0 || s.stampPosition == 2;
    final top = s.stampPosition >= 2;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: Stack(fit: StackFit.expand, children: [
          Image.asset('assets/images/splash_bg.jpg', fit: BoxFit.cover),
          Positioned(
            left: left ? 10 : null,
            right: left ? null : 10,
            top: top ? 10 : null,
            bottom: top ? null : 10,
            child: FittedBox(fit: BoxFit.scaleDown, child: panel),
          ),
          if (s.showQr && s.stampTemplate >= 4 && s.stampTemplate != 6)
            Positioned(
              left: left ? 10 : null,
              right: left ? null : 10,
              top: top ? null : 10,
              bottom: top ? 10 : null,
              child: Container(
                width: 54,
                height: 54,
                color: Colors.white,
                child:
                    const Icon(Icons.qr_code_2, size: 48, color: Colors.black),
              ),
            ),
          Positioned(
            left: 10,
            right: 10,
            top: top ? null : 10,
            bottom: top ? 10 : null,
            child: Align(
              alignment: left ? Alignment.centerRight : Alignment.centerLeft,
              child: watermark,
            ),
          ),
        ]),
      ),
    );
  }

  /// Live-preview approximation of templates 4-9 (structure + sample text;
  /// the rendered stamp uses the same data and toggles).
  Widget _newTemplatePanel(Settings s, Color accent, Color text) {
    final d = _sample;
    final tpl = s.stampTemplate;
    final sub = text.withValues(alpha: 0.85);
    Widget line(String t, {bool bold = false, double size = 10}) => Text(t,
        style: TextStyle(
            color: text,
            fontSize: size,
            fontWeight: bold ? FontWeight.bold : FontWeight.normal,
            height: 1.3),
        maxLines: 2,
        overflow: TextOverflow.ellipsis);
    Widget mapBox(double w, double h) => Container(
          width: w,
          height: h,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            gradient: const LinearGradient(colors: [
              Color(0xFFBFE3D0),
              Color(0xFF8FC7A8),
              Color(0xFF6FB3C9)
            ]),
          ),
          child: const Icon(Icons.location_on, color: Colors.red, size: 20),
        );
    Widget iconLine(IconData ic, String t) =>
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(ic, size: 12, color: accent),
          const SizedBox(width: 3),
          // Bounded (not Flexible): some parents give unbounded width.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(t,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: text, fontSize: 10)),
          ),
        ]);
    final title = s.showAddress
        ? line('${d.address} ${s.showFlag ? d.flag : ''}', bold: true, size: 13)
        : const SizedBox.shrink();
    final info = <Widget>[
      if (s.showAddress) line(d.plusAddress, bold: tpl == 5 || tpl == 6),
      if (s.showCoords) line(d.latLong(s)),
      if ((tpl == 4 || tpl == 9) && s.showPlusCode)
        line('Plus Code : ${d.plus}'),
      if (s.showDateTime) line(tpl == 6 ? d.shortDateTime : d.gmtDateTime),
      if (tpl == 9 && s.showAuthor) line('Author: ${d.author}'),
      if (tpl == 9 && s.showCompass)
        line('Azimuth/Bearing : ${d.heading.toStringAsFixed(2)}°'),
      if (tpl == 9 && d.aqi != null)
        Row(mainAxisSize: MainAxisSize.min, children: [
          line('AQI: '),
          Container(
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                  color: Color(0xFF881337), shape: BoxShape.circle)),
          Flexible(child: line(' ${d.aqi!.round()} (Hazardous)')),
        ]),
      if ((tpl == 5 || tpl == 7 || tpl == 8) && s.showNote) line(d.noteLine),
    ];

    Widget body;
    if (tpl == 4) {
      body = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (s.showMap) ...[mapBox(86, 118), const SizedBox(width: 8)],
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
              title,
              ...info,
              const SizedBox(height: 4),
              Wrap(spacing: 12, children: [
                if (s.showWeather) iconLine(Icons.air, '9.00 km/h'),
                if (s.showWeather) iconLine(Icons.water_drop, '62%'),
                if (s.showAltitude) iconLine(Icons.terrain, '15 m'),
              ]),
            ])),
        const SizedBox(width: 8),
        Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (s.showWeather) iconLine(Icons.thermostat, '28.00° C'),
              const SizedBox(height: 16),
              if (s.showCompass) iconLine(Icons.explore, '135° SE'),
              const SizedBox(height: 16),
              if (s.showSensor) iconLine(Icons.explore, '42.50 µT'),
            ]),
      ]);
    } else if (tpl == 5) {
      body = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Text('03:15 PM',
                  style: TextStyle(
                      color: text, fontSize: 30, fontWeight: FontWeight.bold)),
              Container(
                  width: 3,
                  height: 44,
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  color: const Color(0xFFFFC400)),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      line('18 December 2026', bold: true, size: 15),
                      line('Friday', bold: true, size: 14),
                    ]),
              ),
            ]),
            const SizedBox(height: 4),
            title,
            ...info,
          ]);
    } else if (tpl == 6) {
      body = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [title, ...info])),
        const SizedBox(width: 8),
        Container(
          width: 92,
          height: 92,
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(10)),
          child: const Icon(Icons.qr_code_2, size: 84, color: Colors.black),
        ),
      ]);
    } else if (tpl == 7) {
      body = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (s.showMap) ...[mapBox(92, 118), const SizedBox(width: 8)],
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [title, ...info])),
      ]);
    } else if (tpl == 8) {
      body = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (s.showMap)
          Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 92,
              padding: const EdgeInsets.symmetric(vertical: 5),
              decoration: BoxDecoration(
                  color: const Color(0xFF16A34A),
                  borderRadius: BorderRadius.circular(6)),
              child: const Text('Check In',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.bold)),
            ),
            const SizedBox(height: 6),
            mapBox(92, 82),
          ]),
        if (s.showMap) const SizedBox(width: 8),
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [title, ...info])),
      ]);
    } else {
      // 9 Navigation Compass
      body = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: sub),
            ),
            child: Stack(alignment: Alignment.center, children: [
              Positioned(
                  top: 3,
                  child: Text('N',
                      style: TextStyle(
                          color: Colors.red,
                          fontSize: 11,
                          fontWeight: FontWeight.bold))),
              const Positioned(
                  bottom: 3, child: Text('S', style: TextStyle(fontSize: 11))),
              const Positioned(
                  left: 5, child: Text('W', style: TextStyle(fontSize: 11))),
              const Positioned(
                  right: 5, child: Text('E', style: TextStyle(fontSize: 11))),
              Text('135° SE',
                  style: TextStyle(
                      color: text, fontSize: 12, fontWeight: FontWeight.bold)),
            ]),
          ),
          const SizedBox(height: 6),
          Container(
            width: 104,
            padding: const EdgeInsets.symmetric(vertical: 5),
            decoration: BoxDecoration(
                color: const Color(0xFF6B7280),
                borderRadius: BorderRadius.circular(7)),
            child: const Text('Facing South East',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.bold)),
          ),
        ]),
        const SizedBox(width: 8),
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
              title,
              ...info,
              const SizedBox(height: 4),
              Wrap(spacing: 10, runSpacing: 3, children: [
                if (s.showAltitude) iconLine(Icons.terrain, '15 m'),
                if (s.showWeather) iconLine(Icons.thermostat, '28.00° C'),
                if (s.showSensor) iconLine(Icons.explore, '42.50 µT'),
                if (s.showWeather) iconLine(Icons.air, '9.00 km/h'),
                if (s.showWeather) iconLine(Icons.water_drop, '62%'),
                if (s.showWeather) iconLine(Icons.speed, '1012 hpa'),
                if (s.showAccuracy) iconLine(Icons.my_location, '6 m'),
              ]),
            ])),
      ]);
    }

    return Container(
      width: 356,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: s.panelTheme == 4
            ? Colors.transparent
            : Color(Settings.stampPanelColors[s.panelTheme.clamp(0, 4)])
                .withValues(alpha: s.opacity),
        borderRadius: BorderRadius.circular(s.cornerRadius * 0.55),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: body,
    );
  }

  Widget _h(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
        child: Text(t,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.bold)),
      );

  Widget _card(List<Widget> c) => Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(children: c));

  Widget _sw(String t, bool v, void Function(bool) f) => SwitchListTile(
      title: Text(t), value: v, onChanged: (x) => _set(() => f(x)));

  Widget _chips<T>(Map<T, String> m, T v, void Function(T) f) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in m.entries)
            ChoiceChip(
              label: Text(e.value),
              selected: v == e.key,
              onSelected: (_) => _set(() => f(e.key)),
            ),
        ]),
      );

  /// Choosing a template also applies its content preset; toggles below
  /// can then override anything.
  void _applyTemplate(int t) {
    final s = settings;
    s.stampTemplate = t;
    if (t == 1) {
      // Compact preset
      s.showAddress = s.showCoords = s.showDateTime = true;
      s.showAccuracy = s.showAltitude = true;
      s.showPlusCode = s.showCompass = s.showSensor = false;
      s.showWeather = s.showAuthor = s.showNote = false;
    } else if (t == 3) {
      // Minimal preset
      s.showAddress = s.showCoords = s.showDateTime = true;
      s.showPlusCode = s.showAccuracy = s.showAltitude = false;
      s.showCompass = s.showSensor = s.showWeather = false;
      s.showAuthor = s.showNote = false;
    } else if (t >= 4) {
      // User-supplied designs: dark panel, everything on, then toggles
      // below override. Scan Location forces its QR; DateTime and
      // Navigation Compass have no map in the reference design.
      s.showAddress = s.showCoords = s.showDateTime = true;
      s.showAccuracy = s.showAltitude = s.showPlusCode = true;
      s.showCompass = s.showSensor = s.showWeather = true;
      s.showAuthor = s.showNote = true;
      s.panelTheme = 0;
      if (s.opacity < 0.88) s.opacity = 0.88;
      s.showMap = t == 4 || t == 7 || t == 8;
      if (t == 6) s.showQr = true;
    } else {
      // Classic / Pro preset: everything on
      s.showAddress = s.showCoords = s.showDateTime = true;
      s.showAccuracy = s.showAltitude = s.showPlusCode = true;
      s.showCompass = s.showSensor = s.showWeather = true;
      s.showAuthor = s.showNote = true;
    }
    s.showLocation = true;
  }

  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Reset stamp design?'),
        content:
            const Text('Template, colors, fields and order return to defaults. '
                'Author, note and company logo are kept.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Reset')),
        ],
      ),
    );
    if (ok == true && mounted) {
      _set(() => settings.resetStampDefaults());
      _watermark.text = settings.watermarkText;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = settings;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Customize stamp'),
        actions: [
          IconButton(
            icon: const Icon(Icons.restart_alt),
            tooltip: 'Reset to default',
            onPressed: _reset,
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 28), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: _preview(),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Text('Live preview — changes save automatically.',
              style: TextStyle(fontSize: 12, color: Colors.grey)),
        ),
        _h('Template'),
        _card([
          SizedBox(
            // Grow with system text scale so card text cannot overflow.
            height: MediaQuery.textScalerOf(context).scale(96).clamp(96, 150),
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              children: [
                for (final t in _templates)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _set(() => _applyTemplate(t.$1)),
                      child: Container(
                        width: 148,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: s.stampTemplate == t.$1
                                ? Theme.of(context).colorScheme.primary
                                : Colors.grey.withValues(alpha: 0.4),
                            width: s.stampTemplate == t.$1 ? 2.5 : 1,
                          ),
                          color: s.stampTemplate == t.$1
                              ? Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.10)
                              : null,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Icon(t.$3, size: 18),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(t.$2,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                              ),
                              if (s.stampTemplate == t.$1)
                                const Icon(Icons.check_circle, size: 16),
                            ]),
                            const SizedBox(height: 6),
                            Text(t.$4,
                                style: const TextStyle(
                                    fontSize: 11, color: Colors.grey),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const ListTile(
            dense: true,
            title: Text('Position'),
          ),
          _chips<int>({
            0: 'Bottom-left',
            1: 'Bottom-right',
            2: 'Top-left',
            3: 'Top-right'
          }, s.stampPosition, (v) => s.stampPosition = v),
          const ListTile(
            dense: true,
            title: Text('Orientation'),
          ),
          _chips<int>({0: 'Auto', 1: 'Portrait', 2: 'Landscape'},
              s.stampOrientation, (v) => s.stampOrientation = v),
        ]),
        _h('Design'),
        _card([
          const ListTile(dense: true, title: Text('Panel color')),
          _chips<int>(
              {0: 'Dark', 1: 'Light', 2: 'Blue', 3: 'Green', 4: 'Transparent'},
              s.panelTheme,
              (v) => s.panelTheme = v),
          const ListTile(dense: true, title: Text('Accent color')),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Wrap(spacing: 10, children: [
              for (var i = 0; i < Settings.stampAccentColors.length; i++)
                GestureDetector(
                  onTap: () => _set(() => s.accentColor = i),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: Color(Settings.stampAccentColors[i]),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: s.accentColor == i
                            ? Theme.of(context).colorScheme.primary
                            : Colors.grey.withValues(alpha: 0.4),
                        width: s.accentColor == i ? 3 : 1,
                      ),
                    ),
                    child: s.accentColor == i
                        ? const Icon(Icons.check,
                            size: 18, color: Colors.black54)
                        : null,
                  ),
                ),
            ]),
          ),
          ListTile(title: Text('Panel opacity  ${(s.opacity * 100).round()}%')),
          Slider(
            value: s.opacity.clamp(0.1, 1.0),
            min: 0.1,
            max: 1,
            onChanged: (v) => _set(() => s.opacity = v, save: false),
            onChangeEnd: (_) => s.save(),
          ),
          ListTile(title: Text('Font size  ${s.fontSize.toStringAsFixed(1)}x')),
          Slider(
            value: s.fontSize.clamp(0.6, 1.6),
            min: 0.6,
            max: 1.6,
            onChanged: (v) => _set(() => s.fontSize = v, save: false),
            onChangeEnd: (_) => s.save(),
          ),
          ListTile(title: Text('Corner radius  ${s.cornerRadius.round()}')),
          Slider(
            value: s.cornerRadius.clamp(0, 44),
            min: 0,
            max: 44,
            onChanged: (v) => _set(() => s.cornerRadius = v, save: false),
            onChangeEnd: (_) => s.save(),
          ),
          const ListTile(dense: true, title: Text('Mini-map size')),
          _chips<int>({0: 'Small', 1: 'Medium', 2: 'Large'}, s.mapSizePref,
              (v) => s.mapSizePref = v),
        ]),
        _h('Info fields'),
        _card([
          _sw('Location data (master)', s.showLocation, (v) {
            s.showLocation = v;
            s.showAddress = s.showCoords = s.showPlusCode = v;
            s.showAltitude = s.showAccuracy = v;
          }),
          _sw('Address', s.showAddress, (v) => s.showAddress = v),
          _sw('Country flag', s.showFlag, (v) => s.showFlag = v),
          _sw('Coordinates', s.showCoords, (v) => s.showCoords = v),
          _sw('Plus Code', s.showPlusCode, (v) => s.showPlusCode = v),
          _sw('Date & time', s.showDateTime, (v) => s.showDateTime = v),
          _sw('Accuracy', s.showAccuracy, (v) => s.showAccuracy = v),
          _sw('Altitude', s.showAltitude, (v) => s.showAltitude = v),
          _sw('Weather', s.showWeather, (v) => s.showWeather = v),
          _sw('Compass', s.showCompass, (v) => s.showCompass = v),
          _sw('Sensor data', s.showSensor, (v) => s.showSensor = v),
          _sw('Mini map', s.showMap, (v) => s.showMap = v),
          _sw('QR code (Google Maps link)', s.showQr, (v) => s.showQr = v),
          _sw('Logo / company logo', s.showLogo, (v) => s.showLogo = v),
          _sw('Author', s.showAuthor, (v) => s.showAuthor = v),
          _sw('Note', s.showNote, (v) => s.showNote = v),
          _sw('Watermark text', s.showWatermark, (v) => s.showWatermark = v),
        ]),
        _h('Field order (drag to reorder)'),
        _card([
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: s.fieldOrder.length,
            onReorder: (oldI, newI) => _set(() {
              if (newI > oldI) newI--;
              s.fieldOrder.insert(newI, s.fieldOrder.removeAt(oldI));
            }),
            itemBuilder: (c, i) {
              final k = s.fieldOrder[i];
              return ListTile(
                key: ValueKey(k),
                dense: true,
                leading: const Icon(Icons.drag_handle),
                title: Text(_fieldLabels[k] ?? k),
              );
            },
          ),
        ]),
        _h('Text & formats'),
        _card([
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: TextField(
              controller: _author,
              decoration: const InputDecoration(labelText: 'Author name'),
              onChanged: (v) => _set(() => s.author = v, save: false),
              onSubmitted: (_) => s.save(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: TextField(
              controller: _note,
              decoration:
                  const InputDecoration(labelText: 'Note / custom text'),
              onChanged: (v) => _set(() => s.note = v, save: false),
              onSubmitted: (_) => s.save(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            child: TextField(
              controller: _watermark,
              decoration: const InputDecoration(labelText: 'Watermark text'),
              onChanged: (v) => _set(() => s.watermarkText = v, save: false),
              onSubmitted: (_) => s.save(),
            ),
          ),
          const ListTile(dense: true, title: Text('Date format')),
          _chips<int>({
            0: '18 Dec 2026',
            1: '2026-12-18',
            2: '12/18/2026',
            3: '18/12/2026'
          }, s.dateFormat, (v) => s.dateFormat = v),
          const ListTile(dense: true, title: Text('Coordinate format')),
          _chips<int>({0: 'Decimal', 1: 'DMS'}, s.coordFormat,
              (v) => s.coordFormat = v),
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
                  onPressed: () => _set(() => s.companyLogoPath = ''),
                ),
              FilledButton(
                style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    visualDensity: VisualDensity.compact),
                onPressed: () async {
                  final path = await DeviceService.pickImage();
                  if (path != null && mounted) {
                    _set(() => s.companyLogoPath = path);
                  }
                },
                child: Text(s.companyLogoPath.isEmpty ? 'Upload' : 'Change'),
              ),
            ]),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
          child: OutlinedButton.icon(
            onPressed: _reset,
            icon: const Icon(Icons.restart_alt),
            label: const Text('Reset stamp design to default'),
          ),
        ),
      ]),
    );
  }
}
