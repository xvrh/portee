import 'dart:math' as math;

import 'package:portee/portee.dart';
import 'package:test/test.dart';

import 'support/fake_measurer.dart';

String _note(String pitch) {
  final step = pitch[0];
  final octave = pitch.substring(1);
  return '<note><pitch><step>$step</step><octave>$octave</octave></pitch>'
      '<duration>2</duration><type>half</type></note>';
}

String _chord(String root) =>
    '<harmony><root><root-step>$root</root-step></root>'
    '<kind>major</kind></harmony>';

String _direction(String type, {String placement = 'above'}) =>
    '<direction placement="$placement">'
    '<direction-type>$type</direction-type></direction>';

/// One part per list of bars, in 4/4 with a treble clef.
SystemLayout _layout(List<List<String>> parts) {
  final xml = StringBuffer('<score-partwise><part-list>');
  for (var p = 0; p < parts.length; p++) {
    xml.write('<score-part id="P$p"><part-name>P</part-name></score-part>');
  }
  xml.write('</part-list>');
  for (final (p, bars) in parts.indexed) {
    xml.write('<part id="P$p">');
    for (final (b, bar) in bars.indexed) {
      xml.write('<measure number="${b + 1}">');
      if (b == 0) {
        xml.write(
          '<attributes><divisions>1</divisions><time><beats>4</beats>'
          '<beat-type>4</beat-type></time><clef><sign>G</sign>'
          '<line>2</line></clef></attributes>',
        );
      }
      xml.write('$bar</measure>');
    }
    xml.write('</part>');
  }
  xml.write('</score-partwise>');
  return SheetLayout.oneLine(
    importMusicXml(xml.toString()).score,
    text: const FakeMeasurer(),
  ).systemAt(0);
}

Iterable<Drawable> _of(SystemLayout system, InkRole ink) =>
    system.drawables.where((drawable) => drawable.ink == ink);

bool _overlap(Box a, Box b) =>
    math.min(a.right, b.right) - math.max(a.left, b.left) > 1e-6 &&
    math.min(a.bottom, b.bottom) - math.max(a.top, b.top) > 1e-6;

void main() {
  test('the chord symbols of a staff stand on one line, as high as the one '
      'that needs most room', () {
    final system = _layout([
      [
        '${_chord('C')}${_note('B4')}${_chord('D')}${_note('D4')}',
        '${_chord('E')}${_note('C6')}${_chord('F')}${_note('B4')}',
      ],
    ]);
    final symbols = _of(
      system,
      InkRole.chordSymbol,
    ).whereType<TextDraw>().toList();
    final highest = _of(
      system,
      InkRole.notehead,
    ).map((head) => head.bounds.top).reduce(math.min);

    for (final symbol in symbols) {
      expect(symbol.origin.y, closeTo(symbols.first.origin.y, 1e-9));
    }
    expect(symbols.first.bounds.bottom, lessThan(highest));
  });

  test('chord symbols raised to their line keep clear of the staff above', () {
    final system = _layout([
      ['${_note('C4')}${_note('C4')}', '${_note('B4')}${_note('B4')}'],
      [
        '${_chord('C')}${_note('B4')}${_note('B4')}',
        '${_chord('G')}${_note('E6')}${_note('B4')}',
      ],
    ]);
    final above = system.drawables.where(
      (drawable) => drawable.staff == system.staves.first.staff,
    );

    for (final symbol in _of(system, InkRole.chordSymbol)) {
      expect(
        above.where((drawable) => _overlap(drawable.bounds, symbol.bounds)),
        isEmpty,
      );
    }
  });

  test('a dynamic and a hairpin placed above stand above the staff, on one '
      'line', () {
    final piano = _direction('<dynamics><p/></dynamics>');
    final start = _direction('<wedge type="crescendo"/>');
    final stop = _direction('<wedge type="stop"/>');
    final system = _layout([
      ['$piano$start${_note('B4')}${_note('B4')}$stop'],
    ]);
    final staffTop = system.staves.single.top;
    final dynamic = _of(system, InkRole.dynamics).single.bounds;
    final hairpin = _of(
      system,
      InkRole.hairpin,
    ).map((line) => line.bounds).reduce((a, b) => a.union(b));
    final middle = (hairpin.top + hairpin.bottom) / 2;

    expect(dynamic.bottom, lessThan(staffTop));
    expect(hairpin.bottom, lessThan(staffTop));
    expect(middle, inInclusiveRange(dynamic.top, dynamic.bottom));
    expect(hairpin.left, greaterThan(dynamic.right));
  });

  test('a dynamic placed below stays below', () {
    final forte = _direction('<dynamics><f/></dynamics>', placement: 'below');
    final system = _layout([
      ['$forte${_note('B4')}${_note('B4')}'],
    ]);

    expect(
      _of(system, InkRole.dynamics).single.bounds.top,
      greaterThan(system.staves.single.top + 4),
    );
  });

  test('a dynamic moved onto the line of another stays inside the system', () {
    String dynamic(String level, String placement) =>
        _direction('<dynamics><$level/></dynamics>', placement: placement);
    for (final placement in ['above', 'below']) {
      final wedge = _direction(
        '<wedge type="crescendo"/>',
        placement: placement,
      );
      final stop = _direction('<wedge type="stop"/>');
      final soft = dynamic('p', placement);
      final loud = dynamic('f', placement);

      final system = _layout([
        [
          '${_note('B4')}${_note('B4')}',
          '$soft$wedge${_note('E6')}$loud${_note('B4')}$stop',
        ],
        ['$soft$wedge${_note('C5')}$loud${_note('E5')}$stop'],
      ]);

      for (final mark in _of(system, InkRole.dynamics)) {
        expect(mark.bounds.top, greaterThanOrEqualTo(0), reason: placement);
        expect(mark.bounds.bottom, lessThanOrEqualTo(system.height));
      }
    }
  });

  test('a slur across bars keeps clear of the next staff, which it reaches '
      'past its own bar', () {
    String slurred(String pitch, String slur) => _note(pitch).replaceFirst(
      '</note>',
      '<notations><slur $slur/></notations></note>',
    );
    final start = slurred('E3', 'type="start" placement="below"');
    final stop = slurred('E3', 'type="stop"');
    const rest = '<note><rest/><duration>4</duration><type>whole</type></note>';
    final system = _layout([
      [
        '$start${_note('B4')}',
        '${_note('B4')}${_note('B4')}',
        '${_note('B4')}$stop',
      ],
      [rest, '${_note('E6')}${_note('E6')}', rest],
    ]);
    final slur = _of(system, InkRole.slur).single.bounds;
    final lower = system.drawables.where(
      (drawable) => drawable.staff == system.staves.last.staff,
    );

    expect(
      lower.where((drawable) => _overlap(drawable.bounds, slur)),
      isEmpty,
    );
  });

  test('a volta stays outside the chord symbols under it', () {
    const start =
        '<barline location="left"><ending number="1" type="start"/></barline>';
    const stop =
        '<barline location="right"><ending number="1" type="stop"/></barline>';
    final chords = '${_chord('C')}${_note('B4')}${_chord('G')}${_note('B4')}';
    final system = _layout([
      [
        '${_note('B4')}${_note('B4')}',
        '$start${_note('C6')}${_note('C6')}',
        '$chords$stop',
      ],
    ]);
    final volta = _of(system, InkRole.volta);

    for (final symbol in _of(system, InkRole.chordSymbol)) {
      expect(
        volta.where((part) => _overlap(part.bounds, symbol.bounds)),
        isEmpty,
      );
    }
    expect(volta, isNotEmpty);
  });
}
