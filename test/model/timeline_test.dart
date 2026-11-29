import 'dart:math' show Random, log;

import 'package:portee/portee.dart';
import 'package:test/test.dart';

import '../layout/support/bars.dart' show graceOf;
import '../support/build.dart';
import 'support.dart';

/// A blank 4/4 score of [bars] bars with [marks] applied, keyed by 1-based
/// bar number.
Score marked(
  int bars,
  Map<int, MeasureColumn Function(MeasureColumn column)> marks,
) {
  var score = blankScore(bars: bars);
  for (final MapEntry(key: number, value: change) in marks.entries) {
    score = changeBar(score, number - 1, change);
  }
  return score;
}

MeasureColumn Function(MeasureColumn) repeatStart() =>
    (c) => c.copyWith(repeatStart: true);

MeasureColumn Function(MeasureColumn) repeatEnd([int times = 2]) =>
    (c) => c.copyWith(repeatEnd: () => RepeatEnd(times: times));

MeasureColumn Function(MeasureColumn) ending(
  List<int> endings, {
  bool repeat = false,
}) =>
    (c) => c.copyWith(
      volta: () => Volta(endings),
      repeatEnd: repeat ? () => const RepeatEnd() : null,
    );

MeasureColumn Function(MeasureColumn) navigation(
  List<NavigationMark> marks,
) =>
    (c) => c.copyWith(navigation: Seq(marks));

MeasureColumn Function(MeasureColumn) tempos(List<TempoMark> marks) =>
    (c) => c.copyWith(tempos: Seq(marks));

/// A return at the start of the bar: "a tempo", or "Tempo I" when [target]
/// is the first.
MeasureColumn Function(MeasureColumn) returning([
  TempoReturnTarget target = TempoReturnTarget.lastMarked,
]) =>
    (c) => c.copyWith(
      tempoReturns: Seq([TempoReturn(offset: Moment.zero, target: target)]),
    );

Timeline compiled(Score score) => Timeline(score);

/// The play order as 1-based bar numbers, with `#pass` from the second
/// time a bar plays.
List<String> played(Score score) => [
  for (final bar in compiled(score).bars)
    '${score.indexOf(bar.measure) + 1}${bar.pass == 1 ? '' : '#${bar.pass}'}',
];

/// Each played bar's (start, end) in seconds, rounded to milliseconds.
List<(double, double)> timings(Score score) => [
  for (final bar in compiled(score).bars) (ms(bar.start), ms(bar.end)),
];

double ms(double seconds) => (seconds * 1000).roundToDouble() / 1000;

/// The written chord or grace chord [attack] strikes, as the builders number
/// their notes ten times it.
int source(Attack attack) => attack.note.note.value ~/ 10;

/// Each attack as (start, duration, key, source), times in seconds rounded
/// to milliseconds.
List<(double, double, int, int)> notes(Timeline timeline) => [
  for (final attack in timeline.attacks)
    (
      ms(attack.start),
      ms(attack.end - attack.start),
      attack.key,
      source(attack),
    ),
];

List<int> sources(Timeline timeline, double seconds) => [
  for (final ref in timeline.playingAt(seconds)) ref.id.value,
];

ChordEvent quarters(int id, String pitches) => chordOf(id, pitches);

ChordEvent halves(int id, String pitches, {bool tie = false}) =>
    chordOf(id, pitches, value: NoteValue.half, tie: tie);

ChordEvent wholes(int id, String pitches, {bool tie = false}) =>
    chordOf(id, pitches, value: NoteValue.whole, tie: tie);

/// A score of [bars] bars of four C4 quarters on the first staff, with ids
/// 10 × bar + beat, both 1-based.
Score beats(int bars, {List<PartTemplate> parts = const [morinKhuur]}) {
  var score = blankScore(parts: parts, bars: bars);
  for (var i = 0; i < bars; i++) {
    score = fill(score, i, [
      for (var beat = 1; beat <= 4; beat++) quarters(10 * (i + 1) + beat, 'C4'),
    ]);
  }
  return score;
}

/// [score] with a line or hairpin of [kind] on one staff, the first by
/// default.
Score withLine(
  Score score,
  SpannerKind kind,
  ScorePoint first,
  ScorePoint last, {
  int staff = 0,
}) => score.copyWith(
  spanners: Seq([
    ...score.spanners,
    Spanner(
      id: SpannerId(800 + score.spanners.length),
      kind: kind,
      staff: score.staves[staff].id,
      first: first,
      last: last,
    ),
  ]),
);

/// [beats] with bar one at 60 quarters a minute, where a quarter lasts a
/// second.
Score at60(int bars, {List<PartTemplate> parts = const [morinKhuur]}) =>
    changeBar(
      beats(bars, parts: parts),
      0,
      tempos([const TempoMark(offset: Moment.zero, tempo: Tempo(60))]),
    );

/// [score] with a tempo line of [factor] from [from] to [to], each a bar
/// counted from 0 and an offset in it.
Score withTempoLine(
  Score score,
  double factor,
  (int, Moment) from,
  (int, Moment) to, {
  int staff = 0,
}) => withLine(
  score,
  TempoLine(text: factor < 1 ? 'rit.' : 'accel.', factor: factor),
  pointAt(score, from.$1, from.$2),
  pointAt(score, to.$1, to.$2),
  staff: staff,
);

ChordEvent withMarks(ChordEvent chord, Set<Articulation> marks) =>
    chord.copyWith(articulations: marks);

/// A score of one bar per entry of [bars] at 80 quarters a minute, where a
/// 32nd lasts 0.09375 seconds.
Score at80(
  List<List<VoiceItem>> bars, {
  KeySignature key = KeySignature.cMajor,
  Meter meter = Meter.fourFour,
}) {
  var score = blankScore(bars: bars.length, key: key, meter: meter);
  for (final (i, items) in bars.indexed) {
    score = fill(score, i, items);
  }
  return changeBar(
    score,
    0,
    tempos([const TempoMark(offset: Moment.zero, tempo: Tempo(80))]),
  );
}

/// Each attack as (start, key, source), the start rounded to milliseconds.
List<(double, int, int)> attacks(Timeline timeline) => [
  for (final attack in timeline.attacks)
    (ms(attack.start), attack.key, source(attack)),
];

GraceChord grace(
  int id,
  String pitch, {
  GraceKind kind = GraceKind.acciaccatura,
  NoteValue value = NoteValue.eighth,
  bool tie = false,
}) => GraceChord(
  id: EventId(id),
  kind: kind,
  value: value,
  notes: Seq([
    PitchedNote(id: NoteId(id * 10), pitch: Pitch.parse(pitch), tie: tie),
  ]),
);

/// Where [timeline] is at [seconds], as the 1-based bar number, the pass and
/// the whole notes into the bar, rounded to a billionth. Null when nothing
/// plays then.
(int, int, double)? reached(
  Score score,
  Timeline timeline,
  double seconds,
) {
  final point = timeline.pointAt(seconds);
  return point == null
      ? null
      : (
          score.indexOf(point.bar.measure) + 1,
          point.bar.pass,
          (point.offset * 1e9).roundToDouble() / 1e9,
        );
}

/// [at60] with a rit. over bar one that halves the tempo by the barline.
Score slowing(int bars) =>
    withTempoLine(at60(bars), 0.5, (0, Moment.zero), (0, at(3, 4)));

/// Seconds from the start of bar one of [slowing] to [wholes] whole notes
/// into it. The pace falls in a straight line from a quarter to an eighth of
/// a whole note a second, and the time is the integral of one over the pace.
double slowingSeconds(double wholes) => -8 * log(1 - wholes / 2);

/// Four bars of quarters played twice. Bar 1 has a tempo mark halfway, bar 2
/// a fermata, and a rit. runs over bars 3 and 4 with a fermata under it.
Score twiceThroughEverything() {
  var score = changeBar(
    beats(4),
    0,
    tempos([
      const TempoMark(offset: Moment.zero, tempo: Tempo(60)),
      TempoMark(offset: at(1, 2), tempo: const Tempo(90)),
    ]),
  );
  for (final (bar, held) in [(1, 22), (3, 43)]) {
    score = fill(score, bar, [
      for (var id = 10 * (bar + 1) + 1; id <= 10 * (bar + 1) + 4; id++)
        id == held
            ? withMarks(quarters(id, 'C4'), {Articulation.fermata})
            : quarters(id, 'C4'),
    ]);
  }
  score = withTempoLine(score, 0.5, (2, Moment.zero), (3, at(3, 4)));
  return changeBar(score, 3, repeatEnd());
}

/// The ids of the notes and grace notes written in bar [measure] of [score].
Iterable<int> writtenIn(Score score, MeasureId measure) sync* {
  final column = score.column(measure);
  for (final staff in column.staves) {
    for (final voice in staff.voices) {
      for (final item in voice.items) {
        if (item case ChordEvent(:final notes, :final graces)) {
          yield* [for (final note in notes) note.id.value];
          for (final grace in graces) {
            yield* [for (final note in grace.notes) note.id.value];
          }
        }
      }
    }
  }
}

/// Three bars of a piano, the second repeated, whose two voices of each staff
/// hold quarters and halves of very few pitches, many tied and many led by
/// grace notes.
Score tiedAtRandom(Random random) {
  var score = blankScore(parts: const [piano], bars: 3);
  var id = 0;
  bool chance(int percent) => random.nextInt(100) < percent;
  String pitch() => const ['B#3', 'C4', 'D4'][random.nextInt(3)];
  GraceChord grace() => graceOf(++id, pitch(), tie: chance(60));
  Content event(NoteValue value) => chance(15)
      ? rest(++id, value)
      : chordOf(
          ++id,
          pitch(),
          value: value,
          tie: chance(60),
          graces: [
            if (chance(30)) grace(),
            if (chance(10)) grace(),
          ],
        );
  List<VoiceItem> voice() => [
    for (var left = 4; left > 0;)
      if (left > 1 && chance(40))
        event((left -= 2, NoteValue.half).$2)
      else
        event((left -= 1, NoteValue.quarter).$2),
  ];
  for (var bar = 0; bar < 3; bar++) {
    for (var staff = 0; staff < 2; staff++) {
      for (final slot in [VoiceSlot.one, VoiceSlot.two]) {
        score = fill(score, bar, voice(), staff: staff, slot: slot);
      }
    }
  }
  return changeBar(score, 1, repeatEnd());
}

void main() {
  group('play order', () {
    test('plays the bars once in notated order', () {
      expect(played(blankScore(bars: 3)), ['1', '2', '3']);
    });

    test('repeats back to the start repeat, or the start of the score', () {
      expect(
        played(marked(4, {2: repeatStart(), 3: repeatEnd()})),
        ['1', '2', '3', '2#2', '3#2', '4'],
      );
      expect(
        played(marked(3, {2: repeatEnd(3)})),
        ['1', '2', '1#2', '2#2', '1#3', '2#3', '3'],
      );
    });

    test('each point names the bar that plays next, and the last bar none', () {
      final score = marked(4, {2: repeatStart(), 3: repeatEnd()});
      final timeline = compiled(score);
      String? name(PlayedBar? bar) => bar == null
          ? null
          : '${score.indexOf(bar.measure) + 1}'
                '${bar.pass == 1 ? '' : '#${bar.pass}'}';

      expect(
        [
          for (final bar in timeline.bars)
            name(timeline.pointAt(bar.start)!.next),
        ],
        ['2', '3', '2#2', '3#2', '4', null],
      );
    });

    test('a later repeat without a start returns after the one before', () {
      expect(
        played(marked(4, {1: repeatEnd(), 3: repeatEnd()})),
        ['1', '1#2', '2', '3', '2#2', '3#2', '4'],
      );
    });

    test('plays each ending on its passes', () {
      expect(
        played(
          marked(4, {
            2: ending([1], repeat: true),
            3: ending([2]),
          }),
        ),
        ['1', '2', '1#2', '3', '4'],
      );
      expect(
        played(
          marked(4, {
            2: (c) => ending([1, 2])(c).copyWith(
              repeatEnd: () => const RepeatEnd(times: 3),
            ),
            3: ending([3]),
          }),
        ),
        ['1', '2', '1#2', '2#2', '1#3', '3', '4'],
      );
    });

    test('starts a new section after the last ending', () {
      expect(
        played(
          marked(5, {
            2: ending([1], repeat: true),
            3: ending([2]),
            5: repeatEnd(),
          }),
        ),
        ['1', '2', '1#2', '3', '4', '5', '4#2', '5#2'],
      );
    });

    test('an end repeat after the endings returns to the section start', () {
      expect(
        played(
          marked(4, {
            2: ending([1]),
            3: ending([2]),
            4: repeatEnd(),
          }),
        ),
        ['1', '2', '4', '1#2', '3', '4#2'],
      );
    });

    test('D.C. al Fine stops at the Fine after the jump', () {
      expect(
        played(
          marked(4, {
            2: navigation([const Fine()]),
            4: navigation([
              const Jump(JumpTarget.start, then: JumpThen.toFine),
            ]),
          }),
        ),
        ['1', '2', '3', '4', '1#2', '2#2'],
      );
    });

    test('D.S. al Coda leaves for the coda after the jump', () {
      expect(
        played(
          marked(6, {
            2: navigation([const Segno()]),
            3: navigation([const ToCoda()]),
            5: navigation([
              const Jump(JumpTarget.segno, then: JumpThen.toCoda),
            ]),
            6: navigation([const Coda()]),
          }),
        ),
        ['1', '2', '3', '4', '5', '2#2', '3#2', '6'],
      );
    });

    test('a jump plays to the end unless it asks for the Fine or coda', () {
      expect(
        played(
          marked(5, {
            2: navigation([const Fine()]),
            3: navigation([const ToCoda()]),
            4: navigation([const Jump(JumpTarget.start)]),
            5: navigation([const Coda()]),
          }),
        ),
        ['1', '2', '3', '4', '1#2', '2#2', '3#2', '4#2', '5'],
      );
    });

    test('a jump is taken after the repeats of its bar, and only once', () {
      expect(
        played(
          marked(2, {
            2: (c) => repeatEnd()(c).copyWith(
              navigation: Seq(const [Jump(JumpTarget.start)]),
            ),
          }),
        ),
        ['1', '2', '1#2', '2#2', '1#3', '2#3'],
      );
    });

    test('after a jump, repeats are not taken and the last ending plays', () {
      expect(
        played(
          marked(4, {
            2: ending([1], repeat: true),
            3: ending([2]),
            4: navigation([const Jump(JumpTarget.start)]),
          }),
        ),
        ['1', '2', '1#2', '3', '4', '1#3', '3#2', '4#2'],
      );
    });

    test('a D.S. without a segno goes to the start', () {
      expect(
        played(
          marked(2, {
            2: navigation([const Jump(JumpTarget.segno)]),
          }),
        ),
        ['1', '2', '1#2', '2#2'],
      );
    });

    test('a to-coda without a coda plays on', () {
      expect(
        played(
          marked(3, {
            1: navigation([const ToCoda()]),
            2: navigation([
              const Jump(JumpTarget.start, then: JumpThen.toCoda),
            ]),
          }),
        ),
        ['1', '2', '1#2', '2#2', '3'],
      );
    });

    test('a coda before its to-coda is left only once', () {
      expect(
        played(
          marked(3, {
            1: navigation([const Coda()]),
            2: navigation([const ToCoda()]),
            3: navigation([
              const Jump(JumpTarget.start, then: JumpThen.toCoda),
            ]),
          }),
        ),
        ['1', '2', '3', '1#2', '2#2', '1#3', '2#3', '3#2'],
      );
    });

    test('a first ending reaches to the end repeat it stops short of', () {
      expect(
        played(
          marked(5, {
            1: repeatStart(),
            2: ending([1]),
            3: repeatEnd(),
            4: ending([2]),
          }),
        ),
        ['1', '2', '3', '1#2', '4', '5'],
      );
    });

    test('an ending after a repeat played three times plays the third', () {
      expect(
        played(
          marked(3, {
            1: repeatEnd(3),
            2: ending([3]),
          }),
        ),
        ['1', '1#2', '1#3', '2', '3'],
      );
    });

    test('takes a repeat for every pass its ending lists', () {
      expect(
        played(
          marked(4, {
            1: repeatStart(),
            2: ending([1, 2, 3], repeat: true),
            3: ending([4]),
          }),
        ),
        ['1', '2', '1#2', '2#2', '1#3', '2#3', '1#4', '3', '4'],
      );
    });

    test('plays three endings that close with a repeat each', () {
      expect(
        played(
          marked(5, {
            2: ending([1], repeat: true),
            3: ending([2], repeat: true),
            4: ending([3]),
          }),
        ),
        ['1', '2', '1#2', '3', '1#3', '4', '5'],
      );
    });

    test('plays endings with no repeat to go with them as written', () {
      expect(
        played(
          marked(3, {
            2: ending([1]),
            3: ending([2]),
          }),
        ),
        ['1', '2', '3'],
      );
      expect(
        played(
          marked(4, {
            1: repeatEnd(),
            3: ending([2]),
          }),
        ),
        ['1', '1#2', '2', '3', '4'],
      );
    });

    test('an ending numbered 1 after another opens endings of its own', () {
      expect(
        played(
          marked(6, {
            2: ending([1], repeat: true),
            3: ending([2]),
            4: ending([1], repeat: true),
            5: ending([2]),
          }),
        ),
        ['1', '2', '1#2', '3', '4', '5', '6'],
      );
    });

    test('a jump back over endings with no repeat plays the last', () {
      expect(
        played(
          marked(4, {
            2: ending([1]),
            3: ending([2]),
            4: navigation([const Jump(JumpTarget.start)]),
          }),
        ),
        ['1', '2', '4', '1#2', '3', '4#2'],
      );
    });

    test('plays a first ending drawn as two brackets on the first pass '
        'alone', () {
      expect(
        played(
          marked(4, {
            1: repeatStart(),
            2: (c) => c.copyWith(volta: () => const Volta([1], open: true)),
            3: ending([1], repeat: true),
            4: ending([2]),
          }),
        ),
        ['1', '2', '3', '1#2', '4'],
      );
    });

    test('skips a first ending that a later repeat goes back over', () {
      expect(
        played(
          marked(5, {
            2: ending([1]),
            4: ending([1], repeat: true),
            5: ending([2]),
          }),
        ),
        ['1', '2', '3', '4', '1#2', '3#2', '5'],
      );
    });

    test("keeps a section's second ending out of the next section", () {
      expect(
        played(
          marked(5, {
            1: repeatEnd(),
            2: ending([2]),
            4: repeatEnd(3),
            5: ending([3]),
          }),
        ),
        ['1', '1#2', '2', '3', '4', '3#2', '4#2', '3#3', '4#3', '5'],
      );
    });

    test('leaves a second ending after a repeat played three times to the '
        'repeat that follows', () {
      expect(
        played(
          marked(3, {
            1: repeatEnd(3),
            2: ending([2]),
            3: repeatEnd(),
          }),
        ),
        ['1', '1#2', '1#3', '3', '2', '3#2'],
      );
    });

    test('plays endings as written up to a jump under the second', () {
      expect(
        played(
          marked(3, {
            2: ending([1]),
            3: (c) => ending([2])(c).copyWith(
              navigation: Seq(const [Jump(JumpTarget.start)]),
            ),
          }),
        ),
        ['1', '2', '3', '1#2', '3#2'],
      );
    });

    test('after a jump, plays a last ending drawn as two brackets whole', () {
      expect(
        played(
          marked(4, {
            2: ending([1], repeat: true),
            3: (c) => c.copyWith(volta: () => const Volta([2], open: true)),
            4: (c) => ending([2])(c).copyWith(
              navigation: Seq(const [Jump(JumpTarget.start)]),
            ),
          }),
        ),
        ['1', '2', '1#2', '3', '4', '1#3', '3#2', '4#2'],
      );
    });

    test('stops a runaway repeat at 64 times the bar count', () {
      expect(
        compiled(marked(1, {1: repeatEnd(1000)})).bars,
        hasLength(64),
      );
    });
  });

  group('measure repeats', () {
    /// [score] with each bar of [signs], counted from 0, under a sign
    /// repeating that many bars.
    Score repeating(Score score, Map<int, int> signs) => changed(score, [
      for (final sign in signs.entries)
        SetMeasureRepeat(score.measures[sign.key].id, bars: sign.value),
    ]);

    List<int> heard(Score score) => [
      for (final note in notes(compiled(score))) note.$4,
    ];

    test('a sign built outside edits that does not stand plays its rest', () {
      final score = blankScore();
      final first = score.measures[0];
      final built = score.copyWith(
        measures: score.measures.replaceAt(
          0,
          first.withStaff(
            first.staves.first.copyWith(
              measureRepeat: () => MeasureRepeat.oneBar,
            ),
          ),
        ),
      );

      expect(heard(built), isEmpty);
    });

    test('a one-bar repeat plays the bar before it', () {
      expect(heard(repeating(beats(3), {1: 1})), [
        11,
        12,
        13,
        14,
        11,
        12,
        13,
        14,
        31,
        32,
        33,
        34,
      ]);
    });

    test('a two-bar repeat plays the two bars before it', () {
      expect(heard(repeating(beats(5), {2: 2})), [
        11,
        12,
        13,
        14,
        21,
        22,
        23,
        24,
        11,
        12,
        13,
        14,
        21,
        22,
        23,
        24,
        51,
        52,
        53,
        54,
      ]);
    });

    test('a repeat of a repeated bar plays the bar written', () {
      expect(heard(repeating(beats(3), {1: 1, 2: 1})), [
        for (var bar = 0; bar < 3; bar++) ...[11, 12, 13, 14],
      ]);
    });

    test('plays on every pass of a repeat and under an ending', () {
      final score = changeBar(
        changeBar(
          repeating(beats(4), {2: 1, 3: 1}),
          2,
          ending([1], repeat: true),
        ),
        3,
        ending([2]),
      );

      expect(played(score), ['1', '2', '3', '1#2', '2#2', '4']);
      expect(heard(score), [
        for (final bar in [1, 2, 2, 1, 2, 2])
          for (var beat = 1; beat <= 4; beat++) 10 * bar + beat,
      ]);
    });

    test('marks its own rest as playing while it plays', () {
      final score = repeating(beats(2), {1: 1});
      final timeline = compiled(score);
      final rest = score.measures[1].staves.first.voices.first.items.single;

      expect(
        sources(timeline, timeline.bars[1].start + 0.01),
        [(rest as MeasureRest).id.value],
      );
    });
  });

  group('notes', () {
    test('plays each head at its time, for its written length', () {
      final score = barsHolding([
        [
          quarters(1, 'C4 E4'),
          rest(2, NoteValue.quarter),
          halves(3, 'G4'),
        ],
      ]);
      final timeline = compiled(score);

      expect(notes(timeline), [
        (0.0, 0.6, 60, 1),
        (0.0, 0.6, 64, 1),
        (1.2, 1.2, 67, 3),
      ]);
    });

    test('times tuplets, every voice and every staff', () {
      var score = blankScore(parts: const [piano], bars: 1);
      score = fill(score, 0, [
        tripletOfEighths(1, [
          chordOf(2, 'C4', value: NoteValue.eighth),
          chordOf(3, 'D4', value: NoteValue.eighth),
          chordOf(4, 'E4', value: NoteValue.eighth),
        ]),
        rest(5, NoteValue.quarter),
        rest(6, NoteValue.half),
      ]);
      score = fill(score, 0, [
        Gap(len(1, 2)),
        halves(7, 'A3'),
      ], slot: VoiceSlot.two);
      score = fill(score, 0, [wholes(8, 'C3')], staff: 1);

      expect(notes(compiled(score)), [
        (0.0, 0.2, 60, 2),
        (0.0, 2.4, 48, 8),
        (0.2, 0.2, 62, 3),
        (0.4, 0.2, 64, 4),
        (1.2, 1.2, 57, 7),
      ]);
    });

    test('merges a tie chain into one note from its first event', () {
      final score = barsHolding([
        [
          chordOf(1, 'C4 E4', tie: true),
          quarters(2, 'C4'),
          halves(3, 'G4', tie: true),
        ],
        [wholes(4, 'G4')],
      ]);

      expect(notes(compiled(score)), [
        (0.0, 1.2, 60, 1),
        (0.0, 0.6, 64, 1),
        (1.2, 3.6, 67, 3),
      ]);
    });

    test('a tie lands on its tone in another voice of its staff before one of '
        'another staff', () {
      var score = blankScore(parts: const [piano], bars: 1);
      score = fill(score, 0, [
        chordOf(1, 'C4', tie: true),
        rest(2, NoteValue.quarter),
        rest(3, NoteValue.half),
      ]);
      score = fill(score, 0, [
        Gap(len(1, 4)),
        quarters(4, 'C4'),
        Gap(len(1, 2)),
      ], slot: VoiceSlot.two);
      score = fill(score, 0, [
        rest(5, NoteValue.quarter),
        quarters(6, 'C4'),
        rest(7, NoteValue.half),
      ], staff: 1);

      expect([for (final n in notes(compiled(score))) n.$4], [1, 6]);
    });

    test('a tie with no head of its pitch to come lets go', () {
      final score = barsHolding([
        [
          chordOf(1, 'E4', tie: true),
          rest(2, NoteValue.quarter),
          chordOf(3, 'C4', tie: true),
          quarters(4, 'F4'),
        ],
      ]);

      expect(notes(compiled(score)), [
        (0.0, 0.6, 64, 1),
        (1.2, 0.6, 60, 3),
        (1.8, 0.6, 65, 4),
      ]);
    });

    test('a tie held over other notes is one attack through them', () {
      final score = barsHolding([
        [
          rest(1, NoteValue.half),
          chordOf(2, 'E4', tie: true),
          chordOf(3, 'G4', tie: true),
        ],
        [wholes(4, 'E4 G4')],
      ]);

      expect(notes(compiled(score)), [(1.2, 3.6, 64, 2), (1.8, 3.0, 67, 3)]);
    });

    test('a grace note tied into its principal is struck once, through it', () {
      final score = barsHolding([
        [
          chordOf(
            1,
            'C4',
            value: NoteValue.whole,
            graces: [graceOf(90, 'C4', tie: true)],
          ),
        ],
      ]);

      final attack = compiled(score).attacks.single;

      expect(attack.note.note, const NoteId(900));
      expect(attack.tied.single.note, const NoteId(10));
      expect(attack.duration, Fraction(4));
    });

    test(
      'a grace note tied into a note of another voice that already sounds is '
      'held by it, and so is what that note ties on to',
      () {
        var score = barsHolding([
          [
            rest(1, NoteValue.half),
            chordOf(
              2,
              'F4',
              value: NoteValue.half,
              graces: [graceOf(90, 'B4'), graceOf(91, 'D4', tie: true)],
            ),
          ],
          [rest(3, NoteValue.whole)],
        ]);
        score = fill(score, 0, [
          Gap(len(1, 2)),
          halves(4, 'D4', tie: true),
        ], slot: VoiceSlot.two);
        score = fill(score, 1, [wholes(5, 'D4')], slot: VoiceSlot.two);

        final attack = compiled(score).attacks.singleWhere((a) => a.key == 62);

        expect((attack.onset, attack.duration), (Fraction(2), Fraction(6)));
        expect([for (final ref in attack.tied) ref.note.value], [910, 50]);
      },
    );

    test('every written note is struck or held, over random bars of ties and '
        'grace notes in two voices of two staves', () {
      for (var seed = 0; seed < 400; seed++) {
        final score = tiedAtRandom(Random(seed));
        final timeline = Timeline(score);

        expect(
          [
            for (final attack in timeline.attacks) ...[
              attack.note.note.value,
              for (final ref in attack.tied) ref.note.value,
            ],
          ]..sort(),
          [
            for (final bar in timeline.bars) ...writtenIn(score, bar.measure),
          ]..sort(),
          reason: 'seed $seed',
        );
      }
    });

    test('across a jump, a tie held over other notes does not hold into what '
        'opens the bar jumped to', () {
      final score = changeBar(
        changeBar(
          barsHolding([
            [wholes(1, 'C4')],
            [
              chordOf(2, 'C4', tie: true),
              quarters(3, 'D4'),
              quarters(4, 'E4'),
              quarters(5, 'F4'),
            ],
            [wholes(6, 'C4')],
          ]),
          0,
          repeatStart(),
        ),
        1,
        repeatEnd(),
      );

      expect(
        [
          for (final a in compiled(score).attacks)
            if (a.key == 60) (a.onset, a.duration, source(a)),
        ],
        [
          (Fraction(0), Fraction(4), 1),
          (Fraction(4), Fraction(1), 2),
          (Fraction(8), Fraction(4), 1),
          (Fraction(12), Fraction(8), 2),
        ],
      );
    });

    test('a tie held over other notes does not hold into the notes a '
        'measure-repeat sign plays again', () {
      final score = changeBar(
        fill(blankScore(), 0, [
          chordOf(1, 'C4', tie: true),
          quarters(2, 'D4'),
          quarters(3, 'E4'),
          quarters(4, 'F4'),
        ]),
        1,
        (c) => c.withStaff(
          c.staves.first.copyWith(measureRepeat: () => MeasureRepeat.oneBar),
        ),
      );

      expect(
        [
          for (final a in compiled(score).attacks)
            if (a.key == 60) (a.onset, a.duration),
        ],
        [(Fraction(0), Fraction(1)), (Fraction(4), Fraction(1))],
      );
    });

    test('a tie into a grace note that ties on holds through it and its '
        'principal', () {
      final score = barsHolding([
        [
          halves(1, 'C4', tie: true),
          chordOf(
            2,
            'C4',
            value: NoteValue.half,
            graces: [graceOf(90, 'C4', tie: true)],
          ),
        ],
      ]);

      final attack = compiled(score).attacks.single;

      expect([for (final ref in attack.tied) ref.note.value], [900, 20]);
      expect(attack.duration, Fraction(4));
    });

    test('a tie into a note that grace notes lead to holds through it', () {
      final score = barsHolding([
        [
          halves(1, 'C4', tie: true),
          chordOf(
            2,
            'C4',
            value: NoteValue.half,
            graces: [graceOf(90, 'D4')],
          ),
        ],
      ]);

      expect(
        [for (final a in compiled(score).attacks) (a.key, a.duration)],
        [(60, Fraction(4)), (62, Fraction(1, 16))],
      );
    });

    test('a tie with no head of its pitch on its staff holds into another '
        'staff of its part, whichever staff is first', () {
      var score = blankScore(parts: const [piano], bars: 1);
      score = fill(score, 0, [
        rest(1, NoteValue.half),
        halves(2, 'C4'),
      ]);
      score = fill(score, 0, [
        halves(3, 'C4', tie: true),
        rest(4, NoteValue.half),
      ], staff: 1);

      final attack = compiled(score).attacks.single;

      expect(attack.note.note, const NoteId(30));
      expect(attack.tied.single.note, const NoteId(20));
      expect(attack.duration, Fraction(4));
    });

    test(
      'across a jump, a tie lands only on what opens the bar played next',
      () {
        final score = changeBar(
          barsHolding([
            [
              rest(1, NoteValue.half),
              quarters(2, 'C4'),
              rest(3, NoteValue.quarter),
            ],
            [
              rest(4, NoteValue.half),
              rest(5, NoteValue.quarter),
              chordOf(6, 'C4', tie: true),
            ],
            [
              rest(7, NoteValue.quarter),
              quarters(8, 'C4'),
              rest(9, NoteValue.half),
            ],
          ]),
          1,
          repeatEnd(),
        );

        expect(
          [
            for (final a in compiled(score).attacks)
              (a.onset, a.duration, source(a)),
          ],
          [
            (Fraction(2), Fraction(1), 2),
            (Fraction(7), Fraction(1), 6),
            (Fraction(10), Fraction(1), 2),
            (Fraction(15), Fraction(3), 6),
          ],
        );
      },
    );

    test('a tie across a barline lands on the bar played next', () {
      final score = changeBar(
        changeBar(
          barsHolding([
            [wholes(1, 'E4')],
            [wholes(2, 'C4', tie: true)],
            [wholes(3, 'C4')],
          ]),
          1,
          ending([1], repeat: true),
        ),
        2,
        ending([2]),
      );

      expect(notes(compiled(score)), [
        (0.0, 2.4, 64, 1),
        (2.4, 2.4, 60, 2),
        (4.8, 2.4, 64, 1),
        (7.2, 2.4, 60, 3),
      ]);
    });

    test('gives quarter tones their cents', () {
      final score = barsHolding([
        [
          quarters(1, 'C+4 Ed4'),
          rest(2, NoteValue.quarter),
          rest(3, NoteValue.half),
        ],
      ]);

      expect(
        [
          for (final note in compiled(score).attacks) (note.key, note.cents),
        ],
        [(60, 50), (63, 50)],
      );
    });

    test('plays a drum note as the kit sound it names', () {
      final score = fill(blankScore(parts: const [drums], bars: 1), 0, [
        hit(1, [snare]),
        hit(2, [sideStick]),
        hit(3, [bassDrum, snare]),
        hit(4, [bassDrum]),
      ]);
      final timeline = compiled(score);

      expect(notes(timeline), [
        (0.0, 0.6, 38, 1),
        (0.6, 0.6, 37, 2),
        (1.2, 0.6, 36, 3),
        (1.2, 0.6, 38, 3),
        (1.8, 0.6, 36, 4),
      ]);
      expect(
        {for (final note in timeline.attacks) note.cents},
        {0},
      );
    });

    test('notes that start together keep score order', () {
      var score = blankScore(parts: List.filled(17, morinKhuur), bars: 1);
      for (var staff = 0; staff < 17; staff++) {
        score = fill(score, 0, [wholes(staff + 1, 'C4 E4 G4')], staff: staff);
      }

      expect(
        [for (final n in notes(compiled(score))) (n.$4, n.$3)],
        [
          for (var id = 1; id <= 17; id++) ...[(id, 60), (id, 64), (id, 67)],
        ],
      );
    });

    test('plays hidden parts', () {
      var score = blankScore(
        parts: const [morinKhuur, clarinet, piano],
        bars: 1,
      );
      score = fill(score, 0, [wholes(1, 'C4')]);
      score = fill(score, 0, [wholes(2, 'D4')], staff: 1);
      score = fill(score, 0, [wholes(3, 'E4')], staff: 2);
      score = hidePart(score, 1);

      expect(
        notes(compiled(score)),
        [(0.0, 2.4, 60, 1), (0.0, 2.4, 62, 2), (0.0, 2.4, 64, 3)],
      );
    });

    test('says which event plays in each voice, a rest too', () {
      var score = blankScore(parts: const [morinKhuur, clarinet]);
      score = fill(score, 0, [
        halves(1, 'C4 E4', tie: true),
        halves(2, 'C4'),
      ]);
      score = fill(score, 0, [
        Gap(len(1, 2)),
        rest(3, NoteValue.quarter),
        quarters(4, 'A3'),
      ], slot: VoiceSlot.two);
      score = fill(score, 0, [wholes(5, 'D4')], staff: 1);
      score = fill(score, 1, [wholes(6, 'E4')]);
      final timeline = compiled(score);

      expect(sources(timeline, 0.3), [1, 5]);
      expect(sources(timeline, 1.5), [2, 3, 5]);
      expect(sources(timeline, 2.1), [2, 4, 5]);
      expect(sources(timeline, 2.4), [6, 10]);
      expect(sources(timeline, 4.8), isEmpty);
    });

    test('says which event plays on a hidden staff too', () {
      var score = blankScore(parts: const [clarinet, piano], bars: 1);
      score = fill(score, 0, [wholes(1, 'C4')]);
      score = fill(score, 0, [wholes(2, 'D4')], staff: 1);
      score = hidePart(score, 1);

      // 9 is the bar rest of the piano's lower staff.
      expect(sources(compiled(score), 1), [1, 2, 9]);
      expect(
        score.measures[0].staves[2].voices.first.items.single,
        isA<MeasureRest>(),
      );
    });
  });

  group('attacks', () {
    test('names the note struck, its bar and pass, and its onset in '
        'quarters', () {
      final score = changeBar(
        barsHolding([
          [quarters(1, 'C4 E4'), rest(2, NoteValue.quarter), halves(3, 'G4')],
        ]),
        0,
        repeatEnd(),
      );
      final staff = score.staves.first.id;
      final timeline = compiled(score);

      expect(
        [
          for (final attack in timeline.attacks)
            (
              attack.note,
              attack.onset,
              attack.duration,
              attack.bar.index,
              attack.bar.pass,
            ),
        ],
        [
          for (final (pass, bar) in [(1, 0), (2, 1)])
            for (final (event, note, onset, duration) in [
              (1, 10, 0, 1),
              (1, 11, 0, 1),
              (3, 30, 2, 2),
            ])
              (
                NoteRef(
                  EventRef(
                    measure: score.measures.first.id,
                    staff: staff,
                    id: EventId(event),
                  ),
                  NoteId(note),
                ),
                Fraction(4 * bar + onset),
                Fraction(duration),
                bar,
                pass,
              ),
        ],
      );
      expect(timeline.bars.map((bar) => (bar.onset, bar.length)), [
        (Fraction(0), Fraction(4)),
        (Fraction(4), Fraction(4)),
      ]);
    });

    test('keeps onsets exact through tuplets', () {
      final score = barsHolding([
        [
          tripletOfEighths(1, [
            chordOf(2, 'C4', value: NoteValue.eighth),
            chordOf(3, 'D4', value: NoteValue.eighth),
            chordOf(4, 'E4', value: NoteValue.eighth),
          ]),
          rest(5, NoteValue.quarter),
          rest(6, NoteValue.half),
        ],
      ]);

      expect(compiled(score).attacks.map((attack) => attack.onset), [
        Fraction(0),
        Fraction(1, 3),
        Fraction(2, 3),
      ]);
    });

    test('of a tie chain is one, which names the notes it holds on', () {
      final score = barsHolding([
        [wholes(1, 'C4', tie: true)],
        [halves(2, 'C4', tie: true), halves(3, 'C4')],
      ]);

      final attack = compiled(score).attacks.single;

      expect(attack.note.note, const NoteId(10));
      expect(attack.tied.map((ref) => ref.note), const [
        NoteId(20),
        NoteId(30),
      ]);
      expect(attack.duration, Fraction(8));
    });

    test('strikes each written note once under an ornament, a tremolo or a '
        'glissando', () {
      final score = barsHolding([
        [
          quarters(1, 'C4').copyWith(ornament: () => Ornament.trill),
          quarters(2, 'D4').copyWith(tremolo: 3),
          quarters(3, 'E4'),
          quarters(4, 'C5'),
        ],
      ]);
      final glided = withLine(
        score,
        const Glissando(),
        pointAt(score, 0, at(2, 4)),
        pointAt(score, 0, at(3, 4)),
      );

      expect(compiled(glided).attacks.map(source), [1, 2, 3, 4]);
    });

    test('of a grace note names it through its principal', () {
      final score = barsHolding([
        [
          chordOf(1, 'C4', graces: [grace(5, 'D4')]),
          rest(2, NoteValue.quarter),
          rest(3, NoteValue.half),
        ],
      ]);

      expect(
        compiled(score).attacks.map((a) => (a.note.event.id, a.note.note)),
        const [
          (EventId(1), NoteId(50)),
          (EventId(1), NoteId(10)),
        ],
      );
    });
  });

  group('graces', () {
    test('an acciaccatura takes a 64th from the start of its chord', () {
      final score = at80([
        [
          withMarks(chordOf(1, 'C4', graces: [grace(5, 'D4')]), {
            Articulation.accent,
          }),
          chordOf(2, 'E4', graces: [grace(6, 'F4'), grace(7, 'G4')]),
          halves(3, 'C5'),
        ],
      ]);
      final timeline = compiled(score);

      expect(notes(timeline), [
        (0.0, 0.047, 62, 5),
        (0.047, 0.703, 60, 1),
        (0.75, 0.047, 65, 6),
        (0.797, 0.047, 67, 7),
        (0.844, 0.656, 64, 2),
        (1.5, 1.5, 72, 3),
      ]);
      expect(sources(timeline, 0.05), [1]);
    });

    test('acciaccaturas keep a 64th at a slow tempo, and take at most half '
        'their chord', () {
      final score = changeBar(
        at80([
          [
            chordOf(
              1,
              'C5',
              value: NoteValue.sixteenth,
              graces: [grace(5, 'Ab5')],
            ),
            chordOf(
              2,
              'D5',
              value: NoteValue.sixteenth,
              graces: [grace(9, 'F5'), grace(10, 'G5'), grace(11, 'A5')],
            ),
            chordOf(
              3,
              'E5',
              value: NoteValue.eighth,
              graces: [grace(6, 'F5'), grace(7, 'G5')],
            ),
            chordOf(4, 'C5'),
            halves(8, 'C5'),
          ],
        ]),
        0,
        tempos([const TempoMark(offset: Moment.zero, tempo: Tempo(40))]),
      );

      expect(attacks(compiled(score)), [
        (0.0, 80, 5),
        (0.094, 72, 1),
        (0.375, 77, 9),
        (0.438, 79, 10),
        (0.5, 81, 11),
        (0.563, 74, 2),
        (0.75, 77, 6),
        (0.844, 79, 7),
        (0.938, 76, 3),
        (1.5, 72, 4),
        (3.0, 72, 8),
      ]);
    });

    test('a lone appoggiatura takes its written value, up to half its '
        'chord, and with any other grace they are all quick', () {
      final score = at80([
        [
          halves(1, 'C5').copyWith(
            graces: Seq([
              grace(
                5,
                'D5',
                kind: GraceKind.appoggiatura,
                value: NoteValue.half,
              ),
            ]),
          ),
          chordOf(
            2,
            'E5',
            graces: [
              grace(
                6,
                'F5',
                kind: GraceKind.appoggiatura,
                value: NoteValue.sixteenth,
              ),
            ],
          ),
          chordOf(
            3,
            'G4',
            graces: [
              grace(7, 'A4', kind: GraceKind.appoggiatura),
              grace(8, 'B4'),
            ],
          ),
        ],
      ]);

      expect(attacks(compiled(score)), [
        (0.0, 74, 5),
        (0.75, 72, 1),
        (1.5, 77, 6),
        (1.688, 76, 2),
        (2.25, 69, 7),
        (2.297, 71, 8),
        (2.344, 67, 3),
      ]);
    });

    test('in a compound meter a lone appoggiatura may take two thirds of a '
        'principal longer than an eighth', () {
      final score = at80(meter: Meter.simple(6, 8), [
        [
          chordOf(
            1,
            'C5',
            value: const NoteValue(DurationBase.quarter, dots: 1),
            graces: [
              grace(
                5,
                'D5',
                kind: GraceKind.appoggiatura,
                value: const NoteValue(DurationBase.quarter, dots: 1),
              ),
            ],
          ),
          chordOf(
            2,
            'G4',
            value: NoteValue.eighth,
            graces: [grace(6, 'A4', kind: GraceKind.appoggiatura)],
          ),
          rest(3, NoteValue.quarter),
        ],
      ]);

      expect(attacks(compiled(score)), [
        (0.0, 74, 5),
        (0.75, 72, 1),
        (1.125, 69, 6),
        (1.313, 67, 2),
      ]);
    });
  });

  group('timing', () {
    test('times bars at 100 quarters a minute before any tempo mark', () {
      final timeline = compiled(blankScore());

      expect(timings(blankScore()), [(0.0, 2.4), (2.4, 4.8)]);
      expect(timeline.totalSeconds, closeTo(4.8, 1e-9));
    });

    test('changes tempo at each mark, mid-bar included', () {
      final score = marked(4, {
        1: tempos([
          const TempoMark(
            offset: Moment.zero,
            tempo: Tempo(60, beat: NoteValue.half),
          ),
          TempoMark(offset: at(1, 2), tempo: const Tempo(150)),
        ]),
        2: tempos([TempoMark(offset: at(1, 2), tempo: const Tempo(75))]),
      });

      expect(timings(score), [
        (0.0, 1.8),
        (1.8, 4.2),
        (4.2, 7.4),
        (7.4, 10.6),
      ]);
      expect(
        compiled(score).secondsAt(pointAt(score, 1, at(1, 4))),
        closeTo(2.2, 1e-9),
      );
    });

    test('times a pickup by its length', () {
      final blank = blankScore();
      final score = SetBarLength(
        blank.measures.first.id,
        len(1, 4),
      ).apply(blank);

      expect(timings(score), [(0.0, 0.6), (0.6, 3.0)]);
    });

    test('takes the tempo written before a bar, not the one played before', () {
      final score = marked(2, {
        2: (c) => c.copyWith(
          tempos: Seq(const [
            TempoMark(offset: Moment.zero, tempo: Tempo(200)),
          ]),
          navigation: Seq(const [Jump(JumpTarget.start)]),
        ),
      });

      expect(timings(score), [
        (0.0, 2.4),
        (2.4, 3.6),
        (3.6, 6.0),
        (6.0, 7.2),
      ]);
    });

    test('says when a point is first reached', () {
      final score = marked(3, {2: repeatEnd()});
      final timeline = compiled(score);

      expect(
        timeline.secondsAt(pointAt(score, 1, at(1, 4))),
        closeTo(3.0, 1e-9),
      );
      expect(
        timeline.secondsAt(pointAt(score, 2, Moment.zero)),
        closeTo(9.6, 1e-9),
      );
    });

    test('says when a point is reached on each pass, and nothing past its '
        'bar\'s last', () {
      final score = marked(3, {2: repeatEnd()});
      final timeline = compiled(score);
      final point = pointAt(score, 1, at(1, 4));

      expect(timeline.secondsAt(point), closeTo(3.0, 1e-9));
      expect(timeline.secondsAt(point, pass: 2), closeTo(7.8, 1e-9));
      expect(timeline.secondsAt(point, pass: 3), isNull);
      expect(timeline.secondsAt(point, pass: 0), isNull);
      expect(
        timeline.secondsAt(pointAt(score, 2, Moment.zero), pass: 2),
        isNull,
      );
    });
  });

  group('tempo lines', () {
    test('move to their factor by the end of their last event and stay', () {
      final slower = withTempoLine(
        at60(2),
        0.5,
        (0, Moment.zero),
        (0, at(3, 4)),
      );
      final faster = withTempoLine(at60(2), 2, (0, Moment.zero), (0, at(3, 4)));

      expect(timings(slower), [(0.0, 5.545), (5.545, 13.545)]);
      expect(
        [for (final (start, _, _) in attacks(compiled(slower))) start],
        [0.0, 1.068, 2.301, 3.76, 5.545, 7.545, 9.545, 11.545],
      );
      expect(timings(faster), [(0.0, 2.773), (2.773, 4.773)]);
    });

    test('stop moving at the end of their last event, mid-bar too', () {
      final score = withTempoLine(
        at60(2),
        0.5,
        (0, at(1, 2)),
        (1, Moment.zero),
      );

      expect(
        [for (final (start, _, _) in attacks(compiled(score))) start],
        [0.0, 1.0, 2.0, 3.094, 4.433, 6.159, 8.159, 10.159],
      );
      expect(timings(score), [(0.0, 4.433), (4.433, 12.159)]);
    });

    test('arrive at a tempo mark where they end', () {
      final score = changeBar(
        withTempoLine(at60(2), 0.9, (0, Moment.zero), (0, at(3, 4))),
        1,
        tempos([const TempoMark(offset: Moment.zero, tempo: Tempo(30))]),
      );

      expect(timings(score), [(0.0, 5.545), (5.545, 13.545)]);
    });

    test('arrive at the first tempo mark inside them', () {
      var score = withTempoLine(at60(3), 0.9, (0, Moment.zero), (1, at(3, 4)));
      score = changeBar(
        score,
        1,
        tempos([const TempoMark(offset: Moment.zero, tempo: Tempo(30))]),
      );
      score = changeBar(
        score,
        2,
        tempos([const TempoMark(offset: Moment.zero, tempo: Tempo(60))]),
      );

      expect(timings(score), [
        (0.0, 5.545),
        (5.545, 13.545),
        (13.545, 17.545),
      ]);
    });

    test('give way to a line that starts inside them', () {
      var score = withTempoLine(at60(3), 0.5, (0, Moment.zero), (0, at(3, 4)));
      score = withTempoLine(score, 2, (0, at(1, 2)), (1, at(3, 4)));

      expect(timings(score), [
        (0.0, 4.603),
        (4.603, 7.847),
        (7.847, 10.513),
      ]);
    });

    test('play for every part from any staff', () {
      final score = withTempoLine(
        at60(2, parts: const [morinKhuur, piano]),
        0.5,
        (0, Moment.zero),
        (0, at(3, 4)),
        staff: 2,
      );

      expect(timings(score), [(0.0, 5.545), (5.545, 13.545)]);
    });

    test('stretch a fermata under them', () {
      var score = fill(at60(1), 0, [
        quarters(11, 'C4'),
        withMarks(quarters(12, 'C4'), {Articulation.fermata}),
        quarters(13, 'C4'),
        quarters(14, 'C4'),
      ]);
      score = withTempoLine(score, 0.5, (0, Moment.zero), (0, at(3, 4)));

      expect(
        [for (final (start, _, _) in attacks(compiled(score))) start],
        [0.0, 1.068, 3.535, 4.993],
      );
    });

    test('have a positive factor', () {
      expect(
        () => TempoLine(text: 'rit.', factor: 0 * 1.0),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  group('tempo returns', () {
    test('go back to the marked tempo, so that one rit. does not add to '
        'the next', () {
      var score = slowing(3);
      score = changeBar(score, 1, returning());
      score = withTempoLine(score, 0.5, (1, Moment.zero), (1, at(3, 4)));
      score = changeBar(score, 2, returning());

      expect(timings(score), [
        (0.0, 5.545),
        (5.545, 11.09),
        (11.09, 15.09),
      ]);
    });

    test('go back to the last mark, or to the first for Tempo I', () {
      final slow = changeBar(
        at60(3),
        1,
        tempos([const TempoMark(offset: Moment.zero, tempo: Tempo(30))]),
      );
      final last = changeBar(slow, 2, returning());
      final first = changeBar(slow, 2, returning(TempoReturnTarget.first));

      expect(timings(last).last, (12.0, 20.0));
      expect(timings(first).last, (12.0, 16.0));
      expect(
        first
            .contextAt(first.staves.first.id, pointAt(first, 2, Moment.zero))
            .tempo,
        const Tempo(60),
      );
    });

    /// [beats] with no tempo marked but 60 at the start of the bar at
    /// [marked], and Tempo I at the start of the bar at [back].
    Score openingUnmarked(
      Score score, {
      required int marked,
      required int back,
    }) {
      var built = changeBar(score, 0, tempos(const []));
      built = changeBar(
        built,
        marked,
        tempos([const TempoMark(offset: Moment.zero, tempo: Tempo(60))]),
      );
      return changeBar(built, back, returning(TempoReturnTarget.first));
    }

    test('take Tempo I from the opening, not from a later section', () {
      final score = openingUnmarked(beats(3), marked: 2, back: 1);

      expect(timings(score), [(0.0, 2.4), (2.4, 4.8), (4.8, 8.8)]);
    });

    test('take Tempo I from the bar that follows a pickup', () {
      final blank = beats(3);
      final pickup = SetBarLength(
        blank.measures.first.id,
        len(1, 4),
      ).apply(blank);
      final score = openingUnmarked(pickup, marked: 1, back: 2);

      expect(
        score
            .contextAt(score.staves.first.id, pointAt(score, 2, Moment.zero))
            .tempo,
        const Tempo(60),
      );
    });

    test('end a line that runs past them', () {
      var score = withTempoLine(
        at60(2),
        0.5,
        (0, Moment.zero),
        (1, at(3, 4)),
      );
      score = changeBar(score, 1, returning());

      expect(timings(score), [(0.0, 5.545), (5.545, 9.545)]);
    });

    test('take the tempo of a mark beside them, which a line before does '
        'not move toward', () {
      final score = changeBar(
        changeBar(slowing(2), 1, returning()),
        1,
        tempos([const TempoMark(offset: Moment.zero, tempo: Tempo(120))]),
      );

      expect(timings(score), [(0.0, 5.545), (5.545, 7.545)]);
    });
  });

  group('playback point', () {
    test('gives back each point secondsAt places, on every pass', () {
      final score = twiceThroughEverything();
      final timeline = compiled(score);

      expect(played(score), ['1', '2', '3', '4', '1#2', '2#2', '3#2', '4#2']);
      for (final bar in timeline.bars) {
        for (var k = 0; k < 64; k++) {
          final point = timeline.pointAt(
            timeline.secondsAt(
              ScorePoint(bar.measure, at(k, 64)),
              pass: bar.pass,
            )!,
          )!;

          expect(
            (point.bar.measure, point.bar.pass),
            (bar.measure, bar.pass),
            reason: '64th $k of pass ${bar.pass}',
          );
          expect(point.offset, closeTo(k / 64, 1e-9));
        }
      }
    });

    test('is undone by secondsInto between onsets, on every pass', () {
      final score = twiceThroughEverything();
      final timeline = compiled(score);

      for (var ms = 0; ms < timeline.totalSeconds * 1000; ms += 7) {
        final point = timeline.pointAt(ms / 1000)!;

        expect(
          timeline.secondsInto(point.bar, point.offset),
          closeTo(ms / 1000, 1e-9),
          reason: '$ms ms',
        );
      }
    });

    test('is reached by secondsInto at each pass\'s attacks and bar ends', () {
      final score = twiceThroughEverything();
      final timeline = compiled(score);

      for (final note in timeline.attacks) {
        final onset = score.lookup(note.note.event)!.onset;

        expect(
          timeline.secondsInto(note.bar, onset.wholeNotes.toDouble()),
          closeTo(note.start, 1e-9),
        );
      }
      for (final bar in timeline.bars) {
        expect(timeline.secondsInto(bar, 0), bar.start);
        expect(
          timeline.secondsInto(bar, bar.length.toDouble() / 4),
          closeTo(bar.end, 1e-9),
        );
      }
    });

    test('is reached by secondsInto under a rit. as the pace integrates', () {
      final timeline = compiled(slowing(2));
      final first = timeline.bars.first;

      for (final wholes in [0.1, 0.5, 0.9, 1.0]) {
        expect(
          timeline.secondsInto(first, wholes),
          closeTo(slowingSeconds(wholes), 1e-9),
        );
      }
    });

    test("finds every note of every pass at its event's onset", () {
      final score = twiceThroughEverything();
      final timeline = compiled(score);
      var found = 0;

      for (final bar in timeline.bars) {
        final struck = timeline.attacks.where((a) => a.bar.index == bar.index);
        for (final note in struck) {
          final point = timeline.pointAt(note.start)!;

          expect(
            (point.bar.measure, point.bar.pass),
            (bar.measure, bar.pass),
          );
          expect(
            point.offset,
            closeTo(
              score.lookup(note.note.event)!.onset.wholeNotes.toDouble(),
              1e-9,
            ),
          );
          found++;
        }
      }
      expect(found, 32);
    });

    test('is null before the start and from the end on', () {
      final score = at60(2);
      final timeline = compiled(score);

      expect(timeline.totalSeconds, 8);
      expect(reached(score, timeline, -0.001), isNull);
      expect(reached(score, timeline, 0), (1, 1, 0.0));
      expect(reached(score, timeline, 7), (2, 1, 0.75));
      expect(reached(score, timeline, 8), isNull);
      expect(reached(score, timeline, 9), isNull);
    });

    test('gives the instant a bar starts to that bar, on its pass', () {
      final score = changeBar(at60(2), 1, repeatEnd());
      final timeline = compiled(score);

      expect(reached(score, timeline, 3.9), (1, 1, 0.975));
      expect(reached(score, timeline, 4), (2, 1, 0.0));
      expect(reached(score, timeline, 8), (1, 2, 0.0));
      expect(reached(score, timeline, 9), (1, 2, 0.25));
      expect(reached(score, timeline, 12), (2, 2, 0.0));
    });

    test('moves at half speed under a fermata', () {
      final score = fill(at60(1), 0, [
        quarters(11, 'C4'),
        quarters(12, 'C4'),
        withMarks(quarters(13, 'C4'), {Articulation.fermata}),
        quarters(14, 'C4'),
      ]);
      final timeline = compiled(score);

      expect(reached(score, timeline, 1), (1, 1, 0.25));
      expect(reached(score, timeline, 3), (1, 1, 0.625));
      expect(reached(score, timeline, 4), (1, 1, 0.75));
      expect(reached(score, timeline, 4.5), (1, 1, 0.875));
    });

    test('slows with a rit. and keeps the tempo it reaches', () {
      final score = slowing(2);
      final timeline = compiled(score);

      for (final wholes in [0.1, 0.5, 0.9]) {
        expect(
          reached(score, timeline, slowingSeconds(wholes)),
          (1, 1, wholes),
        );
      }
      expect(reached(score, timeline, slowingSeconds(1) + 2), (2, 1, 0.25));
    });

    test('changes pace at a tempo mark inside a bar', () {
      final score = marked(1, {
        1: tempos([
          const TempoMark(
            offset: Moment.zero,
            tempo: Tempo(60, beat: NoteValue.half),
          ),
          TempoMark(offset: at(1, 2), tempo: const Tempo(150)),
        ]),
      });
      final timeline = compiled(score);

      expect(reached(score, timeline, 0.5), (1, 1, 0.25));
      expect(reached(score, timeline, 1), (1, 1, 0.5));
      expect(reached(score, timeline, 1.4), (1, 1, 0.75));
    });
  });
}
