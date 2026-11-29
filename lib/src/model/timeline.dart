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
import 'pitch.dart';
import 'refs.dart';
import 'rules.dart';
import 'score.dart';
import 'seq.dart';
import 'stable_sort.dart';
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

  const Timeline._(this.attacks, this._played, this.totalSeconds);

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

  /// When [point] is first reached. Null when its bar never plays.
  double? secondsAt(ScorePoint point) {
    for (final bar in _played) {
      if (bar.column.id == point.measure &&
          point.offset < Moment.zero + bar.column.length) {
        return bar.secondsAt(point.offset);
      }
    }
    return null;
  }

  /// Where playback is at [seconds], for drawing a playhead. It is the
  /// inverse of the clock that times every note, on every pass, so it
  /// follows fermatas, tempo lines and tempo marks inside a bar. On the
  /// first pass it undoes [secondsAt]. Null outside `[0, totalSeconds)`.
  /// The instant a bar starts belongs to that bar.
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

  /// Whole notes into the bar at [seconds] of the timeline.
  double wholesAt(double seconds) => clock.wholesAt(seconds - played.start);
}

/// A tie from one voice waits under its staff, voice and tone.
typedef _TieLane = (StaffId, VoiceSlot, Tone);

/// Where a tie goes on: the played bar's index and the offset in it.
typedef _Onward = (int, Moment);

/// One unrolling of a score, bar by played bar.
final class _Unrolling {
  _Unrolling(this.score)
    : signs = _Signs(score),
      time = _BarStarts(score),
      instruments = {
        for (final part in score.parts)
          for (final staff in part.staves) staff.id: part.instrument,
      };

  final Score score;
  final _Signs signs;
  final _BarStarts time;
  final Map<StaffId, Instrument> instruments;
  late final _TempoMap tempo = _TempoMap(score, time);
  final List<_Bar> bars = [];
  final List<_Sounding> sounding = [];

  /// The tie waiting in each lane, with the note it holds on and where.
  final Map<_TieLane, (_Sounding, _Onward)> ties = {};

  Timeline run() {
    var onset = Fraction.zero;
    var seconds = 0.0;
    for (final (:index, :pass) in _playOrder(score.measures)) {
      final bar = _bar(index, pass, onset, seconds);
      bars.add(bar);
      _strike(bar);
      onset += bar.column.length.wholeNotes;
      seconds = bar.played.end;
    }
    return Timeline._(
      stableSorted([
        for (final note in sounding) note.attack(),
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
      _inTimeOrder(chords),
    );
  }

  /// Strikes what [bar] plays, holding on the notes a tie reaches.
  void _strike(_Bar bar) {
    final k = bar.played.index;
    _landAcrossVoices(
      ties,
      (tie) => tie.$2,
      (k, Moment.zero),
      (staff, voice, tone, tiedInVoice) =>
          _landing(bar, staff, voice, tone, Moment.zero, tiedInVoice),
    );
    for (final chord in bar.chords) {
      final TimedEvent(:voice, ref: EventRef(:staff)) = chord.timed;
      for (final strike in _strikes(chord, bar.column)) {
        final (:note, :ref, :onset, :length) = strike;
        final end = onset + length;
        final lane = (staff, voice, note.tone);
        final _Sounding held;
        if (ties[lane] case (final waiting, final at) when at == (k, onset)) {
          ties.remove(lane);
          held = waiting..holdOn(ref, bar, onset, end);
        } else {
          final (key, cents) = _key(note, instruments[staff]!);
          held = _Sounding(ref, bar, onset, end, key, cents);
          sounding.add(held);
        }
        if (note.tie) {
          final on = end == Moment.zero + bar.column.length
              ? (k + 1, Moment.zero)
              : (k, end);
          final into = on.$1 == k
              ? _landing(
                  bar,
                  staff,
                  voice,
                  note.tone,
                  end,
                  (slot) => _tiesAt(bar, staff, slot, note.tone, end),
                )
              : voice;
          ties[(staff, into, note.tone)] = (held, on);
        }
      }
    }
  }

  /// The voice of [staff] whose head of [tone] at [at] of [bar] a tie from
  /// [voice] lands on ([tieLanding]), or [voice] when none is.
  /// [tiedInVoice] says whether a voice's own tie lands on its head.
  VoiceSlot _landing(
    _Bar bar,
    StaffId staff,
    VoiceSlot voice,
    Tone tone,
    Moment at,
    bool Function(VoiceSlot slot) tiedInVoice,
  ) =>
      tieLanding(voice, [
        for (final chord in bar.chords)
          if (chord.timed
              case TimedEvent(
                :final onset,
                voice: final slot,
                ref: EventRef(staff: final on),
              )
              when on == staff &&
                  onset == at &&
                  headOfTone(chord.event, tone) != null)
            (slot: slot, head: slot, tiedInVoice: tiedInVoice(slot)),
      ]) ??
      voice;

  /// Whether a chord of [slot] that ends at [at] ties [tone] on.
  bool _tiesAt(
    _Bar bar,
    StaffId staff,
    VoiceSlot slot,
    Tone tone,
    Moment at,
  ) => bar.chords.any(
    (chord) =>
        chord.timed.ref.staff == staff &&
        chord.timed.voice == slot &&
        chord.timed.onset + chord.timed.duration == at &&
        (headOfTone(chord.event, tone)?.tie ?? false),
  );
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

/// [chords] with each staff's chords in time order. A staff's voices keep
/// their order at one time, and the staves keep theirs, so a tie into
/// another voice of its staff is waiting by the time its head plays.
List<_Chord> _inTimeOrder(List<_Chord> chords) {
  final ordered = <_Chord>[];
  for (var from = 0; from < chords.length;) {
    final staff = chords[from].timed.ref.staff;
    var to = from + 1;
    while (to < chords.length && chords[to].timed.ref.staff == staff) {
      to++;
    }
    ordered.addAll(
      stableSorted(
        chords.sublist(from, to),
        (a, b) => a.timed.onset.compareTo(b.timed.onset),
      ),
    );
    from = to;
  }
  return ordered;
}

/// Moves each tie of [waiting] that [goesOn] at [at] to the lane of the voice
/// it lands in there, by [landsIn], which is told whether a voice's own tie
/// lands on its head.
void _landAcrossVoices<T>(
  Map<_TieLane, T> waiting,
  _Onward Function(T tie) goesOn,
  _Onward at,
  VoiceSlot Function(
    StaffId staff,
    VoiceSlot voice,
    Tone tone,
    bool Function(VoiceSlot slot) tiedInVoice,
  )
  landsIn,
) {
  if (waiting.isEmpty) {
    return;
  }
  final arriving = [
    for (final MapEntry(:key, :value) in waiting.entries)
      if (goesOn(value) == at) key,
  ];
  final moves = <(_TieLane, VoiceSlot)>[];
  for (final lane in arriving) {
    final (staff, voice, tone) = lane;
    final lands = landsIn(
      staff,
      voice,
      tone,
      (slot) => arriving.contains((staff, slot, tone)),
    );
    if (lands != voice) {
      moves.add((lane, lands));
    }
  }
  for (final ((staff, voice, tone), lands) in moves) {
    if (waiting.remove((staff, voice, tone)) case final T tie) {
      waiting[(staff, lands, tone)] = tie;
    }
  }
}
