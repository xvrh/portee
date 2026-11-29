import 'dart:typed_data';

import 'package:portee/portee.dart';
import 'package:test/test.dart';

import '../support/build.dart';
import 'support/bars.dart';
import 'support/fake_measurer.dart';

SheetLayout lineOf(Score score) =>
    SheetLayout.oneLine(score, text: const FakeMeasurer());

double ms(double seconds) => (seconds * 1000).roundToDouble() / 1000;

/// [bars] bars of quarters at 60 a minute, so that a quarter lasts a second,
/// after [changes].
Score at60(int bars, [List<Change> changes = const []]) =>
    after(beatsScore(bars), [
      SetTempoMarks(
        barId(0),
        Seq(const [TempoMark(offset: Moment.zero, tempo: Tempo(60))]),
      ),
      ...changes,
    ]);

/// Four bars of quarters played twice. Bar 1 changes tempo halfway, bar 2
/// holds a fermata on its second beat, and a rit. runs over bars 3 and 4.
Score twiceWithEverything() => after(
  scoreOf([
    for (var b = 0; b < 4; b++)
      [
        staffOf([
          for (var k = 0; k < 4; k++)
            b == 1 && k == 1
                ? chordOf(
                    10 * b + k + 1,
                    'B4',
                  ).copyWith(articulations: {Articulation.fermata})
                : chordOf(10 * b + k + 1, 'B4'),
        ]),
      ],
  ]),
  [
    SetTempoMarks(
      barId(0),
      Seq([
        const TempoMark(offset: Moment.zero, tempo: Tempo(60)),
        TempoMark(offset: at(1, 2), tempo: const Tempo(90)),
      ]),
    ),
    AddSpanner(
      kind: TempoLine.ritardando,
      staff: staffId(0),
      first: ScorePoint(barId(2), Moment.zero),
      last: ScorePoint(barId(3), at(3, 4)),
    ),
    SetRepeatEnd(barId(3), const RepeatEnd()),
  ],
);

/// Each knot as (seconds, 1-based bar, pass, quarters into the bar).
List<(double, int, int, double)> knotsOf(Score score, LineTrack track) => [
  for (final knot in track.knots)
    (
      ms(knot.seconds),
      score.indexOf(knot.bar.measure) + 1,
      knot.bar.pass,
      knot.offset.wholeNotes.toDouble() * 4,
    ),
];

/// The indices of the knots at the same time as the knot before them.
List<int> instants(LineTrack track) => [
  for (var i = 1; i < track.knots.length; i++)
    if (track.knots[i].seconds == track.knots[i - 1].seconds) i,
];

double xOf(SheetLayout layout, int bar, Moment offset) =>
    layout.systemAt(0).barOf(barId(bar))!.time.xAt(offset);

/// The double just below a positive [x].
double below(double x) {
  final bits = ByteData(8)..setFloat64(0, x);
  return (bits..setInt64(0, bits.getInt64(0) - 1)).getFloat64(0);
}

void main() {
  group('the knots', () {
    test('are every stop of every played bar, timed on its pass, with two '
        'at the time of a repeat', () {
      final score = at60(3, [SetRepeatEnd(barId(1), const RepeatEnd())]);
      final layout = lineOf(score);
      final track = LineTrack(layout, Timeline(score));

      expect(knotsOf(score, track), [
        for (var beat = 0; beat < 4; beat++) (beat + 0.0, 1, 1, beat + 0.0),
        for (var beat = 0; beat < 4; beat++) (beat + 4.0, 2, 1, beat + 0.0),
        (8.0, 2, 1, 4.0),
        for (var beat = 0; beat < 4; beat++) (beat + 8.0, 1, 2, beat + 0.0),
        for (var beat = 0; beat < 4; beat++) (beat + 12.0, 2, 2, beat + 0.0),
        for (var beat = 0; beat < 4; beat++) (beat + 16.0, 3, 1, beat + 0.0),
        (20.0, 3, 1, 4.0),
      ]);
      expect(instants(track), [9]);
      for (final knot in track.knots) {
        final bar = layout.systemAt(0).barOf(knot.bar.measure)!;
        expect(
          knot.x,
          closeTo(
            knot.offset.wholeNotes * Fraction(4) == knot.bar.length
                ? bar.right
                : bar.time.xAt(knot.offset),
            1e-9,
          ),
        );
      }
    });

    test('go right but at the repeat, where the bar left ends at its '
        'content and the bar returned to starts at its downbeat', () {
      final score = at60(3, [SetRepeatEnd(barId(1), const RepeatEnd())]);
      final layout = lineOf(score);
      final knots = LineTrack(layout, Timeline(score)).knots;

      expect(
        [
          for (var i = 1; i < knots.length; i++)
            if (knots[i].x < knots[i - 1].x) i,
        ],
        [9],
      );
      expect(knots[8].x, layout.systemAt(0).barOf(barId(1))!.right);
      expect(knots[9].x, xOf(layout, 0, Moment.zero));
    });

    test('leave a first ending for the second at one time, forward', () {
      final score = at60(4, [
        SetVolta(barId(1), barId(1), const Volta([1])),
        SetRepeatEnd(barId(1), const RepeatEnd()),
        SetVolta(barId(2), barId(2), const Volta([2])),
      ]);
      final layout = lineOf(score);
      final track = LineTrack(layout, Timeline(score));
      final knots = track.knots;
      final [back, skip] = instants(track);

      expect(knotsOf(score, track)[back], (8.0, 1, 2, 0.0));
      expect(knotsOf(score, track)[skip], (12.0, 3, 1, 0.0));
      expect(knots[back].x, lessThan(knots[back - 1].x));
      expect(knots[skip].x, greaterThan(knots[skip - 1].x));
      expect(knots[skip - 1].x, layout.systemAt(0).barOf(barId(0))!.right);
    });

    test('take each pass\'s own clock through a tempo mark, a fermata and a '
        'rit., at the very seconds of its attacks', () {
      final score = twiceWithEverything();
      final timeline = Timeline(score);
      final track = LineTrack(lineOf(score), timeline);

      expect(track.knots, hasLength(34));
      for (final note in timeline.attacks) {
        final onset = score.lookup(note.note.event)!.onset;
        final knot = track.knots.singleWhere(
          (knot) => knot.bar.index == note.bar.index && knot.offset == onset,
        );

        expect(knot.seconds, note.start);
      }
      expect(track.knots.last.seconds, timeline.totalSeconds);
    });

    test('are for one line: a sheet of several systems is refused', () {
      final score = after(at60(4), [
        SetBreak(barId(2), LayoutBreak.system),
      ]);
      final sheet = SheetLayout(
        score,
        width: 200,
        text: const FakeMeasurer(),
      );

      expect(sheet.systemCount, 2);
      expect(() => LineTrack(sheet, Timeline(score)), throwsArgumentError);
    });
  });

  group('xAt', () {
    test('is the playhead at every moment, through a repeat, a fermata and '
        'a rit.', () {
      final score = twiceWithEverything();
      final layout = lineOf(score);
      final timeline = Timeline(score);
      final track = LineTrack(layout, timeline);

      for (var ms = 0; ms < timeline.totalSeconds * 1000; ms += 10) {
        final point = timeline.pointAt(ms / 1000)!;

        expect(track.xAt(ms / 1000), layout.playheadIn(0, point));
      }
    });

    test('holds the first knot before the start and the last from the end '
        'on', () {
      final score = at60(2);
      final track = LineTrack(lineOf(score), Timeline(score));

      expect(track.xAt(-1), track.knots.first.x);
      expect(track.xAt(8), track.knots.last.x);
      expect(track.xAt(100), track.knots.last.x);
    });
  });

  group('secondsAt', () {
    test('finds an x on the pass nearest a time, the first by default', () {
      final score = at60(3, [SetRepeatEnd(barId(1), const RepeatEnd())]);
      final layout = lineOf(score);
      final track = LineTrack(layout, Timeline(score));
      final beatTwo = xOf(layout, 0, at(1, 4));
      final halfway = (beatTwo + xOf(layout, 0, at(2, 4))) / 2;

      expect(track.secondsAt(beatTwo), 1);
      expect(track.secondsAt(beatTwo, near: 4.9), 1);
      expect(track.secondsAt(beatTwo, near: 5.1), 9);
      expect(track.secondsAt(halfway, near: 20), closeTo(9.5, 1e-9));
    });

    test('undoes xAt between onsets, under a rit. and a fermata too', () {
      final score = twiceWithEverything();
      final timeline = Timeline(score);
      final track = LineTrack(lineOf(score), timeline);

      for (var ms = 0; ms < timeline.totalSeconds * 1000; ms += 10) {
        final seconds = ms / 1000;

        expect(
          track.secondsAt(track.xAt(seconds), near: seconds),
          closeTo(seconds, 1e-9),
          reason: '$ms ms',
        );
      }
    });

    test('is undone by xAt at every x the playhead crosses', () {
      final score = twiceWithEverything();
      final track = LineTrack(lineOf(score), Timeline(score));
      final from = track.knots.first.x;
      final to = track.knots.last.x;
      final end = track.knots.last.seconds;

      for (var k = 0; k <= 200; k++) {
        final x = from + (to - from) * k / 200;

        expect(track.xAt(track.secondsAt(x)), closeTo(x, 1e-9));
        expect(track.xAt(track.secondsAt(x, near: end)), closeTo(x, 1e-9));
      }
    });

    test('takes the first downbeat left of the line and its end right of '
        'it', () {
      final score = at60(2);
      final timeline = Timeline(score);
      final track = LineTrack(lineOf(score), timeline);

      expect(track.secondsAt(track.knots.first.x - 3, near: 5), 0);
      expect(track.secondsAt(track.knots.last.x + 3), timeline.totalSeconds);
    });

    test('takes the nearest x played where none is, beside a first ending '
        'the last pass skips', () {
      final score = at60(4, [
        SetVolta(barId(1), barId(1), const Volta([1])),
        SetRepeatEnd(barId(1), const RepeatEnd()),
        SetVolta(barId(2), barId(2), const Volta([2])),
      ]);
      final layout = lineOf(score);
      final track = LineTrack(layout, Timeline(score));
      final firstEnding = layout.systemAt(0).barOf(barId(1))!;
      final secondEnding = xOf(layout, 2, Moment.zero);
      final barline = (firstEnding.right + secondEnding) / 2;

      final left = track.secondsAt(barline - (barline - firstEnding.right) / 4);

      expect(firstEnding.right, lessThan(secondEnding));
      expect(left, allOf(lessThan(8), closeTo(8, 1e-9)));
      expect(track.xAt(left), closeTo(firstEnding.right, 1e-9));
      expect(track.secondsAt(barline + (secondEnding - barline) / 4), 12);
    });

    test('stops just before a repeat at the end of the bar it leaves, where '
        'the playhead never stands', () {
      final score = at60(2, [SetRepeatEnd(barId(1), const RepeatEnd())]);
      final layout = lineOf(score);
      final track = LineTrack(layout, Timeline(score));
      final end = layout.systemAt(0).barOf(barId(1))!.right;
      final leaving = track.secondsAt(end, near: 7);

      expect(leaving, allOf(lessThan(8), closeTo(8, 1e-9)));
      expect(track.xAt(leaving), closeTo(end, 1e-9));
      expect(track.xAt(8), xOf(layout, 0, Moment.zero));
      expect(track.secondsAt(end, near: 15), 16);
    });

    test('stays in the bar a repeat leaves at every x just left of its end, '
        'at a tempo where the time between onsets rounds up', () {
      final score = after(
        scoreOf([
          for (var b = 0; b < 3; b++)
            [
              staffOf([
                for (var k = 0; k < 3; k++) chordOf(10 * b + k + 1, 'B4'),
                Tuplet(
                  id: TupletId(100 + b),
                  ratio: TupletRatio.triplet,
                  unit: NoteValue.eighth,
                  members: Seq([
                    for (var k = 4; k < 7; k++)
                      chordOf(10 * b + k, 'B4', value: eighth),
                  ]),
                ),
              ]),
            ],
        ]),
        [
          SetTempoMarks(
            barId(0),
            Seq(const [TempoMark(offset: Moment.zero, tempo: Tempo(43.3))]),
          ),
          SetRepeatEnd(barId(1), const RepeatEnd()),
        ],
      );
      final layout = lineOf(score);
      final timeline = Timeline(score);
      final track = LineTrack(layout, timeline);
      final right = layout.systemAt(0).barOf(barId(1))!.right;
      final leaving = timeline.bars[1].end;

      var x = right;
      for (var ulps = 1; ulps <= 64; ulps++) {
        x = below(x);
        final seconds = track.secondsAt(x, near: leaving - 0.1);

        expect(seconds, lessThan(leaving), reason: '$ulps ulps');
        expect(track.xAt(seconds), closeTo(right, 1e-9), reason: '$ulps ulps');
      }
    });
  });
}
