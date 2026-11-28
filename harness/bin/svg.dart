// Round 2's pure-Dart SVG writer (dart/khuur/pure/bin/svg.dart), pointed at
// the vendored packages. Breaks are cleared on the columns directly, since
// the edit layer is gone. Also writes each bar's x range in px, for crops.
//
// dart run bin/svg.dart BRAVURA.otf OUT_DIR PIECE.xml...
import 'dart:convert';
import 'dart:io';

import 'package:khuur_score_layout/khuur_score_layout.dart';
import 'package:khuur_score_model/khuur_score_model.dart';

final class Approx implements TextMeasurer {
  const Approx();
  @override
  TextExtent measure(String text, TextSpec spec) => TextExtent(
    width: text.runes.length * (spec.bold ? 0.55 : 0.5) * spec.size,
    ascent: 0.72 * spec.size,
    descent: 0.22 * spec.size,
  );
}

String f(double v) => v.toStringAsFixed(2);
String esc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

String drawableSvg(Drawable d, double dy) {
  switch (d) {
    case GlyphDraw(:final glyph, :final origin, :final scale, :final stretch):
      final t = stretch == 1 && scale == 1
          ? ''
          : ' transform="translate(${f(origin.x)} ${f(origin.y + dy)}) scale($scale ${scale * stretch}) translate(${f(-origin.x)} ${f(-origin.y - dy)})"';
      return '<text class="m" x="${f(origin.x)}" y="${f(origin.y + dy)}"$t>&#x${glyph.codepoint.toRadixString(16)};</text>';
    case LineDraw(:final from, :final to, :final thickness, :final dash):
      if (thickness <= 0) return '';
      final da = switch (dash) {
        LineDash.solid => '',
        LineDash.dashed => ' stroke-dasharray="0.5 0.25"',
        _ => ' stroke-dasharray="0.1 0.25"',
      };
      return '<line x1="${f(from.x)}" y1="${f(from.y + dy)}" x2="${f(to.x)}" y2="${f(to.y + dy)}" stroke="#000" stroke-width="${thickness.toStringAsFixed(3)}"$da/>';
    case PolygonDraw(:final points):
      return '<polygon points="${points.map((p) => '${f(p.x)},${f(p.y + dy)}').join(' ')}"/>';
    case TextDraw(:final text, :final origin, :final spec):
      final style = [
        if (spec.bold) 'font-weight:bold',
        if (spec.italic) 'font-style:italic',
      ].join(';');
      return '<text class="t" style="font-size:${spec.size}px;$style" x="${f(origin.x)}" y="${f(origin.y + dy)}">${esc(text)}</text>';
    case CurveDraw(
      :final start,
      :final control1,
      :final control2,
      :final end,
      :final midThickness,
      :final endThickness,
    ):
      final s = midThickness / 1.5;
      return '<path stroke="#000" stroke-width="${endThickness.toStringAsFixed(3)}" d="M${f(start.x)} ${f(start.y + dy)} '
          'C${f(control1.x)} ${f(control1.y + dy - s)} ${f(control2.x)} ${f(control2.y + dy - s)} ${f(end.x)} ${f(end.y + dy)} '
          'C${f(control2.x)} ${f(control2.y + dy + s)} ${f(control1.x)} ${f(control1.y + dy + s)} ${f(start.x)} ${f(start.y + dy)}Z"/>';
    case GlyphRunDraw(:final glyph, :final from, :final to, :final count):
      return [
        for (var i = 0; i < count; i++)
          '<text class="m" x="${f(from.x + i * (to.x - from.x) / count)}" y="${f(from.y + dy)}">&#x${glyph.codepoint.toRadixString(16)};</text>',
      ].join();
  }
}

Score withoutBreaks(Score score) => score.copyWith(
  meta: const ScoreMeta(),
  measures: Seq([
    for (final column in score.measures)
      column.copyWith(breakBefore: () => null),
  ]),
);

void main(List<String> args) {
  final bravura = args[0];
  const sp = 16.0;
  for (final path in args.skip(2)) {
    final name = path.split('/').last.replaceAll('.xml', '');
    final sw = Stopwatch()..start();
    final score = withoutBreaks(
      scoreFromMusicXml(File(path).readAsStringSync()),
    );
    final layout = SheetLayout(
      score,
      width: 100000,
      text: const Approx(),
      style: const EngravingStyle(justify: false),
    );
    final system = layout.systemAt(0);
    final ms = sw.elapsedMicroseconds / 1000;
    final width = system.bars.last.right + 4;
    final height = layout.heightOf(0);
    final body = [
      for (final d in system.drawables) drawableSvg(d, 0),
      if (layout.labelOf(0) case final label?) drawableSvg(label, 0),
    ].join('\n');
    File('${args[1]}/$name.svg').writeAsStringSync('''
<svg xmlns="http://www.w3.org/2000/svg" width="${(width * sp).ceil()}" height="${(height * sp).ceil()}" viewBox="0 0 ${f(width)} ${f(height)}">
<style>@font-face{font-family:Bravura;src:url("file://$bravura")} .m{font-family:Bravura;font-size:4px} .t{font-family:"Times New Roman",serif}</style>
<rect width="100%" height="100%" fill="#fff"/>
$body
</svg>
''');
    File('${args[1]}/$name.bars.json').writeAsStringSync(
      jsonEncode({
        'width': (width * sp).ceil(),
        'height': (height * sp).ceil(),
        'bars': [
          for (final bar in system.bars)
            [
              score.barNumberOf(bar.measure),
              (bar.left * sp).round(),
              (bar.right * sp).round(),
            ],
        ],
      }),
    );
    print(
      '$name: import+layout ${ms.toStringAsFixed(1)} ms, '
      '${(width * sp).ceil()}x${(height * sp).ceil()} px',
    );
  }
}
