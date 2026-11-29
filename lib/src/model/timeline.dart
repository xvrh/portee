/// The timeline: when every note of a score sounds.
///
/// The repeats are unrolled into a play order and the tempo is folded over
/// it. Each played bar's notes are then struck, in exact quarters and in
/// seconds, a tie chain as one attack.
library;

import 'dart:math';

import 'events.dart';
import 'marked_tempo.dart';
import 'measure.dart';
import 'measure_repeats.dart';
import 'refs.dart';
import 'rules.dart';
import 'score.dart';
import 'seq.dart';
import 'stable_sort.dart';
import 'ties.dart';
import 'time.dart';
import 'views.dart';
import 'voice_walk.dart';

part 'timeline_attacks.dart';
part 'timeline_order.dart';
part 'timeline_tempo.dart';

/// When every note of a score sounds. Immutable.
final class Timeline {
  /// The timeline of [score], repeats and jumps taken, every part included,
  /// hidden ones too.
  ///
  /// A staff's bar under a measure-repeat sign plays the notes of the bar
  /// the sign repeats, at its own place in the play order, and its attacks
  /// name those written notes.
  factory Timeline(Score score) => _Unrolling(score).run();

  Timeline._(this.attacks, this._played, this.totalSeconds);

  /// Every attack of every note, by onset, then in staff and voice order.
  final List<Attack> attacks;

  /// How long it plays, in seconds.
  final double totalSeconds;

  final List<_Bar> _played;

  /// The bars in the order they play.
  List<PlayedBar> get bars => [for (final bar in _played) bar.played];

  /// The index of the bar playing at [seconds], or null outside
  /// `[0, totalSeconds)`.
  int? _playingIndex(double seconds) {
    if (seconds < 0) {
      return null;
    }
    final at = _partition(
      _played.length,
      (i) => _played[i].played.end > seconds,
    );
    return at == _played.length ? null : at;
  }

  /// Events playing at [seconds], one per voice, for highlighting. An
  /// event plays for its notated length, and a rest plays like a note, so
  /// the reader keeps their place through it. The result includes events
  /// on hidden staves, because a hidden part plays.
  List<EventRef> playingAt(double seconds) {
    final at = _playingIndex(seconds);
    if (at == null) {
      return const [];
    }
    final bar = _played[at];
    final voices = <(StaffId, VoiceSlot)>{};
    return [
      for (final TimedEvent(:onset, :duration, :voice, :ref) in bar.events)
        if (bar.secondsAt(onset) <= seconds &&
            seconds < bar.secondsAt(onset + duration) &&
            voices.add((ref.staff, voice)))
          ref,
    ];
  }

  /// Each bar's passes, in the order they play.
  late final Map<MeasureId, List<_Bar>> _passes = () {
    final passes = <MeasureId, List<_Bar>>{};
    for (final bar in _played) {
      (passes[bar.played.measure] ??= []).add(bar);
    }
    return passes;
  }();

  /// When [point] is reached on [pass] through its bar, which counts as
  /// [PlayedBar.pass] does: the first time through by default. Null when the
  /// bar plays fewer times, or never.
  double? secondsAt(ScorePoint point, {int pass = 1}) {
    final passes = _passes[point.measure] ?? const [];
    if (pass < 1 || pass > passes.length) {
      return null;
    }
    final bar = passes[pass - 1];
    return point.offset < Moment.zero + bar.column.length
        ? bar.secondsAt(point.offset)
        : null;
  }

  /// When playback is [offset] into [bar], one of [bars], on that bar's own
  /// pass. [offset] is in whole notes from the downbeat, as
  /// [PlaybackPoint.offset] is, not in quarters as [PlayedBar.length] is: it
  /// runs from 0 to a quarter of [PlayedBar.length]. It undoes [pointAt]: the
  /// offset is a double, so it reaches every moment between onsets.
  double secondsInto(PlayedBar bar, double offset) =>
      _played[bar.index].secondsAtWholes(offset);

  /// Where playback is at [seconds], for drawing a playhead. It is the
  /// inverse of the clock that times every note, on every pass, so it
  /// follows fermatas, tempo lines and tempo marks inside a bar. It undoes
  /// [secondsAt] on every pass, and [secondsInto]. Null outside
  /// `[0, totalSeconds)`. The instant a bar starts belongs to that bar.
  PlaybackPoint? pointAt(double seconds) {
    final at = _playingIndex(seconds);
    if (at == null) {
      return null;
    }
    final bar = _played[at];
    return PlaybackPoint(
      bar: bar.played,
      offset: bar.wholesAt(seconds),
      next: at + 1 < _played.length ? _played[at + 1].played : null,
    );
  }
}

/// One pass through a bar.
final class PlayedBar {
  /// Pass [pass] through [measure], the [index]th bar to play.
  const PlayedBar({
    required this.index,
    required this.measure,
    required this.pass,
    required this.onset,
    required this.length,
    required this.start,
    required this.end,
  });

  /// Where it comes in [Timeline.bars].
  final int index;

  /// The bar that plays. `Score.barNumberOf` gives its printed number.
  final MeasureId measure;

  /// How many times the bar has played, counting this time: 1 for the
  /// first time through.
  final int pass;

  /// Quarters from the start of the timeline to its downbeat, exact.
  final Fraction onset;

  /// Its length in quarters.
  final Fraction length;

  /// Seconds from the start of the timeline to its downbeat.
  final double start;

  /// Seconds to where it stops, which is where the next bar starts.
  final double end;
}

/// One note struck.
final class Attack {
  /// An attack of [note] in [bar].
  const Attack({
    required this.note,
    required this.bar,
    required this.onset,
    required this.duration,
    required this.start,
    required this.end,
    required this.key,
    this.cents = 0,
    this.tied = const [],
  });

  /// The note struck, which `NoteRef.event` places in the score and on its
  /// staff. A grace note is named through its principal's event, as its head
  /// is drawn.
  final NoteRef note;

  /// The notes its ties hold it on through, in order; they are not struck.
  final List<NoteRef> tied;

  /// The bar it is struck in.
  final PlayedBar bar;

  /// Quarters from the start of the timeline, exact.
  final Fraction onset;

  /// How long it holds, in quarters, ties included.
  final Fraction duration;

  /// Seconds from the start of the timeline.
  final double start;

  /// Seconds from the start of the timeline to where it ends.
  final double end;

  /// MIDI key 0–127.
  final int key;

  /// 0 or 50, the cents above [key] for a quarter tone.
  final int cents;
}

/// Where playback is at one moment of a timeline.
final class PlaybackPoint {
  /// A point [offset] whole notes into [bar], with the [next] bar to play.
  const PlaybackPoint({required this.bar, required this.offset, this.next});

  /// The bar being played, with its pass.
  final PlayedBar bar;

  /// The bar that plays after [bar], or null when [bar] plays last. After a
  /// repeat it is the bar the repeat returns to.
  final PlayedBar? next;

  /// How far into the bar, in whole notes from its downbeat. A double, not
  /// a [Moment], because a playhead moves continuously between onsets.
  final double offset;
}

/// A played bar with what plays in it.
final class _Bar {
  const _Bar(this.played, this.column, this.clock, this.events, this.chords);

  final PlayedBar played;
  final MeasureColumn column;
  final _Clock clock;

  /// Every event, rests too, in staff, voice and time order.
  final List<TimedEvent> events;

  /// The chords, each staff's in time order.
  final List<_Chord> chords;

  double secondsAt(Moment offset) => played.start + clock.at(offset);

  double secondsAtWholes(double offset) =>
      played.start + clock.atWholes(offset);

  /// Whole notes into the bar at [seconds] of the timeline.
  double wholesAt(double seconds) => clock.wholesAt(seconds - played.start);
}

/// One unrolling of a score, bar by played bar.
final class _Unrolling {
  _Unrolling(this.score)
    : signs = _Signs(score),
      time = _BarStarts(score),
      parts = {
        for (final part in score.parts)
          for (final staff in part.staves) staff.id: part,
      };

  final Score score;
  final _Signs signs;
  final _BarStarts time;
  final Map<StaffId, Part> parts;
  late final _TempoMap tempo = _TempoMap(score, time);
  final List<_Bar> bars = [];
  final List<_Sounding> sounding = [];

  /// The note a tie holds on into a later bar, by that bar's index among the
  /// played ones and the note the tie lands on there.
  final Map<(int, NoteId), _Sounding> held = {};

  Timeline run() {
    var onset = Fraction.zero;
    var seconds = 0.0;
    for (final (:index, :pass) in _playOrder(score.measures)) {
      final bar = _bar(index, pass, onset, seconds);
      bars.add(bar);
      onset += bar.column.length.wholeNotes;
      seconds = bar.played.end;
    }
    for (final (k, bar) in bars.indexed) {
      _strike(bar, bars.elementAtOrNull(k + 1));
    }
    return Timeline._(
      stableSorted([
        for (final note in sounding)
          if (!note.absorbed) note.attack(),
      ], (a, b) => a.onset.compareTo(b.onset)),
      bars,
      seconds,
    );
  }

  /// The bar at [index] as it plays on [pass], from [onset] whole notes and
  /// [seconds] into the timeline.
  _Bar _bar(int index, int pass, Fraction onset, double seconds) {
    final column = score.measures[index];
    final (:events, :chords, :holds) = _contentOf(score.measures, signs, index);
    final clock = _Clock(
      tempo,
      Moment.zero + time.startOf(index),
      column.length,
      holds,
    );
    return _Bar(
      PlayedBar(
        index: bars.length,
        measure: column.id,
        pass: pass,
        onset: onset * _quartersPerWhole,
        length: column.length.wholeNotes * _quartersPerWhole,
        start: seconds,
        end: seconds + clock.at(Moment.zero + column.length),
      ),
      column,
      clock,
      events,
      chords,
    );
  }

  /// Strikes what [bar] plays, holding on the notes a tie reaches. [next] is
  /// the bar played after it.
  void _strike(_Bar bar, _Bar? next) {
    final k = bar.played.index;
    final struck = <NoteId, _Sounding>{};
    final fresh = <NoteId>{};
    for (final chord in bar.chords) {
      final instrument = parts[chord.timed.ref.staff]!.instrument;
      for (final strike in _strikes(chord, bar.column)) {
        final (:note, :ref, :onset, :length) = strike;
        final end = onset + length;
        var holding = held.remove((k, note.id));
        if (holding == null) {
          final (key, cents) = _key(note, instrument);
          holding = _Sounding(ref, bar, onset, end, key, cents);
          sounding.add(holding);
          fresh.add(note.id);
        } else {
          holding.holdOn(ref, bar, end);
        }
        struck[note.id] = holding;
      }
    }
    _join(_links(bar, next), struck, fresh, k);
  }

  /// Joins the notes [struck] in the bar played [k]th that [links] tie: those
  /// [fresh] in the bar into one attack, the others onto the next bar's.
  void _join(
    List<TieLink> links,
    Map<NoteId, _Sounding> struck,
    Set<NoteId> fresh,
    int k,
  ) {
    // In the order the tied notes sound, which their attack names them in.
    for (final link in stableSorted(
      [
        for (final link in links)
          if (link.to != null && !link.crosses) link,
      ],
      (a, b) => struck[a.to!.note]!.onset.compareTo(struck[b.to!.note]!.onset),
    )) {
      if (!fresh.contains(link.to!.note)) {
        continue;
      }
      final from = struck[link.from.note]!.chain;
      final to = struck[link.to!.note]!.chain;
      if (from != to) {
        // A grace note may tie into a note of another voice that already
        // sounds, which then holds the grace.
        to.onset < from.onset ? to.absorb(from) : from.absorb(to);
      }
    }
    for (final link in links) {
      if (link.to case final to? when link.crosses) {
        held[(k + 1, to.note)] = struck[link.from.note]!.chain;
      }
    }
  }

  List<TieLink> _links(_Bar bar, _Bar? next) => tieLinks(
    [for (final chord in bar.chords) chord.timed],
    bar.column.length,
    next: next == null ? const [] : next.chords.map((chord) => chord.timed),
    samePart: (a, b) => parts[a] == parts[b],
    jumps: (staff) => next != null && !_follows(bar, next, staff),
  );

  /// Whether [staff] plays in [next] what is written after what it plays in
  /// [bar].
  bool _follows(_Bar bar, _Bar next, StaffId staff) {
    final k = score.staves.indexWhere((other) => other.id == staff);
    int written(_Bar of) => signs.played(score.indexOf(of.column.id), k);
    return written(next) == written(bar) + 1;
  }
}

final Fraction _quartersPerWhole = Fraction(4);

/// The first index in `[0, length)` where [reached] holds, given that it
/// holds from some index on, or [length] when it never does.
int _partition(int length, bool Function(int i) reached) {
  var low = 0;
  var high = length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (reached(mid)) {
      high = mid;
    } else {
      low = mid + 1;
    }
  }
  return low;
}
