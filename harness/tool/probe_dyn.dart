import 'dart:io';

import 'package:portee/portee.dart';

import '../bin/svg.dart' show Approx;

String f(double v) => v.toStringAsFixed(2);

void main(List<String> args) {
  final score = scoreFromMusicXml(File(args[0]).readAsStringSync());
  final layout = SheetLayout.oneLine(score, text: const Approx());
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
