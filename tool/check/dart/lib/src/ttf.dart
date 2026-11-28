import 'dart:io';
import 'dart:typed_data';

/// Advance widths and vertical metrics of a TrueType font, enough to measure
/// a line of text without a text engine.
class TtfMetrics {
  TtfMetrics._(
    this._advance,
    this._unitsPerEm,
    this.ascent,
    this.descent,
    this._fallback,
  );

  factory TtfMetrics.load(String path) {
    final data = ByteData.sublistView(File(path).readAsBytesSync());
    final tables = <String, int>{};
    final numTables = data.getUint16(4);
    for (var i = 0; i < numTables; i++) {
      final rec = 12 + 16 * i;
      final tag = String.fromCharCodes([
        for (var k = 0; k < 4; k++) data.getUint8(rec + k),
      ]);
      tables[tag] = data.getUint32(rec + 8);
    }
    final head = tables['head']!;
    final unitsPerEm = data.getUint16(head + 18);
    final hhea = tables['hhea']!;
    final ascender = data.getInt16(hhea + 4);
    final descender = data.getInt16(hhea + 6);
    final numHMetrics = data.getUint16(hhea + 34);
    final hmtx = tables['hmtx']!;
    int advanceOf(int glyph) {
      final i = glyph < numHMetrics ? glyph : numHMetrics - 1;
      return data.getUint16(hmtx + 4 * i);
    }

    final cmap = tables['cmap']!;
    final glyphOf = <int, int>{};
    final n = data.getUint16(cmap + 2);
    int? format4, format12;
    for (var i = 0; i < n; i++) {
      final rec = cmap + 4 + 8 * i;
      final platform = data.getUint16(rec);
      final encoding = data.getUint16(rec + 2);
      final offset = cmap + data.getUint32(rec + 4);
      final format = data.getUint16(offset);
      if (platform == 3 && encoding == 10 && format == 12) format12 = offset;
      if (platform == 3 && encoding == 1 && format == 4) format4 = offset;
    }
    if (format12 != null) {
      final groups = data.getUint32(format12 + 12);
      for (var g = 0; g < groups; g++) {
        final rec = format12 + 16 + 12 * g;
        final start = data.getUint32(rec);
        final end = data.getUint32(rec + 4);
        final glyph = data.getUint32(rec + 8);
        if (end - start > 0x3000) continue;
        for (var c = start; c <= end; c++) {
          glyphOf[c] = glyph + c - start;
        }
      }
    } else if (format4 != null) {
      final segX2 = data.getUint16(format4 + 6);
      final ends = format4 + 14;
      final starts = ends + segX2 + 2;
      final deltas = starts + segX2;
      final ranges = deltas + segX2;
      for (var s = 0; s < segX2 ~/ 2; s++) {
        final end = data.getUint16(ends + 2 * s);
        final start = data.getUint16(starts + 2 * s);
        final delta = data.getInt16(deltas + 2 * s);
        final rangeOffset = data.getUint16(ranges + 2 * s);
        for (var c = start; c <= end && c != 0xFFFF; c++) {
          int glyph;
          if (rangeOffset == 0) {
            glyph = (c + delta) & 0xFFFF;
          } else {
            final at = ranges + 2 * s + rangeOffset + 2 * (c - start);
            glyph = data.getUint16(at);
            if (glyph != 0) glyph = (glyph + delta) & 0xFFFF;
          }
          glyphOf[c] = glyph;
        }
      }
    }
    final advance = <int, int>{
      for (final e in glyphOf.entries) e.key: advanceOf(e.value),
    };
    return TtfMetrics._(
      advance,
      unitsPerEm,
      ascender / unitsPerEm,
      -descender / unitsPerEm,
      advanceOf(0),
    );
  }

  final Map<int, int> _advance;
  final int _unitsPerEm;
  final int _fallback;

  /// Ascent and descent as fractions of the em.
  final double ascent;
  final double descent;

  /// Width of [text] set at [size] (any unit; the result is in that unit).
  double width(String text, double size) {
    var units = 0;
    for (final r in text.runes) {
      units += _advance[r] ?? _fallback;
    }
    return units / _unitsPerEm * size;
  }
}

/// Times New Roman in its four styles, the text face every engine here is
/// measured and drawn with.
class TextFaces {
  TextFaces(String dir)
    : regular = TtfMetrics.load('$dir/Times New Roman.ttf'),
      bold = TtfMetrics.load('$dir/Times New Roman Bold.ttf'),
      italic = TtfMetrics.load('$dir/Times New Roman Italic.ttf'),
      boldItalic = TtfMetrics.load('$dir/Times New Roman Bold Italic.ttf');

  final TtfMetrics regular, bold, italic, boldItalic;

  TtfMetrics of({bool bold = false, bool italic = false}) => bold
      ? (italic ? boldItalic : this.bold)
      : (italic ? this.italic : regular);
}

/// The text box every check uses, from any engine: the advance width, and
/// from cap height to a short descender around the baseline.
const capHeight = 0.68;
const shortDescender = 0.18;
