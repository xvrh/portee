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
/// mark beside it takes the tempo it names, which is [Tempo.unmarked] where
/// none is marked.
List<MarkedTempo> markedTempos(Seq<MeasureColumn> measures) {
  final opening = _openingTempo(measures);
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
            TempoReturnTarget.first => opening,
          };
      places.add(
        (bar: bar, offset: offset, tempo: tempo, returns: target != null),
      );
    }
  }
  return places;
}

/// The tempo the score opens with: the first mark of its first bar, or after
/// a pickup the mark that starts the second, else [Tempo.unmarked]. A mark
/// further on belongs to a later section.
Tempo _openingTempo(Seq<MeasureColumn> measures) {
  final head = measures.firstOrNull;
  if (head == null) {
    return Tempo.unmarked;
  }
  final mark =
      head.tempos.firstOrNull ??
      (head.length < head.meter.length && measures.length > 1
          ? measures[1].tempos.where((mark) => mark.offset.isZero).firstOrNull
          : null);
  return mark?.tempo ?? Tempo.unmarked;
}
