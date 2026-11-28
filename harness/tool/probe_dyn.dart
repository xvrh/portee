import 'dart:io';

import 'package:khuur_score_layout/khuur_score_layout.dart';
import 'package:khuur_score_model/khuur_score_model.dart';

import '../bin/svg.dart' show Approx, withoutBreaks;

String f(double v) => v.toStringAsFixed(2);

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
  for (final d in system.drawables) {
    if (d case GlyphDraw(ink: InkRole.dynamics, :final glyph, :final origin)) {
      print(
        'dynamic ${glyph.name} x ${f(origin.x)} baseline ${f(origin.y)} middle ${f(origin.y - 0.548)}',
      );
    }
    if (d case LineDraw(ink: InkRole.hairpin, :final from, :final to)) {
      print('hairpin arm ${f(from.x)},${f(from.y)} -> ${f(to.x)},${f(to.y)}');
    }
  }
}
