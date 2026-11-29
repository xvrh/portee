import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:portee/portee.dart';
import 'package:test/test.dart';

import '../../tool/bravura/generate_bravura.dart' as generator;
import 'support/engraving_defaults.dart';

Map<String, Object?> bravuraMetadata() =>
    jsonDecode(File(generator.metadataPath).readAsStringSync())
        as Map<String, Object?>;

Map<String, Object?> part(Map<String, Object?> metadata, String key) =>
    metadata[key]! as Map<String, Object?>;

/// The English strings of the OpenType `name` table of [font], by name ID.
Map<int, String> openTypeNames(Uint8List font) {
  final data = ByteData.sublistView(font);
  for (var i = 0; i < data.getUint16(4); i++) {
    final entry = 12 + 16 * i;
    if (String.fromCharCodes(font, entry, entry + 4) != 'name') {
      continue;
    }
    final table = data.getUint32(entry + 8);
    final strings = table + data.getUint16(table + 4);
    final names = <int, String>{};
    for (var r = 0; r < data.getUint16(table + 2); r++) {
      final record = table + 6 + 12 * r;
      // Windows, Unicode BMP, US English: UTF-16 big-endian.
      if (data.getUint16(record) != 3 ||
          data.getUint16(record + 2) != 1 ||
          data.getUint16(record + 4) != 0x409) {
        continue;
      }
      final start = strings + data.getUint16(record + 10);
      names[data.getUint16(record + 6)] = String.fromCharCodes([
        for (var at = 0; at < data.getUint16(record + 8); at += 2)
          data.getUint16(start + at),
      ]);
    }
    return names;
  }
  throw const FormatException('no name table');
}

void main() {
  test('the generator reproduces the committed table byte for byte', () {
    // Inside the package, so the formatter reads the package's options.
    final scratch = Directory('test').createTempSync('generated');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final written = '${scratch.path}/bravura.g.dart';

    generator.main([written]);

    expect(
      File(written).readAsStringSync(),
      File(generator.outputPath).readAsStringSync(),
    );
  });

  test('the package font is the family and version the table was generated '
      'from', () {
    final metadata = bravuraMetadata();
    final names = openTypeNames(File('fonts/Bravura.otf').readAsBytesSync());
    final version = RegExp(r'^Version (\d+\.\d+)').firstMatch(names[5]!);

    expect(names[1], SmuflFont.bravura.family);
    expect(metadata['fontName'], SmuflFont.bravura.family);
    expect(version, isNotNull, reason: names[5]);
    expect(double.parse(version![1]!), metadata['fontVersion']);
  });

  test('the table is y down, in staff spaces from the glyph origin', () {
    const font = SmuflFont.bravura;

    expect(font[Glyph.gClef].box, const Box(0, -4.392, 2.684, 2.632));
    expect(font[Glyph.gClef].advance, 2.684);
    expect(
      font[Glyph.noteheadBlack].anchors[GlyphAnchor.stemUpSE],
      const SpPoint(1.18, -0.168),
    );
    expect(
      font[Glyph.noteheadBlack].anchors[GlyphAnchor.stemDownNW],
      const SpPoint(0, 0.168),
    );
    expect(font.defaults.staffLineThickness, 0.13);
    expect(font.defaults.beamThickness, 0.5);
  });

  test('Bravura gives the metrics of its own table for every glyph', () {
    for (final glyph in Glyph.values) {
      expect(
        SmuflFont.bravura[glyph],
        same(SmuflFont.bravura.glyphs[glyph]),
        reason: glyph.name,
      );
    }
  });

  test('metadata parsed at run time gives the generated metrics', () {
    final font = SmuflFont.fromMetadata(
      family: 'Mine',
      metadata: bravuraMetadata(),
    );

    expect(font.family, 'Mine');
    for (final glyph in Glyph.values) {
      final read = font[glyph];
      final generated = SmuflFont.bravura[glyph];
      expect(read.box, generated.box, reason: glyph.name);
      expect(read.advance, generated.advance, reason: glyph.name);
      expect(read.anchors, generated.anchors, reason: glyph.name);
    }
    expect(
      font.defaults.thickBarlineThickness,
      SmuflFont.bravura.defaults.thickBarlineThickness,
    );
  });

  test('each engraving default is read from its own name', () {
    // Dart cannot list a class's fields, and Bravura gives many of them one
    // value, so a crossed pair in `EngravingDefaults.read` would show in no
    // metric. Its source is checked instead, line by line.
    final pairs = RegExp(r"(\w+): valueOf\('(\w+)'\)")
        .allMatches(File('lib/src/layout/glyphs.dart').readAsStringSync())
        .map((match) => (field: match[1], name: match[2]))
        .toList();

    expect(pairs, hasLength(28));
    expect(pairs.where((pair) => pair.field != pair.name), isEmpty);
    expect(engravingDefaultNames, [for (final pair in pairs) pair.name]);
    expect(engravingDefaultNames.toSet(), hasLength(28));
  });

  test('engraving defaults are read from the metadata', () {
    final metadata = bravuraMetadata();
    part(metadata, 'engravingDefaults')
      ..['stemThickness'] = 0.31
      ..['beamSpacing'] = 0.77;

    final defaults = SmuflFont.fromMetadata(
      family: 'Mine',
      metadata: metadata,
    ).defaults;

    expect(defaults.stemThickness, 0.31);
    expect(defaults.beamSpacing, 0.77);
    expect(defaults.beamThickness, SmuflFont.bravura.defaults.beamThickness);
  });

  test('a font that does not fit names every failure at once', () {
    final metadata = bravuraMetadata();
    part(metadata, 'glyphBBoxes')
      ..remove('gClef')
      ..['fClef'] = {
        'bBoxNE': [0, 0],
        'bBoxSW': [1, 1],
      };
    part(metadata, 'glyphAdvanceWidths').remove('restQuarter');
    part(
      part(metadata, 'glyphsWithAnchors'),
      'noteheadBlack',
    )['stemSideways'] = [
      0.5,
      0.5,
    ];
    part(metadata, 'engravingDefaults')
      ..remove('stemThickness')
      ..['wobbleThickness'] = 0.2;

    expect(
      () => SmuflFont.fromMetadata(family: 'Mine', metadata: metadata),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('gClef has no box'),
            contains('fClef has an inverted box'),
            contains('restQuarter has no advance'),
            contains('noteheadBlack has the anchor stemSideways'),
            contains('stemThickness'),
            contains('wobbleThickness'),
          ),
        ),
      ),
    );
  });

  test('metadata without its tables is refused, not a cast error', () {
    expect(
      () => SmuflFont.fromMetadata(family: 'Mine', metadata: {}),
      throwsFormatException,
    );
  });

  test('fonts are equal when they name one family over the same tables, so '
      'a reparsed copy is not', () {
    final metadata = bravuraMetadata();
    final first = SmuflFont.fromMetadata(family: 'Mine', metadata: metadata);
    final second = SmuflFont.fromMetadata(family: 'Mine', metadata: metadata);
    final sharing = SmuflFont(
      family: 'Mine',
      glyphs: first.glyphs,
      defaults: first.defaults,
    );
    final renamed = SmuflFont(
      family: 'Other',
      glyphs: first.glyphs,
      defaults: first.defaults,
    );

    expect(sharing, first);
    expect(sharing.hashCode, first.hashCode);
    expect(renamed, isNot(first));
    expect(second, isNot(first));
    expect(
      SmuflFont(
        family: 'Mine',
        glyphs: second.glyphs,
        defaults: first.defaults,
      ),
      isNot(first),
    );
    expect(
      SmuflFont(
        family: 'Mine',
        glyphs: first.glyphs,
        defaults: second.defaults,
      ),
      first,
      reason: 'defaults are compared by value',
    );
  });

  test('a copy of the engraving defaults has the named default changed and '
      'every other as it was', () {
    final bravura = part(bravuraMetadata(), 'engravingDefaults');
    double original(String name) => (bravura[name]! as num).toDouble();
    final defaults = SmuflFont.bravura.defaults;

    expect(withDefault.keys, engravingDefaultNames);
    for (final MapEntry(key: name, value: change) in withDefault.entries) {
      final copy = change(defaults, 9.25);
      final expected = EngravingDefaults.read(
        (other) => other == name ? 9.25 : original(other),
      );
      expect(copy, expected, reason: name);
      expect(copy.hashCode, expected.hashCode, reason: name);
      expect(copy, isNot(defaults), reason: '$name is compared');
    }
    expect(defaults.copyWith(), defaults);
  });

  test('a font with other engraving defaults is another font over the same '
      'glyphs, and equal defaults make equal fonts', () {
    const font = SmuflFont.bravura;
    SmuflFont stemmed(double thickness) => font.copyWith(
      defaults: font.defaults.copyWith(stemThickness: thickness),
    );

    final thick = stemmed(0.2);
    expect(thick.defaults.stemThickness, 0.2);
    expect(thick.defaults.beamThickness, font.defaults.beamThickness);
    expect(thick.family, font.family);
    expect(identical(thick.glyphs, font.glyphs), isTrue);

    expect(stemmed(0.2), thick);
    expect(stemmed(0.2).hashCode, thick.hashCode);
    expect(thick, isNot(font));
    expect(stemmed(0.3), isNot(thick));
    expect(font.copyWith(), font);
    expect(EngravingStyle(font: stemmed(0.2)), EngravingStyle(font: thick));
    expect(EngravingStyle(font: thick), isNot(EngravingStyle.standard));
  });
}
