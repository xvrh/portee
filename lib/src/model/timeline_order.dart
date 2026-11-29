part of 'timeline.dart';

/// Unrolls repeats, voltas and navigation into (bar index, pass) pairs,
/// where pass counts the times the bar has played, this one included.
///
/// An end repeat returns to the last start repeat, or to the bar after the
/// previous repeated section, or to the score start. It is taken until the
/// section has had its `times` passes, or the highest pass an ending that
/// goes with it lists, whichever is more. A bar under a volta plays on the
/// passes its volta lists, or as written when nothing goes back over it
/// ([_Endings]). A section being repeated ends after its end repeat, or after
/// the last bar of the endings that go with it. A [Jump] is taken once, after
/// the repeats of its bar are done. A D.S. without a [Segno] goes to the
/// start. After the jump, repeats are not taken, a bar under a volta plays
/// only if it is under the last ending of its run, and the jump's [JumpThen]
/// says whether [Fine] stops or [ToCoda] leaves for the [Coda], once. A loop
/// guard stops at 64 × bar count.
List<({int index, int pass})> _playOrder(Seq<MeasureColumn> measures) {
  final segno = measures.indexWhere(
    (c) => c.navigation.contains(const Segno()),
  );
  final coda = measures.indexWhere((c) => c.navigation.contains(const Coda()));
  final endings = _Endings(measures, segno);
  final plays = List.filled(measures.length, 0);
  final order = <({int index, int pass})>[];
  var i = 0;
  var pass = 1;
  var start = 0;
  int? sectionEnd;
  Jump? jump;
  var codaTaken = false;
  while (i < measures.length && order.length < 64 * measures.length) {
    final column = measures[i];
    if ((sectionEnd != null && i > sectionEnd) ||
        (column.repeatStart && i != start)) {
      pass = 1;
      start = i;
      sectionEnd = null;
    }
    if (jump == null ? endings.skips(i, pass) : endings.skipsAfterJump(i)) {
      i++;
      continue;
    }
    order.add((index: i, pass: ++plays[i]));
    final marks = column.navigation;
    if (jump != null) {
      if (jump.then == JumpThen.toFine && marks.contains(const Fine())) {
        break;
      }
      if (jump.then == JumpThen.toCoda &&
          marks.contains(const ToCoda()) &&
          coda >= 0 &&
          !codaTaken) {
        codaTaken = true;
        i = coda;
        continue;
      }
    } else {
      if (column.repeatEnd != null && pass < endings.passesAt(i)) {
        pass++;
        sectionEnd = endings.sectionEndAt(i);
        i = start;
        continue;
      }
      jump = marks.whereType<Jump>().firstOrNull;
      if (jump != null) {
        i = _targetOf(jump, segno);
        continue;
      }
    }
    i++;
  }
  return order;
}

/// The bar [jump] goes back to, with the segno at [segno], or none below 0.
int _targetOf(Jump jump, int segno) =>
    jump.target == JumpTarget.segno && segno >= 0 ? segno : 0;

/// A run of ending brackets that one repeated section plays through.
final class _Run {
  _Run(this.first) : last = first;

  final int first;
  int last;

  /// The highest pass its brackets list.
  int highest = 1;

  /// Whether an end repeat goes with it or a jump goes back over it. With
  /// neither there is nothing to come back for, and its bars play as written.
  bool repeated = false;
}

/// The ending brackets of a score and the end repeats that go with them.
///
/// A bracket that stops short of its end repeat, with a later ending right
/// after that repeat, holds the bars up to it. Brackets that follow each
/// other make a run, until one that lists pass 1 opens another. An end repeat
/// goes with the run over its bar, else with a run that starts after it at a
/// later pass than the first (a third ending after a repeat played three
/// times), else with the last run before it that has none, back to the last
/// start repeat. A jump back over a run repeats it as well.
final class _Endings {
  _Endings(this._measures, int segno)
    : _voltas = _reaches(_measures),
      _runs = List.filled(_measures.length, null),
      _repeats = List.filled(_measures.length, null) {
    _findRuns();
    _matchRepeats();
    _matchJumps(segno);
  }

  final Seq<MeasureColumn> _measures;

  /// The bracket each bar is under.
  final List<Volta?> _voltas;

  /// The run each bar under a bracket belongs to.
  final List<_Run?> _runs;

  /// The run each bar's end repeat goes with.
  final List<_Run?> _repeats;

  /// Whether the bar at [index] is under an ending that is not for [pass].
  bool skips(int index, int pass) =>
      (_runs[index]?.repeated ?? false) &&
      !_voltas[index]!.endings.contains(pass);

  /// Whether the bar at [index] is under an ending that is not its run's
  /// last.
  bool skipsAfterJump(int index) {
    final run = _runs[index];
    return run != null && _voltas[index] != _voltas[run.last];
  }

  /// How many passes the end repeat of the bar at [index] asks for.
  int passesAt(int index) => max(
    _measures[index].repeatEnd!.times,
    _repeats[index]?.highest ?? 0,
  );

  /// The last bar of the section that the end repeat at [index] repeats.
  int sectionEndAt(int index) => max(index, _repeats[index]?.last ?? 0);

  static List<Volta?> _reaches(Seq<MeasureColumn> measures) {
    final voltas = [for (final column in measures) column.volta];
    for (var i = 0; i < measures.length; i++) {
      final volta = measures[i].volta;
      if (volta == null || measures[i].repeatEnd != null) {
        continue;
      }
      final close = _closingRepeat(measures, i + 1);
      final first = volta.endings.firstOrNull ?? 0;
      if (close != null &&
          (measures[close + 1].volta?.endings.firstOrNull ?? 0) > first) {
        voltas.fillRange(i + 1, close + 1, volta);
      }
    }
    return voltas;
  }

  /// The first bar from [from] with an end repeat, when only bars under no
  /// volta lead to it and a bar follows it.
  static int? _closingRepeat(Seq<MeasureColumn> measures, int from) {
    for (var i = from; i + 1 < measures.length; i++) {
      if (measures[i].volta != null || measures[i].repeatStart) {
        return null;
      }
      if (measures[i].repeatEnd != null) {
        return i;
      }
    }
    return null;
  }

  void _findRuns() {
    _Run? run;
    for (var i = 0; i < _measures.length; i++) {
      final volta = _voltas[i];
      if (volta == null) {
        run = null;
        continue;
      }
      if (run == null ||
          _measures[i].repeatStart ||
          volta.endings.contains(1) && volta != _voltas[i - 1]) {
        run = _Run(i);
      }
      run
        ..last = i
        ..highest = max(run.highest, volta.endings.lastOrNull ?? 1);
      _runs[i] = run;
    }
  }

  void _matchRepeats() {
    _Run? waiting;
    for (var i = 0; i < _measures.length; i++) {
      if (_measures[i].repeatStart) {
        waiting = null;
      }
      final over = _runs[i];
      if (over != null && !over.repeated) {
        waiting = over;
      }
      if (_measures[i].repeatEnd == null) {
        continue;
      }
      final run = over ?? _goingOnAfter(i) ?? waiting;
      run?.repeated = true;
      _repeats[i] = run;
      if (identical(run, waiting)) {
        waiting = null;
      }
    }
  }

  void _matchJumps(int segno) {
    for (var i = 0; i < _measures.length; i++) {
      final jump = _measures[i].navigation.whereType<Jump>().firstOrNull;
      if (jump == null) {
        continue;
      }
      for (var under = _targetOf(jump, segno); under <= i; under++) {
        _runs[under]?.repeated = true;
      }
    }
  }

  /// The run that starts right after the bar at [index] at a later pass than
  /// the first.
  _Run? _goingOnAfter(int index) {
    final next = index + 1;
    return next < _measures.length &&
            _runs[next] != null &&
            !_voltas[next]!.endings.contains(1)
        ? _runs[next]
        : null;
  }
}
