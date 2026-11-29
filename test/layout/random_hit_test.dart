import 'dart:math';

import 'package:portee/portee.dart';
import 'package:portee/src/layout/hit.dart' show entryPoints, voiceTimes;
import 'package:test/test.dart';

import '../model/support.dart';
import '../support/random_score.dart';
import 'support/fake_measurer.dart';

/// Scores drawn per style. A query reads every drawable of every system, so
/// the cost is in the queries.
const scores = 160;

/// Where a finger taps [drawable], the middle of its box, or the middle of
/// its line for a curve, which is hit near its line only.
SpPoint tapOn(Drawable drawable) => switch (drawable) {
  CurveDraw() => drawable.pointAt(0.5),
  _ => SpPoint(
    (drawable.bounds.left + drawable.bounds.right) / 2,
    (drawable.bounds.top + drawable.bounds.bottom) / 2,
  ),
};

/// The order a tap prefers, a notehead first.
int rankOf(Owner owner) => switch (owner) {
  ElementOwner(ref: NoteRef()) => 0,
  ElementOwner() => 1,
  SpannerOwner() => 2,
};

void main() {
  for (final rests in [false, true]) {
    final style = EngravingStyle(multiMeasureRests: rests);
    final walked =
        'over seeded random scores and sheet widths, with multi-measure '
        'rests ${rests ? 'on' : 'off'}';

    test('a tap on every owned drawable hits its owner or one drawn over it, '
        'and in a bar with tuplets gives an onset or a sixteenth of a tuplet, '
        '$walked', () {
      var taps = 0;
      var overdrawn = 0;
      var entries = 0;

      for (var seed = 0; seed < scores; seed++) {
        final random = Random(seed);
        final score = randomScore(
          random,
          parts: const [clarinet, piano, drums],
          bars: 8,
        );
        final layout = SheetLayout(
          score,
          width: 12 + 138 * random.nextDouble(),
          text: const FakeMeasurer(),
          style: style,
        );
        for (var index = 0; index < layout.systemCount; index++) {
          final system = layout.systemAt(index);
          final tupleted = {
            for (final bar in system.bars)
              if (score
                  .measureView(bar.measure)
                  .staves
                  .any(
                    (staff) => staff.voices.any(
                      (voice) => voice.tuplets.isNotEmpty,
                    ),
                  ))
                bar.measure,
          };
          for (final drawable in system.drawables) {
            final owner = drawable.owner;
            // A line squeezed to no length has nothing to tap.
            final Box(:width, :height) = drawable.bounds;
            if (owner == null || (width == 0 && height == 0)) {
              continue;
            }
            final local = tapOn(drawable);
            final hit = layout.hitTest(local.shift(0, layout.tops[index]));
            final target = hit?.target;
            expect(target, isNotNull, reason: 'tap on $owner at $local');
            taps++;
            if (target != owner) {
              overdrawn++;
              expect(
                rankOf(target!),
                lessThanOrEqualTo(rankOf(owner)),
                reason: '$target over $owner at $local',
              );
              // The tap goes through sheet space and back, which can move it
              // by a rounding step across a box's edge.
              expect(
                system
                    .drawablesOf(target)
                    .any((d) => d.distanceTo(local) < 1e-9),
                isTrue,
                reason: '$target is not under $local',
              );
            }
            if (target case ElementOwner(:final ref)) {
              final timed = score.lookup(ref.event)!;
              expect(
                (hit!.staff, hit.voice, hit.at),
                (
                  timed.ref.staff,
                  timed.voice,
                  ScorePoint(timed.ref.measure, timed.onset),
                ),
                reason: 'tap on $owner at $local hits $target',
              );
            }
            if (!tupleted.contains(hit!.at.measure)) {
              continue;
            }
            final view = score.measureView(hit.at.measure);
            final voice = voiceTimes(view, hit.staff, hit.voice);
            expect(
              [
                ...?voice?.onsets,
                ...entryPoints(
                  view.column.length,
                  voice,
                  DurationBase.sixteenth,
                ),
              ],
              contains(hit.at.offset),
              reason: '${hit.at} after a tap on $owner',
            );
            entries++;
          }
        }
      }

      expect(taps, greaterThan(100000));
      expect(overdrawn, greaterThan(1000));
      expect(entries, greaterThan(10000));
    });
  }
}
