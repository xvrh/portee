import 'dart:math';

import 'package:portee/portee.dart';
import 'package:portee/src/layout/marks.dart' show dynamicMiddle;
import 'package:portee/src/layout/spanners.dart';
import 'package:portee/src/model/spanner_ends.dart';
import 'package:test/test.dart';

import '../model/support.dart';
import '../support/build.dart';
import '../support/random_score.dart';
import 'support/bars.dart' as bars show scoreOf, staffOf;
import 'support/bars.dart' show graceOf, restOf;
import 'support/fake_measurer.dart';
import 'support/sheets.dart';

const EngravingStyle style = EngravingStyle.standard;
const FakeMeasurer text = FakeMeasurer();

/// Wide enough for two bars of quarters on one system.
const double wide = 120;

/// Room for one bar of quarters after the first system's part name, not
/// two, so the second bar starts a system.
const double narrow = 45;

/// The narrowest sheet the random walk lays out. A clef and seven sharps
/// leave a continuation system less room than a restated octave row.
const double tiny = 12;

SheetLayout sheetOf(
  Score score, {
  double width = wide,
  EngravingStyle style = style,
}) => SheetLayout(score, width: width, text: text, style: style);

/// A one-staff clarinet score with one bar per entry of [bars], each filled
/// with its items in voice one. An empty entry keeps the blank bar's rest.
Score scoreOf(List<List<VoiceItem>> bars) {
  var score = blankScore(parts: const [clarinet], bars: bars.length);
  for (final (index, items) in bars.indexed) {
    if (items.isNotEmpty) {
      score = fill(score, index, items);
    }
  }
  return score;
}

List<VoiceItem> quartersOf(int first, String pitch) => [
  for (var beat = 0; beat < 4; beat++) chordOf(first + beat, pitch),
];

EventRef eventRef(Score score, int bar, int event) => EventRef(
  measure: score.measures[bar].id,
  staff: score.staves.first.id,
  id: EventId(event),
);

/// The first note of [event], as `chordOf` numbers it.
NoteRef noteRef(Score score, int bar, int event) =>
    NoteRef(eventRef(score, bar, event), NoteId(event * 10));

const SpannerOwner spanner = SpannerOwner(SpannerId(900));

Iterable<CurveDraw> curvesOf(SystemLayout system) =>
    system.drawables.whereType<CurveDraw>();

Iterable<LineDraw> linesOf(SystemLayout system, {Owner? owner}) =>
    system.drawables.whereType<LineDraw>().where((line) => line.owner == owner);

Iterable<GlyphDraw> glyphsOf(SystemLayout system, {Owner? owner}) => system
    .drawables
    .whereType<GlyphDraw>()
    .where((glyph) => glyph.owner == owner);

Iterable<TextDraw> textsOf(SystemLayout system, String text) =>
    system.drawables.whereType<TextDraw>().where((draw) => draw.text == text);

Box headOf(SystemLayout system, NoteRef note) =>
    glyphsOf(system, owner: ElementOwner(note)).single.bounds;

double clefRightOf(SystemLayout system) => glyphsOf(
  system,
).firstWhere((glyph) => glyph.glyph == Glyph.gClef).bounds.right;

bool isVertical(LineDraw line) => line.from.x == line.to.x;

bool isHorizontal(LineDraw line) => line.from.y == line.to.y;

double topOf(SystemLayout system) => system.staves.single.top;

double bottomOf(SystemLayout system) => topOf(system) + staffHeight;

Iterable<double> ysOf(CurveDraw curve) => [
  for (var i = 0; i <= 20; i++) curve.pointAt(i / 20).y,
];

/// Six bars of a piano whose two staves hold the same few pitches, reaching
/// far toward each other, many of them tied.
String tiedPiano(Random random) {
  bool chance(int percent) => random.nextInt(100) < percent;
  String note(int staff) {
    final voice = staff == 1 ? 1 : 5;
    const end = '<type>quarter</type>';
    if (chance(20)) {
      return '<note><rest/><duration>1</duration><voice>$voice</voice>'
          '$end<staff>$staff</staff></note>';
    }
    final pool = staff == 1
        ? const ['A3', 'C4', 'E4', 'A5']
        : const ['C2', 'A3', 'C4', 'E4'];
    final pitch = pool[random.nextInt(pool.length)];
    final start = chance(60) ? '<tie type="start"/>' : '';
    return '<note><pitch><step>${pitch[0]}</step><octave>${pitch[1]}</octave>'
        '</pitch><duration>1</duration><tie type="stop"/>$start'
        '<voice>$voice</voice>$end<staff>$staff</staff></note>';
  }

  const attributes =
      '<attributes><divisions>1</divisions><time><beats>4</beats>'
      '<beat-type>4</beat-type></time><staves>2</staves>'
      '<clef number="1"><sign>G</sign><line>2</line></clef>'
      '<clef number="2"><sign>F</sign><line>4</line></clef></attributes>';
  String bar(int number) => [
    '<measure number="$number">',
    if (number == 1) attributes,
    for (var beat = 0; beat < 4; beat++) note(1),
    '<backup><duration>4</duration></backup>',
    for (var beat = 0; beat < 4; beat++) note(2),
    '</measure>',
  ].join();

  return '<score-partwise version="4.0"><part-list><score-part id="P1">'
      '<part-name>Piano</part-name></score-part></part-list><part id="P1">'
      '${[for (var n = 1; n <= 6; n++) bar(n)].join()}</part></score-partwise>';
}

void main() {
  group('ties', () {
    test('a tie within a bar is one curve from the first head to the second, '
        'away from the stems and at most tieRise outside its ends', () {
      final score = scoreOf([
        [
          chordOf(1, 'C5', value: NoteValue.half, tie: true),
          chordOf(2, 'C5', value: NoteValue.half),
        ],
      ]);
      final system = sheetOf(score).systemAt(0);
      final tie = curvesOf(system).single;
      final from = headOf(system, noteRef(score, 0, 1));
      final to = headOf(system, noteRef(score, 0, 2));

      expect(tie.owner, ElementOwner(noteRef(score, 0, 1)));
      expect(tie.start.x, greaterThanOrEqualTo(from.right));
      expect(tie.end.x, lessThanOrEqualTo(to.left));
      expect(tie.start.y, tie.end.y);
      expect(
        tie.start.y - tie.pointAt(0.5).y,
        inInclusiveRange(tieRise / 2, tieRise + 1e-9),
      );
      for (final y in ysOf(tie)) {
        expect((y - tie.start.y).abs(), lessThanOrEqualTo(tieRise + 1e-9));
      }
    });

    test('in a chord the lower ties curve down, the upper ties up, and the '
        'middle one away from the stem', () {
      // The first chord lies under the middle line and has its stem up. The
      // second lies over it and has its stem down.
      final score = scoreOf([
        [
          chordOf(1, 'C4 E4 G4', value: NoteValue.half, tie: true),
          chordOf(2, 'C4 E4 G4', value: NoteValue.half),
        ],
        [
          chordOf(3, 'C5 E5 G5', value: NoteValue.half, tie: true),
          chordOf(4, 'C5 E5 G5', value: NoteValue.half),
        ],
      ]);
      final system = sheetOf(score).systemAt(0);
      bool curvesDown(int bar, int event, int note) {
        final tie = curvesOf(system).singleWhere(
          (curve) =>
              curve.owner ==
              ElementOwner(
                NoteRef(eventRef(score, bar, event), NoteId(event * 10 + note)),
              ),
        );
        return tie.pointAt(0.5).y > tie.start.y;
      }

      expect(
        [for (var note = 0; note < 3; note++) curvesDown(0, 1, note)],
        [true, true, false],
      );
      expect(
        [for (var note = 0; note < 3; note++) curvesDown(1, 3, note)],
        [true, false, false],
      );
    });

    test('a tie held over other notes is one curve from its head to the head '
        'it holds into', () {
      final score = scoreOf([
        [
          chordOf(1, 'C5', tie: true),
          chordOf(2, 'E5'),
          chordOf(3, 'C5'),
          chordOf(4, 'E5'),
        ],
      ]);
      final system = sheetOf(score).systemAt(0);
      final tie = curvesOf(system).single;

      expect(
        tie.start.x,
        greaterThanOrEqualTo(headOf(system, noteRef(score, 0, 1)).right),
      );
      expect(
        tie.end.x,
        lessThanOrEqualTo(headOf(system, noteRef(score, 0, 3)).left),
      );
      expect(
        tie.end.x,
        greaterThan(headOf(system, noteRef(score, 0, 2)).right),
      );
    });

    test('a tie to another staff is a let-ring length of tie at each of its '
        'two heads', () {
      var score = blankScore(parts: const [piano], bars: 1);
      score = fill(score, 0, [
        chordOf(1, 'C4', value: NoteValue.half, tie: true),
        restOf(2, NoteValue.half),
      ]);
      score = fill(score, 0, [
        restOf(3, NoteValue.half),
        chordOf(4, 'C4', value: NoteValue.half),
      ], staff: 1);
      final system = sheetOf(score).systemAt(0);
      final [from, to] = curvesOf(system).toList();
      final landing = NoteRef(
        EventRef(
          measure: score.measures[0].id,
          staff: score.staves[1].id,
          id: const EventId(4),
        ),
        const NoteId(40),
      );
      final source = headOf(system, noteRef(score, 0, 1));
      final target = headOf(system, landing);

      expect(from.start.x, greaterThanOrEqualTo(source.right));
      expect(from.end.x - from.start.x, closeTo(letRingLength, 1e-9));
      expect(from.start.y, closeTo((source.top + source.bottom) / 2, 1e-9));
      expect(to.end.x, lessThanOrEqualTo(target.left));
      expect(to.end.x - to.start.x, closeTo(letRingLength, 1e-9));
      expect(to.end.y, closeTo((target.top + target.bottom) / 2, 1e-9));
      expect(from.owner, ElementOwner(noteRef(score, 0, 1)));
      expect(from.staff, score.staves[0].id);
      expect(to.owner, ElementOwner(landing));
      expect(to.staff, score.staves[1].id);
    });

    test('a tie keeps clear of the other staff, whether it stays on its own, '
        'reaches across or crosses a barline', () {
      var crossing = 0;
      for (var seed = 0; seed < 40; seed++) {
        final score = scoreFromMusicXml(tiedPiano(Random(seed)));
        final system = SheetLayout.oneLine(score, text: text).systemAt(0);
        final ties = curvesOf(system).where((c) => c.ink == InkRole.tie);
        for (final tie in ties) {
          final middle = [for (var i = 0; i <= 200; i++) tie.pointAt(i / 200)];
          final touched = system.drawables.where(
            (other) =>
                other.staff != null &&
                other.staff != tie.staff &&
                middle.any(
                  (p) =>
                      p.x > other.bounds.left &&
                      p.x < other.bounds.right &&
                      p.y > other.bounds.top &&
                      p.y < other.bounds.bottom,
                ),
          );

          expect(touched, isEmpty, reason: 'seed $seed: ${tie.owner}');
        }
        crossing += [
          for (final column in score.measures)
            for (final staff in score.measureView(column.id).staves)
              ...staff.ties.where(
                (t) => t.to != null && t.to!.event.staff != staff.source.staff,
              ),
        ].length;
      }

      expect(crossing, greaterThan(0));
    });

    test('a tie into the next note, which prints an accidental, is long enough '
        'to see', () {
      final score = scoreOf([
        [
          chordOf(1, 'F#4', value: NoteValue.eighth, tie: true),
          chordOf(
            2,
            'F#4',
            value: NoteValue.eighth,
            accidental: AccidentalRequest.always,
          ),
          restOf(3, NoteValue.quarter),
          restOf(4, NoteValue.half),
        ],
      ]);
      final system = sheetOf(score).systemAt(0);
      final tie = curvesOf(system).single;
      final accidental = glyphsOf(
        system,
        owner: ElementOwner(noteRef(score, 0, 2)),
      ).singleWhere((glyph) => glyph.ink == InkRole.accidental);

      expect(tie.end.x - tie.start.x, greaterThanOrEqualTo(1));
      expect(tie.end.x, lessThan(accidental.bounds.left));
    });

    test('a tie into a grace note that ties on is a curve to the grace head, '
        'and the grace\'s another to its principal', () {
      final score = scoreOf([
        [
          chordOf(1, 'C5', value: NoteValue.half, tie: true),
          chordOf(
            2,
            'C5',
            value: NoteValue.half,
            graces: [graceOf(90, 'C5', tie: true)],
          ),
        ],
      ]);
      final system = sheetOf(score).systemAt(0);
      final [into, onward] = curvesOf(system).toList()
        ..sort((a, b) => a.start.x.compareTo(b.start.x));
      final grace = headOf(
        system,
        NoteRef(eventRef(score, 0, 2), const NoteId(900)),
      );

      expect(into.owner, ElementOwner(noteRef(score, 0, 1)));
      expect(into.end.x, lessThanOrEqualTo(grace.left));
      expect(onward.start.x, greaterThanOrEqualTo(grace.right));
      expect(
        onward.end.x,
        lessThanOrEqualTo(headOf(system, noteRef(score, 0, 2)).left),
      );
    });

    test('a tie into a head that prints an accidental stops before it', () {
      final score = scoreOf([
        [
          restOf(1, NoteValue.half),
          chordOf(2, 'C#5', value: NoteValue.half, tie: true),
        ],
        [chordOf(3, 'Db5', value: NoteValue.whole)],
      ]);
      final system = sheetOf(score).systemAt(0);
      final tie = curvesOf(system).single;
      final target = noteRef(score, 1, 3);
      final accidental = glyphsOf(
        system,
        owner: ElementOwner(target),
      ).singleWhere((glyph) => glyph.ink == InkRole.accidental);

      expect(tie.end.x, lessThan(accidental.bounds.left));
    });

    test('a tie over a barline on one system joins the two heads', () {
      final score = scoreOf([
        [...quartersOf(1, 'C5').take(3), chordOf(4, 'C5', tie: true)],
        quartersOf(5, 'C5'),
      ]);
      final system = sheetOf(score).systemAt(0);
      final tie = curvesOf(system).single;
      final barline = system.bars[0].right;

      expect(tie.owner, ElementOwner(noteRef(score, 0, 4)));
      expect(
        tie.start.x,
        greaterThanOrEqualTo(headOf(system, noteRef(score, 0, 4)).right),
      );
      expect(
        tie.end.x,
        lessThanOrEqualTo(headOf(system, noteRef(score, 1, 5)).left),
      );
      expect(tie.start.x, lessThan(barline));
      expect(tie.end.x, greaterThan(barline));
    });

    test('a tie over a system break is a half tie on each system', () {
      final score = scoreOf([
        [...quartersOf(1, 'C5').take(3), chordOf(4, 'C5', tie: true)],
        quartersOf(5, 'C5'),
      ]);
      final sheet = sheetOf(score, width: narrow);
      expect(sheet.systemCount, 2);

      final first = sheet.systemAt(0);
      final leaving = curvesOf(first).single;
      expect(leaving.owner, ElementOwner(noteRef(score, 0, 4)));
      expect(
        leaving.start.x,
        greaterThanOrEqualTo(headOf(first, noteRef(score, 0, 4)).right),
      );
      expect(leaving.end.x, greaterThanOrEqualTo(first.bars.single.right));
      expect(leaving.bounds.right, lessThanOrEqualTo(first.width + 1e-9));

      final second = sheet.systemAt(1);
      final arriving = curvesOf(second).single;
      final head = headOf(second, noteRef(score, 1, 5));
      expect(arriving.owner, ElementOwner(noteRef(score, 1, 5)));
      expect(arriving.start.x, greaterThanOrEqualTo(clefRightOf(second)));
      expect(arriving.start.x, lessThan(head.left));
      expect(arriving.end.x, lessThanOrEqualTo(head.left));
      expect(
        arriving.end.x - arriving.start.x,
        greaterThanOrEqualTo(letRingLength - 1e-9),
        reason: 'the arriving half is at least a let-ring tie long',
      );
    });

    test('a tie into another voice of its staff is one curve from its head '
        'to the head of that voice', () {
      final score = scoreFromMusicXml(tieIntoVoiceTwo);
      final system = sheetOf(score).systemAt(0);
      final tie = curvesOf(system).single;
      final [from, to] = [
        for (final voice in score.measures.first.staves.first.voices)
          for (final item in voice.items)
            if (item case ChordEvent(:final id, :final notes)
                when notes.single.tone == Pitch.parse('C5'))
              headOf(
                system,
                NoteRef(eventRef(score, 0, id.value), notes.single.id),
              ),
      ];

      expect(tie.start.x, greaterThanOrEqualTo(from.right));
      expect(tie.end.x, lessThanOrEqualTo(to.left));
      expect(
        tie.end.x - tie.start.x,
        greaterThan(letRingLength),
        reason: 'the tie reaches the other head, not a let-ring stub',
      );
    });

    test(
      'a let-ring tie is letRingLength long and fits before the barline',
      () {
        final score = scoreOf([
          [...quartersOf(1, 'C5').take(3), chordOf(4, 'C5', tie: true)],
          quartersOf(5, 'D5'),
        ]);
        final system = sheetOf(score).systemAt(0);
        final tie = curvesOf(system).single;

        expect(tie.owner, ElementOwner(noteRef(score, 0, 4)));
        expect(
          tie.start.x,
          greaterThanOrEqualTo(headOf(system, noteRef(score, 0, 4)).right),
        );
        expect(tie.end.x - tie.start.x, closeTo(letRingLength, 1e-9));
        expect(tie.bounds.right, lessThanOrEqualTo(system.bars[0].right));
      },
    );

    test('a grace tie runs from the grace head to the principal head of its '
        'tone and belongs to the principal', () {
      final score = scoreOf([
        [
          chordOf(1, 'C5', graces: [graceOf(90, 'C5', tie: true)]),
          ...quartersOf(2, 'C5').take(3),
        ],
      ]);
      final system = sheetOf(score).systemAt(0);
      final tie = curvesOf(system).single;
      final grace = NoteRef(eventRef(score, 0, 1), const NoteId(900));
      final graceHead = headOf(system, grace);

      final principalHead = headOf(system, noteRef(score, 0, 1));

      expect(tie.owner, ElementOwner(grace));
      final drawn = glyphsOf(system, owner: ElementOwner(grace)).single;
      expect(drawn.scale, style.graceScale);
      expect(tie.start.x, greaterThanOrEqualTo(graceHead.right));
      expect(
        principalHead.left - tie.end.x,
        closeTo(tie.start.x - graceHead.right, 1e-9),
        reason: 'the tie clears both heads by the same gap',
      );
    });
    test('a let-ring grace note rings before a principal of its tone', () {
      final score = scoreOf([
        [
          chordOf(1, 'C5', graces: [graceOf(90, 'C5', letRing: true)]),
          ...quartersOf(2, 'C5').take(3),
        ],
      ]);
      final system = sheetOf(score).systemAt(0);
      final tie = curvesOf(system).single;
      final graceHead = headOf(
        system,
        NoteRef(eventRef(score, 0, 1), const NoteId(900)),
      );

      expect(tie.start.x, greaterThanOrEqualTo(graceHead.right));
      expect(
        tie.end.x - tie.start.x,
        closeTo(letRingLength * style.graceScale, 1e-9),
      );
    });

    test('a tied grace note joins the head of its tone in the next grace '
        'chord', () {
      final score = scoreOf([
        [
          chordOf(
            1,
            'D5',
            graces: [graceOf(90, 'C5', tie: true), graceOf(91, 'C5')],
          ),
          ...quartersOf(2, 'C5').take(3),
        ],
      ]);
      final system = sheetOf(score).systemAt(0);
      final tie = curvesOf(system).single;
      final principal = eventRef(score, 0, 1);
      final first = headOf(system, NoteRef(principal, const NoteId(900)));
      final second = headOf(system, NoteRef(principal, const NoteId(910)));

      expect(tie.start.x, greaterThanOrEqualTo(first.right));
      expect(
        second.left - tie.end.x,
        closeTo(tie.start.x - first.right, 1e-9),
        reason: 'the tie clears both grace heads by the same gap',
      );
    });

    test('a tie under the lowest note of a system has its room in the band '
        'on both sides of a system break', () {
      final score = scoreOf([
        [...quartersOf(1, 'A3').take(3), chordOf(4, 'A3', tie: true)],
        quartersOf(5, 'A3'),
      ]);
      final sheet = sheetOf(score, width: narrow);
      expect(sheet.systemCount, 2);

      for (var index = 0; index < 2; index++) {
        final system = sheet.systemAt(index);
        final tie = curvesOf(system).single;
        final lowest = system.drawables
            .whereType<GlyphDraw>()
            .where((glyph) => glyph.glyph == Glyph.noteheadBlack)
            .map((glyph) => glyph.bounds.bottom)
            .reduce(max);
        expect(tie.bounds.bottom, greaterThan(lowest));
        expect(tie.bounds.bottom, lessThanOrEqualTo(system.height + 1e-9));
      }
    });
  });

  group('slurs', () {
    test('a slur belongs to its spanner and arches over every head it '
        'covers', () {
      final score = withSlur(
        scoreOf([
          [
            chordOf(1, 'C5'),
            chordOf(2, 'A5'),
            chordOf(3, 'C5'),
            restOf(4, NoteValue.quarter),
          ],
        ]),
        pointAt(blankScore(parts: const [clarinet]), 0, Moment.zero),
        pointAt(blankScore(parts: const [clarinet]), 0, at(2, 4)),
      );
      final system = sheetOf(score).systemAt(0);
      final slur = curvesOf(system).single;
      final first = headOf(system, noteRef(score, 0, 1));
      final high = headOf(system, noteRef(score, 0, 2));
      final last = headOf(system, noteRef(score, 0, 3));

      expect(slur.owner, spanner);
      expect(slur.start.x, closeTo((first.left + first.right) / 2, 1e-9));
      expect(slur.end.x, closeTo((last.left + last.right) / 2, 1e-9));
      expect(slur.start.y, lessThan(first.top));
      expect(slur.end.y, lessThan(last.top));
      for (var t = 0.25; t <= 0.75 + 1e-9; t += 0.05) {
        expect(slur.pointAt(t).y, lessThan(high.top), reason: 'at $t');
      }
    });

    test('a slur over a system break is one curve per system', () {
      final base = scoreOf([quartersOf(1, 'C5'), quartersOf(5, 'C5')]);
      final score = withSlur(
        base,
        pointAt(base, 0, at(2, 4)),
        pointAt(base, 1, at(1, 4)),
      );
      final sheet = sheetOf(score, width: narrow);
      expect(sheet.systemCount, 2);

      final first = sheet.systemAt(0);
      final leaving = curvesOf(first).single;
      final from = headOf(first, noteRef(score, 0, 3));
      expect(leaving.owner, spanner);
      expect(leaving.start.x, inInclusiveRange(from.left, from.right));
      expect(leaving.end.x, greaterThanOrEqualTo(first.bars.single.right));
      expect(leaving.bounds.right, lessThanOrEqualTo(first.width + 1e-9));

      final second = sheet.systemAt(1);
      final arriving = curvesOf(second).single;
      final to = headOf(second, noteRef(score, 1, 6));
      expect(arriving.owner, spanner);
      expect(arriving.start.x, greaterThanOrEqualTo(clefRightOf(second)));
      expect(
        arriving.start.x,
        lessThan(headOf(second, noteRef(score, 1, 5)).left),
      );
      expect(arriving.end.x, inInclusiveRange(to.left, to.right));
    });

    test(
      'a slur arriving on the first note of a system has a stub at least a '
      'let-ring tie long',
      () {
        final base = scoreOf([quartersOf(1, 'C5'), quartersOf(5, 'C5')]);
        final score = withSlur(
          base,
          pointAt(base, 0, at(2, 4)),
          pointAt(base, 1, Moment.zero),
        );
        final sheet = sheetOf(score, width: narrow);
        expect(sheet.systemCount, 2);

        final second = sheet.systemAt(1);
        final arriving = curvesOf(second).single;
        final to = headOf(second, noteRef(score, 1, 5));
        expect(arriving.owner, spanner);
        expect(arriving.start.x, greaterThanOrEqualTo(clefRightOf(second)));
        expect(arriving.end.x, inInclusiveRange(to.left, to.right));
        expect(
          arriving.end.x - arriving.start.x,
          greaterThanOrEqualTo(letRingLength - 1e-9),
        );
      },
    );

    /// Whether the slur over [content], one list a bar, from the first event to [last] of bar
    /// [lastBar], stands above its first head. [two] fills voice two of the
    /// first bar, and [voice] says which voice the slur is in.
    bool slurAbove(
      List<List<VoiceItem>> content, {
      required Moment last,
      int lastBar = 0,
      Moment? first,
      List<VoiceItem> two = const [],
      VoiceSlot voice = VoiceSlot.one,
      SlurSide side = SlurSide.auto,
    }) {
      final base = bars.scoreOf([
        for (final (i, items) in content.indexed)
          [bars.staffOf(items, two: i == 0 ? two : const [])],
      ]);
      final score = withSpanner(
        base,
        Slur(side: side),
        pointAt(base, 0, first ?? Moment.zero),
        pointAt(base, lastBar, last),
        voice: voice,
      );
      final system = sheetOf(score).systemAt(0);
      final slur = curvesOf(system).single;
      final heads = system.drawables
          .whereType<GlyphDraw>()
          .where((glyph) => glyph.ink == InkRole.notehead)
          .where(
            (head) =>
                head.bounds.left <= slur.start.x &&
                slur.start.x <= head.bounds.right,
          );
      return heads.any((head) => slur.start.y < head.bounds.top);
    }

    List<VoiceItem> quarters(int first, List<String> pitches) => [
      for (final (i, pitch) in pitches.indexed) chordOf(first + i, pitch),
    ];

    test('a slur goes below when every stem under it points up', () {
      expect(
        slurAbove([
          quarters(1, ['C4', 'E4', 'G4', 'A4']),
        ], last: at(3, 4)),
        isFalse,
      );
    });

    test('a slur goes above when a stem under it points down', () {
      expect(
        slurAbove([
          quarters(1, ['C4', 'D5', 'E4', 'F4']),
        ], last: at(3, 4)),
        isTrue,
      );
      expect(
        slurAbove([
          quarters(1, ['D5', 'E5', 'F5', 'G5']),
        ], last: at(3, 4)),
        isTrue,
      );
    });

    test('the stems of notes a slur does not cover do not decide its side', () {
      expect(
        slurAbove([
          quarters(1, ['C4', 'C4', 'D5', 'D5']),
        ], last: at(1, 4)),
        isFalse,
      );
    });

    test('a slur goes by the stems its beam gives its notes', () {
      final eighths = [
        for (final (i, pitch) in ['C4', 'C4', 'C5'].indexed)
          chordOf(i + 1, pitch, value: NoteValue.eighth),
      ];

      expect(
        slurAbove([eighths], first: at(1, 8), last: at(1, 4)),
        isFalse,
      );
    });

    test(
      'a slur over a barline takes one side from the stems of both bars',
      () {
        List<List<VoiceItem>> twoBars(String second) => [
          quarters(1, ['C4', 'C4', 'C4', 'C4']),
          quarters(5, [second, second, second, second]),
        ];

        expect(slurAbove(twoBars('E4'), lastBar: 1, last: at(1, 4)), isFalse);
        expect(slurAbove(twoBars('D5'), lastBar: 1, last: at(1, 4)), isTrue);
      },
    );

    test('with two voices on the staff a slur goes on the side of its '
        "voice's stems", () {
      final one = quarters(1, ['C4', 'D4', 'E4', 'F4']);
      final two = quarters(5, ['D5', 'E5', 'F5', 'G5']);

      expect(slurAbove([one], two: two, last: at(3, 4)), isTrue);
      expect(
        slurAbove([one], two: two, voice: VoiceSlot.two, last: at(3, 4)),
        isFalse,
      );
    });

    test('a slur the file places goes there whatever the stems', () {
      final up = quarters(1, ['C4', 'D4', 'E4', 'F4']);
      final down = quarters(1, ['D5', 'E5', 'F5', 'G5']);

      expect(slurAbove([up], side: SlurSide.above, last: at(3, 4)), isTrue);
      expect(slurAbove([down], side: SlurSide.below, last: at(3, 4)), isFalse);
    });

    for (final rests in [false, true]) {
      test('a slur over a barline between a stems-up bar and a stems-down bar '
          'stays inside the band, with multi-measure rests '
          '${rests ? 'on' : 'off'}', () {
        final base = scoreOf([quartersOf(1, 'G4'), quartersOf(5, 'D5')]);
        final score = withSlur(
          base,
          pointAt(base, 0, at(2, 4)),
          pointAt(base, 1, at(1, 4)),
        );
        for (final width in [wide, narrow]) {
          final sheet = sheetOf(
            score,
            width: width,
            style: EngravingStyle(multiMeasureRests: rests),
          );
          expectInsideBands(sheet);
          for (var i = 0; i < sheet.systemCount; i++) {
            expect(curvesOf(sheet.systemAt(i)), hasLength(1));
          }
        }
      });
    }
    test('a slur over a beamed group ends over its own notes when the group '
        'holds a far higher note, and passes over that note', () {
      final base = scoreOf([
        [
          for (var i = 0; i < 8; i++)
            chordOf(i + 1, i == 3 ? 'C7' : 'C5', value: NoteValue.eighth),
        ],
      ]);
      final score = withSlur(
        base,
        pointAt(base, 0, Moment.zero),
        pointAt(base, 0, at(7, 8)),
      );
      final system = sheetOf(score).systemAt(0);
      final slur = curvesOf(system).single;
      final first = headOf(system, noteRef(score, 0, 1));
      final high = headOf(system, noteRef(score, 0, 4));
      final last = headOf(system, noteRef(score, 0, 8));

      expect(first.top - slur.start.y, inInclusiveRange(0, 1));
      expect(last.top - slur.end.y, inInclusiveRange(0, 1));
      final over = [
        for (var i = 0; i <= 200; i++) slur.pointAt(i / 200),
      ].where((point) => point.x >= high.left && point.x <= high.right);
      expect(over, isNotEmpty);
      for (final point in over) {
        expect(point.y, lessThan(high.top));
      }
    });

    for (final (name, high) in [('first', 2), ('last', 7)]) {
      test('a slur passes over a far higher note that stands in the $name '
          'quarter of its length', () {
        final base = scoreOf([
          [for (var i = 1; i <= 4; i++) chordOf(i, i == high ? 'E6' : 'C5')],
          [for (var i = 5; i <= 8; i++) chordOf(i, i == high ? 'E6' : 'C5')],
        ]);
        final score = withSlur(
          base,
          pointAt(base, 0, Moment.zero),
          pointAt(base, 1, at(3, 4)),
        );
        final sheet = sheetOf(score);
        expectInsideBands(sheet);
        final system = sheet.systemAt(0);
        final slur = curvesOf(system).single;
        final head = headOf(system, noteRef(score, high > 4 ? 1 : 0, high));

        final over = [
          for (var i = 0; i <= 400; i++) slur.pointAt(i / 400),
        ].where((point) => point.x >= head.left && point.x <= head.right);
        expect(over, isNotEmpty);
        for (final point in over) {
          expect(point.y, lessThan(head.top), reason: 'at x ${point.x}');
        }
      });
    }

    test('a slur in one voice of two that ends beside the stem standing '
        'farthest out stays inside its band and arcs', () {
      Score twoVoices(VoiceSlot voice, String first, String second) {
        var score = blankScore(bars: 4);
        final staff = score.staves.first.id;
        EnterNote note(
          VoiceSlot voice,
          Moment offset,
          String pitch,
          NoteValue value,
        ) => EnterNote(
          at: point(score, 2, offset, voice: voice),
          tone: Pitch.parse(pitch),
          value: value,
        );
        final other = voice == VoiceSlot.one ? VoiceSlot.two : VoiceSlot.one;
        score = SetBreak(score.measures[1].id, LayoutBreak.system).apply(score);
        score = changed(score, [
          note(voice, Moment.zero, first, NoteValue.half),
          note(voice, at(1, 2), second, NoteValue.half),
          note(
            other,
            Moment.zero,
            voice == VoiceSlot.one ? 'C4' : 'C6',
            NoteValue.whole,
          ),
        ]);
        return AddSpanner(
          kind: const Slur(),
          staff: staff,
          voice: voice,
          first: pointAt(score, 2, Moment.zero),
          last: pointAt(score, 2, at(1, 2)),
        ).apply(score);
      }

      for (final (voice, first, second) in [
        (VoiceSlot.one, 'C5', 'F5'),
        (VoiceSlot.one, 'C5', 'G5'),
        (VoiceSlot.one, 'G5', 'C5'),
        (VoiceSlot.two, 'C4', 'G4'),
        (VoiceSlot.two, 'G4', 'C4'),
      ]) {
        final reason = '$voice from $first to $second';
        final layout = sheetOf(twoVoices(voice, first, second), width: 60);
        expectInsideBands(layout);
        final slur = curvesOf(layout.systemAt(1)).single;
        final out = voice == VoiceSlot.one ? -1 : 1;
        expect(
          out * (slur.control1.y - slur.start.y),
          greaterThan(0.25),
          reason: reason,
        );
        expect(
          out * (slur.control2.y - slur.end.y),
          greaterThan(0.25),
          reason: reason,
        );
      }
    });
  });

  group('lines', () {
    final base = scoreOf([quartersOf(1, 'C5'), quartersOf(5, 'C5')]);

    for (final crescendo in [true, false]) {
      test('a ${crescendo ? 'crescendo' : 'diminuendo'} hairpin is two lines '
          'below the staff meeting at its ${crescendo ? 'start' : 'end'}', () {
        final score = withSpanner(
          base,
          Hairpin(crescendo: crescendo),
          pointAt(base, 0, Moment.zero),
          pointAt(base, 0, at(2, 4)),
        );
        final system = sheetOf(score).systemAt(0);
        final [a, b] = linesOf(system, owner: spanner).toList();
        final (point, open) = crescendo
            ? ((a.from, b.from), (a.to, b.to))
            : ((a.to, b.to), (a.from, b.from));

        expect(point.$1, point.$2);
        expect(open.$1.x, open.$2.x);
        expect(open.$1.y, isNot(open.$2.y));
        expect((open.$1.y + open.$2.y) / 2, closeTo(point.$1.y, 1e-9));
        expect(a.from.x, lessThan(a.to.x));
        expect(min(a.from.y, a.to.y), greaterThan(bottomOf(system)));
      });
    }

    test('an octave line restates its glyph in parentheses after a system '
        'break and hooks down at its end', () {
      final score = withSpanner(
        base,
        const OctaveLine(OctaveShift.up8),
        pointAt(base, 0, Moment.zero),
        pointAt(base, 1, at(3, 4)),
      );
      final sheet = sheetOf(score, width: narrow);
      expect(sheet.systemCount, 2);

      final first = sheet.systemAt(0);
      expect(
        [for (final g in glyphsOf(first, owner: spanner)) g.glyph],
        [Glyph.ottavaAlta],
      );
      final firstLines = linesOf(first, owner: spanner).toList();
      expect(firstLines, hasLength(1));
      expect(firstLines.single.dash, LineDash.dashed);
      expect(firstLines.single.to.x, lessThanOrEqualTo(first.width));

      final second = sheet.systemAt(1);
      final glyphs = glyphsOf(second, owner: spanner).toList()
        ..sort((a, b) => a.origin.x.compareTo(b.origin.x));
      expect(
        [for (final g in glyphs) g.glyph],
        [Glyph.octaveParensLeft, Glyph.ottavaAlta, Glyph.octaveParensRight],
      );
      final dashed = linesOf(second, owner: spanner).where(isHorizontal).single;
      final hook = linesOf(second, owner: spanner).where(isVertical).single;
      expect(dashed.dash, LineDash.dashed);
      expect(dashed.from.x, greaterThan(glyphs.last.bounds.right));
      expect(hook.from.x, dashed.to.x);
      expect(hook.from.y, dashed.from.y);
      expect(hook.to.y, greaterThan(hook.from.y));
      expect(hook.to.y, lessThan(topOf(second)));
    });

    test('a pedal line prints Ped., runs at its baseline below the staff and '
        'hooks up at its end', () {
      final score = withSpanner(
        base,
        const PedalLine(),
        pointAt(base, 0, Moment.zero),
        pointAt(base, 0, at(2, 4)),
      );
      final system = sheetOf(score).systemAt(0);
      final ped = glyphsOf(system, owner: spanner).single;
      final line = linesOf(system, owner: spanner).where(isHorizontal).single;
      final hook = linesOf(system, owner: spanner).where(isVertical).single;

      expect(ped.glyph, Glyph.keyboardPedalPed);
      expect(ped.bounds.top, greaterThan(bottomOf(system)));
      expect(line.from.y, ped.origin.y);
      expect(line.from.x, greaterThan(ped.bounds.right));
      expect(line.dash, LineDash.solid);
      expect(hook.from.x, line.to.x);
      expect(hook.from.y, line.from.y);
      expect(hook.to.y, lessThan(hook.from.y));
    });

    test('a trill line starts with the trill sign and wiggles to its last '
        'note', () {
      final score = withSpanner(
        base,
        const TrillLine(),
        pointAt(base, 0, Moment.zero),
        pointAt(base, 0, at(3, 4)),
      );
      final system = sheetOf(score).systemAt(0);
      final sign = glyphsOf(system, owner: spanner).single;
      final run = system.drawables.whereType<GlyphRunDraw>().single;
      final last = headOf(system, noteRef(score, 0, 4));

      expect(sign.glyph, Glyph.ornamentTrill);
      expect(sign.bounds.bottom, lessThanOrEqualTo(topOf(system)));
      expect(run.glyph, Glyph.wiggleTrill);
      expect(run.owner, spanner);
      expect(run.count, greaterThanOrEqualTo(1));
      expect(run.from.y, sign.origin.y);
      expect(run.bounds.left, greaterThan(sign.bounds.right));
      expect(run.to.x, greaterThan(last.left));
      expect(run.bounds.right, lessThanOrEqualTo((last.left + last.right) / 2));
    });

    test('a glissando slopes from the first head to the next', () {
      final low = scoreOf([
        [
          chordOf(1, 'C5'),
          chordOf(2, 'G5'),
          chordOf(3, 'C5'),
          chordOf(4, 'C5'),
        ],
      ]);
      final score = withSpanner(
        low,
        const Glissando(),
        pointAt(low, 0, Moment.zero),
        pointAt(low, 0, at(1, 4)),
      );
      final system = sheetOf(score).systemAt(0);
      final line = linesOf(system, owner: spanner).single;
      final from = headOf(system, noteRef(score, 0, 1));
      final to = headOf(system, noteRef(score, 0, 2));

      expect(line.from.x, greaterThanOrEqualTo(from.right));
      expect(line.to.x, lessThanOrEqualTo(to.left));
      expect(line.from.y, closeTo((from.top + from.bottom) / 2, 1e-9));
      expect(line.to.y, closeTo((to.top + to.bottom) / 2, 1e-9));
      expect(line.from.y, greaterThan(line.to.y));
    });

    test('a glissando on one note of a chord runs from that head to the '
        'head it ends on', () {
      String chord(List<(String, int, String)> notes) => [
        for (final (i, (step, octave, mark)) in notes.indexed) ...[
          '<note>${i > 0 ? '<chord/>' : ''}<pitch><step>$step</step>',
          '<octave>$octave</octave></pitch><duration>1</duration>',
          '<type>quarter</type>',
          '${mark.isEmpty ? '' : '<notations>$mark</notations>'}</note>',
        ],
      ].join();
      final score = scoreFromMusicXml(
        '<score-partwise version="4.0"><part-list><score-part id="P1">'
        '<part-name>Flute</part-name></score-part></part-list><part id="P1">'
        '<measure number="1"><attributes><divisions>1</divisions>'
        '<time><beats>4</beats><beat-type>4</beat-type></time>'
        '<clef><sign>G</sign><line>2</line></clef></attributes>'
        '${chord([('C', 4, ''), ('G', 4, '<glissando type="start"/>')])}'
        '${chord([('D', 4, '<glissando type="stop"/>'), ('C', 5, '')])}'
        '<note><rest/><duration>2</duration><type>half</type></note>'
        '</measure></part></score-partwise>',
      );
      final system = sheetOf(score).systemAt(0);
      final line = linesOf(
        system,
        owner: SpannerOwner(score.spanners.single.id),
      ).single;
      final [first, second] = [
        for (final item in score.measures.first.staves.first.voices.first.items)
          if (item case final ChordEvent chord) chord,
      ];
      Box head(ChordEvent chord, int note) => headOf(
        system,
        NoteRef(eventRef(score, 0, chord.id.value), chord.notes[note].id),
      );
      final from = head(first, 1);
      final to = head(second, 0);

      expect(line.from.y, closeTo((from.top + from.bottom) / 2, 1e-9));
      expect(line.to.y, closeTo((to.top + to.bottom) / 2, 1e-9));
      expect(line.from.y, lessThan(line.to.y));
    });

    test('two crossed glissandi from one chord each run between their own '
        'heads, and one whose note is gone runs from the top head', () {
      final plain = scoreOf([
        [
          chordOf(1, 'C4 G4'),
          chordOf(2, 'D4 C5'),
          chordOf(3, 'C5', value: NoteValue.half),
        ],
      ]);
      var score = plain;
      for (final kind in const [
        Glissando(from: NoteId(10), to: NoteId(21)),
        Glissando(from: NoteId(11), to: NoteId(20)),
        Glissando(from: NoteId(999), to: NoteId(20)),
      ]) {
        score = withSpanner(
          score,
          kind,
          pointAt(plain, 0, Moment.zero),
          pointAt(plain, 0, at(1, 4)),
        );
      }
      final system = sheetOf(score).systemAt(0);
      double middle(int event, int note) {
        final head = headOf(
          system,
          NoteRef(eventRef(score, 0, event), NoteId(note)),
        );
        return (head.top + head.bottom) / 2;
      }

      expect(
        [
          for (final spanner in score.spanners)
            switch (linesOf(system, owner: SpannerOwner(spanner.id)).single) {
              LineDraw(:final from, :final to) => (from.y, to.y),
            },
        ],
        [
          (middle(1, 10), middle(2, 21)),
          (middle(1, 11), middle(2, 20)),
          (middle(1, 11), middle(2, 20)),
        ],
      );
    });

    test('a glissando that names no end note runs to the head at its start '
        "note's place in the chord it ends on", () {
      final plain = scoreOf([
        [
          chordOf(1, 'C4 G4'),
          chordOf(2, 'D4 F4 C5'),
          chordOf(3, 'C5', value: NoteValue.half),
        ],
      ]);
      final score = withSpanner(
        plain,
        const Glissando(from: NoteId(10)),
        pointAt(plain, 0, Moment.zero),
        pointAt(plain, 0, at(1, 4)),
      );
      final system = sheetOf(score).systemAt(0);
      final to = headOf(
        system,
        NoteRef(eventRef(score, 0, 2), const NoteId(20)),
      );

      expect(
        linesOf(system, owner: spanner).single.to.y,
        closeTo((to.top + to.bottom) / 2, 1e-9),
      );
    });

    test('a glissando of voice two runs to the voice-one head it names, '
        'past the note its own voice plays under that head', () {
      final plain = fill(
        scoreOf([
          [
            chordOf(1, 'C5'),
            chordOf(2, 'D5'),
            const RestEvent(id: EventId(3), value: NoteValue.half),
          ],
        ]),
        0,
        [
          chordOf(4, 'E4'),
          chordOf(5, 'F4'),
          const RestEvent(id: EventId(6), value: NoteValue.half),
        ],
        slot: VoiceSlot.two,
      );
      final score = withSpanner(
        plain,
        const Glissando(from: NoteId(40), to: NoteId(20)),
        pointAt(plain, 0, Moment.zero),
        pointAt(plain, 0, at(1, 4)),
        voice: VoiceSlot.two,
      );
      final system = sheetOf(score).systemAt(0);
      final line = linesOf(system, owner: spanner).single;
      double middle(int event) {
        final head = headOf(system, noteRef(score, 0, event));
        return (head.top + head.bottom) / 2;
      }

      expect(line.from.y, closeTo(middle(4), 1e-9));
      expect(line.to.y, closeTo(middle(2), 1e-9));
      expect(line.to.x, lessThan(headOf(system, noteRef(score, 0, 2)).left));
    });

    test('a slur or glissando of voice two that ends where its voice has a '
        'gap runs to the note a third voice starts there, not back to the '
        'note voice one has held since before it', () {
      var plain = scoreOf([
        [chordOf(1, 'C5', value: NoteValue.whole)],
      ]);
      plain = fill(plain, 0, [
        chordOf(2, 'E4'),
        chordOf(3, 'F4'),
        Gap(len(1, 2)),
      ], slot: VoiceSlot.two);
      plain = fill(plain, 0, [
        Gap(len(1, 2)),
        chordOf(4, 'G4'),
        Gap(len(1, 4)),
      ], slot: VoiceSlot.three);
      Score joined(SpannerKind kind) => withSpanner(
        plain,
        kind,
        pointAt(plain, 0, at(1, 4)),
        pointAt(plain, 0, at(1, 2)),
        voice: VoiceSlot.two,
      );

      final bar = plain.measures.first;
      final slurred = joined(const Slur()).measureView(bar.id);
      expect(
        pieceEnd(slurred.spanners.single, bar.length),
        (at: at(1, 2), event: const EventId(4)),
      );

      final score = joined(const Glissando());
      final system = sheetOf(score).systemAt(0);
      final line = linesOf(system, owner: spanner).single;
      final from = headOf(system, noteRef(score, 0, 3));
      final to = headOf(system, noteRef(score, 0, 4));
      final curve = curvesOf(sheetOf(joined(const Slur())).systemAt(0)).single;
      expect(curve.start.x, inInclusiveRange(from.left, from.right));
      expect(curve.end.x, inInclusiveRange(to.left, to.right));
      expect(line.from.x, greaterThan(from.right));
      expect(line.to.x, lessThan(to.left));
      expect(line.from.x, lessThan(line.to.x));
      expect(line.to.y, closeTo((to.top + to.bottom) / 2, 1e-9));
    });

    test('a slur of voice two that ends where its voice has a gap stays on '
        'the note voice one holds there when that note starts with its first '
        'note, though a third voice starts a note there', () {
      var score = scoreOf([
        [
          chordOf(1, 'C5'),
          chordOf(2, 'D5', value: const NoteValue(DurationBase.half, dots: 1)),
        ],
      ]);
      score = fill(score, 0, [
        Gap(len(1, 4)),
        chordOf(3, 'F4'),
        Gap(len(1, 2)),
      ], slot: VoiceSlot.two);
      score = fill(score, 0, [
        Gap(len(1, 2)),
        chordOf(4, 'G4'),
        Gap(len(1, 4)),
      ], slot: VoiceSlot.three);
      score = withSpanner(
        score,
        const Slur(),
        pointAt(score, 0, at(1, 4)),
        pointAt(score, 0, at(1, 2)),
        voice: VoiceSlot.two,
      );

      final bar = score.measures.first;
      final view = score.measureView(bar.id);
      expect(
        pieceEnd(view.spanners.single, bar.length),
        (at: at(1, 4), event: const EventId(2)),
      );
    });

    test('a slur of voice two that ends where its voice has a gap runs to '
        'the note a third voice starts there, not to a tied part of the note '
        'voice one has held since before it', () {
      var score = scoreOf([
        [
          chordOf(1, 'B4'),
          chordOf(2, 'C5', tie: true),
          chordOf(5, 'C5', value: NoteValue.half),
        ],
      ]);
      score = fill(score, 0, [
        Gap(len(1, 2)),
        chordOf(3, 'F4'),
        Gap(len(1, 4)),
      ], slot: VoiceSlot.two);
      score = fill(score, 0, [
        Gap(len(3, 4)),
        chordOf(4, 'G4'),
      ], slot: VoiceSlot.three);
      score = withSpanner(
        score,
        const Slur(),
        pointAt(score, 0, at(1, 2)),
        pointAt(score, 0, at(3, 4)),
        voice: VoiceSlot.two,
      );

      final system = sheetOf(score).systemAt(0);
      final to = headOf(system, noteRef(score, 0, 4));
      expect(
        curvesOf(system).singleWhere((curve) => curve.owner == spanner).end.x,
        inInclusiveRange(to.left, to.right),
      );
    });

    test('a tempo line prints its text above the staff and dashes on from '
        'it', () {
      final score = withSpanner(
        base,
        const TempoLine(text: 'rit.', factor: 0.5),
        pointAt(base, 0, Moment.zero),
        pointAt(base, 0, at(2, 4)),
      );
      final system = sheetOf(score).systemAt(0);
      final label = textsOf(system, 'rit.').single;
      final line = linesOf(system, owner: spanner).single;

      expect(label.owner, spanner);
      expect(label.bounds.bottom, lessThanOrEqualTo(topOf(system)));
      expect(line.dash, LineDash.dashed);
      expect(line.from.x, greaterThanOrEqualTo(label.bounds.right));
      expect(line.from.x, lessThan(line.to.x));
      expect(
        line.from.y,
        inInclusiveRange(label.bounds.top, label.bounds.bottom),
      );
    });

    test("what a line starts with on a system's last beat stays inside the "
        'system, which grows to hold it. A sign that fits after the beat '
        'starts at the beat, and one that does not ends at the end of the '
        'bar', () {
      const long = 'Allegro ma non troppo, con brio e sempre cantabile';
      var score = base;
      for (final kind in const <SpannerKind>[
        TempoLine(text: long, factor: 0.5),
        PedalLine(),
        OctaveLine(OctaveShift.up8),
        TrillLine(),
      ]) {
        score = withSpanner(
          score,
          kind,
          pointAt(score, 0, at(3, 4)),
          pointAt(score, 1, at(2, 4)),
        );
      }
      final sheet = sheetOf(score, width: narrow);
      final first = sheet.systemAt(0);
      final beat = headOf(first, noteRef(score, 0, 4));
      final text = textsOf(first, long).single;
      final signs = <Drawable>[
        for (var id = 901; id <= 903; id++)
          glyphsOf(first, owner: SpannerOwner(SpannerId(id))).single,
      ];

      expect(first.width, greaterThan(narrow));
      expect(text.bounds.right, lessThanOrEqualTo(first.width + 1e-9));
      expect(text.bounds.left, lessThan(beat.left));
      expect(
        text.bounds.left,
        greaterThanOrEqualTo(headOf(first, noteRef(score, 0, 1)).left - 1e-9),
      );
      for (final sign in signs) {
        expect(
          sign.bounds.left,
          greaterThanOrEqualTo(beat.left - 1e-9),
          reason: '$sign',
        );
        expect(
          sign.bounds.right,
          lessThanOrEqualTo(first.width + 1e-9),
          reason: '$sign',
        );
      }
    });

    test('an octave line restates its glyph before the first note of a '
        'system too narrow for the row, and the system grows to hold it', () {
      var score = blankScore(key: const KeySignature(7));
      for (final bar in [0, 1]) {
        score = fill(score, bar, [
          chordOf(bar + 1, 'C#5', value: NoteValue.whole),
        ]);
      }
      score = withSpanner(
        score,
        const OctaveLine(OctaveShift.up8),
        pointAt(score, 0, Moment.zero),
        pointAt(score, 1, at(2, 4)),
      );
      final sheet = sheetOf(score, width: tiny);
      expect(sheet.systemCount, 2);

      final second = sheet.systemAt(1);
      final row = glyphsOf(second, owner: spanner).toList()
        ..sort((a, b) => a.origin.x.compareTo(b.origin.x));
      final headEnd = glyphsOf(second).map((g) => g.bounds.right).reduce(max);
      final note = headOf(second, noteRef(score, 1, 2));

      expect(row, hasLength(3));
      expect(row.first.bounds.left, greaterThanOrEqualTo(headEnd));
      expect(row.last.bounds.right, lessThanOrEqualTo(note.left + 1e-9));
      expect(row.last.bounds.right, lessThanOrEqualTo(second.width + 1e-9));
    });
    test('a hairpin lies between the staff and a pedal line under the same '
        'notes', () {
      final pedalled = withSpanner(
        base,
        const PedalLine(),
        pointAt(base, 0, Moment.zero),
        pointAt(base, 0, at(2, 4)),
      );
      final score = withSpanner(
        pedalled,
        const Hairpin(crescendo: true),
        pointAt(base, 0, Moment.zero),
        pointAt(base, 0, at(2, 4)),
      );
      final system = sheetOf(score).systemAt(0);
      final hairpin = linesOf(
        system,
        owner: const SpannerOwner(SpannerId(901)),
      );
      final ped = glyphsOf(system, owner: spanner).single;

      expect(hairpin, hasLength(2));
      for (final line in hairpin) {
        expect(max(line.from.y, line.to.y), lessThan(ped.bounds.top));
        expect(min(line.from.y, line.to.y), greaterThan(bottomOf(system)));
      }
    });
  });

  group('dynamics and hairpins', () {
    final middle = dynamicMiddle(style.font);

    /// [score] with [level] on its staff at [offset] of bar [bar].
    Score withDynamic(Score score, int bar, Moment offset, Dynamic level) {
      final column = score.measures[bar];
      final staff = column.staves.first;
      return score.copyWith(
        measures: score.measures.replaceAt(
          bar,
          column.withStaff(
            staff.copyWith(
              directions: Seq([
                ...staff.directions,
                DynamicMark(offset, level),
              ]),
            ),
          ),
        ),
      );
    }

    GlyphDraw dynamicOf(SystemLayout system, Glyph glyph) => system.drawables
        .whereType<GlyphDraw>()
        .singleWhere((draw) => draw.glyph == glyph);

    /// The y of the middle of [hairpin]'s two lines at x [x].
    double middleOf(List<LineDraw> hairpin, {required bool start}) {
      final [a, b] = hairpin;
      return start ? (a.from.y + b.from.y) / 2 : (a.to.y + b.to.y) / 2;
    }

    test('a crescendo into a dynamic stops before it, and the dynamic comes '
        'down onto the hairpin\'s line, clear of the notes the hairpin '
        'passes under', () {
      // The crescendo passes under notes on ledger lines. The f is under a
      // note in the staff, so on its own it stands higher. A hairpin covers
      // the event its last point is on, so it stops where the f is.
      final notes = scoreOf([quartersOf(1, 'A3'), quartersOf(5, 'G4')]);
      final marked = withDynamic(notes, 1, at(2, 4), Dynamic.f);
      final score = withSpanner(
        marked,
        const Hairpin(crescendo: true),
        pointAt(marked, 0, Moment.zero),
        pointAt(marked, 1, at(1, 4)),
      );
      final alone = dynamicOf(
        sheetOf(marked).systemAt(0),
        Glyph.dynamicForte,
      );
      final system = sheetOf(score).systemAt(0);
      final f = dynamicOf(system, Glyph.dynamicForte);
      final hairpin = linesOf(system, owner: spanner).toList();
      final ink = system.drawables.where(
        (draw) => const {
          InkRole.notehead,
          InkRole.stem,
          InkRole.ledgerLine,
        }.contains(draw.ink),
      );

      expect(hairpin, hasLength(2));
      expect(
        hairpin.map((line) => line.to.x).reduce(max),
        lessThan(f.bounds.left),
      );
      expect(
        middleOf(hairpin, start: false),
        closeTo(f.origin.y + middle, 1e-9),
      );
      expect(f.origin.y, greaterThan(alone.origin.y));
      for (final line in hairpin) {
        expect(
          min(line.from.y, line.to.y),
          greaterThan(ink.map((note) => note.bounds.bottom).reduce(max)),
        );
      }
    });

    test('a diminuendo from a dynamic to the onset of the last note of its '
        'bar joins the dynamic on the next downbeat, and a dynamic away from '
        'every hairpin keeps its place', () {
      final notes = scoreOf([quartersOf(1, 'C5'), quartersOf(5, 'G4')]);
      var marked = withDynamic(notes, 0, Moment.zero, Dynamic.mf);
      marked = withDynamic(marked, 0, at(1, 4), Dynamic.f);
      marked = withDynamic(marked, 1, Moment.zero, Dynamic.p);
      final score = withSpanner(
        marked,
        const Hairpin(crescendo: false),
        pointAt(marked, 0, at(1, 4)),
        pointAt(marked, 0, at(2, 4)),
      );
      final before = sheetOf(marked).systemAt(0);
      final system = sheetOf(score).systemAt(0);
      final hairpin = linesOf(system, owner: spanner).toList();
      final f = dynamicOf(system, Glyph.dynamicForte);
      final p = dynamicOf(system, Glyph.dynamicPiano);
      final line = middleOf(hairpin, start: true);

      expect(
        hairpin.map((line) => line.from.x).reduce(min),
        greaterThan(f.bounds.right),
      );
      expect(middleOf(hairpin, start: false), closeTo(line, 1e-9));
      expect(f.origin.y + middle, closeTo(line, 1e-9));
      expect(p.origin.y + middle, closeTo(line, 1e-9));
      expect(
        dynamicOf(system, Glyph.dynamicMF).origin,
        dynamicOf(before, Glyph.dynamicMF).origin,
      );
    });

    test('a hairpin starts after the words of the dynamic at its start, and '
        'the words come down onto its line with the sign', () {
      final notes = scoreOf([
        [chordOf(1, 'G4'), for (var id = 2; id < 5; id++) chordOf(id, 'A3')],
      ]);
      final column = notes.measures.first;
      final marked = notes.copyWith(
        measures: notes.measures.replaceAt(
          0,
          column.withStaff(
            column.staves.first.copyWith(
              directions: Seq(const [
                DynamicMark(Moment.zero, Dynamic.p, after: 'sempre'),
              ]),
            ),
          ),
        ),
      );
      final score = withSpanner(
        marked,
        const Hairpin(crescendo: true),
        pointAt(marked, 0, Moment.zero),
        pointAt(marked, 0, at(3, 4)),
      );
      final system = SheetLayout.oneLine(score, text: text).systemAt(0);
      final p = dynamicOf(system, Glyph.dynamicPiano);
      final words = textsOf(system, 'sempre').single;
      final hairpin = linesOf(system, owner: spanner).toList();

      expect(words.origin.y, closeTo(p.origin.y, 1e-9));
      expect(
        middleOf(hairpin, start: true),
        closeTo(p.origin.y + middle, 1e-9),
      );
      expect(
        hairpin.map((line) => line.from.x).reduce(min),
        greaterThan(words.bounds.right),
      );
    });

    test('a hairpin keeps a length between the words of a dynamic at its '
        'start or end and its other end', () {
      final notes = scoreOf([quartersOf(1, 'G4'), quartersOf(5, 'G4')]);
      Score hairpinBeside(DynamicMark mark) {
        final column = notes.measures.first;
        final marked = notes.copyWith(
          measures: notes.measures.replaceAt(
            0,
            column.withStaff(
              column.staves.first.copyWith(directions: Seq([mark])),
            ),
          ),
        );
        return withSpanner(
          marked,
          const Hairpin(crescendo: true),
          pointAt(marked, 0, Moment.zero),
          pointAt(marked, 0, at(1, 4)),
        );
      }

      for (final mark in [
        DynamicMark(at(2, 4), Dynamic.f, before: 'molto più'),
        const DynamicMark(Moment.zero, Dynamic.p, after: 'sempre e legato'),
        DynamicMark(
          at(2, 4),
          Dynamic.f,
          before: 'più',
          more: const [Dynamic.p],
        ),
      ]) {
        final system = SheetLayout.oneLine(
          hairpinBeside(mark),
          text: text,
        ).systemAt(0);
        final hairpin = linesOf(system, owner: spanner).first;
        final words = system.drawables.whereType<TextDraw>().singleWhere(
          (draw) => draw.ink == InkRole.dynamics,
        );

        expect(
          hairpin.to.x - hairpin.from.x,
          greaterThanOrEqualTo(3 - 1e-9),
          reason: '${mark.before}${mark.after}',
        );
        expect(
          hairpin.from.x >= words.bounds.right ||
              hairpin.to.x <= words.bounds.left,
          isTrue,
          reason: 'the hairpin keeps off the words',
        );
      }
    });

    test('the lines of long words beside a dynamic all move with its sign '
        'onto a hairpin', () {
      // The hairpin passes under the second bar's low notes, so it lies
      // below where the p and its words stand on their own.
      final notes = scoreOf([quartersOf(1, 'G4'), quartersOf(5, 'C1')]);
      final column = notes.measures.first;
      final marked = notes.copyWith(
        measures: notes.measures.replaceAt(
          0,
          column.withStaff(
            column.staves.first.copyWith(
              directions: Seq(const [
                DynamicMark(
                  Moment.zero,
                  Dynamic.p,
                  after: 'and so it goes on and so it goes on',
                ),
              ]),
            ),
          ),
        ),
      );
      final score = withSpanner(
        marked,
        const Hairpin(crescendo: true),
        pointAt(marked, 0, Moment.zero),
        pointAt(marked, 1, at(3, 4)),
      );
      SystemLayout lineOf(Score score) =>
          SheetLayout.oneLine(score, text: text).systemAt(0);
      List<TextDraw> wordsOf(SystemLayout system) => [
        for (final draw in system.drawables.whereType<TextDraw>())
          if (draw.ink == InkRole.dynamics) draw,
      ];
      double aboveSign(SystemLayout system, TextDraw line) =>
          dynamicOf(system, Glyph.dynamicPiano).origin.y - line.origin.y;

      final alone = lineOf(marked);
      final joined = lineOf(score);

      expect(wordsOf(joined).length, greaterThan(1));
      expect(
        dynamicOf(joined, Glyph.dynamicPiano).origin.y,
        greaterThan(dynamicOf(alone, Glyph.dynamicPiano).origin.y),
      );
      expect(
        [for (final line in wordsOf(joined)) aboveSign(joined, line)],
        [
          for (final line in wordsOf(alone))
            closeTo(aboveSign(alone, line), 1e-9),
        ],
      );
      expect(aboveSign(joined, wordsOf(joined).last), closeTo(0, 1e-9));
    });

    test('above the staff, the further lines of words beside a dynamic go '
        'towards the staff, and all stay in the system as a hairpin moves them '
        'up', () {
      // The hairpin passes over the second bar's high notes, so it lies
      // above where the p and its words stand on their own.
      final notes = scoreOf([quartersOf(1, 'G4'), quartersOf(5, 'C7')]);
      final column = notes.measures.first;
      final marked = notes.copyWith(
        measures: notes.measures.replaceAt(
          0,
          column.withStaff(
            column.staves.first.copyWith(
              directions: Seq(const [
                DynamicMark(
                  Moment.zero,
                  Dynamic.p,
                  after: 'and so it goes on and so it goes on',
                  above: true,
                ),
              ]),
            ),
          ),
        ),
      );
      final score = withSpanner(
        marked,
        const Hairpin(crescendo: true, above: true),
        pointAt(marked, 0, Moment.zero),
        pointAt(marked, 1, at(3, 4)),
      );
      SystemLayout lineOf(Score score) =>
          SheetLayout.oneLine(score, text: text).systemAt(0);
      final alone = lineOf(marked);
      final system = lineOf(score);
      final p = dynamicOf(system, Glyph.dynamicPiano);
      final words = [
        for (final draw in system.drawables.whereType<TextDraw>())
          if (draw.ink == InkRole.dynamics) draw,
      ];

      expect(
        p.origin.y,
        lessThan(dynamicOf(alone, Glyph.dynamicPiano).origin.y),
      );
      expect(words.length, greaterThan(1));
      expect(words.first.origin.y, closeTo(p.origin.y, 1e-9));
      expect(words.last.origin.y, greaterThan(p.origin.y));
      for (final drawable in system.drawables) {
        expect(drawable.bounds.top, greaterThanOrEqualTo(-1e-6));
        expect(drawable.bounds.bottom, lessThanOrEqualTo(system.height + 1e-6));
      }
    });

    test('a hairpin moves the dynamic beside it and leaves an equal dynamic '
        'of another bar where it is', () {
      // Both p's are under a G4 on their bar's first beat. Only the second
      // bar with one has a hairpin, which passes under ledger lines.
      final notes = scoreOf([
        quartersOf(1, 'G4'),
        quartersOf(5, 'G4'),
        [chordOf(9, 'G4'), for (var id = 10; id < 13; id++) chordOf(id, 'A3')],
      ]);
      var marked = withDynamic(notes, 0, Moment.zero, Dynamic.p);
      marked = withDynamic(marked, 2, Moment.zero, Dynamic.p);
      final score = withSpanner(
        marked,
        const Hairpin(crescendo: true),
        pointAt(marked, 2, Moment.zero),
        pointAt(marked, 2, at(3, 4)),
      );
      List<GlyphDraw> pianosOf(SystemLayout system) => [
        for (final draw in system.drawables.whereType<GlyphDraw>())
          if (draw.glyph == Glyph.dynamicPiano) draw,
      ];
      SystemLayout lineOf(Score score) =>
          SheetLayout.oneLine(score, text: text).systemAt(0);

      final [farBefore, nearBefore] = pianosOf(lineOf(marked));
      final system = lineOf(score);
      final [far, near] = pianosOf(system);
      final hairpin = linesOf(system, owner: spanner).toList();

      expect(far.origin.y, closeTo(farBefore.origin.y, 1e-9));
      expect(near.origin.y, greaterThan(nearBefore.origin.y));
      expect(
        middleOf(hairpin, start: true),
        closeTo(near.origin.y + middle, 1e-9),
      );
    });
  });

  group('voltas', () {
    final thickness = style.font.defaults.repeatEndingLineThickness;

    Iterable<LineDraw> bracketOf(SystemLayout system) => linesOf(system).where(
      (line) =>
          line.thickness == thickness &&
          max(line.from.y, line.to.y) <= topOf(system),
    );

    test('a volta has its label, its line over the bar and both hooks', () {
      final base = scoreOf([quartersOf(1, 'C5'), quartersOf(5, 'C5')]);
      final score = SetVolta(
        base.measures[0].id,
        base.measures[0].id,
        const Volta([1]),
      ).apply(base);
      final system = sheetOf(score).systemAt(0);
      final bar = system.bars[0];
      final line = bracketOf(system).where(isHorizontal).single;
      final hooks = bracketOf(system).where(isVertical).toList()
        ..sort((a, b) => a.from.x.compareTo(b.from.x));
      final label = textsOf(system, '1.').single;

      expect(line.from.x, closeTo(bar.left, 1e-9));
      expect(line.to.x, closeTo(bar.right, 1e-9));
      expect(line.from.y, lessThan(topOf(system)));
      expect(hooks, hasLength(2));
      expect(hooks.first.from.x, closeTo(bar.left + thickness / 2, 1e-9));
      expect(hooks.last.from.x, closeTo(bar.right - thickness / 2, 1e-9));
      for (final hook in hooks) {
        expect(hook.from.y, line.from.y);
        expect(hook.to.y - hook.from.y, greaterThanOrEqualTo(2));
      }
      expect(label.bounds.left, greaterThanOrEqualTo(bar.left));
      expect(label.bounds.top, greaterThanOrEqualTo(line.from.y));
      expect(label.bounds.bottom, lessThanOrEqualTo(hooks.first.to.y));
    });

    test('a volta continued on the next system has neither label nor left '
        'hook', () {
      final base = scoreOf([
        quartersOf(1, 'C5'),
        quartersOf(5, 'C5'),
        quartersOf(9, 'C5'),
      ]);
      final score = SetVolta(
        base.measures[0].id,
        base.measures[1].id,
        const Volta([1]),
      ).apply(base);
      final sheet = sheetOf(score, width: narrow);
      expect(sheet.systemOf(score.measures[1].id), 1);

      final first = sheet.systemAt(0);
      expect(textsOf(first, '1.'), hasLength(1));
      final opening = bracketOf(first).where(isVertical).single;
      expect(opening.from.x, closeTo(first.bars[0].left + thickness / 2, 1e-9));

      final second = sheet.systemAt(1);
      expect(textsOf(second, '1.'), isEmpty);
      final closing = bracketOf(second).where(isVertical).single;
      expect(
        closing.from.x,
        closeTo(second.bars[0].right - thickness / 2, 1e-9),
      );
      expect(
        bracketOf(second).where(isHorizontal).single.from.x,
        closeTo(second.bars[0].left, 1e-9),
      );
    });
    test('an open volta has no hook where it ends', () {
      final base = scoreOf([quartersOf(1, 'C5'), quartersOf(5, 'C5')]);
      final score = SetVolta(
        base.measures[1].id,
        base.measures[1].id,
        const Volta([2], open: true),
      ).apply(base);
      final system = sheetOf(score).systemAt(0);
      final bar = system.bars[1];
      final hook = bracketOf(system).where(isVertical).single;

      expect(hook.from.x, closeTo(bar.left + thickness / 2, 1e-9));
      expect(
        bracketOf(system).where(isHorizontal).single.to.x,
        closeTo(bar.right, 1e-9),
      );
    });

    test('two voltas side by side are two brackets, each with its label', () {
      final base = scoreOf([quartersOf(1, 'C5'), quartersOf(5, 'C5')]);
      final score = changed(base, [
        SetVolta(base.measures[0].id, base.measures[0].id, const Volta([1])),
        SetVolta(base.measures[1].id, base.measures[1].id, const Volta([2])),
      ]);
      final system = sheetOf(score).systemAt(0);
      final lines = bracketOf(system).where(isHorizontal).toList()
        ..sort((a, b) => a.from.x.compareTo(b.from.x));

      expect(lines, hasLength(2));
      expect(lines.first.to.x, closeTo(system.bars[0].right, 1e-9));
      expect(lines.last.from.x, closeTo(system.bars[1].left, 1e-9));
      expect(bracketOf(system).where(isVertical), hasLength(4));
      expect(textsOf(system, '1.'), hasLength(1));
      expect(textsOf(system, '2.'), hasLength(1));
    });

    test('a volta before a clef change ends over the barline, above the '
        'clef that stands before it', () {
      final base = scoreOf([quartersOf(1, 'C5'), quartersOf(5, 'C5')]);
      final [first, second] = barIds(base);
      final score =
          [
            SetVolta(first, first, const Volta([1])),
            SetVolta(second, second, const Volta([2])),
            SetClef(
              staff: base.staves.single.id,
              at: ScorePoint(second, Moment.zero),
              clef: Clef.bass,
            ),
          ].fold(
            base,
            (score, edit) => edit.apply(score),
          );
      final system = sheetOf(score).systemAt(0);
      final clef = glyphsOf(
        system,
      ).singleWhere((glyph) => glyph.glyph == Glyph.fClefChange).bounds;
      final barline = linesOf(system).singleWhere(
        (line) =>
            isVertical(line) &&
            line.from.y >= topOf(system) &&
            line.from.x > clef.right &&
            line.from.x < system.bars[1].left,
      );
      final lines = bracketOf(system).where(isHorizontal).toList()
        ..sort((a, b) => a.from.x.compareTo(b.from.x));
      final hooks = bracketOf(system).where(isVertical).toList()
        ..sort((a, b) => a.from.x.compareTo(b.from.x));

      expect(lines.first.to.x, closeTo(barline.bounds.left, 1e-9));
      expect(lines.first.from.y, lessThan(clef.top));
      expect(hooks[1].bounds.left, greaterThan(clef.right));
      expect(hooks[1].to.y, lessThan(clef.top));
      expect(lines.last.from.x, closeTo(system.bars[1].left, 1e-9));
    });

    test('a volta over the first bar of a system clears the clef', () {
      final base = scoreOf([quartersOf(1, 'C5'), quartersOf(5, 'C5')]);
      final score = SetVolta(
        base.measures[0].id,
        base.measures[0].id,
        const Volta([1]),
      ).apply(base);
      final system = sheetOf(score).systemAt(0);
      final clef = glyphsOf(
        system,
      ).firstWhere((glyph) => glyph.glyph == Glyph.gClef);
      final label = textsOf(system, '1.').single;
      final hook = bracketOf(system).where(isVertical).first;

      expect(clef.bounds.top, lessThan(topOf(system)));
      expect(label.bounds.bottom, lessThanOrEqualTo(clef.bounds.top));
      expect(hook.to.y, lessThanOrEqualTo(clef.bounds.top));
    });
    test('a volta label wider than its bar widens the bar to hold it', () {
      final base = scoreOf([
        [chordOf(1, 'C5', value: NoteValue.whole)],
        [chordOf(2, 'C5', value: NoteValue.whole)],
      ]);
      final id = base.measures[1].id;
      final score = SetVolta(id, id, const Volta([1, 2, 3, 4, 5])).apply(base);

      for (final width in [tiny, narrow, wide]) {
        final sheet = sheetOf(score, width: width);
        final system = sheet.systemAt(sheet.systemOf(id)!);
        final bar = system.bars.singleWhere((bar) => bar.measure == id);
        final label = textsOf(system, '1, 2, 3, 4, 5.').single;

        expect(label.bounds.left, greaterThanOrEqualTo(bar.left));
        expect(label.bounds.right, lessThanOrEqualTo(bar.right));
        expectInsideBands(sheet);
      }
    });

    test('the bar number stands above a volta bracket that a later bar '
        'raised', () {
      final base = scoreOf([quartersOf(1, 'C5'), quartersOf(5, 'A6')]);
      final score = SetVolta(
        base.measures[0].id,
        base.measures[1].id,
        const Volta([1]),
      ).apply(base);
      final sheet = sheetOf(score);
      final system = sheet.systemAt(0);
      expect(system.bars, hasLength(2));
      final line = bracketOf(system).where(isHorizontal).single;
      final number = sheet.labelOf(0)!;

      expect(
        number.bounds.bottom,
        lessThanOrEqualTo(line.from.y - thickness / 2),
      );
      expectInsideBands(sheet);
    });
  });

  test('a chord symbol, a dynamic and a label stand clear of the tie that '
      'runs under or over them', () {
    Score tied(
      String pitch, {
      StaffDirection? direction,
      NavigationMark? navigation,
    }) {
      final score = scoreOf([
        [
          chordOf(1, pitch, value: NoteValue.half, tie: true),
          chordOf(2, pitch, value: NoteValue.half, tie: navigation != null),
        ],
        [chordOf(3, pitch, value: NoteValue.whole)],
      ]);
      final column = score.measures.first;
      final staff = column.staves.first;
      return score.copyWith(
        measures: Seq([
          column
              .withStaff(
                staff.copyWith(
                  directions: Seq([?direction]),
                ),
              )
              .copyWith(
                navigation: Seq([?navigation]),
              ),
          score.measures.last,
        ]),
      );
    }

    final high = sheetOf(
      tied(
        'A5',
        direction: ChordSymbol(at(1, 4), root: const PitchName(Step.c)),
      ),
    ).systemAt(0);
    expect(
      textsOf(high, 'C').single.bounds.bottom,
      lessThanOrEqualTo(ysOf(curvesOf(high).single).reduce(min)),
    );

    final low = sheetOf(
      tied('C4', direction: DynamicMark(at(1, 4), Dynamic.p)),
    ).systemAt(0);
    expect(
      glyphsOf(
        low,
      ).singleWhere((glyph) => glyph.glyph == Glyph.dynamicPiano).bounds.top,
      greaterThanOrEqualTo(ysOf(curvesOf(low).single).reduce(max)),
    );

    final leaving = sheetOf(
      tied('A5', navigation: const Fine()),
    ).systemAt(0);
    final label = textsOf(leaving, 'Fine').single.bounds;
    final under = curvesOf(
      leaving,
    ).where((tie) => tie.end.x > label.left && tie.start.x < label.right);
    expect(under, isNotEmpty);
    expect(label.bottom, lessThanOrEqualTo(under.expand(ysOf).reduce(min)));
  });

  test('a tempo mark and a rehearsal mark stand outside a slur and an octave '
      'line over the same notes', () {
    final blank = scoreOf([quartersOf(1, 'C5')]);
    final marked = blank.copyWith(
      measures: Seq([
        blank.measures.first.copyWith(
          tempos: Seq([
            const TempoMark(
              offset: Moment.zero,
              tempo: Tempo(120),
              text: 'Vivo',
              showMetronome: false,
            ),
          ]),
          rehearsal: () => 'A',
        ),
      ]),
    );
    final slurred = withSlur(
      marked,
      pointAt(marked, 0, Moment.zero),
      pointAt(marked, 0, at(3, 4)),
    );
    final score = withSpanner(
      slurred,
      const OctaveLine(OctaveShift.up8),
      pointAt(marked, 0, Moment.zero),
      pointAt(marked, 0, at(3, 4)),
    );
    final system = sheetOf(score).systemAt(0);
    final slur = curvesOf(system).single;
    final line = linesOf(
      system,
      owner: const SpannerOwner(SpannerId(901)),
    ).first;
    final lowestMark = [
      textsOf(system, 'Vivo').single,
      textsOf(system, 'A').single,
    ].map((mark) => mark.bounds.bottom).reduce(min);

    expect(lowestMark, lessThanOrEqualTo(slur.bounds.top));
    expect(lowestMark, lessThanOrEqualTo(line.from.y));
    expect(
      topOf(system) - slur.start.y,
      lessThan(slurRise),
      reason: 'the slur starts at the staff and not over the marks',
    );
  });

  group('a system that ends with a courtesy signature', () {
    for (final (name, change, mark) in [
      (
        'key signature',
        (Score score) =>
            SetKey(from: score.measures[1].id, key: const KeySignature(3)),
        Glyph.accidentalSharp,
      ),
      (
        'clef',
        (Score score) => SetClef(
          staff: score.staves.single.id,
          at: ScorePoint(score.measures[1].id, Moment.zero),
          clef: Clef.bass,
        ),
        Glyph.fClefChange,
      ),
    ]) {
      test('a tie, a slur and a hairpin leaving the system stop before the '
          'courtesy $name', () {
        var score = scoreOf([
          [...quartersOf(1, 'C5').take(3), chordOf(4, 'C5', tie: true)],
          quartersOf(5, 'C5'),
        ]);
        score = change(score).apply(score);
        score = withSlur(
          score,
          pointAt(score, 0, at(1, 4)),
          pointAt(score, 1, at(1, 4)),
        );
        score = withSpanner(
          score,
          const Hairpin(crescendo: true),
          pointAt(score, 0, at(1, 4)),
          pointAt(score, 1, at(1, 4)),
        );
        final sheet = sheetOf(score, width: narrow);
        expect(sheet.systemCount, 2);
        final system = sheet.systemAt(0);
        final courtesy = glyphsOf(system)
            .where((glyph) => glyph.glyph == mark)
            .map((glyph) => glyph.bounds.left)
            .where((left) => left >= system.bars.single.right - 1e-9)
            .reduce(min);

        expect(curvesOf(system), hasLength(2));
        for (final curve in curvesOf(system)) {
          expect(curve.bounds.right, lessThanOrEqualTo(courtesy));
        }
        final hairpin = linesOf(
          system,
          owner: const SpannerOwner(SpannerId(901)),
        );
        expect(hairpin, hasLength(2));
        for (final line in hairpin) {
          expect(line.to.x, lessThanOrEqualTo(courtesy));
        }
      });
    }
    test('on a staff without the courtesy clef, a tie, a slur and a hairpin '
        'leaving the system end where they end with no clef, and on the '
        'staff with it a tie stops before the clef', () {
      List<VoiceItem> tied(int first) => [
        ...quartersOf(first, 'C5').take(3),
        chordOf(first + 3, 'C5', tie: true),
      ];
      SystemLayout firstSystem({required bool clef}) {
        var score = bars.scoreOf([
          [bars.staffOf(tied(1)), bars.staffOf(tied(11))],
          [
            bars.staffOf(quartersOf(5, 'C5')),
            bars.staffOf(quartersOf(15, 'C5')),
          ],
        ]);
        if (clef) {
          score = SetClef(
            staff: score.staves[1].id,
            at: ScorePoint(score.measures[1].id, Moment.zero),
            clef: Clef.bass,
          ).apply(score);
        }
        score = withSlur(
          score,
          pointAt(score, 0, at(1, 4)),
          pointAt(score, 1, at(1, 4)),
        );
        score = withSpanner(
          score,
          const Hairpin(crescendo: true),
          pointAt(score, 0, at(1, 4)),
          pointAt(score, 1, at(1, 4)),
        );
        final sheet = sheetOf(score, width: narrow);
        expect(sheet.systemCount, 2);
        return sheet.systemAt(0);
      }

      double between(SystemLayout system) =>
          (system.staves[0].top + staffHeight + system.staves[1].top) / 2;
      List<double> upperEnds(SystemLayout system) => [
        for (final curve in curvesOf(system))
          if (curve.bounds.bottom < between(system))
            system.width - curve.bounds.right,
        for (final line in linesOf(
          system,
          owner: const SpannerOwner(SpannerId(901)),
        ))
          system.width - line.to.x,
      ]..sort();

      final plain = firstSystem(clef: false);
      final changed = firstSystem(clef: true);
      final clef = glyphsOf(
        changed,
      ).singleWhere((glyph) => glyph.glyph == Glyph.fClefChange).bounds;
      final lowerTie = curvesOf(
        changed,
      ).singleWhere((curve) => curve.bounds.top > between(changed));

      expect(clef.top, greaterThan(between(changed)));
      expect(upperEnds(changed), hasLength(4));
      expect(
        upperEnds(changed),
        pairwiseCompare(
          upperEnds(plain),
          (double a, double b) => (a - b).abs() < 1e-9,
          'the same distance from the system end',
        ),
      );
      expect(lowerTie.bounds.right, lessThanOrEqualTo(clef.left));
    });
  });

  group('pieces', () {
    test('pieceStart and pieceEnd agree with the model over random scores', () {
      var compared = 0;
      for (var seed = 0; seed < 300; seed++) {
        final score = randomScore(
          Random(seed),
          parts: const [clarinet, piano, drums],
          bars: 8,
        );
        // The event in the spanner's voice at that end of it, or for a
        // glissando that names a note there, the chord of any voice that
        // holds the note.
        TimedEvent? anchorAt(Spanner spanner, {required bool last}) {
          final at = last ? spanner.last : spanner.first;
          final named = switch (spanner.kind) {
            Glissando(:final from, :final to) => last ? to : from,
            _ => null,
          };
          final own = spanner.voice ?? VoiceSlot.one;
          final events = [
            for (final voice in VoiceSlot.values)
              score.anchorAt(spanner.staff, voice, at),
          ];
          return events.nonNulls
                  .where(
                    (timed) => switch (timed.event) {
                      ChordEvent(:final notes) => notes.any(
                        (note) => note.id == named,
                      ),
                      _ => false,
                    },
                  )
                  .firstOrNull ??
              events[VoiceSlot.values.indexOf(own)];
        }

        for (final measure in score.measures) {
          final view = score.measureView(measure.id);
          for (final segment in view.spanners) {
            final spanner = segment.spanner;
            final staff = view.staves
                .where((staff) => staff.source.staff == spanner.staff)
                .firstOrNull;
            if (staff == null) {
              continue;
            }
            compared++;
            final start = pieceStart(segment);
            final end = pieceEnd(segment, measure.length);
            final reason = 'seed $seed ${spanner.kind}';
            if (!segment.startsHere) {
              expect(start, (at: Moment.zero, event: null), reason: reason);
            } else if (spanner.kind.joinsNotes || spanner.kind is TrillLine) {
              final anchor = anchorAt(spanner, last: false);
              expect(start.event, anchor?.event.id, reason: reason);
              expect(start.at, anchor?.onset, reason: reason);
            } else {
              expect(start, (
                at: spanner.first.offset,
                event: null,
              ), reason: reason);
            }
            if (!segment.endsHere) {
              expect(end, (
                at: Moment.zero + measure.length,
                event: null,
              ), reason: reason);
            } else if (spanner.kind.joinsNotes || spanner.kind is TrillLine) {
              final anchor = anchorAt(spanner, last: true);
              expect(end.event, anchor?.event.id, reason: reason);
              expect(end.at, anchor?.onset, reason: reason);
            } else {
              expect(end, (
                at: score.spannerEnds(spanner).timeEnd,
                event: null,
              ), reason: reason);
            }
          }
        }
      }
      expect(compared, greaterThan(1000));
    });
  });
}
