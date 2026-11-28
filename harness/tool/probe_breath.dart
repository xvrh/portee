import 'dart:io';

import 'package:khuur_score_layout/khuur_score_layout.dart';
import 'package:khuur_score_model/khuur_score_model.dart';

import '../bin/svg.dart' show Approx, withoutBreaks;

void main(List<String> args) {
  final score = withoutBreaks(
    scoreFromMusicXml(File(args[0]).readAsStringSync()),
  );
  final layout = SheetLayout(
    score,
    width: 100000,
    text: const Approx(),
    style: const EngravingStyle(justify: false),
  );
  final system = layout.systemAt(0);
  final staffTop = system.staves.first.top;
  for (final d in system.drawables.whereType<GlyphDraw>().where(
    (d) => d.glyph.name == args[1],
  )) {
    print(
      '${d.glyph.name} bounds ${d.bounds.left.toStringAsFixed(2)},${d.bounds.top.toStringAsFixed(2)}..${d.bounds.right.toStringAsFixed(2)},${d.bounds.bottom.toStringAsFixed(2)} (staff top $staffTop)',
    );
    for (final o in system.drawables) {
      final b = o.bounds;
      if (b.left <= d.bounds.right &&
          b.right >= d.bounds.left &&
          b.top < staffTop + 0.5 &&
          o != d) {
        print(
          '   over x: ${o.runtimeType} ${o.ink} ${b.left.toStringAsFixed(2)},${b.top.toStringAsFixed(2)}..${b.right.toStringAsFixed(2)},${b.bottom.toStringAsFixed(2)}',
        );
      }
    }
  }
}
