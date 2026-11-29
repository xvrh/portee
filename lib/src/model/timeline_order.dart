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

/// Whether [a] and [b] list the same passes, however their brackets are
/// drawn.
bool _samePasses(Volta? a, Volta? b) =>
    a == null || b == null ? a == b : Volta(a.endings) == Volta(b.endings);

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
/// A bracket that stops short of its end repeat, with the next ending right
/// after that repeat, holds the bars up to it, when it lists pass 1 or
/// follows a bracket that closes with an end repeat. Brackets that follow
/// each other make a run, until one that lists pass 1 follows one that does
/// not, or one that closes with an end repeat. An end repeat goes with the
/// run over its bar, else with a run that starts after it no earlier than the
/// repeat's last pass (a third ending after a repeat played three times),
/// else with the last run before it that has none. It goes back over every
/// run since the last start repeat, and a jump back over a run repeats it as
/// well.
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
    return run != null && !_samePasses(_voltas[index], _voltas[run.last]);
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
    var start = 0;
    for (var i = 0; i < measures.length; i++) {
      final volta = measures[i].volta;
      if (i > 0 && !_samePasses(volta, measures[i - 1].volta)) {
        start = i;
      }
      if (volta == null || measures[i].repeatEnd != null) {
        continue;
      }
      final reached =
          volta.endings.contains(1) ||
          start > 0 &&
              voltas[start - 1] != null &&
              measures[start - 1].repeatEnd != null;
      final close = reached ? _closingRepeat(measures, i + 1) : null;
      if (close != null &&
          measures[close + 1].volta?.endings.firstOrNull ==
              (volta.endings.lastOrNull ?? 0) + 1) {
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
      if (run == null || _measures[i].repeatStart || _opensAnew(i)) {
        run = _Run(i);
      }
      run
        ..last = i
        ..highest = max(run.highest, volta.endings.lastOrNull ?? 1);
      _runs[i] = run;
    }
  }

  /// Whether the bracket at [index], right after another, opens endings of
  /// its own. Two brackets that both list pass 1 are one first ending drawn in
  /// two, unless an end repeat closes the first.
  bool _opensAnew(int index) {
    final volta = _voltas[index]!;
    final before = _voltas[index - 1]!;
    return volta != before &&
        volta.endings.contains(1) &&
        (!before.endings.contains(1) || _measures[index - 1].repeatEnd != null);
  }

  void _matchRepeats() {
    // Since the last start repeat, the runs no end repeat has gone back over.
    final waiting = <_Run>[];
    for (var i = 0; i < _measures.length; i++) {
      if (_measures[i].repeatStart) {
        waiting.clear();
      }
      final over = _runs[i];
      if (over != null &&
          !over.repeated &&
          !identical(over, waiting.lastOrNull)) {
        waiting.add(over);
      }
      if (_measures[i].repeatEnd == null) {
        continue;
      }
      final run = over ?? _goingOnAfter(i) ?? waiting.lastOrNull;
      run?.repeated = true;
      _repeats[i] = run;
      for (final passed in waiting) {
        passed.repeated = true;
      }
      waiting.clear();
    }
  }

  /// A jump under an ending for a later pass is not one the first time
  /// through reaches, so it repeats nothing.
  void _matchJumps(int segno) {
    for (var i = 0; i < _measures.length; i++) {
      final jump = _measures[i].navigation.whereType<Jump>().firstOrNull;
      if (jump == null || !(_voltas[i]?.endings.contains(1) ?? true)) {
        continue;
      }
      for (var under = _targetOf(jump, segno); under <= i; under++) {
        _runs[under]?.repeated = true;
      }
    }
  }

  /// The run that starts right after the end repeat at [index] and lists no
  /// pass before the repeat's last.
  _Run? _goingOnAfter(int index) {
    final next = index + 1;
    return next < _measures.length &&
            _runs[next] != null &&
            (_voltas[next]!.endings.firstOrNull ?? 0) >=
                _measures[index].repeatEnd!.times
        ? _runs[next]
        : null;
  }
}
