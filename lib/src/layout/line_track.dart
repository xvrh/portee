import 'dart:math' as math;

import '../model/model.dart';

import 'sheet_layout.dart';
import 'system_layout.dart';

/// Where the playhead stands on a one-line layout at every moment of its
/// timeline, and back. A reader scrolling the line under a marker asks
/// [xAt]; one dragging the line by hand asks [secondsAt].
///
/// Its [knots] are every stop of every played bar, in play order, each timed
/// by the clock of its own pass. The playhead runs from one knot to the next,
/// and from a bar's last onset on into the downbeat of the bar drawn after
/// it when that bar plays next. Where it leaves a bar for one not drawn
/// after it, at a repeat, an ending skipped or a jump, two knots stand at one
/// time: the end of the bar it leaves and the downbeat of the bar it goes
/// to. x goes back only there.
///
/// Between two knots x moves in step with the bar's time, as
/// [SheetLayout.playheadIn] moves it, and so in step with seconds wherever
/// the tempo holds. [xAt] and [secondsAt] are exact under a tempo line too.
final class LineTrack {
  /// The track of [timeline], the timeline of [layout]'s score, along
  /// [layout]'s line. Throws an [ArgumentError] when the layout has more
  /// than one system.
  factory LineTrack(SheetLayout layout, Timeline timeline) {
    if (layout.systemCount != 1) {
      throw ArgumentError.value(layout, 'layout', 'is not one line');
    }
    final drawn = layout.systemAt(0).bars;
    final drawnAt = {for (final (i, bar) in drawn.indexed) bar.measure: i};
    final played = timeline.bars;
    final spans = <_Span>[];
    final knots = <TrackKnot>[];
    for (final (k, bar) in played.indexed) {
      final at = drawnAt[bar.measure];
      if (at == null) {
        throw ArgumentError.value(timeline, 'timeline', 'is of another score');
      }
      final next = played.elementAtOrNull(k + 1)?.measure;
      final glides = runsOn(drawn, at, next);
      final axis = playedAxis(drawn, at, next);
      final stops = axis.stops;
      final seconds = [
        for (final (onset, _) in stops.take(stops.length - 1))
          timeline.secondsAt(ScorePoint(bar.measure, onset), pass: bar.pass)!,
        bar.end,
      ];
      spans.add(_Span(bar, axis, seconds, leaps: next != null && !glides));
      final last = glides ? stops.length - 1 : stops.length;
      for (var i = 0; i < last; i++) {
        final (offset, x) = stops[i];
        knots.add(
          TrackKnot(seconds: seconds[i], x: x, bar: bar, offset: offset),
        );
      }
    }
    return LineTrack._(timeline, spans, List.unmodifiable(knots));
  }

  LineTrack._(this._timeline, this._spans, this.knots);

  final Timeline _timeline;

  /// One per played bar, by [PlayedBar.index].
  final List<_Span> _spans;

  /// Every stop of every played bar, in play order, with a bar's end only
  /// where the playhead does not run on from it into the next. See
  /// [LineTrack].
  final List<TrackKnot> knots;

  /// The playhead's x at [seconds], `SheetLayout.playheadIn` of
  /// `Timeline.pointAt`. Before the start it is the first knot's, and from
  /// the end on the last knot's. 0 when nothing plays.
  double xAt(double seconds) {
    if (knots.isEmpty) {
      return 0;
    }
    final point = _timeline.pointAt(seconds);
    if (point == null) {
      return seconds < 0 ? knots.first.x : knots.last.x;
    }
    return _spans[point.bar.index].axis.xAtWholeNotes(point.offset);
  }

  /// The moment the playhead stands at [x], or nearest it where it never
  /// does, such as left of the first downbeat. Of several such moments,
  /// once on each pass, it is the one nearest [near], so a drag that starts
  /// from where playback is stays on its pass; by default the first. It
  /// undoes [xAt]. At the end of a bar the playhead leaves for one not drawn
  /// after it, where [xAt] of the instant it leaves is already the bar it
  /// goes to, it is the moment just before. 0 when nothing plays.
  double secondsAt(double x, {double near = 0}) {
    var best = (gap: double.infinity, off: double.infinity, seconds: 0.0);
    for (final span in _spans) {
      final stops = span.axis.stops;
      for (var i = 1; i < stops.length; i++) {
        final (x0, x1) = (stops[i - 1].$2, stops[i].$2);
        final on = x.clamp(math.min(x0, x1), math.max(x0, x1));
        final gap = (x - on).abs();
        if (gap > best.gap) {
          continue;
        }
        final seconds = x0 == x1
            ? near.clamp(span.seconds[i - 1], span.seconds[i])
            : span.secondsOn(_timeline, i, (on - x0) / (x1 - x0));
        final off = (seconds - near).abs();
        if (gap < best.gap || off < best.off) {
          best = (gap: gap, off: off, seconds: seconds);
        }
      }
    }
    return best.seconds;
  }
}

/// Where the playhead stands at one moment of a [LineTrack].
final class TrackKnot {
  /// A knot [offset] into [bar] at [seconds], drawn at [x].
  const TrackKnot({
    required this.seconds,
    required this.x,
    required this.bar,
    required this.offset,
  });

  /// Seconds from the start of the timeline.
  final double seconds;

  /// x on the line, in system space, which is sheet space too.
  final double x;

  /// The bar playing, with its pass.
  final PlayedBar bar;

  /// How far into [bar]: the onset of one of its stops, or its length where
  /// the playhead leaves it for a bar not drawn after it, or plays last.
  final Moment offset;
}

/// The gap between 1 and the next double, so that `t - t * _doubleEpsilon`
/// is a double just below a positive `t`.
const double _doubleEpsilon = 2.220446049250313e-16;

/// Whether the playhead leaving bar [at] of [bars] runs on into the bar
/// drawn after it, which it does when that bar is [next], the bar that plays
/// next.
bool runsOn(List<PlacedBar> bars, int at, MeasureId? next) =>
    at + 1 < bars.length && bars[at + 1].measure == next;

/// The time axis the playhead follows through bar [at] of [bars] when [next]
/// plays after it. Where it [runsOn], it runs from the bar's last onset to
/// the next bar's downbeat instead of to the barline, so it meets each
/// downbeat as it sounds rather than jumping across the barline.
TimeAxis playedAxis(List<PlacedBar> bars, int at, MeasureId? next) {
  final time = bars[at].time;
  if (!runsOn(bars, at, next)) {
    return time;
  }
  final (end, _) = time.stops.last;
  return TimeAxis([
    ...time.stops.take(time.stops.length - 1),
    (end, bars[at + 1].time.xAtWholeNotes(0)),
  ]);
}

/// A played bar with the axis the playhead follows through it, and the
/// seconds of each of the axis's stops on this pass.
final class _Span {
  const _Span(this.bar, this.axis, this.seconds, {required this.leaps});

  final PlayedBar bar;
  final TimeAxis axis;
  final List<double> seconds;

  /// Whether the playhead leaves the bar for one not drawn after it, so that
  /// it never stands at the bar's end.
  final bool leaps;

  /// The seconds at [fraction] of the way from stop `i - 1` to stop [i].
  double secondsOn(Timeline timeline, int i, double fraction) {
    if (fraction <= 0) {
      return seconds[i - 1];
    }
    if (fraction >= 1) {
      final end = seconds[i];
      return leaps && i == seconds.length - 1
          ? end - end * _doubleEpsilon
          : end;
    }
    final from = axis.stops[i - 1].$1.wholeNotes.toDouble();
    final to = axis.stops[i].$1.wholeNotes.toDouble();
    return timeline.secondsInto(bar, from + (to - from) * fraction);
  }
}
