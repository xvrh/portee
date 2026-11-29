/// The steps the benchmark times, the same natively and on the web.
library;

import 'package:portee/portee.dart';

/// Text measured by its length, so the timings are the engine's alone.
final class LengthMeasurer implements TextMeasurer {
  const LengthMeasurer();

  @override
  TextExtent measure(String text, TextSpec spec) => TextExtent(
    width: text.length * spec.size * 0.55,
    ascent: spec.size * 0.75,
    descent: spec.size * 0.25,
  );
}

/// Spacing ×1.5.
final EngravingStyle widerSpacing = EngravingStyle.standard.copyWith(
  spacing: const SpacingPolicy(quarterSpace: 3.5 * 1.5),
);

/// Staff lines, stems and ledger lines ×2.5.
final EngravingStyle heavierLines = () {
  final defaults = SmuflFont.bravura.defaults;
  return EngravingStyle.standard.copyWith(
    font: SmuflFont.bravura.copyWith(
      defaults: defaults.copyWith(
        staffLineThickness: defaults.staffLineThickness * 2.5,
        stemThickness: defaults.stemThickness * 2.5,
        legerLineThickness: defaults.legerLineThickness * 2.5,
      ),
    ),
  );
}();

Score importPiece(String xml) => scoreFromMusicXml(xml);

/// Lays [score] out as one system.
SystemLayout layOut(
  Score score, [
  EngravingStyle style = EngravingStyle.standard,
]) => SheetLayout.oneLine(
  score,
  text: const LengthMeasurer(),
  style: style,
).systemAt(0);

Timeline timelineOf(Score score) => Timeline(score);

/// The steps after import, by name, over the piece of [xml]. `layout` takes a
/// copy of the score, which has no bar's view yet; a setting change lays out
/// the score already on screen.
Map<String, void Function()> stepsOf(String xml) {
  final score = importPiece(xml);
  return {
    'import': () => importPiece(xml),
    'layout': () => layOut(score.copyWith()),
    'spacing': () => layOut(score, widerSpacing),
    'lines': () => layOut(score, heavierLines),
    'timeline': () => timelineOf(score),
  };
}

/// [body] timed once, in milliseconds.
double once(void Function() body) {
  final watch = Stopwatch()..start();
  body();
  return watch.elapsedMicroseconds / 1000;
}

/// [body] after warming up: the median and 90th percentile, in milliseconds,
/// of as many calls as fit in [budget], from 30 to 400.
Map<String, double> warm(void Function() body, {double budget = 1000}) {
  var spent = 0.0;
  var calls = 0;
  while (calls < 5 || spent < budget / 3 && calls < 400) {
    spent += once(body);
    calls++;
  }
  final count = (budget / (spent / calls)).round().clamp(30, 400);
  final times = [for (var i = 0; i < count; i++) once(body)]..sort();
  return {
    'median': times[times.length ~/ 2],
    'p90': times[(times.length * 9) ~/ 10],
  };
}
