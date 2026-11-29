import '../model/model.dart';

import 'system_layout.dart';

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
