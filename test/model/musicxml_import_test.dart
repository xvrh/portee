import 'dart:io';

import 'package:portee/portee.dart';
import 'package:test/test.dart';

import '../layout/support/fake_measurer.dart';
import 'support.dart';

final golden = File('test/model/golden/showcase.musicxml');

Score imported(String xml) => scoreFromMusicXml(xml);

String partwise(String body) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<score-partwise version="4.0">$body</score-partwise>';

String scorePart(String id, {String name = 'Flute', String more = ''}) =>
    '<score-part id="$id"><part-name>$name</part-name>$more</score-part>';

/// A `<part>` whose bars each join their fragments.
String part(String id, List<List<String>> measures) => [
  '<part id="$id">',
  for (final (i, fragments) in measures.indexed)
    '<measure number="${i + 1}">${fragments.join()}</measure>',
  '</part>',
].join();

/// Opening attributes, with a quarter as [divisions].
String opening({
  int divisions = 4,
  int fifths = 0,
  int beats = 4,
  String clef = '<clef><sign>G</sign><line>2</line></clef>',
  String more = '',
}) => [
  '<attributes><divisions>$divisions</divisions>',
  '<key><fifths>$fifths</fifths></key>',
  '<time><beats>$beats</beats><beat-type>4</beat-type></time>',
  '$clef$more</attributes>',
].join();

/// One flute whose bars join their fragments.
String flute(List<List<String>> measures) => partwise(
  '<part-list>${scorePart('P1')}</part-list>${part('P1', measures)}',
);

/// One two-staff keyboard part whose bars join their fragments.
String keyboard(List<List<String>> measures) => partwise(
  '<part-list>${scorePart('P1', name: 'Piano')}</part-list>'
  '${part('P1', measures)}',
);

/// Opening attributes of a two-staff part, with a quarter as 4 divisions.
final String grand = opening(
  clef:
      '<staves>2</staves>'
      '<clef number="1"><sign>G</sign><line>2</line></clef>'
      '<clef number="2"><sign>F</sign><line>4</line></clef>',
);

/// A `<note>` of [pitch], or a rest for `rest`, lasting [duration]
/// divisions and written as [type], with [more] children.
String note(String pitch, num duration, String type, [String more = '']) {
  final head = pitch == 'rest' ? '<rest/>' : _pitch(Pitch.parse(pitch));
  return '<note>$head<duration>$duration</duration>'
      '<type>$type</type>$more</note>';
}

/// An `<unpitched>` note at [step] and [octave].
String unpitched(String step, int octave, num duration, String type) =>
    '<note><unpitched><display-step>$step</display-step>'
    '<display-octave>$octave</display-octave></unpitched>'
    '<duration>$duration</duration><type>$type</type></note>';

String _pitchOf(String pitch) => _pitch(Pitch.parse(pitch));

String _pitch(Pitch pitch) {
  final quarterTones = pitch.alter.quarterTones;
  final alter = quarterTones.isEven
      ? '${quarterTones ~/ 2}'
      : '${quarterTones / 2}';
  return '<pitch><step>${pitch.step.name.toUpperCase()}</step>'
      '${quarterTones == 0 ? '' : '<alter>$alter</alter>'}'
      '<octave>${pitch.octave}</octave></pitch>';
}

String direction(List<String> types, {String more = ''}) => [
  '<direction>',
  for (final type in types) '<direction-type>$type</direction-type>',
  '$more</direction>',
].join();

String metronome(int bpm) =>
    '<metronome><beat-unit>quarter</beat-unit>'
    '<per-minute>$bpm</per-minute></metronome>';

String backup(num duration) =>
    '<backup><duration>$duration</duration></backup>';

String forward(num duration, [String more = '']) =>
    '<forward><duration>$duration</duration>$more</forward>';

String barline(String location, String children) =>
    '<barline location="$location">$children</barline>';

const triplet =
    '<time-modification><actual-notes>3</actual-notes>'
    '<normal-notes>2</normal-notes></time-modification>';

List<String> items(
  Score score,
  int bar, {
  int staff = 0,
  VoiceSlot slot = VoiceSlot.one,
}) => describe(score.measures[bar].staves[staff].voice(slot)!.items);

/// The jump of [bar]: where it goes, where it ends and its own words.
(JumpTarget, JumpThen, String?) jumpIn(Score score, int bar) {
  final jump = score.measures[bar].navigation.whereType<Jump>().single;
  return (jump.target, jump.then, jump.text);
}

List<ChordEvent> chordsIn(Score score, int bar) => [
  for (final voice in score.measures[bar].staves.first.voices)
    for (final item in voice.items)
      if (item case final ChordEvent chord) chord,
];

/// The beam groups of the first voice of [bar], as event indexes.
List<List<int>> beamsOf(Score score, int bar) {
  final voice = score
      .measureView(score.measures[bar].id)
      .staves
      .first
      .voices
      .first;
  final ids = [for (final timed in voice.events) timed.event.id];
  return [
    for (final group in voice.beams)
      [for (final id in group.events) ids.indexOf(id)],
  ];
}

List<AccidentalRequest> requestsIn(Score score, int bar) => [
  for (final chord in chordsIn(score, bar))
    (chord.notes.single as PitchedNote).accidental,
];

List<String> marksIn(Score score, int bar) => [
  for (final direction in score.measures[bar].staves.first.directions)
    mark(direction),
];

String kindName(SpannerKind kind) => switch (kind) {
  Slur(:final dashed) => dashed ? 'dashed slur' : 'slur',
  Hairpin(:final crescendo) => crescendo ? 'crescendo' : 'diminuendo',
  OctaveLine(:final shift) => shift.name,
  TrillLine() => 'trill',
  TempoLine(:final text, :final factor) => '$text $factor',
  PedalLine() => 'pedal',
  Glissando() => 'glissando',
};

String pointName(Score score, ScorePoint point) =>
    '${score.indexOf(point.measure)}@${point.offset.wholeNotes}';

/// Every spanner as `kind bar@offset-bar@offset`.
List<String> spannersOf(Score score) => [
  for (final Spanner(:kind, :first, :last) in score.spanners)
    '${kindName(kind)} ${pointName(score, first)}-${pointName(score, last)}',
];

final String c5 = note('C5', 12, 'quarter');
final String d5 = note('D5', 12, 'quarter');
final String e5 = note('E5', 24, 'half');

/// A one-bar flute document every refusal edits: C5 and D5 quarters and an
/// E5 half, with a quarter as 12 divisions.
final String base = partwise(
  '<part-list>${scorePart('P1', more: '<score-instrument id="P1-I1"><instrument-name>Flute</instrument-name></score-instrument>'
      '<midi-instrument id="P1-I1"><midi-channel>1</midi-channel><midi-program>74</midi-program></midi-instrument>')}</part-list>'
  '${part('P1', [
    [opening(divisions: 12), c5, d5, e5],
  ])}',
);

const bar0 = '/score-partwise/part/measure';

typedef Refusal = ({
  String rule,
  List<(String, String)> edits,
  String at,
  Matcher message,
});

Refusal refuses(
  String rule,
  List<(String, String)> edits, {
  required String at,
  Matcher? message,
}) => (rule: rule, edits: edits, at: at, message: message ?? equals(rule));

final List<Refusal> refusals = [
  refuses(
    'malformed XML',
    [('</score-partwise>', '')],
    at: '/',
    message: startsWith('not well-formed XML: '),
  ),
  refuses(
    'only score-partwise documents are read, not score-timewise',
    [
      ('<score-partwise version="4.0">', '<score-timewise version="4.0">'),
      ('</score-partwise>', '</score-timewise>'),
    ],
    at: '/score-timewise',
  ),
  refuses(
    'expected a score-partwise document',
    [
      ('<score-partwise version="4.0">', '<opus>'),
      ('</score-partwise>', '</opus>'),
    ],
    at: '/opus',
  ),
];

/// A file with one thing the model cannot hold, the warning that says what
/// import did, and voice one of the bar where that shows it.
typedef Approximation = ({
  String rule,
  List<(String, String)> edits,
  String at,
  String warning,
  List<String>? bar,
});

final List<Approximation> approximations = [
  (
    rule: 'a part with no name',
    edits: [('<part-name>Flute</part-name>', '')],
    at: '/score-partwise/part-list/score-part',
    warning: 'no part-name; left blank',
    bar: null,
  ),
  (
    rule: 'a duration before any divisions',
    edits: [('<divisions>12</divisions>', '')],
    at: '$bar0/note[1]/duration',
    warning: 'a duration before any divisions; read as 1',
    bar: ['C5/quarter', 'D5/quarter', 'E5/half'],
  ),
  (
    rule: 'a note that overlaps the one before, as another voice',
    edits: [(c5, '$c5${backup(6)}${note('A4', 12, 'quarter')}')],
    at: '$bar0/note[2]',
    warning: 'overlaps the previous note in its voice; drawn as another voice',
    bar: null,
  ),
  (
    rule: 'a staff count out of range',
    edits: [
      (
        '<divisions>12</divisions>',
        '<divisions>12</divisions><staves>100</staves>',
      ),
    ],
    at: '$bar0/attributes/staves',
    warning: 'a part has 1 to 99 staves; left out',
    bar: ['C5/quarter', 'D5/quarter', 'E5/half'],
  ),
  (
    rule: 'fifths outside -7..7',
    edits: [('<fifths>0</fifths>', '<fifths>8</fifths>')],
    at: '$bar0/attributes/key/fifths',
    warning: 'fifths outside -7..7; clamped',
    bar: null,
  ),
  (
    rule: 'a beat type of 3',
    edits: [('<beat-type>4</beat-type>', '<beat-type>3</beat-type>')],
    at: '$bar0/attributes/time/beat-type',
    warning: 'not a power of two up to 128; read as 4',
    bar: null,
  ),
  (
    rule: 'a bar with no meter',
    edits: [
      (
        '<time><beats>4</beats><beat-type>4</beat-type></time>',
        '<time><senza-misura/></time>',
      ),
    ],
    at: '$bar0/attributes/time',
    warning: 'senza-misura; the meter before stands',
    bar: null,
  ),
  (
    rule: 'a clef the model has not',
    edits: [('<sign>G</sign>', '<sign>TAB</sign>')],
    at: '$bar0/attributes/clef',
    warning: 'no such clef; drawn as treble',
    bar: null,
  ),
  (
    rule: 'a triple sharp',
    edits: [('<step>C</step>', '<step>C</step><alter>3</alter>')],
    at: '$bar0/note[1]/pitch/alter',
    warning: 'not a quarter-tone alteration in -2..2; rounded',
    bar: ['Cx5/quarter', 'D5/quarter', 'E5/half'],
  ),
  (
    rule: 'five tremolo strokes',
    edits: [
      (
        c5,
        note(
          'C5',
          12,
          'quarter',
          '<notations><ornaments><tremolo type="single">5</tremolo></ornaments></notations>',
        ),
      ),
    ],
    at: '$bar0/note[1]/notations/ornaments/tremolo',
    warning: 'more than 4 tremolo strokes; drawn as 4',
    bar: null,
  ),
  (
    rule: 'a part with no score-part, by its place',
    edits: [('<part id="P1">', '<part id="P2">')],
    at: '/score-partwise/part',
    warning: 'no score-part P2; matched by place',
    bar: null,
  ),
  (
    rule: 'a part with no measures',
    edits: [
      ('</part-list>', '${scorePart('P2')}</part-list>'),
      (
        '</part></score-partwise>',
        '</part><part id="P2"></part></score-partwise>',
      ),
    ],
    at: '/score-partwise/part[2]',
    warning: 'a part with no measures; left out',
    bar: null,
  ),
  (
    rule: 'a tuplet stop that nothing opened',
    edits: [
      (
        c5,
        note(
          'C5',
          12,
          'quarter',
          '<notations><tuplet type="stop"/></notations>',
        ),
      ),
    ],
    at: '$bar0/note[1]/notations/tuplet',
    warning: 'stops a tuplet that is not open',
    bar: ['C5/quarter', 'D5/quarter', 'E5/half'],
  ),
  (
    rule: 'a tuplet that never stops, filled with a rest',
    edits: [
      (
        e5,
        note(
          'E5',
          16,
          'half',
          '$triplet<notations><tuplet type="start"/></notations>',
        ),
      ),
    ],
    at: '$bar0/note[3]/notations/tuplet',
    warning: 'the tuplet never stops in its bar; closed there',
    bar: ['C5/quarter', 'D5/quarter', '3:2[E5/half, rest/quarter]'],
  ),
  (
    rule: 'a chord note after a rest',
    edits: [
      (c5, note('rest', 12, 'quarter')),
      (d5, note('D5', 12, 'quarter', '<chord/>')),
    ],
    at: '$bar0/note[2]/chord',
    warning: 'a chord note follows a rest; left out',
    bar: ['rest/quarter', 'E5/half'],
  ),
  (
    rule: 'a measure rest beside notes',
    edits: [(c5, '<note><rest measure="yes"/><duration>12</duration></note>')],
    at: '$bar0/note[1]/rest',
    warning: 'a measure rest shares its voice; read as a rest',
    bar: ['rest/quarter', 'D5/quarter', 'E5/half'],
  ),
  (
    rule: 'an ending numbered 0',
    edits: [
      (
        '<attributes>',
        '${barline('left', '<ending number="0" type="start"/>')}<attributes>',
      ),
    ],
    at: '$bar0/barline/ending/@number',
    warning: 'ending numbers are integers from 1',
    bar: null,
  ),
  (
    rule: 'an octave line of another size',
    edits: [
      (c5, '${direction(['<octave-shift type="down" size="7"/>'])}$c5'),
    ],
    at: '$bar0/direction/direction-type/octave-shift/@size',
    warning: 'size is 8, 15 or 22; read as 8',
    bar: null,
  ),
  (
    rule: 'a MIDI program out of range',
    edits: [
      ('<midi-program>74</midi-program>', '<midi-program>200</midi-program>'),
    ],
    at: '/score-partwise/part-list/score-part/midi-instrument/midi-program',
    warning: 'outside 1..128; left out',
    bar: null,
  ),
  (
    rule: 'a pitched note in a percussion part',
    edits: [
      (
        '<midi-program>74</midi-program>',
        '<midi-program>1</midi-program><midi-unpitched>39</midi-unpitched>',
      ),
    ],
    at: '$bar0/note[1]/pitch',
    warning: 'a pitched note in a percussion part; read as a drum there',
    bar: ['Pitched C5/quarter', 'Pitched D5/quarter', 'Pitched E5/half'],
  ),
  (
    rule: 'a midi-unpitched outside 1..128',
    edits: [
      (
        '<midi-program>74</midi-program>',
        '<midi-program>1</midi-program><midi-unpitched>0</midi-unpitched>',
      ),
    ],
    at: '/score-partwise/part-list/score-part/midi-instrument/midi-unpitched',
    warning: 'outside 1..128; left out',
    bar: null,
  ),
  (
    rule: 'a midi-bank outside 1..128',
    edits: [
      (
        '<midi-program>74</midi-program>',
        '<midi-bank>0</midi-bank><midi-program>74</midi-program>',
      ),
    ],
    at: '/score-partwise/part-list/score-part/midi-instrument/midi-bank',
    warning: 'outside 1..128; left out',
    bar: null,
  ),
  (
    rule: 'the note names no drum of the kit',
    edits: [
      (
        '<midi-program>74</midi-program>',
        '<midi-program>1</midi-program><midi-unpitched>39</midi-unpitched>',
      ),
      (
        '</score-instrument>',
        '</score-instrument><score-instrument id="P1-I2">'
            '<instrument-name>Kick</instrument-name></score-instrument>',
      ),
      (
        '</midi-instrument>',
        '</midi-instrument><midi-instrument id="P1-I2">'
            '<midi-program>1</midi-program><midi-unpitched>37</midi-unpitched>'
            '</midi-instrument>',
      ),
      (c5, unpitched('C', 5, 12, 'quarter')),
    ],
    at: '$bar0/note[1]/unpitched',
    warning: 'the note names no drum of the kit; read as its first',
    bar: null,
  ),
  (
    rule: 'a kit that names a drum twice',
    edits: [
      (
        '<instrument-name>Flute</instrument-name>',
        '<instrument-name>Snare</instrument-name>',
      ),
      (
        '<midi-program>74</midi-program>',
        '<midi-program>1</midi-program><midi-unpitched>39</midi-unpitched>',
      ),
      (
        '</score-instrument>',
        '</score-instrument><score-instrument id="P1-I2">'
            '<instrument-name>Snare</instrument-name></score-instrument>',
      ),
      (
        '</midi-instrument>',
        '</midi-instrument><midi-instrument id="P1-I2">'
            '<midi-program>1</midi-program><midi-unpitched>38</midi-unpitched>'
            '</midi-instrument>',
      ),
    ],
    at: '/score-partwise/part-list/score-part/score-instrument[2]/instrument-name',
    warning: 'the kit names Snare twice; this one is Snare 2',
    bar: null,
  ),
  (
    rule: 'parts disagree on the meter',
    edits: [
      ('</part-list>', '${scorePart('P2', name: 'Oboe')}</part-list>'),
      (
        '</part></score-partwise>',
        '</part>${part('P2', [
          [opening(divisions: 12, beats: 3), note('C5', 36, 'half', '<dot/>')],
        ])}</score-partwise>',
      ),
    ],
    at: '/score-partwise/part[2]/measure/attributes/time',
    warning: 'parts disagree on the meter; the first stands',
    bar: null,
  ),
  (
    rule: 'a transposition that changes',
    edits: [
      (
        '</measure>',
        '</measure><measure number="2"><attributes><transpose>'
            '<diatonic>-1</diatonic><chromatic>-2</chromatic></transpose>'
            '</attributes>${note('C5', 48, 'whole')}</measure>',
      ),
    ],
    at: '/score-partwise/part/measure[2]/attributes/transpose',
    warning: 'a part keeps one transposition; this change is left out',
    bar: null,
  ),
  (
    rule: 'a bar off the 128th grid',
    edits: [(e5, '$e5${forward(1)}')],
    at: bar0,
    warning: 'a bar holds a whole number of 128th notes; written as 131/128',
    bar: null,
  ),
  (
    rule: 'a bar longer than the model holds',
    edits: [(e5, '$e5${forward(3072)}')],
    at: bar0,
    warning: 'a bar lasts at most 64 whole notes; written as 64',
    bar: null,
  ),
  (
    rule: 'a note off the 128th grid',
    edits: [
      (c5, '$c5${forward(1)}'),
      (
        e5,
        '${note('E5', 12, 'quarter')}${backup(37)}'
            '${note('C4', 48, 'whole', '<voice>2</voice>')}',
      ),
    ],
    at: '$bar0/note[2]',
    warning: 'a note starts a whole number of 128th notes into its bar or tuplet; moved to the nearest',
    bar: null,
  ),
  (
    rule: 'a tuplet duration that disagrees with its value',
    edits: [
      (
        c5,
        '${note('C5', 5, 'eighth', '$triplet<notations><tuplet type="start"/></notations>')}'
            '${note('D5', 4, 'eighth', triplet)}'
            '${note('E5', 3, 'eighth', '$triplet<notations><tuplet type="stop"/></notations>')}',
      ),
    ],
    at: '$bar0/note[1]/duration',
    warning: 'the duration does not match the written value',
    bar: ['3:2[C5/eighth, D5/eighth, E5/eighth]', 'D5/quarter', 'E5/half'],
  ),
  (
    rule: 'a note with no pitch, as a rest',
    edits: [(c5, '<note><duration>12</duration><type>quarter</type></note>')],
    at: '$bar0/note[1]',
    warning: 'a note with no pitch; read as a rest',
    bar: ['rest/quarter', 'D5/quarter', 'E5/half'],
  ),
  (
    rule: 'a note with no duration, by its type',
    edits: [
      (
        c5,
        '<note><pitch><step>C</step><octave>5</octave></pitch><type>quarter</type></note>',
      ),
    ],
    at: '$bar0/note[1]',
    warning: 'no duration',
    bar: ['C5/quarter', 'D5/quarter', 'E5/half'],
  ),
  (
    rule: 'a note type the model has not, by its duration',
    edits: [(c5, note('C5', 12, 'longa'))],
    at: '$bar0/note[1]/type',
    warning: 'no such note type; read from the duration',
    bar: ['C5/quarter', 'D5/quarter', 'E5/half'],
  ),
];

/// [text] with each `(from, to)` edit made once, failing when `from` is
/// not in the text.
String edited(String text, List<(String, String)> edits) {
  var result = text;
  for (final (from, to) in edits) {
    expect(result, contains(from), reason: 'edit anchor $from');
    result = result.replaceFirst(from, to);
  }
  return result;
}

/// Lays out and plays [score], which fails on a score that breaks a rule the
/// engine relies on.
void engraved(Score score) {
  final layout = SheetLayout(score, width: 60, text: const FakeMeasurer());
  for (var i = 0; i < layout.systemCount; i++) {
    layout.systemAt(i);
  }
  Timeline(score);
}

void main() {
  group('a rest the file places', () {
    String rest(String step, int octave, {String of = '', String more = ''}) =>
        '<note><rest$of><display-step>$step</display-step>'
        '<display-octave>$octave</display-octave></rest>$more</note>';
    const quarter = '<duration>4</duration><type>quarter</type>';

    test('keeps its display-step and display-octave', () {
      final score = imported(
        flute([
          [
            opening(),
            rest('E', 5, more: quarter),
            note('rest', 4, 'quarter'),
            note('C5', 8, 'half'),
          ],
          [rest('C', 4, of: ' measure="yes"', more: '<duration>16</duration>')],
        ]),
      );
      final first = score.measures[0].staves[0].voice(VoiceSlot.one)!.items;
      final second = score.measures[1].staves[0].voice(VoiceSlot.one)!.items;

      expect((first[0] as RestEvent).position, const Pitch(Step.e, 5));
      expect((first[1] as RestEvent).position, isNull);
      expect((second.single as MeasureRest).position, const Pitch(Step.c, 4));
    });
  });

  group('scoreFromMusicXml', () {
    test('reads the showcase header, kit and bars', () {
      final score = scoreFromMusicXml(golden.readAsStringSync());
      final [violin, clarinetPart, kit] = score.parts.toList();

      expect(
        [
          score.meta.title,
          score.meta.subtitle,
          score.meta.composer,
          score.meta.lyricist,
          score.meta.copyright,
        ],
        ['Showcase', 'for testing', 'Anon.', 'Anon.', 'CC0'],
      );
      expect(
        [
          for (final part in score.parts)
            (part.name, part.shortName, part.hidden, part.instrument.key),
        ],
        [
          ('Violin', 'Vln.', false, ''),
          ('Clarinet in B♭', '', true, ''),
          ('Drums', '', false, ''),
        ],
      );
      expect(violin.instrument.program, 40);
      expect(violin.instrument.strings, [
        Pitch.parse('G3'),
        Pitch.parse('D4'),
        Pitch.parse('A4'),
        Pitch.parse('E5'),
      ]);
      expect(
        (violin.instrument.lowest, violin.instrument.highest),
        (null, null),
      );
      expect(clarinetPart.instrument.transposition, const Interval(-1, -2));
      expect(clarinetPart.instrument.program, 71);
      expect((kit.instrument.program, kit.instrument.bank), (0, 128));
      expect(kit.instrument.clef, Clef.percussion);
      expect(kit.staves.single.lines, 1);
      expect(
        [
          for (final drum in kit.instrument.drums)
            (drum.name, '${drum.position}', drum.midiKey, drum.head),
        ],
        [
          ('Snare', 'C5', 38, NoteHead.normal),
          ('Side stick', 'C5', 37, NoteHead.cross),
          ('Bass drum', 'F4', 36, NoteHead.normal),
        ],
      );
      expect(
        [
          for (final column in score.measures)
            (column.meter, column.key.fifths, column.length.wholeNotes),
        ],
        [
          (Meter.common, 2, Fraction(1, 4)),
          (Meter.common, 2, Fraction.one),
          (Meter.sixEight, -3, Fraction(3, 4)),
          (const Meter([3, 2, 2], 8), -3, Fraction(7, 8)),
        ],
      );
      expect(
        [
          for (final column in score.measures)
            (column.keyDisplay, column.meterDisplay),
        ],
        [
          (SignatureDisplay.auto, SignatureDisplay.auto),
          (SignatureDisplay.auto, SignatureDisplay.restated),
          (SignatureDisplay.auto, SignatureDisplay.auto),
          (SignatureDisplay.restated, SignatureDisplay.auto),
        ],
      );
      expect(
        spannersOf(score),
        containsAll([
          'poco rit. 0.75 2@0-3@3/4',
          'dashed slur 1@0-1@1/4',
          'glissando 1@1/2-3@0',
        ]),
      );
      final first = chordsIn(score, 0).first;
      expect(
        [
          for (final note in first.notes.cast<PitchedNote>())
            (note.accidental, note.head, note.fingering, note.string),
        ],
        [
          (AccidentalRequest.auto, NoteHead.normal, 1, 1),
          (AccidentalRequest.cautionary, NoteHead.diamond, null, null),
        ],
      );
      expect((first.ornament, first.bowing), (Ornament.trill, Bowing.down));
      expect(first.articulations, {
        Articulation.accent,
        Articulation.staccato,
      });
    });

    test('fills a sparse file with defaults', () {
      final score = imported(
        flute([
          [
            '<attributes><divisions> 1 </divisions></attributes>',
            '<note><rest/><duration> 4 </duration></note>',
          ],
          [],
        ]),
      );
      final instrument = score.parts.single.instrument;

      expect(
        (score.parts.single.name, instrument.program, instrument.key),
        (
          'Flute',
          0,
          '',
        ),
      );
      expect(
        [
          for (final column in score.measures)
            (column.meter, column.key.fifths, column.irregularLength),
        ],
        [(Meter.fourFour, 0, null), (Meter.fourFour, 0, null)],
      );
      expect(score.measures[0].staves.single.clef, Clef.treble);
      expect(items(score, 0), ['measure-rest']);
      expect(items(score, 1), ['measure-rest']);
    });

    test('reads voices placed with backup and forward, and chords', () {
      final score = imported(
        flute([
          [
            opening(),
            note('G5', 8, 'half', '<voice>1</voice>'),
            note('C5', 8, 'half', '<chord/><voice>1</voice>'),
            note('C5', 8, 'half', '<chord/><voice>1</voice>'),
            note('D5', 8, 'half', '<voice>1</voice>'),
            backup(16),
            forward(4, '<voice>2</voice>'),
            note('E4', 4, 'quarter', '<voice>2</voice>'),
          ],
        ]),
      );

      expect(items(score, 0), ['C5+G5/half', 'D5/half']);
      expect(items(score, 0, slot: VoiceSlot.two), [
        'gap 1/4',
        'E4/quarter',
        'gap 1/2',
      ]);
    });

    test('gives a chord the duration of its first note', () {
      final score = imported(
        flute([
          [
            opening(),
            note('G5', 12, 'half', '<dot/>'),
            note('C5', 8, 'half', '<chord/><dot/>'),
            note('D5', 4, 'quarter'),
            note('F5', 6, 'quarter', '<chord/>'),
          ],
        ]),
      );

      expect(items(score, 0), ['C5+G5/half.', 'D5+F5/quarter']);
    });

    test('fills a missing voice one with hidden rests', () {
      final score = imported(
        flute([
          [opening(), note('E4', 16, 'whole', '<voice>2</voice>')],
        ]),
      );
      final voiceOne = score.measures[0].staves.single.voices.first;

      expect(items(score, 0), ['rest/whole']);
      expect((voiceOne.items.single as RestEvent).hidden, isTrue);
      expect(items(score, 0, slot: VoiceSlot.two), ['E4/whole']);
    });

    for (final (order, stops) in [
      ('inner first', ['2', '1']),
      ('outer first', ['1', '2']),
    ]) {
      test('reads nested tuplets whose stops list the $order', () {
        const nine =
            '<time-modification><actual-notes>9</actual-notes>'
            '<normal-notes>4</normal-notes></time-modification>';
        final score = imported(
          flute([
            [
              opening(divisions: 9),
              note(
                'A4',
                3,
                'eighth',
                '$triplet<notations><tuplet type="start" bracket="yes"/></notations>',
              ),
              note('rest', 3, 'eighth', triplet),
              note(
                'Bb4',
                1,
                '16th',
                '$nine<notations><tuplet type="start" number="2"/></notations>',
              ),
              note('C5', 1, '16th', nine),
              note(
                'rest',
                1,
                '16th',
                '$nine<notations>'
                    '${stops.map((n) => '<tuplet type="stop" number="$n"/>').join()}'
                    '</notations>',
              ),
              note('C5', 27, 'half', '<dot/>'),
            ],
          ]),
        );
        final outer =
            score.measures[0].staves.single.voices.single.items.first as Tuplet;

        expect(items(score, 0), [
          '3:2[A4/eighth, rest/eighth, 3:2[Bb4/sixteenth, C5/sixteenth, rest/sixteenth]]',
          'C5/half.',
        ]);
        expect(
          (outer.bracket, (outer.members.last as Tuplet).bracket),
          (
            TupletBracket.shown,
            TupletBracket.auto,
          ),
        );
      });
    }

    test('groups notes with only a time modification into tuplets', () {
      final score = imported(
        flute([
          [
            opening(divisions: 3, beats: 2),
            for (final pitch in ['C5', 'D5', 'E5', 'F5', 'G5', 'A5'])
              note(pitch, 1, 'eighth', triplet),
          ],
        ]),
      );

      expect(items(score, 0), [
        '3:2[C5/eighth, D5/eighth, E5/eighth]',
        '3:2[F5/eighth, G5/eighth, A5/eighth]',
      ]);
    });

    test('keeps one tempo mark per time when every part writes it', () {
      final andante = direction([
        '<words>Andante</words>',
        metronome(90),
      ], more: '<sound tempo="90"/>');
      final score = imported(
        partwise(
          '<part-list>${scorePart('P1')}${scorePart('P2', name: 'Oboe')}</part-list>'
          '${part('P1', [
            [opening(), andante, note('C5', 16, 'whole')],
          ])}'
          '${part('P2', [
            [
              opening(),
              andante,
              note('C5', 8, 'half'),
              direction([metronome(60)]),
              note('C5', 8, 'half'),
            ],
          ])}',
        ),
      );

      expect(
        [
          for (final mark in score.measures[0].tempos)
            (
              mark.offset.wholeNotes,
              mark.tempo.bpm,
              mark.text,
              mark.showMetronome,
            ),
        ],
        [
          (Fraction.zero, 90, 'Andante', true),
          (Fraction(1, 2), 60, null, true),
        ],
      );
    });

    test('keeps the tempo of the part above where two parts state one', () {
      List<String> bar(int bpm) => [
        opening(),
        direction([metronome(bpm)]),
        note('C5', 16, 'whole'),
      ];
      final score = imported(
        partwise(
          '<part-list>${scorePart('P1')}${scorePart('P2', name: 'Oboe')}</part-list>'
          '${part('P1', [bar(90)])}${part('P2', [bar(60)])}',
        ),
      );

      expect(
        [for (final mark in score.measures[0].tempos) mark.tempo.bpm],
        [
          90,
        ],
      );
    });

    test('reads words that go back to a tempo', () {
      final whole = note('C5', 16, 'whole');
      const words = [
        'a tempo',
        'A Tempo e morendo',
        'Tempo I',
        'Tempo I°',
        'Tempo primo',
        '1º Tempo',
        'a tempo di valse',
        'Tempo II',
        'Tempo rubato',
        "l'istesso tempo",
      ];
      final score = imported(
        flute([
          for (final (i, word) in words.indexed)
            [
              if (i == 0) opening(),
              direction(['<words>$word</words>']),
              whole,
            ],
        ]),
      );

      expect(
        [
          for (final column in score.measures)
            column.tempoReturns.map((back) => back.target.name).join(),
        ],
        [
          'lastMarked',
          'lastMarked',
          'first',
          'first',
          'first',
          'first',
          '',
          '',
          '',
          '',
        ],
      );
      expect(marksIn(score, 0), hasLength(1));
    });

    test('keeps a return beside the tempo its words state, and moves one a '
        'bar ends with to the next', () {
      final whole = note('C5', 16, 'whole');
      final score = imported(
        flute([
          [
            opening(),
            direction([
              '<words>a tempo</words>',
            ], more: '<sound tempo="90"/>'),
            whole,
            direction(['<words>Tempo I</words>']),
          ],
          [whole],
        ]),
      );

      expect(score.measures[0].tempos.single.tempo.bpm, 90);
      expect(
        [
          for (final column in score.measures)
            [
              for (final back in column.tempoReturns)
                (back.offset, back.target),
            ],
        ],
        [
          [(Moment.zero, TempoReturnTarget.lastMarked)],
          [(Moment.zero, TempoReturnTarget.first)],
        ],
      );
    });

    test('reads endings and repeats', () {
      final whole = note('C5', 16, 'whole');
      final score = imported(
        flute([
          [
            barline(
              'left',
              '<bar-style>heavy-light</bar-style><repeat direction="forward"/>',
            ),
            opening(),
            whole,
          ],
          [
            barline(
              'left',
              '<ending number="1, 2" type="start">1, 2.</ending>',
            ),
            whole,
            barline(
              'right',
              '<bar-style>light-heavy</bar-style><ending number="1, 2" type="stop"/>'
                  '<repeat direction="backward"/>',
            ),
          ],
          [
            barline('left', '<ending number="3" type="start">3.</ending>'),
            whole,
          ],
          [
            whole,
            barline(
              'right',
              '<bar-style>light-heavy</bar-style>'
                  '<ending number="3" type="discontinue"/>',
            ),
          ],
        ]),
      );

      expect(
        [
          for (final column in score.measures)
            (
              column.repeatStart,
              column.volta,
              column.repeatEnd,
              column.barline,
            ),
        ],
        [
          (true, null, null, Barline.regular),
          (false, const Volta([1, 2]), const RepeatEnd(), Barline.regular),
          (false, const Volta([3], open: true), null, Barline.regular),
          (false, const Volta([3], open: true), null, Barline.finalBar),
        ],
      );
    });

    test('joins elided syllables and orders verses', () {
      final score = imported(
        flute([
          [
            opening(),
            note(
              'C5',
              16,
              'whole',
              '<lyric number="2"><syllabic>single</syllabic><text>o</text></lyric>'
                  '<lyric number="1"><syllabic>single</syllabic><text>a</text>'
                  '<elision> </elision><syllabic>single</syllabic><text>e</text>'
                  '<extend/></lyric>',
            ),
          ],
        ]),
      );

      expect(chordsIn(score, 0).single.lyrics.toList(), const [
        Lyric(verse: 1, text: 'a‿e', extend: true),
        Lyric(verse: 2, text: 'o'),
      ]);
    });

    test('reads a breath mark among the articulations', () {
      final score = imported(
        flute([
          [
            opening(),
            note(
              'B4',
              4,
              'quarter',
              '<notations><articulations><staccato/>'
                  '<breath-mark default-y="5">comma</breath-mark>'
                  '</articulations></notations>',
            ),
            note('A4', 12, 'half', '<dot/>'),
          ],
        ]),
      );

      expect(
        [for (final chord in chordsIn(score, 0)) chord.articulations],
        [
          {Articulation.staccato, Articulation.breathMark},
          <Articulation>{},
        ],
      );
    });

    test('reads an inverted fermata on a note and on a rest apart from an '
        'upright one', () {
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 4, 'quarter', '<notations><fermata/></notations>'),
            note(
              'D5',
              4,
              'quarter',
              '<notations><fermata type="upright"/></notations>',
            ),
            note(
              'E5',
              4,
              'quarter',
              '<notations><fermata type="inverted"/></notations>',
            ),
            note(
              'rest',
              4,
              'quarter',
              '<notations><fermata type="inverted"/></notations>',
            ),
          ],
        ]),
      );

      expect(
        [
          for (final item
              in score.measures.first.staves.first.voices.first.items)
            (item as Event).articulations,
        ],
        [
          {Articulation.fermata},
          {Articulation.fermata},
          {Articulation.invertedFermata},
          {Articulation.invertedFermata},
        ],
      );
    });

    test('reads a drum kit from its instruments', () {
      String hit(String step, int octave, String id, [String more = '']) =>
          '<note><unpitched><display-step>$step</display-step>'
          '<display-octave>$octave</display-octave></unpitched>'
          '<duration>8</duration><instrument id="$id"/><type>half</type>'
          '$more</note>';
      String drum(String id, String name, int key) =>
          '<score-instrument id="$id"><instrument-name>$name</instrument-name></score-instrument>'
          '<midi-instrument id="$id"><midi-channel>10</midi-channel>'
          '<midi-program>1</midi-program><midi-unpitched>$key</midi-unpitched></midi-instrument>';
      final score = imported(
        partwise(
          '<part-list>${scorePart('P1', name: 'Drum Set', more: '${drum('P1-I1', 'Snare', 39)}${drum('P1-I2', 'Bass drum', 37)}')}</part-list>'
          '${part('P1', [
            [
              opening(clef: '<clef><sign>percussion</sign></clef>', more: '<staff-details><staff-lines>1</staff-lines></staff-details>'),
              hit('C', 5, 'P1-I1', '<notehead>x</notehead>'),
              hit('F', 4, 'P1-I2'),
            ],
          ])}',
        ),
      );
      final instrument = score.parts.single.instrument;

      expect(
        [
          for (final drum in instrument.drums)
            (drum.name, '${drum.position}', drum.midiKey, drum.head),
        ],
        [
          ('Snare', 'C5', 38, NoteHead.cross),
          ('Bass drum', 'F4', 36, NoteHead.normal),
        ],
      );
      expect(
        (instrument.program, instrument.bank, instrument.clef),
        (
          0,
          0,
          Clef.percussion,
        ),
      );
      expect(score.parts.single.staves.single.lines, 1);
      expect(items(score, 0), ['Snare/half', 'Bass drum/half']);
    });

    test(
      'reads dashes and wedges as lines ending on the events they reach',
      () {
        final score = imported(
          flute([
            [
              opening(),
              direction(['<words>rit.</words>', '<dashes type="start"/>']),
              direction(['<wedge type="crescendo"/>']),
              for (final pitch in ['C5', 'D5', 'E5', 'F5'])
                note(pitch, 4, 'quarter'),
            ],
            [
              note('C5', 4, 'quarter'),
              note('D5', 4, 'quarter'),
              direction(['<wedge type="stop"/>']),
              note('E5', 4, 'quarter'),
              note('F5', 4, 'quarter'),
              direction(['<dashes type="stop"/>']),
            ],
          ]),
        );

        expect(
          spannersOf(score),
          unorderedEquals(['rit. 0.75 0@0-1@3/4', 'crescendo 0@0-1@1/4']),
        );
        expect(score.measures[0].staves.single.directions, isEmpty);
      },
    );

    test('reads a clef change inside a bar and one at its end', () {
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 4, 'quarter'),
            '<attributes><clef><sign>F</sign></clef></attributes>',
            note('C3', 4, 'quarter'),
            note('D3', 8, 'half'),
            '<attributes><clef><sign>C</sign><line>3</line></clef></attributes>',
          ],
          [note('C4', 16, 'whole')],
        ]),
      );
      final [first, second] = [
        for (final column in score.measures) column.staves.single,
      ];

      expect(first.clef, Clef.treble);
      expect(first.clefChanges.toList(), [ClefChange(at(1, 4), Clef.bass)]);
      expect(second.clef, Clef.alto);
      expect(second.clefChanges, isEmpty);
    });

    test('reads a key that does not print as a change of mode, not a restated '
        'signature', () {
      String key(String mode, [String attributes = '']) =>
          '<attributes><key$attributes><fifths>2</fifths><mode>$mode</mode>'
          '</key></attributes>';
      final whole = note('C5', 16, 'whole');
      final score = imported(
        flute([
          [opening(fifths: 2), whole],
          [key('minor', ' print-object="no"'), whole],
          [key('minor'), whole],
        ]),
      );

      expect(
        [
          for (final column in score.measures)
            (column.key.fifths, column.key.mode, column.keyDisplay),
        ],
        [
          (2, KeyMode.none, SignatureDisplay.auto),
          (2, KeyMode.minor, SignatureDisplay.auto),
          (2, KeyMode.minor, SignatureDisplay.restated),
        ],
      );
    });

    test('reads the concert key and pitches of a transposing part', () {
      const transpose =
          '<transpose><diatonic>-1</diatonic>'
          '<chromatic>-2</chromatic></transpose>';
      final score = imported(
        partwise(
          '<part-list>${scorePart('P1')}${scorePart('P2', name: 'Clarinet')}</part-list>'
          '${part('P1', [
            [opening(fifths: -1), note('C5', 16, 'whole')],
          ])}'
          '${part('P2', [
            [opening(fifths: 1, more: transpose), note('E4', 16, 'whole')],
          ])}',
        ),
      );

      expect(score.measures[0].key.fifths, -1);
      expect(score.parts[1].instrument.transposition, const Interval(-1, -2));
      expect(items(score, 0, staff: 1), ['D4/whole']);
    });

    test('reads the key from a transposing part alone', () {
      final score = imported(
        flute([
          [
            opening(
              fifths: 2,
              more:
                  '<transpose><diatonic>-1</diatonic>'
                  '<chromatic>-2</chromatic></transpose>',
            ),
            note('E4', 16, 'whole'),
          ],
        ]),
      );

      expect(score.measures[0].key.fifths, 0);
      expect(items(score, 0), ['D4/whole']);
    });

    test('keeps the accidentals the file prints', () {
      const sharp = '<accidental>sharp</accidental>';
      final score = imported(
        flute([
          [
            opening(),
            note('F#4', 2, 'eighth', sharp),
            note('F#4', 2, 'eighth', sharp),
            note(
              'Bb4',
              2,
              'eighth',
              '<accidental parentheses="yes">flat</accidental>',
            ),
            note('C5', 2, 'eighth'),
            note('C#5', 8, 'half'),
          ],
        ]),
      );

      expect(requestsIn(score, 0), [
        AccidentalRequest.auto,
        AccidentalRequest.always,
        AccidentalRequest.cautionary,
        AccidentalRequest.auto,
        AccidentalRequest.auto,
      ]);
    });

    test('keeps an accidental printed on a note tied in from the bar before', () {
      const sharp = '<accidental>sharp</accidental>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 12, 'half', '<dot/>'),
            note(
              'F#4',
              4,
              'quarter',
              '<tie type="start"/>$sharp<notations><tied type="start"/></notations>',
            ),
          ],
          [
            note(
              'F#4',
              4,
              'quarter',
              '<tie type="stop"/>$sharp<notations><tied type="stop"/></notations>',
            ),
            note('F#4', 12, 'half', '<dot/>'),
          ],
        ]),
      );
      final staff = score.measureView(score.measures[1].id).staves.single;
      final [tiedIn, after] = chordsIn(score, 1);

      expect(items(score, 0), ['C5/half.', 'F#4/quarter~']);
      expect(
        [
          staff.accidentals[tiedIn.notes.single.id]?.alter,
          staff.accidentals[after.notes.single.id]?.alter,
        ],
        [Alter.sharp, null],
      );
    });

    test('keeps the beams the file draws', () {
      String eighth(String pitch, [String? beam]) => note(
        pitch,
        2,
        'eighth',
        beam == null ? '' : '<beam number="1">$beam</beam>',
      );
      final score = imported(
        flute([
          [
            opening(),
            eighth('C5', 'begin'),
            eighth('D5', 'end'),
            eighth('E5', 'begin'),
            eighth('F5', 'end'),
            for (final pitch in ['G5', 'A5', 'B5', 'C6']) eighth(pitch),
          ],
        ]),
      );

      expect(beamsOf(score, 0), [
        [0, 1],
        [2, 3],
      ]);
    });

    test('skips a beam the model cannot draw', () {
      String beamed(String state) => '<beam number="1">$state</beam>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 2, 'eighth', beamed('begin')),
            note('D5', 4, 'quarter', beamed('end')),
            note('E5', 2, 'eighth'),
            note('rest', 8, 'half'),
          ],
          [
            note('C5', 2, 'eighth', beamed('end')),
            note('D5', 2, 'eighth'),
            note('rest', 4, 'quarter'),
            note('rest', 8, 'half'),
          ],
        ]),
      );

      expect(
        [
          for (final bar in [0, 1])
            for (final chord in chordsIn(score, bar)) chord.beam,
        ],
        [
          BeamMode.auto,
          BeamMode.auto,
          BeamMode.auto,
          BeamMode.auto,
          BeamMode.begin,
        ],
      );
      expect(beamsOf(score, 0), isEmpty);
      expect(beamsOf(score, 1), isEmpty);
    });

    test('gives a chord no beam mode that the mode of one before it makes '
        'needless', () {
      String beamed(String state) => '<beam number="1">$state</beam>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 1, '16th', beamed('begin')),
            note('D5', 1, '16th', beamed('end')),
            note('E5', 2, 'eighth', beamed('begin')),
            note('F5', 2, 'eighth', beamed('continue')),
            note('G5', 2, 'eighth', beamed('end')),
            note('rest', 2, 'eighth'),
            note('rest', 8, 'half'),
          ],
        ]),
      );

      // Without its sixteenths the run no longer splits at the beat, so F5
      // joins E5 by itself.
      expect(
        [for (final chord in chordsIn(score, 0)) chord.beam],
        [
          BeamMode.auto,
          BeamMode.auto,
          BeamMode.begin,
          BeamMode.auto,
          BeamMode.auto,
        ],
      );
      expect(beamsOf(score, 0), [
        [0, 1],
        [2, 3, 4],
      ]);
    });

    test('leaves beams to the meter when the file draws none', () {
      final score = imported(
        flute([
          [
            opening(),
            for (final pitch in [
              'C5',
              'D5',
              'E5',
              'F5',
              'G5',
              'A5',
              'B5',
              'C6',
            ])
              note(pitch, 2, 'eighth'),
          ],
        ]),
      );

      expect(
        {for (final chord in chordsIn(score, 0)) chord.beam},
        {
          BeamMode.auto,
        },
      );
    });

    test('reads a missing accidental as never when the file declares '
        'accidentals', () {
      String document(String identification) => partwise(
        '$identification<part-list>${scorePart('P1')}</part-list>'
        '${part('P1', [
          [
            opening(),
            note('F#4', 4, 'quarter'),
            note('F#4', 4, 'quarter', '<accidental>sharp</accidental>'),
            note('G4', 8, 'half'),
          ],
        ])}',
      );
      const declared =
          '<identification><encoding>'
          '<supports element="accidental" type="yes"/>'
          '</encoding></identification>';

      expect(requestsIn(imported(document(declared)), 0), [
        AccidentalRequest.never,
        AccidentalRequest.auto,
        AccidentalRequest.auto,
      ]);
      expect(requestsIn(imported(document('')), 0), [
        AccidentalRequest.auto,
        AccidentalRequest.always,
        AccidentalRequest.auto,
      ]);
    });

    test('reads the side a slur is placed on, its orientation before its '
        'placement', () {
      SlurSide sideOf(String attributes) {
        final score = imported(
          flute([
            [
              opening(),
              note(
                'C5',
                8,
                'half',
                '<notations><slur type="start" $attributes/></notations>',
              ),
              note(
                'D5',
                8,
                'half',
                '<notations><slur type="stop"/></notations>',
              ),
            ],
          ]),
        );
        return (score.spanners.single.kind as Slur).side;
      }

      expect(sideOf(''), SlurSide.auto);
      expect(sideOf('placement="above"'), SlurSide.above);
      expect(sideOf('placement="below"'), SlurSide.below);
      expect(sideOf('orientation="over"'), SlurSide.above);
      expect(sideOf('orientation="under"'), SlurSide.below);
      expect(sideOf('orientation="under" placement="above"'), SlurSide.below);
    });

    test('pairs a slur stop written before its start', () {
      const start = '<notations><slur type="start"/></notations>';
      const stop = '<notations><slur type="stop"/></notations>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 16, 'whole', '<voice>1</voice>$stop'),
            backup(16),
            note('E4', 4, 'quarter', '<voice>2</voice>$start'),
          ],
        ]),
      );

      expect(spannersOf(score), ['slur 0@0-0@1/4']);
      expect(score.spanners.single.voice, VoiceSlot.two);
    });

    test('drops a slur that stops on a note of voice one that starts before '
        'the note it starts on', () {
      const start = '<notations><slur type="start"/></notations>';
      const stop = '<notations><slur type="stop"/></notations>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 16, 'whole', '<voice>1</voice>$stop'),
            backup(16),
            note('E4', 4, 'quarter', '<voice>2</voice>'),
            note('F4', 4, 'quarter', '<voice>2</voice>$start'),
          ],
        ]),
      );

      expect(spannersOf(score), isEmpty);
    });

    test('ends a slur of a second voice on the note of a third voice its '
        'stop is on, where the second voice has a gap, and writes it back', () {
      const start = '<notations><slur type="start"/></notations>';
      const stop = '<notations><slur type="stop"/></notations>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 16, 'whole', '<voice>1</voice>'),
            backup(16),
            note('E4', 4, 'quarter', '<voice>2</voice>'),
            note('F4', 4, 'quarter', '<voice>2</voice>$start'),
            forward(8, '<voice>2</voice>'),
            backup(16),
            forward(8, '<voice>3</voice>'),
            note('G4', 4, 'quarter', '<voice>3</voice>$stop'),
            forward(4, '<voice>3</voice>'),
          ],
        ]),
      );

      expect(spannersOf(score), ['slur 0@1/4-0@1/2']);
      final slur = score.spanners.single;
      expect(slur.kind, const Slur(endVoice: VoiceSlot.three));
      final from = score.anchorOf(slur, last: false)!;
      final to = score.anchorOf(slur, last: true)!;
      expect((from.voice, from.onset), (VoiceSlot.two, at(1, 4)));
      expect((to.voice, to.onset), (VoiceSlot.three, at(1, 2)));
      expect('${(to.event as ChordEvent).notes.single.tone}', 'G4');
    });

    test('starts a slur on the note of voice one its start is on, where the '
        'third voice its stop is in starts a note with that one', () {
      const start = '<notations><slur type="start"/></notations>';
      const stop = '<notations><slur type="stop"/></notations>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 4, 'quarter', '<voice>1</voice>$start'),
            note('D5', 4, 'quarter', '<voice>1</voice>'),
            note('E5', 8, 'half', '<voice>1</voice>'),
            backup(16),
            note('G4', 4, 'quarter', '<voice>3</voice>'),
            forward(4, '<voice>3</voice>'),
            note('A4', 4, 'quarter', '<voice>3</voice>$stop'),
            forward(4, '<voice>3</voice>'),
          ],
        ]),
      );

      expect(spannersOf(score), ['slur 0@0-0@1/2']);
      final slur = score.spanners.single;
      final from = score.anchorOf(slur, last: false)!;
      final to = score.anchorOf(slur, last: true)!;
      expect('${(from.event as ChordEvent).notes.single.tone}', 'C5');
      expect('${(to.event as ChordEvent).notes.single.tone}', 'A4');
      expect(slur.kind, const Slur(endVoice: VoiceSlot.three));
    });

    test('ends a slur on the note its stop is on, in a fourth voice that '
        'starts with a third or under a note voice one starts in that bar, '
        'and keeps it there through a save and an export', () {
      const start = '<notations><slur type="start"/></notations>';
      const stop = '<notations><slur type="stop"/></notations>';
      String end(Score score) {
        final on = score.anchorOf(score.spanners.single, last: true)!;
        final tone = (on.event as ChordEvent).notes.single.tone;
        return '${on.voice.name} $tone';
      }

      List<SpannerKind> kindsOf(Score score) => [
        for (final spanner in score.spanners) spanner.kind,
      ];

      final together = imported(
        flute([
          [
            opening(),
            note('C5', 16, 'whole', '<voice>1</voice>'),
            backup(16),
            note('E4', 4, 'quarter', '<voice>2</voice>'),
            note('F4', 4, 'quarter', '<voice>2</voice>$start'),
            forward(8, '<voice>2</voice>'),
            backup(16),
            forward(8, '<voice>3</voice>'),
            note('G4', 4, 'quarter', '<voice>3</voice>'),
            forward(4, '<voice>3</voice>'),
            backup(16),
            forward(8, '<voice>4</voice>'),
            note('A4', 4, 'quarter', '<voice>4</voice>$stop'),
            forward(4, '<voice>4</voice>'),
          ],
        ]),
      );
      final later = imported(
        flute([
          [
            opening(),
            note('C5', 16, 'whole', '<voice>1</voice>'),
            backup(16),
            forward(12, '<voice>2</voice>'),
            note('F4', 4, 'quarter', '<voice>2</voice>$start'),
          ],
          [
            note('D5', 16, 'whole', '<voice>1</voice>'),
            backup(16),
            note('E4', 4, 'quarter', '<voice>2</voice>'),
            forward(12, '<voice>2</voice>'),
            backup(16),
            forward(8, '<voice>3</voice>'),
            note('G4', 4, 'quarter', '<voice>3</voice>$stop'),
            forward(4, '<voice>3</voice>'),
          ],
        ]),
      );

      expect(kindsOf(together), [const Slur(endVoice: VoiceSlot.four)]);
      expect(kindsOf(later), [const Slur(endVoice: VoiceSlot.three)]);
      expect(end(together), 'four A4');
      expect(end(later), 'three G4');
    });

    test('keeps a slur on the notes its marks are on, one of them a note of '
        'voice one, where a third voice starts a note as the second voice '
        'stops', () {
      const start = '<notations><slur type="start"/></notations>';
      const stop = '<notations><slur type="stop"/></notations>';
      final third = [
        backup(16),
        forward(8, '<voice>3</voice>'),
        note('G4', 4, 'quarter', '<voice>3</voice>'),
        forward(4, '<voice>3</voice>'),
      ];
      final ending = imported(
        flute([
          [
            opening(),
            note('C5', 4, 'quarter', '<voice>1</voice>'),
            note('D5', 8, 'half', '<voice>1</voice>$stop'),
            note('E5', 4, 'quarter', '<voice>1</voice>'),
            backup(16),
            note('E4', 4, 'quarter', '<voice>2</voice>'),
            note('F4', 4, 'quarter', '<voice>2</voice>$start'),
            forward(8, '<voice>2</voice>'),
            ...third,
          ],
        ]),
      );
      final starting = imported(
        flute([
          [
            opening(),
            note('C5', 16, 'whole', '<voice>1</voice>$start'),
            backup(16),
            note('E4', 8, 'half', '<voice>2</voice>'),
            forward(4, '<voice>2</voice>'),
            note('F4', 4, 'quarter', '<voice>2</voice>$stop'),
            ...third,
          ],
        ]),
      );
      String tones(Score score) => [
        for (final last in [false, true])
          (score.anchorOf(score.spanners.single, last: last)!.event
                  as ChordEvent)
              .notes
              .single
              .tone,
      ].join(' to ');

      expect(spannersOf(ending), ['slur 0@1/4-0@1/2']);
      expect(tones(ending), 'F4 to D5');
      expect(spannersOf(starting), ['slur 0@0-0@3/4']);
      expect(tones(starting), 'C5 to F4');
      expect(starting.spanners.single.voice, VoiceSlot.one);
    });

    test('reads a slur in the voice of the note its start is on, where the '
        'voice of its stop is silent there, as MuseScore 4 writes and reads '
        'it', () {
      const stop = '<notations><slur type="stop" number="1"/></notations>';
      String read(String silence, [String side = '']) {
        final start =
            '<notations><slur type="start" number="1"$side/></notations>';
        final score = imported(
          flute([
            [
              opening(),
              note('C5', 8, 'half', '<voice>1</voice>$start'),
              note('D5', 8, 'half', '<voice>1</voice>'),
              backup(16),
              silence,
              note('E4', 4, 'quarter', '<voice>2</voice>$stop'),
              note('F4', 4, 'quarter', '<voice>2</voice>'),
            ],
          ]),
        );
        final slur = score.spanners.single;
        String on({required bool last}) {
          final timed = score.anchorOf(slur, last: last)!;
          return '${timed.voice.name} '
              '${(timed.event as ChordEvent).notes.single.tone}';
        }

        return '${slur.voice?.name} named '
            '${(slur.kind as Slur).endVoice?.name}, '
            '${on(last: false)} to ${on(last: true)}';
      }

      // MuseScore 4 writes the silence as a forward with no voice.
      expect(read(forward(8)), 'one named two, one C5 to two E4');
      expect(
        read('<note><rest/><duration>8</duration><voice>2</voice></note>'),
        'one named two, one C5 to two E4',
      );
      // MuseScore 4.2 and later write a slur's forced direction as both
      // attributes.
      expect(
        read(forward(8), ' orientation="under" placement="below"'),
        'one named two, one C5 to two E4',
      );
    });

    test('reads a slur with only a placement, between notes of voice one, '
        'in voice one', () {
      final score = imported(
        flute([
          [
            opening(),
            note(
              'C5',
              8,
              'half',
              '<notations><slur type="start" placement="below"/></notations>',
            ),
            note('D5', 8, 'half', '<notations><slur type="stop"/></notations>'),
          ],
        ]),
      );

      expect(score.spanners.single.voice, VoiceSlot.one);
    });

    test('leaves out a slur of a second voice whose stop is on a note of '
        'voice one that started before it, though a third voice starts a note '
        'as the second voice stops', () {
      const start = '<notations><slur type="start"/></notations>';
      const stop = '<notations><slur type="stop"/></notations>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 16, 'whole', '<voice>1</voice>$stop'),
            backup(16),
            note('E4', 4, 'quarter', '<voice>2</voice>'),
            note('F4', 4, 'quarter', '<voice>2</voice>$start'),
            forward(8, '<voice>2</voice>'),
            backup(16),
            forward(8, '<voice>3</voice>'),
            note('G4', 4, 'quarter', '<voice>3</voice>'),
            forward(4, '<voice>3</voice>'),
          ],
        ]),
      );

      expect(spannersOf(score), isEmpty);
    });

    test('leaves out a slur or glissando that stops on another staff where '
        'its own staff has only a note of voice one that started before '
        'it', () {
      for (final element in ['slur', 'glissando']) {
        String mark(String type) =>
            '<notations><$element type="$type"/></notations>';
        final score = imported(
          keyboard([
            [
              grand,
              note('C5', 16, 'whole', '<voice>1</voice><staff>1</staff>'),
              backup(16),
              note('E4', 4, 'quarter', '<voice>2</voice><staff>1</staff>'),
              note(
                'F4',
                4,
                'quarter',
                '<voice>2</voice><staff>1</staff>${mark('start')}',
              ),
              forward(8, '<voice>2</voice><staff>1</staff>'),
              backup(16),
              note('C3', 8, 'half', '<voice>5</voice><staff>2</staff>'),
              note(
                'D3',
                8,
                'half',
                '<voice>5</voice><staff>2</staff>${mark('stop')}',
              ),
            ],
          ]),
        );

        expect(spannersOf(score), isEmpty, reason: element);
      }
    });

    test('keeps a slur that stops on another staff, on the chord that a '
        'second voice of its own staff starts at the stop, where voice one '
        'holds its first note past that time', () {
      const start = '<notations><slur type="start"/></notations>';
      const stop = '<notations><slur type="stop"/></notations>';
      final score = imported(
        keyboard([
          [
            grand,
            note('C5', 16, 'whole', '<voice>1</voice><staff>1</staff>$start'),
            backup(16),
            forward(8),
            note('E4', 4, 'quarter', '<voice>2</voice><staff>1</staff>'),
            note('F4', 4, 'quarter', '<voice>2</voice><staff>1</staff>'),
            backup(16),
            note('C3', 16, 'whole', '<voice>5</voice><staff>2</staff>'),
            backup(16),
            forward(8),
            note('G2', 4, 'quarter', '<voice>6</voice><staff>2</staff>$stop'),
            note('A2', 4, 'quarter', '<voice>6</voice><staff>2</staff>'),
          ],
        ]),
      );

      expect(spannersOf(score), ['slur 0@0-0@1/2']);
      final slur = score.spanners.single;
      expect(slur.voice, VoiceSlot.two);
      expect((slur.kind as Slur).endVoice, isNull);
      Tone tone({required bool last}) =>
          (score.anchorOf(slur, last: last)!.event as ChordEvent)
              .notes
              .single
              .tone;
      expect('${tone(last: false)}', 'C5');
      expect('${tone(last: true)}', 'E4');
    });

    test('leaves a slur stop that nothing opened out of the next slur', () {
      const start = '<notations><slur type="start"/></notations>';
      const stop = '<notations><slur type="stop"/></notations>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 8, 'half', stop),
            note('D5', 8, 'half', start),
          ],
          [note('E5', 16, 'whole', stop)],
        ]),
      );

      expect(spannersOf(score), ['slur 0@1/2-1@0']);
    });

    test('reads a slide as a glissando, apart from a glissando of the same '
        'number', () {
      String mark(String name, String type) =>
          '<notations><$name type="$type" number="1"/></notations>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 4, 'quarter', mark('slide', 'start')),
            note('G5', 4, 'quarter', mark('glissando', 'start')),
            note('A5', 4, 'quarter', mark('slide', 'stop')),
            note('E5', 4, 'quarter', mark('glissando', 'stop')),
          ],
        ]),
      );

      expect(spannersOf(score), [
        'glissando 0@0-0@1/2',
        'glissando 0@1/4-0@3/4',
      ]);
    });

    group('a glissando on a note of a chord', () {
      String chord(List<(String, String)> notes) => [
        for (final (i, (pitch, mark)) in notes.indexed)
          note(
            pitch,
            4,
            'quarter',
            '${i > 0 ? '<chord/>' : ''}'
                '${mark.isEmpty ? '' : '<notations>$mark</notations>'}',
          ),
      ].join();
      String line(String type, [int number = 1]) =>
          '<glissando type="$type" number="$number"/>';
      Score read(String from, String to) => imported(
        flute([
          [opening(), from, to, note('rest', 8, 'half')],
        ]),
      );
      List<(String, String)> joined(Score score) => [
        for (final spanner in score.spanners)
          switch (score.glissandoNotes(spanner)) {
            (:final from, :final to) => ('${from?.tone}', '${to?.tone}'),
          },
      ];

      test('joins that note alone to the note the line ends on', () {
        final score = read(
          chord([('C4', ''), ('E4', ''), ('G4', line('start'))]),
          chord([('D4', ''), ('F4', ''), ('C5', line('stop'))]),
        );

        expect(joined(score), [('G4', 'C5')]);
      });

      test('joins a lower note of the next chord when its line ends there', () {
        final score = read(
          chord([('C4', ''), ('G4', line('start'))]),
          chord([('D4', line('stop')), ('C5', '')]),
        );

        expect(joined(score), [('G4', 'D4')]);
      });

      test('joins each note of a chord with two lines to its own', () {
        final score = read(
          chord([('C4', line('start')), ('G4', line('start', 2))]),
          chord([('D4', line('stop', 2)), ('C5', line('stop'))]),
        );

        expect(joined(score), [('C4', 'C5'), ('G4', 'D4')]);
      });

      test('keeps a line into one note of a chord apart from a line out of '
          'another', () {
        final score = imported(
          flute([
            [
              opening(),
              chord([('C4', line('start'))]),
              chord([('D4', line('start', 2)), ('C5', line('stop'))]),
              chord([('E4', line('stop', 2))]),
              note('rest', 4, 'quarter'),
            ],
          ]),
        );
        expect(joined(score), [('C4', 'C5'), ('D4', 'E4')]);
      });

      group('between two voices', () {
        String voiced(
          int voice,
          String pitch, {
          String mark = '',
          String type = 'quarter',
        }) => note(
          pitch,
          type == 'half' ? 8 : 4,
          type,
          '<voice>$voice</voice>'
          '${mark.isEmpty ? '' : '<notations>$mark</notations>'}',
        );
        Score read(List<String> one, List<String> two) => imported(
          flute([
            [opening(), ...one, backup(16), ...two],
          ]),
        );
        List<(String, String)> joined(Score score) => [
          for (final spanner in score.spanners)
            switch (score.glissandoNotes(spanner)) {
              (:final from, :final to) => ('${from?.tone}', '${to?.tone}'),
            },
        ];
        final ending = [
          voiced(1, 'C5'),
          voiced(1, 'D5', mark: line('stop')),
          voiced(1, 'rest', type: 'half'),
        ];

        test('ends on a note of voice one, whatever its own voice plays '
            'under that note', () {
          for (final own in [
            [voiced(2, 'E4', mark: line('start')), forward(4)],
            [voiced(2, 'E4', mark: line('start')), voiced(2, 'F4')],
            [voiced(2, 'E4', mark: line('start'), type: 'half')],
          ]) {
            final score = read(ending, [
              ...own,
              voiced(2, 'rest', type: 'half'),
            ]);

            expect(joined(score), [('E4', 'D5')], reason: '$own');
          }
        });

        test('drops a line that ends on a note that starts before the note '
            'it starts on', () {
          String eighth(String pitch, [String mark = '']) => note(
            pitch,
            2,
            'eighth',
            '<voice>2</voice>'
                '${mark.isEmpty ? '' : '<notations>$mark</notations>'}',
          );
          final held = [
            voiced(1, 'D5', mark: line('stop'), type: 'half'),
            voiced(1, 'rest', type: 'half'),
          ];

          final back = read(held, [
            eighth('E4'),
            eighth('F4', line('start')),
            forward(4),
            voiced(2, 'rest', type: 'half'),
          ]);
          final together = read(held, [
            voiced(2, 'E4', mark: line('start')),
            forward(4),
            voiced(2, 'rest', type: 'half'),
          ]);

          expect(joined(back), isEmpty);
          expect(joined(together), isEmpty);
        });

        test('starts on a note of voice one that a note of its last '
            'voice sounds under', () {
          final score = read(
            [
              voiced(1, 'C5', mark: line('start')),
              voiced(1, 'D5'),
              voiced(1, 'rest', type: 'half'),
            ],
            [
              voiced(2, 'E4'),
              voiced(2, 'F4', mark: line('stop')),
              voiced(2, 'rest', type: 'half'),
            ],
          );

          expect(joined(score), [('C5', 'F4')]);
        });
      });

      test('ends a line to a note of another staff on the top note of its '
          'own staff, and names no note there', () {
        String staffed(int staff, String pitch, [String mark = '']) => note(
          pitch,
          pitch == 'rest' ? 8 : 4,
          pitch == 'rest' ? 'half' : 'quarter',
          '<voice>$staff</voice><staff>$staff</staff>'
          '${mark.isEmpty ? '' : '<notations>$mark</notations>'}',
        );
        final score = imported(
          keyboard([
            [
              grand,
              staffed(1, 'C5', line('start')),
              staffed(1, 'D5'),
              staffed(1, 'rest'),
              backup(16),
              staffed(2, 'C3'),
              staffed(2, 'E3', line('stop')),
              staffed(2, 'rest'),
            ],
          ]),
        );
        final spanner = score.spanners.single;

        expect((spanner.kind as Glissando).to, isNull);
        expect('${score.glissandoNotes(spanner).to?.tone}', 'D5');
      });
    });

    test('reads any words with dashes as a tempo line', () {
      String line(String words) => direction([words, '<dashes type="start"/>']);
      final stop = direction(['<dashes type="stop"/>']);
      List<String> bar(String first, String second) => [
        line(first),
        note('C5', 4, 'quarter'),
        note('D5', 4, 'quarter'),
        stop,
        line(second),
        note('E5', 4, 'quarter'),
        note('F5', 4, 'quarter'),
        stop,
      ];
      final score = imported(
        flute([
          [
            opening(),
            ...bar('<words>Poco Rall.</words>', '<words>accel.</words>'),
          ],
          bar('<words>meno mosso</words>', '<words/>'),
        ]),
      );

      expect(spannersOf(score), [
        'Poco Rall. 0.75 0@0-0@1/4',
        'accel. ${4 / 3} 0@1/2-0@3/4',
        'meno mosso 1.0 1@0-1@1/4',
        ' 1.0 1@1/2-1@3/4',
      ]);
      expect([marksIn(score, 0), marksIn(score, 1)], [isEmpty, isEmpty]);
    });

    test("keeps a bar's own opening tempo over one the bar before ends "
        'with', () {
      final whole = note('C5', 16, 'whole');
      final score = imported(
        flute([
          [
            opening(),
            whole,
            direction([metronome(80)]),
          ],
          [
            direction([metronome(120)]),
            whole,
          ],
        ]),
      );

      expect(
        [for (final mark in score.measures[1].tempos) mark.tempo.bpm],
        [
          120,
        ],
      );
    });

    test('moves what a bar ends with to the next bar', () {
      final whole = note('C5', 16, 'whole');
      final score = imported(
        flute([
          [
            opening(),
            whole,
            direction(['<dynamics><f/></dynamics>']),
            direction(['<words>dolce</words>']),
            direction([
              '<metronome><beat-unit>quarter</beat-unit><per-minute>80</per-minute></metronome>',
            ]),
          ],
          [whole],
        ]),
      );

      expect(
        [marksIn(score, 0), marksIn(score, 1)],
        [
          isEmpty,
          ['0 f', '0 dolce'],
        ],
      );
      expect(
        [
          for (final column in score.measures)
            [
              for (final mark in column.tempos)
                (mark.offset.wholeNotes, mark.tempo.bpm),
            ],
        ],
        [
          isEmpty,
          [(Fraction.zero, 80)],
        ],
      );
    });

    test('moves a direction by its offset, and no further back than the '
        'start of its bar', () {
      String offset(int divisions) => '<offset>$divisions</offset>';
      final score = imported(
        flute([
          [
            opening(),
            direction(['<dynamics><mf/></dynamics>'], more: offset(-4)),
            note('C5', 4, 'quarter'),
            note('D5', 4, 'quarter'),
            direction(['<dynamics><f/></dynamics>'], more: offset(4)),
            note('E5', 4, 'quarter'),
            note('F5', 4, 'quarter'),
            direction(['<dynamics><p/></dynamics>'], more: offset(-12)),
            direction([metronome(90)], more: offset(-8)),
          ],
        ]),
      );

      expect(marksIn(score, 0), ['0 mf', '1/4 p', '3/4 f']);
      expect(
        [
          for (final mark in score.measures.single.tempos)
            (mark.offset.wholeNotes, mark.tempo.bpm),
        ],
        [(Fraction(1, 2), 90)],
      );
    });

    test('keeps a direction on its event when its offset reaches no '
        'other', () {
      String offset(int divisions) => '<offset>$divisions</offset>';
      String dynamic(String level, String more) =>
          direction(['<dynamics><$level/></dynamics>'], more: more);
      final score = imported(
        flute([
          [
            opening(),
            dynamic('f', offset(1)),
            note('C5', 8, 'half'),
            dynamic('p', offset(-1)),
            dynamic('mf', offset(-4)),
            note('D5', 8, 'half'),
            dynamic('ff', offset(-1)),
          ],
          [
            note('C5', 4, 'quarter'),
            note('D5', 4, 'quarter'),
            dynamic('pp', offset(3)),
            dynamic('mp', '<offset sound="yes">1</offset>'),
            note('E5', 4, 'quarter'),
            note('F5', 4, 'quarter'),
          ],
        ]),
      );

      expect(
        [marksIn(score, 0), marksIn(score, 1)],
        [
          ['0 f', '1/2 p', '1/2 mf'],
          ['0 ff', '9/16 mp', '3/4 pp'],
        ],
      );
    });

    test('keeps a tempo mark on the nearest event of any staff of its '
        'part', () {
      const offset = '<offset>3</offset>';
      final score = imported(
        keyboard([
          [
            grand,
            direction(['<dynamics><f/></dynamics>'], more: offset),
            direction([metronome(90)], more: offset),
            direction(['<rehearsal>A</rehearsal>'], more: offset),
            note('C5', 16, 'whole', '<staff>1</staff>'),
            backup(16),
            for (final pitch in ['C3', 'D3', 'E3', 'F3'])
              note(pitch, 4, 'quarter', '<voice>2</voice><staff>2</staff>'),
          ],
        ]),
      );

      expect(marksIn(score, 0), ['0 f']);
      expect(
        [
          for (final mark in score.measures.single.tempos)
            (mark.offset.wholeNotes, mark.tempo.bpm),
        ],
        [(Fraction(1, 4), 90)],
      );
      expect(score.measures.single.rehearsal, 'A');
    });

    test('moves a dynamic or words written where their staff has no event '
        'to the event of another staff that the offset names', () {
      final score = imported(
        keyboard([
          [
            grand,
            direction(['<dynamics><f/></dynamics>'], more: '<staff>1</staff>'),
            note('C5', 16, 'whole', '<staff>1</staff>'),
            backup(16),
            for (final pitch in ['C3', 'D3', 'E3', 'F3'])
              note(pitch, 4, 'quarter', '<voice>2</voice><staff>2</staff>'),
            direction([
              '<dynamics><p/></dynamics>',
            ], more: '<offset>-12</offset><staff>1</staff>'),
            direction([
              '<words>dolce</words>',
            ], more: '<offset>-8</offset><staff>1</staff>'),
          ],
        ]),
      );

      expect(marksIn(score, 0), ['0 f', '1/4 p', '1/2 dolce']);
    });

    test('keeps a dynamic on the event it is written on when its offset '
        'lands on an event of another staff', () {
      final score = imported(
        keyboard([
          [
            grand,
            direction([
              '<dynamics><f/></dynamics>',
            ], more: '<offset>4</offset><staff>1</staff>'),
            note('C5', 16, 'whole', '<staff>1</staff>'),
            backup(16),
            for (final pitch in ['C3', 'D3', 'E3', 'F3'])
              note(pitch, 4, 'quarter', '<voice>2</voice><staff>2</staff>'),
          ],
        ]),
      );

      expect(marksIn(score, 0), ['0 f']);
    });

    test('keeps a line end on its event when its offset reaches no other, '
        'and else where the offset puts it', () {
      String offset(int divisions) => '<offset>$divisions</offset>';
      const start = '<wedge type="crescendo"/>';
      const stop = '<wedge type="stop"/>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 4, 'quarter'),
            direction(['<dynamics><pp/></dynamics>', start], more: offset(-1)),
            note('D5', 4, 'quarter'),
            note('E5', 4, 'quarter'),
            direction([stop, '<dynamics><ff/></dynamics>'], more: offset(1)),
            note('F5', 4, 'quarter'),
          ],
          [
            direction([start]),
            note('C5', 8, 'half'),
            note('D5', 8, 'half'),
            direction([stop], more: offset(-6)),
          ],
        ]),
      );

      expect(spannersOf(score), [
        'crescendo 0@1/4-0@1/2',
        'crescendo 1@0-1@1/2',
      ]);
      expect(marksIn(score, 0), ['1/4 pp', '3/4 ff']);
    });

    test('holds what ends the last bar, or what an offset moves past its '
        'end, on the last event of the bar', () {
      String offset(int divisions) => '<offset>$divisions</offset>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 8, 'half'),
            direction(['<dynamics><f/></dynamics>'], more: offset(8)),
            note('D5', 8, 'half'),
          ],
          [
            note('C5', 4, 'quarter'),
            note('D5', 4, 'quarter'),
            direction(['<dynamics><ppp/></dynamics>'], more: offset(4)),
            note('E5', 4, 'quarter'),
            direction(['<dynamics><fff/></dynamics>'], more: offset(8)),
            note('F5', 4, 'quarter'),
            direction(['<words>dolce</words>']),
            direction(['<rehearsal>B</rehearsal>']),
            direction([metronome(90)], more: offset(4)),
          ],
        ]),
      );

      expect(
        [marksIn(score, 0), marksIn(score, 1)],
        [
          isEmpty,
          ['0 f', '3/4 ppp', '3/4 fff', '3/4 dolce'],
        ],
      );
      expect(
        [
          for (final mark in score.measures[1].tempos)
            (mark.offset.wholeNotes, mark.tempo.bpm),
        ],
        [(Fraction(3, 4), 90)],
      );
      expect(score.measures[1].rehearsal, 'B');
    });

    test('leaves an octave line over the notes written inside it, whatever '
        'its offset', () {
      Score lined(String offset) => imported(
        flute([
          [
            opening(),
            note('C5', 4, 'quarter'),
            direction(['<octave-shift type="down" size="8"/>'], more: offset),
            note('D6', 4, 'quarter'),
            note('E6', 4, 'quarter'),
            direction(['<octave-shift type="stop" size="8"/>'], more: offset),
            note('F5', 4, 'quarter'),
          ],
        ]),
      );

      final moved = lined('<offset>4</offset>');
      expect(spannersOf(moved), ['up8 0@1/4-0@1/2']);
      expect(items(moved, 0), items(lined(''), 0));
    });

    test('pairs a hairpin with a stop written before its start, as after a '
        'backup', () {
      final score = imported(
        flute([
          [
            opening(),
            for (final pitch in ['G4', 'A4', 'B4', 'C5'])
              note(pitch, 4, 'quarter'),
            direction(['<wedge type="stop"/>']),
            backup(16),
            note('rest', 8, 'half', '<voice>2</voice>'),
            direction(['<wedge type="diminuendo"/>']),
            note('rest', 8, 'half', '<voice>2</voice>'),
          ],
        ]),
      );

      expect(spannersOf(score), ['diminuendo 0@1/2-0@3/4']);
    });

    test('pairs each of two hairpins of a bar whose stops are both written '
        'first', () {
      String wedge(String type, int number) =>
          direction(['<wedge type="$type" number="$number"/>']);
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 4, 'quarter'),
            note('D5', 4, 'quarter'),
            wedge('stop', 1),
            note('E5', 4, 'quarter'),
            note('F5', 4, 'quarter'),
            wedge('stop', 2),
            backup(16),
            wedge('crescendo', 1),
            note('rest', 8, 'half', '<voice>2</voice>'),
            wedge('diminuendo', 2),
            note('rest', 8, 'half', '<voice>2</voice>'),
          ],
        ]),
      );

      expect(spannersOf(score), [
        'crescendo 0@0-0@1/4',
        'diminuendo 0@1/2-0@3/4',
      ]);
    });

    test('pairs two hairpins of one number whose stops are both written '
        'first, each with the first stop it reaches', () {
      final stop = direction(['<wedge type="stop"/>']);
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 4, 'quarter'),
            note('D5', 4, 'quarter'),
            stop,
            note('E5', 4, 'quarter'),
            note('F5', 4, 'quarter'),
            stop,
            backup(16),
            direction(['<wedge type="crescendo"/>']),
            forward(8),
            direction(['<wedge type="diminuendo"/>']),
            forward(8),
          ],
        ]),
      );

      expect(spannersOf(score), [
        'crescendo 0@0-0@1/4',
        'diminuendo 0@1/2-0@3/4',
      ]);
    });

    test('keeps a start with its own stop, after a stray stop that reaches '
        'past it', () {
      final quarters = [
        for (final pitch in ['C5', 'D5', 'E5', 'F5']) note(pitch, 4, 'quarter'),
      ];
      List<String> bar(String stray, String start, String stop) => [
        opening(),
        ...quarters,
        stray,
        backup(16),
        start,
        forward(4),
        stop,
        forward(12),
      ];
      final wedgeStop = direction(['<wedge type="stop"/>']);
      final dashesStop = direction(['<dashes type="stop"/>']);
      final hairpin = imported(
        flute([
          bar(wedgeStop, direction(['<wedge type="crescendo"/>']), wedgeStop),
        ]),
      );
      final line = imported(
        flute([
          bar(
            dashesStop,
            direction(['<words>rit.</words>', '<dashes type="start"/>']),
            dashesStop,
          ),
        ]),
      );

      expect(spannersOf(hairpin), ['crescendo 0@0-0@0']);
      expect(spannersOf(line), ['rit. 0.75 0@0-0@0']);
    });

    test('pairs a hairpin of each bar with the stop written first in its own '
        'bar', () {
      final bar = [
        note('C5', 4, 'quarter'),
        note('D5', 4, 'quarter'),
        note('E5', 4, 'quarter'),
        note('F5', 4, 'quarter'),
        direction(['<wedge type="stop"/>']),
        backup(8),
        direction(['<wedge type="crescendo"/>']),
        forward(8),
      ];
      final score = imported(
        flute([
          [opening(), ...bar],
          bar,
        ]),
      );

      expect(spannersOf(score), [
        'crescendo 0@1/2-0@3/4',
        'crescendo 1@1/2-1@3/4',
      ]);
    });

    test('leaves out a hairpin it cannot draw, with a warning', () {
      final whole = note('C5', 16, 'whole');
      final open = direction(['<wedge type="crescendo"/>']);
      final unstopped = importMusicXml(
        flute([
          [opening(), open, whole],
        ]),
      );
      final atTheEnd = importMusicXml(
        flute([
          [
            opening(),
            whole,
            open,
            direction(['<wedge type="stop"/>']),
          ],
        ]),
      );

      expect(unstopped.score.spanners, isEmpty);
      expect(atTheEnd.score.spanners, isEmpty);
      expect(
        [
          for (final read in [unstopped, atTheEnd])
            for (final warning in read.warnings) warning.message,
        ],
        [
          'a hairpin that never stops; left out',
          'a hairpin with no time to cover; left out',
        ],
      );
    });

    group('a dynamics element', () {
      String dynamics(String inside, {String placement = '', int? offset}) =>
          '<direction$placement><direction-type><dynamics>$inside</dynamics>'
          '</direction-type>'
          '${offset == null ? '' : '<offset>$offset</offset>'}</direction>';

      /// The directions of a bar of a whole note under each of [elements],
      /// and the warnings of reading them.
      (List<String>, List<String>) read(List<String> elements) {
        final (:score, :warnings) = importMusicXml(
          flute([
            [opening(), ...elements, note('C5', 16, 'whole')],
          ]),
        );
        return (
          marksIn(score, 0),
          [for (final warning in warnings) warning.message],
        );
      }

      test('keeps the words written with its sign', () {
        final (marks, warnings) = read([
          dynamics('<other-dynamics>più </other-dynamics><f/>'),
          dynamics('<p/><other-dynamics> sempre</other-dynamics>'),
          dynamics('<pp/><other-dynamics>  ad\n libitum\n</other-dynamics>'),
        ]);

        expect(marks, ['0 più f', '0 p sempre', '0 pp ad libitum']);
        expect(warnings, isEmpty);
      });

      test('keeps them when an offset moves it', () {
        final score = imported(
          flute([
            [
              opening(),
              dynamics(
                '<other-dynamics>più</other-dynamics><f/><p/>'
                '<other-dynamics>sub.</other-dynamics>',
                offset: 8,
              ),
              note('C5', 8, 'half'),
              note('D5', 8, 'half'),
            ],
          ]),
        );

        expect(marksIn(score, 0), ['1/2 più f+p sub.']);
      });

      test('with no sign is its words, below the staff unless placed '
          'above', () {
        final (marks, warnings) = read([
          dynamics('<other-dynamics>dolce</other-dynamics>'),
          dynamics(
            '<other-dynamics>espr.</other-dynamics>',
            placement: ' placement="above"',
          ),
        ]);

        expect(marks, ['0 dolce below', '0 espr.']);
        expect(warnings, isEmpty);
      });

      test('reads every sign, also one spelled in other-dynamics, as one '
          'marking', () {
        final (marks, warnings) = read([
          for (final sign in ['fz', 'rf', 'sfp', 'sffz']) dynamics('<$sign/>'),
          dynamics('<f/><pp/>'),
          dynamics('<other-dynamics>sfz</other-dynamics>'),
        ]);

        expect(marks, [
          '0 fz',
          '0 rf',
          '0 sfp',
          '0 sffz',
          '0 f+pp',
          '0 sfz',
        ]);
        expect(warnings, isEmpty);
      });

      test('writes a sign the model has no value for as words, with a '
          'warning', () {
        final (marks, warnings) = read([
          dynamics('<other-dynamics>sff</other-dynamics>'),
          dynamics('<sfpp/>'),
          dynamics('<f/><n/>'),
        ]);

        expect(marks, ['0 sff below', '0 sfpp below', '0 f n']);
        expect(
          warnings,
          List.filled(3, 'no such dynamic sign; written as words'),
        );
      });

      test('never runs a sign it writes as words into the words beside '
          'it', () {
        final (marks, _) = read([
          dynamics(
            '<other-dynamics>sff</other-dynamics>'
            '<other-dynamics>sempre</other-dynamics>',
          ),
          dynamics('<f/><sfpp/><other-dynamics>sempre</other-dynamics>'),
          dynamics(
            '<other-dynamics>molto </other-dynamics><sfpp/><f/>',
          ),
        ]);

        expect(marks, [
          '0 sff sempre below',
          '0 f sfpp sempre',
          '0 molto sfpp f',
        ]);
      });

      test('warns about words between its signs, and about nothing to '
          'print', () {
        final (marks, warnings) = read([
          dynamics('<f/><other-dynamics>poi</other-dynamics><p/>'),
          dynamics('<other-dynamics/>'),
        ]);

        expect(marks, ['0 f+p poi']);
        expect(warnings, [
          'words between dynamic signs; written after them',
          'a dynamics with nothing to print; left out',
        ]);
      });
    });

    test('reads the words of a tempo line as one line', () {
      final score = imported(
        flute([
          [
            opening(),
            direction([
              '<words>poco a\n</words><words>poco rit.\n</words>',
              '<dashes type="start"/>',
            ]),
            note('C5', 16, 'whole'),
            direction(['<dashes type="stop"/>']),
          ],
        ]),
      );

      expect(spannersOf(score), ['poco a poco rit. 0.75 0@0-0@0']);
    });

    test('draws a note that crosses to the other staff there', () {
      final score = imported(
        keyboard([
          [
            grand,
            note('C5', 4, 'quarter', '<voice>1</voice><staff>1</staff>'),
            note('G3', 4, 'quarter', '<voice>1</voice><staff>2</staff>'),
            note('E5', 8, 'half', '<voice>1</voice><staff>1</staff>'),
            backup(16),
            note('C3', 16, 'whole', '<voice>5</voice><staff>2</staff>'),
          ],
        ]),
      );

      expect(items(score, 0), ['C5/quarter', 'rest/quarter', 'E5/half']);
      expect(items(score, 0, staff: 1), [
        'rest/quarter',
        'G3/quarter',
        'rest/half',
      ]);
      expect(items(score, 0, staff: 1, slot: VoiceSlot.two), ['C3/whole']);
    });

    test('keeps the staves apart when the file numbers no voices', () {
      final score = imported(
        keyboard([
          [
            grand,
            note('C5', 16, 'whole', '<staff>1</staff>'),
            backup(16),
            note('C3', 16, 'whole', '<staff>2</staff>'),
          ],
        ]),
      );

      expect(
        [items(score, 0), items(score, 0, staff: 1)],
        [
          ['C5/whole'],
          ['C3/whole'],
        ],
      );
    });

    group('approximates what the model cannot hold', () {
      List<String> warned(String xml) => [
        for (final warning in importMusicXml(xml).warnings) warning.message,
      ];

      test('a second key or meter in a bar is left out', () {
        const change =
            '<attributes><key><fifths>2</fifths></key>'
            '<time><beats>3</beats><beat-type>4</beat-type></time>'
            '</attributes>';
        final half = note('C5', 8, 'half');
        final xml = flute([
          [opening(), half, change, half],
        ]);
        final column = imported(xml).measures.single;

        expect(
          (column.key.fifths, column.meter),
          (0, Meter.fourFour),
        );
        expect(warned(xml), [
          'a second key in the bar; left out',
          'a second meter in the bar; left out',
        ]);
      });

      test('a voice that shares a slot takes a free one', () {
        final xml = edited(base, [
          (
            e5,
            '$e5${backup(48)}${note('E4', 48, 'whole', '<voice>5</voice>')}',
          ),
        ]);
        final score = imported(xml);

        expect(items(score, 0, slot: VoiceSlot.two), ['E4/whole']);
        expect(warned(xml), [
          'voice 5 shares its slot on staff 1; drawn as voice 2 there',
        ]);
      });

      test('a voice that crosses staves is split into a voice on each', () {
        String cross(String pitch, int staff, [String more = '']) => note(
          pitch,
          4,
          'quarter',
          '$more<voice>1</voice><staff>$staff</staff>',
        );
        final xml = keyboard([
          [
            grand,
            cross('C4', 2),
            cross('E5', 1),
            cross('F5', 1),
            cross('G5', 1),
          ],
        ]);
        final score = imported(xml);

        expect(items(score, 0), [
          'rest/quarter',
          'E5/quarter',
          'F5/quarter',
          'G5/quarter',
        ]);
        expect(items(score, 0, staff: 1).first, 'C4/quarter');
        expect(warned(xml), [
          'voice 1 crosses staves; split into a voice on each',
        ]);
      });

      test('a voice that crosses staves in a tuplet is drawn on the staff of '
          'most of its notes', () {
        String cross(String pitch, int staff, [String more = '']) => note(
          pitch,
          4,
          'eighth',
          '<time-modification><actual-notes>3</actual-notes>'
              '<normal-notes>2</normal-notes></time-modification>'
              '$more<voice>1</voice><staff>$staff</staff>',
        );
        final xml = keyboard([
          [
            grand.replaceFirst('>4</divisions>', '>12</divisions>'),
            cross('C4', 2),
            cross('E5', 1),
            cross('F5', 1),
            note('G5', 36, 'half', '<dot/><voice>1</voice><staff>1</staff>'),
          ],
        ]);

        expect(items(imported(xml), 0).last, 'G5/half.');
        expect(warned(xml), ['voice 1 crosses staves; drawn on staff 1']);
      });

      test('a value with more dots than three, keeping the times', () {
        final xml = flute([
          [
            opening(divisions: 8),
            note('C5', 15, 'half', '<dot/><dot/><dot/><dot/>'),
            note('D5', 17, 'half'),
          ],
        ]);
        final score = imported(xml);

        expect(items(score, 0).first, 'C5/half...');
        expect(items(score, 0).last, 'D5/half');
        expect(warned(xml), ['drawn with 3 dots instead of 4']);
      });

      test('several meters at once, as one over their shortest unit', () {
        final xml = flute([
          [
            opening().replaceFirst(
              '<time><beats>4</beats><beat-type>4</beat-type></time>',
              '<time><beats>3</beats><beat-type>8</beat-type>'
                  '<beats>2</beats><beat-type>4</beat-type></time>',
            ),
            note('C5', 14, 'whole', '<dot/><dot/>'),
          ],
        ]);
        final meter = imported(xml).measures.first.meter;

        expect(meter.groups, [3, 4]);
        expect(meter.unit, 8);
        expect(warned(xml), ['several meters at once; written as one over 8']);
      });

      test('a tuplet with no ratio, as plain notes', () {
        final xml = edited(base, [
          (
            c5,
            note(
              'C5',
              12,
              'quarter',
              '<notations><tuplet type="start"/></notations>',
            ),
          ),
          (
            d5,
            note(
              'D5',
              12,
              'quarter',
              '<notations><tuplet type="stop"/></notations>',
            ),
          ),
        ]);

        expect(items(imported(xml), 0), [
          'C5/quarter',
          'D5/quarter',
          'E5/half',
        ]);
        expect(warned(xml), [
          'a tuplet with no ratio; its notes are read as plain notes',
        ]);
      });

      test('unpitched notes with no drum: a wood block, or in a pitched part '
          'the pitch they are drawn at', () {
        final drums = flute([
          [opening(), unpitched('B', 4, 16, 'whole')],
        ]);
        final kit = imported(drums).parts.single.instrument.drums.single;
        expect((kit.position, kit.midiKey), (const Pitch(Step.b, 4), 76));

        final stray = edited(base, [(c5, unpitched('C', 5, 12, 'quarter'))]);
        expect(items(imported(stray), 0).first, 'C5/quarter');
        expect(warned(stray), [
          'an unpitched note in a pitched part; read as its position',
        ]);
      });

      test('a slur from a grace to its principal, on the grace', () {
        final xml = edited(base, [
          (
            d5,
            '<note><grace/>${_pitchOf('E5')}<type>eighth</type>'
                '<notations><slur type="start"/></notations></note>'
                '${note('D5', 12, 'quarter', '<notations><slur type="stop"/></notations>')}',
          ),
        ]);
        final score = imported(xml);
        final chord =
            score.measures.first.staves.single
                    .voice(VoiceSlot.one)!
                    .items
                    .elementAt(1)
                as ChordEvent;

        expect(chord.graces.single.slurred, isTrue);
        expect(score.spanners, isEmpty);
      });
    });

    test('hides a part only by its first bar, and never every part', () {
      const hide = '<staff-details print-object="no"/>';
      final whole = note('C5', 16, 'whole');
      String document({required bool hideFirst, required bool hideSecond}) =>
          partwise(
            '<part-list>${scorePart('P1')}'
            '${scorePart('P2', name: 'Oboe')}</part-list>'
            '${part('P1', [
              [opening(more: hideFirst ? hide : ''), whole],
              ['<attributes>$hide</attributes>', whole],
            ])}'
            '${part('P2', [
              [opening(more: hideSecond ? hide : ''), whole],
              [whole],
            ])}',
          );
      List<bool> hidden(String xml) => [
        for (final part in imported(xml).parts) part.hidden,
      ];

      expect(hidden(document(hideFirst: false, hideSecond: true)), [
        false,
        true,
      ]);
      expect(hidden(document(hideFirst: true, hideSecond: true)), [
        false,
        false,
      ]);
      final shownLater = document(hideFirst: false, hideSecond: true)
          .replaceFirst(
            '<measure number="2"><note>',
            '<measure number="2"><attributes>'
                '<staff-details print-object="yes"/></attributes><note>',
          );
      expect(hidden(shownLater), [false, false]);
    });

    test('accepts tuplet durations rounded to whole divisions', () {
      final score = imported(
        flute([
          [
            opening(),
            note(
              'C5',
              1,
              'eighth',
              '$triplet<notations><tuplet type="start"/></notations>',
            ),
            note('D5', 1, 'eighth', triplet),
            note(
              'E5',
              2,
              'eighth',
              '$triplet<notations><tuplet type="stop"/></notations>',
            ),
            note('F5', 4, 'quarter'),
            note('G5', 8, 'half'),
          ],
        ]),
      );

      expect(items(score, 0), [
        '3:2[C5/eighth, D5/eighth, E5/eighth]',
        'F5/quarter',
        'G5/half',
      ]);
    });

    test('keeps the written value of a note whose duration disagrees with '
        'it, and starts the next note where that value ends', () {
      final score = imported(
        flute([
          [
            opening(beats: 3),
            note('C5', 4, 'quarter'),
            note('D5', 4, 'quarter'),
            note('E5', 2, 'eighth'),
            note('F5', 2, '16th', '<dot/>'),
            note('G5', 1, '16th'),
          ],
        ]),
      );

      expect(items(score, 0), [
        'C5/quarter',
        'D5/quarter',
        'E5/eighth',
        'F5/sixteenth.',
        'G5/sixteenth',
      ]);
      expect(score.measures.single.length, Length(Fraction(25, 32)));
    });

    test('backs up by the durations of notes whose written values disagree '
        'with them', () {
      const one = '<voice>1</voice>';
      const two = '<voice>2</voice>';
      final shorter = imported(
        flute([
          [
            opening(beats: 3),
            note('C5', 4, 'quarter', one),
            note('D5', 4, 'quarter', one),
            note('E5', 2, 'eighth', one),
            note('F5', 2, '16th', '<dot/>$one'),
            backup(12),
            note('C4', 12, 'half', '<dot/>$two'),
          ],
        ]),
      );
      final longer = imported(
        flute([
          [
            opening(),
            note('C5', 2, 'quarter', one),
            note('D5', 4, 'quarter', one),
            note('E5', 4, 'quarter', one),
            backup(10),
            note('C4', 8, 'half', two),
            note('D4', 8, 'half', two),
          ],
        ]),
      );

      expect(items(shorter, 0, slot: VoiceSlot.two), ['C4/half.']);
      expect(shorter.measures.single.length, Length(Fraction(3, 4)));
      expect(items(longer, 0, slot: VoiceSlot.two), ['C4/half', 'D4/half']);
      expect(longer.measures.single.length, Length.whole);
    });

    test('stops a backup at the start of its bar', () {
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 16, 'whole', '<voice>1</voice>'),
            backup(20),
            note('C4', 16, 'whole', '<voice>2</voice>'),
          ],
        ]),
      );

      expect(items(score, 0, slot: VoiceSlot.two), ['C4/whole']);
      expect(score.measures.single.length, Length.whole);
    });

    test('closes a tuplet of mixed values where the time modification '
        'ends', () {
      final score = imported(
        flute([
          [
            opening(divisions: 3, beats: 2),
            note('C5', 2, 'quarter', triplet),
            note('D5', 1, 'eighth', triplet),
            note('E5', 3, 'quarter'),
          ],
        ]),
      );

      expect(items(score, 0), ['3:2[C5/quarter, D5/eighth]', 'E5/quarter']);
    });

    test('keeps a tie that ends on its tone in another voice', () {
      final score = imported(
        flute([
          [
            opening(),
            note(
              'C5',
              8,
              'half',
              '<tie type="start"/><voice>1</voice>'
                  '<notations><tied type="start"/></notations>',
            ),
            note('D5', 4, 'quarter', '<voice>1</voice>'),
            note(
              'E5',
              4,
              'quarter',
              '<voice>1</voice><notations><tied type="let-ring"/></notations>',
            ),
            backup(8),
            note(
              'C5',
              8,
              'half',
              '<tie type="stop"/><voice>2</voice>'
                  '<notations><tied type="stop"/></notations>',
            ),
          ],
        ]),
      );

      expect(items(score, 0), ['C5/half~', 'D5/quarter', 'E5/quarter~lv']);
    });

    group('a tie from voice one into voice two of its staff', () {
      test('plays the two notes as one', () {
        final [c, d] = Timeline(imported(tieIntoVoiceTwo)).attacks;

        expect((c.onset, c.key, d.key), (Fraction.zero, 72, 74));
        expect(
          c.duration,
          d.duration * Fraction(2),
          reason: 'the C5 lasts the whole bar',
        );
        expect(d.onset, d.duration, reason: 'the D5 starts halfway');
      });
    });

    group('a tie that does not join two neighbours', () {
      const start = '<tie type="start"/>';
      const stop = '<tie type="stop"/>';
      const lost = 'a tie ends on no note; left out';

      String grace(String pitch, String more) =>
          '<note><grace/>${_pitchOf(pitch)}$more<type>eighth</type></note>';

      /// Expects [xml] to play [attacks], each a MIDI key and the quarters
      /// it holds, and to import with [warnings].
      void reads(
        String xml,
        List<(int, int)> attacks, {
        List<String> warnings = const [],
      }) {
        final read = importMusicXml(xml);

        expect(
          [for (final a in Timeline(read.score).attacks) (a.key, a.duration)],
          [for (final (key, quarters) in attacks) (key, Fraction(quarters))],
        );
        expect([for (final w in read.warnings) w.message], warnings);
      }

      test('holds a grace note into its main note', () {
        final xml = flute([
          [opening(), grace('E4', start), note('E4', 16, 'whole', stop)],
        ]);

        reads(xml, [(64, 4)]);
      });

      test('holds a note over the notes between', () {
        final xml = flute([
          [
            opening(),
            note('E4', 4, 'quarter', start),
            note('A4', 4, 'quarter'),
            note('E4', 4, 'quarter', stop),
            note('G4', 4, 'quarter'),
          ],
        ]);

        reads(xml, [(64, 3), (69, 1), (67, 1)]);
      });

      test('holds a broken chord into its chord', () {
        final xml = flute([
          [
            opening(),
            note('rest', 8, 'half'),
            note('E4', 4, 'quarter', start),
            note('G4', 4, 'quarter', start),
          ],
          [
            note('E4', 16, 'whole', stop),
            note('G4', 16, 'whole', '<chord/>$stop'),
          ],
        ]);

        reads(xml, [(64, 6), (67, 5)]);
      });

      test(
        'holds a note into a voice the next bar draws on the other staff',
        () {
          final xml = keyboard([
            [
              grand,
              note('rest', 12, 'half', '<dot/><voice>2</voice>'),
              note('A3', 4, 'quarter', '$start<voice>2</voice>'),
            ],
            [
              note('A3', 4, 'quarter', '$stop<voice>2</voice><staff>1</staff>'),
              for (final pitch in ['C3', 'E3', 'G3'])
                note(pitch, 4, 'quarter', '<voice>2</voice><staff>2</staff>'),
            ],
          ]);

          final (:score, :warnings) = importMusicXml(xml);

          expect(Timeline(score).attacks.first.duration, Fraction(2));
          expect(
            [for (final warning in warnings) warning.message],
            [contains('crosses staves')],
          );
        },
      );

      test('holds a note over a gap in its voice', () {
        final xml = flute([
          [
            opening(),
            note('E4', 4, 'quarter', '$start<voice>2</voice>'),
            forward(4, '<voice>2</voice>'),
            note('E4', 8, 'half', '$stop<voice>2</voice>'),
          ],
        ]);

        reads(xml, [(64, 4)]);
      });

      test('holds a note into the same sound spelled otherwise', () {
        final xml = flute([
          [
            opening(),
            note('G#4', 8, 'half', start),
            note('Ab4', 8, 'half', stop),
          ],
        ]);

        reads(xml, [(68, 4)]);
      });

      test('reads a tied mark that continues as one that stops and starts', () {
        String tied(String type) =>
            '<notations><tied type="$type"/></notations>';
        final xml = flute([
          [
            opening(),
            note('E4', 4, 'quarter', tied('start')),
            note('A4', 4, 'quarter'),
            note('E4', 4, 'quarter', tied('continue')),
            note('E4', 4, 'quarter', tied('stop')),
          ],
        ]);

        reads(xml, [(64, 4), (69, 1)]);
      });

      test('gives a note that two voices tie into one tie, and warns of the '
          'other', () {
        final xml = flute([
          [
            opening(),
            note('C5', 16, 'whole', start),
            backup(16),
            note('C5', 16, 'whole', '$start<voice>2</voice>'),
          ],
          [
            note('C5', 8, 'half', '$stop$start'),
            note('C5', 8, 'half', stop),
          ],
        ]);

        reads(xml, [(72, 8), (72, 4)], warnings: [lost]);
      });

      test('leaves out a tie that ends on no note, and says so', () {
        final xml = flute([
          [
            opening(),
            note('E4', 8, 'half', start),
            note('F4', 8, 'half'),
          ],
        ]);

        reads(xml, [(64, 2), (65, 2)], warnings: [lost]);
      });

      test(
        'leaves out a tie whose only later note of its pitch stops none',
        () {
          final xml = flute([
            [
              opening(),
              note('E4', 4, 'quarter', start),
              note('A4', 4, 'quarter'),
              note('E4', 8, 'half'),
            ],
          ]);

          reads(xml, [(64, 1), (69, 1), (64, 2)], warnings: [lost]);
        },
      );
    });

    group('a let-ring tie before a note of its pitch', () {
      const letRing = '<notations><tied type="let-ring"/></notations>';

      List<String> ties(Score score) {
        final staff = score.measureView(score.measures.first.id).staves.first;
        final pitches = {
          for (final voice in staff.voices)
            for (final timed in voice.events)
              if (timed.event case ChordEvent(:final notes))
                for (final note in notes) note.id: note.tone,
        };
        return [
          for (final TieView(:from, :to) in staff.ties)
            '${pitches[from]} -> ${to == null ? 'none' : pitches[to.note]}',
        ];
      }

      int struck(Score score, int key) =>
          Timeline(score).attacks.where((note) => note.key == key).length;

      test('rings and does not tie to it', () {
        final score = imported(
          flute([
            [
              opening(),
              note('C5', 8, 'half', letRing),
              note('C5', 4, 'quarter'),
              note('D5', 4, 'quarter'),
            ],
          ]),
        );

        expect(ties(score), ['C5 -> none']);
        expect(struck(score, 72), 2);
      });

      test('rings and does not tie to it under a sounding tie', () {
        final score = imported(
          flute([
            [
              opening(),
              note('C5', 8, 'half', '<tie type="start"/>$letRing'),
              note('C5', 4, 'quarter'),
              note('D5', 4, 'quarter'),
            ],
          ]),
        );

        expect(ties(score), ['C5 -> none']);
        expect(struck(score, 72), 2);
      });
    });

    group('a lone let-ring mark at the end of a repeat', () {
      const library = '<software>khuur_sheet_music</software>';
      const marked =
          '<supports element="tied" attribute="type" type="yes" '
          'value="let-ring"/>';
      const letRing = '<notations><tied type="let-ring"/></notations>';
      const repeatEnd =
          '<barline location="right"><repeat direction="backward"/>'
          '</barline>';
      final music = part('P1', [
        [
          opening(),
          note('F4', 8, 'half'),
          note('F4', 8, 'half', letRing),
          repeatEnd,
        ],
      ]);

      Score read(String encoding) => imported(
        partwise(
          '<identification><encoding>$encoding</encoding></identification>'
          '<part-list>${scorePart('P1')}</part-list>$music',
        ),
      );

      Note last(Score score) {
        final voice = score
            .measureView(score.measures.single.id)
            .staves
            .single
            .voices
            .single;
        return (voice.events.last.event as ChordEvent).notes.single;
      }

      int struck(Score score) => Timeline(score).attacks.length;

      for (final (writer, encoding) in [
        ('a file of this library that declares the mark', '$library$marked'),
        ('a file of another program', '<software>MuseScore 4.7.7</software>'),
        ('a file with no software', ''),
        (
          'a file that names a second program',
          '$library<software>MuseScore 4.7.7</software>',
        ),
      ]) {
        test('is a let-ring tie that joins nothing in $writer', () {
          final score = read(encoding);

          expect(last(score).tie, isFalse);
          expect(last(score).letRing, isTrue);
          expect(struck(score), 4);
        });
      }
    });

    test('ends a tie that no note stops on the same pitch in the next event '
        'of its voice', () {
      const start = '<tie type="start"/>';
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 8, 'half', start),
            note('C5', 4, 'quarter'),
            note('D5', 4, 'quarter', start),
          ],
          [
            note('D5', 8, 'half'),
            note('E5', 4, 'quarter', start),
            note('F5', 4, 'quarter'),
          ],
        ]),
      );

      expect(items(score, 0), ['C5/half~', 'C5/quarter', 'D5/quarter~']);
      expect(items(score, 1), ['D5/half', 'E5/quarter', 'F5/quarter']);
    });

    test(
      'reads a trill mark where a trill line starts as the line\'s sign',
      () {
        String ornaments(String children) =>
            '<notations><ornaments>$children</ornaments></notations>';
        final score = imported(
          flute([
            [
              opening(),
              note(
                'C5',
                8,
                'half',
                ornaments('<trill-mark/><wavy-line type="start"/>'),
              ),
              note('D5', 8, 'half', ornaments('<wavy-line type="stop"/>')),
            ],
          ]),
        );

        expect(spannersOf(score), ['trill 0@0-0@1/2']);
        expect(chordsIn(score, 0).first.ornament, isNull);
      },
    );

    test('keeps the trill mark of a trill line that never stops', () {
      String ornaments(String children) =>
          '<notations><ornaments>$children</ornaments></notations>';
      final lined = ornaments('<trill-mark/><wavy-line type="start"/>');
      final score = imported(
        flute([
          [
            opening(),
            note('C5', 4, 'quarter', lined),
            note('D5', 4, 'quarter', lined),
            note('E5', 4, 'quarter', ornaments('<wavy-line type="stop"/>')),
            note('F5', 4, 'quarter', lined),
          ],
        ]),
      );

      expect(spannersOf(score), ['trill 0@1/4-0@1/2']);
      expect(
        [for (final chord in chordsIn(score, 0)) chord.ornament],
        [Ornament.trill, null, null, Ornament.trill],
      );
    });

    test('reads the accidental marks that follow an ornament\'s sign', () {
      String ornaments(String children) =>
          '<notations><ornaments>$children</ornaments></notations>';
      final score = imported(
        flute([
          [
            opening(),
            note(
              'C5',
              4,
              'quarter',
              ornaments(
                '<turn/><accidental-mark>flat</accidental-mark>'
                '<accidental-mark placement="below">natural</accidental-mark>',
              ),
            ),
            note(
              'C5',
              4,
              'quarter',
              ornaments(
                '<accidental-mark>sharp</accidental-mark><mordent/>'
                '<accidental-mark placement="below">sharp-sharp</accidental-mark>',
              ),
            ),
            note(
              'C5',
              4,
              'quarter',
              ornaments(
                '<trill-mark/><wavy-line type="start"/>'
                '<accidental-mark>sharp</accidental-mark>'
                '<wavy-line type="stop"/>',
              ),
            ),
            note('C5', 4, 'quarter'),
          ],
        ]),
      );

      expect(
        [
          for (final chord in chordsIn(score, 0))
            (chord.ornament, chord.ornamentAbove, chord.ornamentBelow),
        ],
        [
          (Ornament.turn, Alter.flat, Alter.natural),
          (Ornament.mordent, null, Alter.doubleSharp),
          (null, null, null),
          (null, null, null),
        ],
      );
    });

    test('gives the words of a jump to the jump, not to its tempo', () {
      final score = imported(
        flute([
          [
            opening(),
            direction([
              '<words>D.C. al Fine</words>',
            ], more: '<sound dacapo="yes" tempo="90"/>'),
            note('C5', 16, 'whole'),
          ],
        ]),
      );
      final column = score.measures.single;

      expect(column.navigation.toList(), const [
        Jump(JumpTarget.start, then: JumpThen.toFine),
      ]);
      expect(
        [for (final mark in column.tempos) (mark.tempo.bpm, mark.text)],
        [
          (90, null),
        ],
      );
    });

    test('reads where a jump ends from standard words beside its own', () {
      (JumpTarget, JumpThen, String?) jumpOf(
        String words,
        String other,
        String sound,
      ) => jumpIn(
        imported(
          flute([
            [
              opening(),
              note('C5', 16, 'whole'),
              direction([
                '<words>$words</words>',
                '<other-direction>$other</other-direction>',
              ], more: '<sound $sound/>'),
            ],
          ]),
        ),
        0,
      );

      expect(
        jumpOf('Da Capo', ' D.C. al Coda ', 'dacapo="yes"'),
        (JumpTarget.start, JumpThen.toCoda, 'Da Capo'),
      );
      expect(
        jumpOf('Dal Segno al Fine', 'Swing', 'dalsegno="s"'),
        (JumpTarget.segno, JumpThen.toFine, 'Dal Segno al Fine'),
      );
      expect(
        jumpOf('Dal Segno', 'D.C. al Fine', 'dalsegno="s"'),
        (JumpTarget.segno, JumpThen.toEnd, 'Dal Segno'),
      );
    });

    test('reads a navigation mark from its sound, once per bar', () {
      final whole = note('C5', 16, 'whole');
      final score = imported(
        partwise(
          '<part-list>${scorePart('P1')}'
          '${scorePart('P2', name: 'Oboe')}</part-list>'
          '${part('P1', [
            [
              opening(),
              direction(['<segno/>'], more: '<sound segno="s"/>'),
              whole,
            ],
            [
              whole,
              direction(['<coda/>'], more: '<sound tocoda="c"/>'),
            ],
            [
              direction(['<coda/>'], more: '<sound coda="c"/>'),
              whole,
            ],
          ])}'
          '${part('P2', [
            [
              opening(),
              direction(['<segno/>']),
              whole,
            ],
            [whole],
            [whole],
          ])}',
        ),
      );

      expect(
        [for (final column in score.measures) column.navigation.toList()],
        const [
          [Segno()],
          [ToCoda()],
          [Coda()],
        ],
      );
    });

    test('reads a lone rest that fills the bar as a measure rest, and cue '
        'notes as silence', () {
      final score = imported(
        flute([
          [opening(beats: 3), note('rest', 12, 'whole')],
          [
            '<note><grace/>${_pitch(Pitch.parse('C5'))}<type>eighth</type></note>',
            note('rest', 4, 'quarter'),
            note('D5', 4, 'quarter'),
            [
              '<note><cue/>${_pitch(Pitch.parse('E5'))}',
              '<duration>4</duration><type>quarter</type></note>',
            ].join(),
          ],
        ]),
      );

      expect(items(score, 0), ['measure-rest']);
      expect(items(score, 1), ['rest/quarter', 'D5/quarter', 'rest/quarter']);
      expect(chordsIn(score, 1).single.graces, isEmpty);
    });

    test('reads the base document every refusal edits', () {
      final score = imported(base);

      expect(items(score, 0), ['C5/quarter', 'D5/quarter', 'E5/half']);
      expect(score.parts.single.instrument.program, 73);
      expect(items(imported('\uFEFF$base'), 0), items(score, 0));
    });

    group('approximates', () {
      for (final (:rule, :edits, :at, :warning, :bar) in approximations) {
        test(rule, () {
          final (:score, :warnings) = importMusicXml(edited(base, edits));

          expect(warnings.map((w) => '$w'), contains('$at: $warning'));
          if (bar != null) {
            expect(items(score, 0), bar);
          }
          engraved(score);
        });
      }

      test('a part with fewer bars than another, padded with empty ones', () {
        final (:score, :warnings) = importMusicXml(
          partwise(
            '<part-list>${scorePart('P1')}${scorePart('P2')}</part-list>'
            '${part('P1', [
              [opening(), note('C5', 16, 'whole')],
              [note('D5', 16, 'whole')],
            ])}'
            '${part('P2', [
              [opening(), note('E5', 16, 'whole')],
            ])}',
          ),
        );

        expect(
          warnings.map((w) => '$w'),
          contains(
            '/score-partwise/part[2]: has 1 bars where another part has 2; '
            'the missing bars are empty',
          ),
        );
        expect(score.measures, hasLength(2));
        expect(items(score, 1, staff: 1), ['measure-rest']);
        engraved(score);
      });
    });

    group('refuses', () {
      for (final (:rule, :edits, :at, :message) in refusals) {
        test(rule, () {
          final xml = edited(base, edits);

          expect(
            () => scoreFromMusicXml(xml),
            throwsA(
              isA<ScoreFormatException>()
                  .having((e) => e.path, 'path', at)
                  .having((e) => e.message, 'message', message),
            ),
          );
        });
      }

      test('a score of more than 200000 bars over all its staves, and reads '
          'one of that many', () {
        // A small file can state 99 staves and thousands of empty bars,
        // and every staff holds a bar for each.
        String wide(int bars) => flute([
          [
            '<attributes><divisions>1</divisions><staves>99</staves></attributes>',
          ],
          for (var bar = 1; bar < bars; bar++) [],
        ]);

        expect(scoreFromMusicXml(wide(2020)).measures, hasLength(2020));
        final watch = Stopwatch()..start();
        expect(
          () => scoreFromMusicXml(wide(2021)),
          throwsA(
            isA<ScoreFormatException>()
                .having((e) => e.path, 'path', '/score-partwise')
                .having(
                  (e) => e.message,
                  'message',
                  'a score has at most 200000 bars over all its staves, '
                      'not 200079',
                ),
          ),
        );
        expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      });
    });
  });
}
