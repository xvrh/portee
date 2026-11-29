/// The rule across bars for measure-repeat signs. See [MeasureRepeat].
library;

import 'measure.dart';
import 'seq.dart';

/// Whether the sign on staff [staff] of bar [bar] stands: it has the bars
/// it repeats, they have its length, and a half of a two-bar repeat sits
/// next to its other half, which stands too, with no layout break before
/// the second half. True for a bar with no sign.
bool measureRepeatStands(Seq<MeasureColumn> measures, int bar, int staff) {
  bool alone(int i) {
    final sign = measures[i].staves[staff].measureRepeat;
    return sign == null ||
        i >= sign.bars && measures[i - sign.bars].length == measures[i].length;
  }

  MeasureRepeat? at(int i) => i >= 0 && i < measures.length
      ? measures[i].staves[staff].measureRepeat
      : null;

  return switch (at(bar)) {
    null => true,
    MeasureRepeat.oneBar => alone(bar),
    MeasureRepeat.twoBarsFirst =>
      at(bar + 1) == MeasureRepeat.twoBarsSecond &&
          measures[bar + 1].breakBefore == null &&
          alone(bar) &&
          alone(bar + 1),
    MeasureRepeat.twoBarsSecond =>
      at(bar - 1) == MeasureRepeat.twoBarsFirst &&
          measures[bar].breakBefore == null &&
          alone(bar - 1) &&
          alone(bar),
  };
}

/// The bar whose notes each bar of staff [staff] plays.
List<int> playedBars(Seq<MeasureColumn> measures, int staff) {
  final played = List<int>.filled(measures.length, 0);
  for (var bar = 0; bar < measures.length; bar++) {
    final sign = measures[bar].staves[staff].measureRepeat;
    played[bar] = sign != null && measureRepeatStands(measures, bar, staff)
        ? played[bar - sign.bars]
        : bar;
  }
  return played;
}
