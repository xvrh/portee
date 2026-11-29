import 'dart:math';

import 'package:portee/portee.dart';
import 'package:portee/src/layout/bar_layout.dart';
import 'package:portee/src/layout/bar_space.dart';
import 'package:portee/src/layout/beams.dart';
import 'package:portee/src/layout/spacing.dart';
import 'package:test/test.dart';

import '../model/support.dart';
import '../support/random_score.dart';
import 'support/fake_measurer.dart';

const EngravingStyle style = EngravingStyle.standard;

bool finite(Box box) =>
    box.left.isFinite &&
    box.top.isFinite &&
    box.right.isFinite &&
    box.bottom.isFinite;

void main() {
  test('every bar of seeded random scores lays out, with finite boxes and '
      'slices in time order', () {
    var bars = 0;
    for (var seed = 0; seed < 400; seed++) {
      final score = randomScore(
        Random(seed),
        parts: const [clarinet, piano, drums],
      );
      for (final column in score.measures) {
        final where = 'seed $seed, bar ${score.indexOf(column.id)}';
        final layout = layoutBar(
          score.measureView(column.id),
          style,
          const FakeMeasurer(),
        );
        bars++;

        for (final stretch in [1.0, 3.0]) {
          final xs = sliceXs(layout.slices, stretch, layout.lead);
          for (var i = 1; i < xs.length; i++) {
            expect(xs[i], greaterThan(xs[i - 1]), reason: '$where, slice $i');
          }
          final frame = BarFrame(
            left: 0,
            xs: xs,
            tops: [for (final (i, _) in layout.staves.indexed) i * 20.0],
          );
          for (final item in layout.items) {
            expect(finite(frame.place(item).bounds), isTrue, reason: where);
          }
          for (final beam in layout.beams) {
            for (final drawable in placeBeam(beam, frame, style)) {
              expect(finite(drawable.bounds), isTrue, reason: where);
            }
          }
        }
        expect(
          layout.widths.body,
          greaterThanOrEqualTo(layout.widths.minBody),
          reason: where,
        );
      }
    }

    expect(bars, greaterThan(1500));
  });
}
