import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/models.dart';

/// Minimal pure-Dart PDF report writer (no pdf package = no size cost).
/// Cover page + one page per photo with a compressed JPEG and caption
/// (file name, date, address, coordinates). Videos are listed on the
/// cover only. Images are recompressed (~1000 px, q70) to keep the
/// report small and generation fast.
class PdfService {
  static Future<void> exportAndShare(List<PhotoRecord> records) async {
    if (records.isEmpty) return;
    final photos = records.where((r) => !r.isVideo).toList();
    final pages = <_Page>[];
    // Cover page.
    final now = DateTime.now();
    pages.add(_Page.text([
      ('GPS Camera Pro — Photo Report', 22, true),
      ('Generated: ${now.toString().substring(0, 16)}', 12, false),
      ('Photos: ${photos.length}', 12, false),
      if (records.any((r) => r.isVideo))
        (
          'Videos (not embedded): ${records.where((r) => r.isVideo).length}',
          12,
          false
        ),
      ('', 12, false),
      for (final r in records.take(30)) ('- ${r.name}  ${r.date}', 10, false),
    ]));
    for (final r in photos) {
      try {
        final jpg = await FlutterImageCompress.compressWithFile(r.path,
            minWidth: 1000, minHeight: 1000, quality: 70);
        if (jpg == null) continue;
        final dims = _jpegSize(jpg);
        if (dims == null) continue;
        pages.add(_Page.photo(jpg, dims.$1, dims.$2, [
          r.name,
          r.date,
          if (r.address.isNotEmpty) r.address,
          'Lat ${r.lat.toStringAsFixed(6)}, Lon ${r.lon.toStringAsFixed(6)}, '
              'Alt ${r.alt.round()} m',
          if (r.note.isNotEmpty) 'Note: ${r.note}',
        ]));
      } catch (_) {
        // Skip unreadable photo, keep the rest of the report.
      }
    }
    final bytes = _build(pages);
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/gps_report_${now.millisecondsSinceEpoch}.pdf');
    await f.writeAsBytes(bytes);
    await Share.shareXFiles([XFile(f.path)],
        text: 'GPS Camera Pro photo report');
  }

  /// Width/height from the JPEG SOF0/SOF2 marker.
  static (int, int)? _jpegSize(Uint8List b) {
    var i = 2;
    while (i + 9 < b.length) {
      if (b[i] != 0xFF) return null;
      final marker = b[i + 1];
      if (marker == 0xD8 ||
          marker == 0x01 ||
          (marker >= 0xD0 && marker <= 0xD9)) {
        i += 2; // standalone markers carry no length field
        continue;
      }
      final len = (b[i + 2] << 8) | b[i + 3];
      if (len < 2) return null;
      if (marker == 0xC0 || marker == 0xC2) {
        final h = (b[i + 5] << 8) | b[i + 6];
        final w = (b[i + 7] << 8) | b[i + 8];
        return (w > 0 && h > 0) ? (w, h) : null;
      }
      i += 2 + len;
    }
    return null;
  }

  /// Word-wrap to [maxChars] (Helvetica metrics approximated
  /// conservatively), hard-splitting long tokens, capped at
  /// [maxLines] with an ellipsis. Long name/address/note can no
  /// longer run off the A4 page edge.
  static List<String> _wrap(String text, int maxChars, int maxLines) {
    final out = <String>[];
    var line = '';
    void push() {
      if (line.isNotEmpty) out.add(line);
      line = '';
    }

    for (final word in text.replaceAll(RegExp(r'\s+'), ' ').split(' ')) {
      var w = word;
      while (w.length > maxChars) {
        if (line.isNotEmpty) push();
        out.add(w.substring(0, maxChars));
        w = w.substring(maxChars);
        if (out.length >= maxLines) break;
      }
      if (out.length >= maxLines) break;
      if (line.isEmpty) {
        line = w;
      } else if (line.length + 1 + w.length <= maxChars) {
        line = '$line $w';
      } else {
        push();
        line = w;
        if (out.length >= maxLines) break;
      }
    }
    if (out.length < maxLines) push();
    if (out.length > maxLines) out.length = maxLines;
    // Ellipsize when anything was dropped.
    final joined = out.join(' ').replaceAll(' ', '');
    final flat = text.replaceAll(RegExp(r'\s+'), '');
    if (out.isNotEmpty && joined.length < flat.length) {
      var last = out.last;
      if (last.length > maxChars - 3) last = last.substring(0, maxChars - 3);
      out[out.length - 1] = '$last...';
    }
    return out.isEmpty ? [''] : out;
  }

  static String _esc(String s) => s
      .replaceAll('\\', r'\\')
      .replaceAll('(', r'\(')
      .replaceAll(')', r'\)')
      .replaceAll(RegExp(r'[^\x20-\x7E]'), '?');

  static Uint8List _build(List<_Page> pages) {
    // A4 portrait in points.
    const pw = 595.0, ph = 842.0, margin = 42.0;
    final objects = <List<int>>[];
    int add(List<int> body) {
      objects.add(body);
      return objects.length; // 1-based object number
    }

    List<int> stream(String dict, List<int> data) => [
          ...latin1.encode('<< $dict /Length ${data.length} >>\nstream\n'),
          ...data,
          ...latin1.encode('\nendstream'),
        ];

    // Reserve 1=Catalog, 2=Pages, 3=Font; page objects follow.
    objects.addAll([[], [], []]);
    final fontObj = 3;
    final pageObjs = <int>[];
    for (final page in pages) {
      final content = StringBuffer();
      int? imgObj;
      if (page.jpg != null) {
        imgObj = add(stream(
            '/Type /XObject /Subtype /Image /Width ${page.iw} '
            '/Height ${page.ih} /ColorSpace /DeviceRGB '
            '/BitsPerComponent 8 /Filter /DCTDecode',
            page.jpg!));
        // Wrap caption first (max 2 lines per field, 10 total) and
        // reserve exactly its height above the bottom margin.
        final caption = <String>[
          for (final line in page.caption) ..._wrap(line, 78, 2),
        ].take(10).toList();
        final availW = pw - 2 * margin;
        final availH = ph - 2 * margin - 24 - caption.length * 16;
        final scale = (availW / page.iw!) < (availH / page.ih!)
            ? availW / page.iw!
            : availH / page.ih!;
        final dw = page.iw! * scale, dh = page.ih! * scale;
        final x = (pw - dw) / 2, y = ph - margin - dh;
        content
            .writeln('q ${dw.toStringAsFixed(1)} 0 0 ${dh.toStringAsFixed(1)} '
                '${x.toStringAsFixed(1)} ${y.toStringAsFixed(1)} cm /Im0 Do Q');
        var ty = y - 24;
        for (final line in caption) {
          content.writeln('BT /F1 11 Tf $margin ${ty.toStringAsFixed(1)} Td '
              '(${_esc(line)}) Tj ET');
          ty -= 16;
        }
      } else {
        var ty = ph - margin - 30;
        cover:
        for (final (text, size, bold) in page.lines) {
          final chars = size >= 22 ? 36 : (size >= 12 ? 68 : 80);
          for (final line in _wrap(text, chars, 2)) {
            if (ty < margin) break cover;
            content.writeln('BT /F1 $size Tf $margin ${ty.toStringAsFixed(1)} '
                'Td (${_esc(line)}) Tj ET');
            ty -= size * (bold ? 1.9 : 1.6);
          }
        }
      }
      final contentObj = add(stream('', latin1.encode(content.toString())));
      final resources = imgObj == null
          ? '<< /Font << /F1 $fontObj 0 R >> >>'
          : '<< /Font << /F1 $fontObj 0 R >> '
              '/XObject << /Im0 $imgObj 0 R >> >>';
      pageObjs.add(add(
          latin1.encode('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $pw $ph] '
              '/Resources $resources /Contents $contentObj 0 R >>')));
    }
    objects[0] = latin1.encode('<< /Type /Catalog /Pages 2 0 R >>');
    objects[1] = latin1.encode('<< /Type /Pages /Kids '
        '[${pageObjs.map((o) => '$o 0 R').join(' ')}] '
        '/Count ${pageObjs.length} >>');
    objects[2] =
        latin1.encode('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');

    final out = BytesBuilder();
    out.add(latin1.encode('%PDF-1.4\n'));
    final offsets = <int>[];
    for (var i = 0; i < objects.length; i++) {
      offsets.add(out.length);
      out.add(latin1.encode('${i + 1} 0 obj\n'));
      out.add(objects[i]);
      out.add(latin1.encode('\nendobj\n'));
    }
    final xref = out.length;
    out.add(latin1.encode('xref\n0 ${objects.length + 1}\n'));
    out.add(latin1.encode('0000000000 65535 f \n'));
    for (final o in offsets) {
      out.add(latin1.encode('${o.toString().padLeft(10, '0')} 00000 n \n'));
    }
    out.add(latin1.encode('trailer\n<< /Size ${objects.length + 1} '
        '/Root 1 0 R >>\nstartxref\n$xref\n%%EOF'));
    return out.toBytes();
  }
}

class _Page {
  final Uint8List? jpg;
  final int? iw, ih;
  final List<String> caption;
  final List<(String, int, bool)> lines;
  _Page.text(this.lines)
      : jpg = null,
        iw = null,
        ih = null,
        caption = const [];
  _Page.photo(this.jpg, this.iw, this.ih, this.caption) : lines = const [];
}
