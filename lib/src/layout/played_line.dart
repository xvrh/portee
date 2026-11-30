/// The bars of a line laid out in play order. Not exported.
library;

import '../model/measure_view.dart';
import '../model/model.dart';

import 'bar_layout.dart';
import 'curve_side.dart';
import 'style.dart';
import 'text.dart';

/// The bars of a score in the order a timeline plays them, each laid out as
/// a line in play order draws it.
final class PlayedLine {
  /// Holds what [layOutPlayed] laid out.
  const PlayedLine({
    required this.passes,
    required this.views,
    required this.bars,
  });

  /// The pass each bar is drawn for, `PlayedBar.pass`.
  final List<int> passes;

  /// The view each bar was laid out from.
  final List<MeasureView> views;

  /// Each bar laid out, the same object where two passes share a view.
  final List<BarLayout> bars;
}

/// Lays out [played], bars of [score] in the order they play, each from
/// `buildPlayedView` between the bars played before and after it. A bar
/// played twice between the same two bars is laid out once. Throws an
/// [ArgumentError] when a bar of [played] is not in [score].
PlayedLine layOutPlayed(
  Score score,
  List<PlayedBar> played,
  EngravingStyle style,
  TextMeasurer text,
) {
  final indices = [
    for (final bar in played)
      if (score.contains(bar.measure))
        score.indexOf(bar.measure)
      else
        throw ArgumentError.value(played, 'played', 'is of another score'),
  ];
  final curveSideOf = curveSidesOf(score);
  final viewOf = <(int, int?, int?), MeasureView>{};
  final laid = <(int, int?, int?), BarLayout>{};
  final views = <MeasureView>[];
  final bars = <BarLayout>[];
  for (final (k, index) in indices.indexed) {
    final previous = k > 0 ? indices[k - 1] : null;
    final next = k + 1 < indices.length ? indices[k + 1] : null;
    final around = (index, previous, next);
    final view = viewOf[around] ??= buildPlayedView(
      score,
      index,
      previous: previous,
      next: next,
    );
    views.add(view);
    bars.add(
      laid[around] ??= layoutBar(view, style, text, curveSideOf: curveSideOf),
    );
  }
  return PlayedLine(
    passes: [for (final bar in played) bar.pass],
    views: views,
    bars: bars,
  );
}
