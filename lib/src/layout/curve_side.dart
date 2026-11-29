/// Which side of its notes a slur or a trill line goes. Not exported.
library;

import '../model/model.dart';

import 'bar_space.dart';
import 'beams.dart';
import 'chords.dart';

/// The side [spanner] is drawn on, in every bar of [bars], the bars it
/// crosses. It is one side for all of them: two bars that each chose by
/// their own stems would leave a slur over the barline room in neither.
///
/// A slur the file places goes there. Otherwise, where its staff has two
/// voices in one of [bars], its voice decides, above for voices one and
/// three and below for two and four, which is the side of its stems. With
/// one voice it goes below when every stem under it points up, and above
/// otherwise.
Side curveSide(Spanner spanner, Iterable<MeasureView> bars) =>
    switch (spanner.kind) {
      Slur(:final side) => switch (side) {
        SlurSide.above => Side.above,
        SlurSide.below => Side.below,
        SlurSide.auto => _unplacedSide(spanner, bars),
      },
      Hairpin() ||
      OctaveLine() ||
      PedalLine() ||
      TrillLine() ||
      TempoLine() ||
      Glissando() => Side.above,
    };

/// The sides already asked for, by score. A score is immutable and a side
/// reads no style, so laying it out again works none out.
final _sides = Expando<Map<Spanner, Side>>('curve sides');

/// [curveSide] of each spanner of [score], over all the bars it crosses.
Side Function(Spanner) curveSidesOf(Score score) {
  final sides = _sides[score] ??= Map.identity();
  return (spanner) => sides[spanner] ??= curveSide(spanner, [
    for (
      var i = score.indexOf(spanner.first.measure);
      i <= score.indexOf(spanner.last.measure);
      i++
    )
      score.measureView(score.measures[i].id),
  ]);
}

Side _unplacedSide(Spanner spanner, Iterable<MeasureView> bars) {
  var allUp = true;
  for (final bar in bars) {
    for (final staff in bar.staves) {
      if (staff.source.staff != spanner.staff) {
        continue;
      }
      if (staff.voices.length >= 2) {
        final voice = spanner.voice ?? VoiceSlot.one;
        return voice.stemsUp ? Side.above : Side.below;
      }
      allUp =
          allUp &&
          _stemsUnder(spanner, bar, staff).every((side) => side == StemSide.up);
    }
  }
  return allUp ? Side.below : Side.above;
}

/// The stem sides of the chords of [staff] that [spanner] covers in [bar]. A
/// whole note counts with the side its stem would take.
Iterable<StemSide> _stemsUnder(
  Spanner spanner,
  MeasureView bar,
  StaffView staff,
) sync* {
  final id = bar.column.id;
  final from = id == spanner.first.measure ? spanner.first.offset : Moment.zero;
  final to = id == spanner.last.measure ? spanner.last.offset : null;
  for (final voice in staff.voices) {
    final beamed = beamStemSides(voice, staff);
    for (final timed in voice.events) {
      if (timed.event is ChordEvent &&
          timed.onset + timed.duration > from &&
          (to == null || timed.onset <= to)) {
        yield drawnStemSide(timed, staff, beamed);
      }
    }
  }
}
