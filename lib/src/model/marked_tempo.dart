/// The rule across bars for the tempo a score marks, before any tempo line.
/// See [TempoMark] and [TempoReturn]. Internal to the package.
library;

import 'measure.dart';
import 'seq.dart';
import 'time.dart';

/// A place where the marked tempo is set: the bar's index and the offset in
/// it, the tempo from there on, and whether a [TempoReturn] set it.
typedef MarkedTempo = ({int bar, Moment offset, Tempo tempo, bool returns});

/// The places that set the marked tempo, in time order. A return with no
/// mark beside it takes the tempo it names, or [Tempo.unmarked] when the
/// score marks none.
List<MarkedTempo> markedTempos(Seq<MeasureColumn> measures) {
  final first =
      measures.expand((column) => column.tempos).firstOrNull?.tempo ??
      Tempo.unmarked;
  final places = <MarkedTempo>[];
  var tempo = Tempo.unmarked;
  for (final (bar, column) in measures.indexed) {
    final marks = {for (final mark in column.tempos) mark.offset: mark.tempo};
    final returns = {
      for (final back in column.tempoReturns) back.offset: back.target,
    };
    final offsets = {...marks.keys, ...returns.keys}.toList()
      ..sort((a, b) => a.compareTo(b));
    for (final offset in offsets) {
      final target = returns[offset];
      tempo =
          marks[offset] ??
          switch (target!) {
            TempoReturnTarget.lastMarked => tempo,
            TempoReturnTarget.first => first,
          };
      places.add(
        (bar: bar, offset: offset, tempo: tempo, returns: target != null),
      );
    }
  }
  return places;
}
