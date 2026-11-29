/// Playback: when every note of a score sounds.
///
/// The score is compiled bar by bar into notes in whole-note time. Then the
/// repeats are unrolled into a play order, the tempo is folded over it, and
/// each played bar's notes are placed in seconds, tie chains merged across
/// the bars as they are played.
library;

import 'dart:math';

import 'events.dart';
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

part 'playback_attacks.dart';
part 'playback_legato.dart';
part 'playback_order.dart';
part 'playback_tempo.dart';

/// Compiles a score's playback.
final class PlaybackCompiler {
  /// Makes a compiler.
  PlaybackCompiler();

  /// What bar [index] plays. A staff under a measure-repeat sign plays the
  /// chords and fermatas of the bar the sign repeats on that staff, and
  /// keeps its own whole-bar rest as the event playing, so the sheet marks
  /// the sign.
  _Fragment _played(Seq<MeasureColumn> measures, _Signs signs, int index) {
    final column = measures[index];
    final own = _compileBar(column);
    final from = <StaffId, MeasureColumn>{
      for (final (k, staff) in column.staves.indexed)
        if (signs.played(index, k) case final bar when bar != index)
          staff.staff: measures[bar],
    };
    if (from.isEmpty) {
      return own;
    }
    final chords = <_Chord>[];
    List<(Moment, Moment)> held(_Fragment of, bool Function(StaffId) on) => [
      for (final timed in of.events)
        if (on(timed.ref.staff) && holdsPause(timed.event.articulations))
          (timed.onset, timed.onset + timed.duration),
    ];
    final holds = held(own, (staff) => !from.containsKey(staff));
    for (final staff in column.staves) {
      final source = from[staff.staff];
      final fragment = source == null ? own : _compileBar(source);
      chords.addAll(
        fragment.chords.where((c) => c.timed.ref.staff == staff.staff),
      );
      if (source != null) {
        holds.addAll(held(fragment, (id) => id == staff.staff));
      }
    }
    return _Fragment(own.events, chords, holds);
  }

  /// The chord with graces that plays right after [chord] in its voice, with
  /// the index of its window: later in window [k], whose [heard] chords
  /// hold it, or at the start of the window after, the next bar played.
  /// Null when the next chord has no graces or one lone appoggiatura,
  /// which leans on its own beat, when a rest or a gap comes first, or when
  /// [chord] ties on.
  (int, _Chord)? _gracedAfter(
    _Chord chord,
    List<_Window> windows,
    int k,
    List<_Chord> heard,
    Seq<MeasureColumn> measures,
    _Signs signs,
  ) {
    final TimedEvent(:onset, :duration, :voice, ref: EventRef(:staff)) =
        chord.timed;
    if (chord.event.notes.any((note) => note.tie)) {
      return null;
    }
    final end = onset + duration;
    _Chord? graced(Iterable<_Chord> chords, Moment at) {
      final next = chords
          .where(
            (c) =>
                c.timed.ref.staff == staff &&
                c.timed.voice == voice &&
                c.timed.onset == at,
          )
          .firstOrNull;
      final graces = next?.event.graces ?? const Seq<GraceChord>.empty();
      final leans =
          graces.length == 1 && graces.single.kind == GraceKind.appoggiatura;
      return graces.isEmpty || leans ? null : next;
    }

    if (end != Moment.zero + measures[windows[k].index].length) {
      return switch (graced(heard, end)) {
        final next? => (k, next),
        null => null,
      };
    }
    if (k + 1 == windows.length || windows[k + 1].from != Moment.zero) {
      return null;
    }
    return switch (graced(
      _played(measures, signs, windows[k + 1].index).chords,
      Moment.zero,
    )) {
      final next? => (k + 1, next),
      null => null,
    };
  }

  /// Compiles [score] into a script, playing what [options] asks.
  ///
  /// A staff's bar under a measure-repeat sign plays the notes of the bar
  /// the sign repeats, at its own place in the play order, so on every pass
  /// of a repeat and under a volta too. Each note plays with the slur and
  /// trill line of the note it repeats.
  PlaybackScript compile(
    Score score, [
    PlaybackOptions options = const PlaybackOptions(),
  ]) {
    final measures = score.measures;
    final time = _Timeline(score);
    final signs = _Signs(score);
    final tempo = _TempoMap(score, time);
    final (:channels, :sounds) = _soundSetup(score, options);
    final trills = _trillSpans(score, time);
    final slurs = _slurSpans(score, time);
    final glissandi = _glideTargets(score);
    final windows = options.from == null && options.to == null
        ? [
            for (final (:index, :pass) in _playOrder(measures))
              (
                index: index,
                pass: pass,
                from: Moment.zero,
                to: Moment.zero + measures[index].length,
              ),
          ]
        : _range(score, options.from, options.to);
    final timeline = <_Bar>[];
    final sounding = <_Sounding>[];
    // In each lane, the window and onset of the note a tie goes on to, with
    // the note it holds and whether the chord it goes on from trills.
    final ties = <(StaffId, VoiceSlot, Tone), (_Sounding, (int, Moment))>{};
    final trilledTies = <(StaffId, VoiceSlot, Tone), ((int, Moment), bool)>{};
    // The window and chord of each grace chord a trill before it played.
    final closed = <(int, EventRef)>{};
    var seconds = 0.0;
    for (final (k, (:index, :pass, :from, :to)) in windows.indexed) {
      final column = measures[index];
      final fragment = _played(measures, signs, index);
      final clock = _Clock(
        tempo,
        Moment.zero + time.startOf(index),
        column.length,
        fragment.holds,
      );
      final start = seconds;
      seconds += clock.at(to) - clock.at(from);
      bool plays(TimedEvent timed) =>
          sounds.containsKey(timed.ref.staff) &&
          from <= timed.onset &&
          timed.onset < to;
      final bar = _Bar(
        PlayedBar(
          measure: column.id,
          pass: pass,
          start: start,
          end: seconds,
        ),
        from: from,
        to: to,
        clock: clock,
        heard: _inTimeOrder([
          for (final chord in fragment.chords)
            if (plays(chord.timed)) chord,
        ]),
        playing: fragment.events.where(plays).toList(),
      );
      timeline.add(bar);
      (int, Moment) tiedOn(Moment end) =>
          end == Moment.zero + column.length ? (k + 1, Moment.zero) : (k, end);
      // The voice of [staff] whose head of [tone] at [at] of this window a
      // tie from [voice] lands on ([tieLanding]), or [voice] when none is.
      // [tiedInVoice] says whether a voice's own tie lands on its head.
      VoiceSlot landsIn(
        StaffId staff,
        VoiceSlot voice,
        Tone tone,
        Moment at,
        bool Function(VoiceSlot slot) tiedInVoice,
      ) =>
          tieLanding(voice, [
            for (final other in bar.heard)
              if (other.timed
                  case TimedEvent(
                    :final onset,
                    voice: final slot,
                    ref: EventRef(staff: final on),
                  )
                  when on == staff &&
                      onset == at &&
                      headOfTone(other.event, tone) != null)
                (slot: slot, head: slot, tiedInVoice: tiedInVoice(slot)),
          ]) ??
          voice;
      // A voice's chord that ends at [at] ties [tone] on.
      bool Function(VoiceSlot slot) tiesAt(
        StaffId staff,
        Tone tone,
        Moment at,
      ) =>
          (slot) => bar.heard.any(
            (other) =>
                other.timed.ref.staff == staff &&
                other.timed.voice == slot &&
                other.timed.onset + other.timed.duration == at &&
                (headOfTone(other.event, tone)?.tie ?? false),
          );
      // The tie into this window waits, from the bar before, in the lane
      // of its own voice. It moves to the voice it lands in.
      VoiceSlot landsAtStart(
        StaffId staff,
        VoiceSlot voice,
        Tone tone,
        bool Function(VoiceSlot slot) tiedInVoice,
      ) => landsIn(staff, voice, tone, Moment.zero, tiedInVoice);
      _landAcrossVoices(ties, (tie) => tie.$2, (k, Moment.zero), landsAtStart);
      _landAcrossVoices(
        trilledTies,
        (tie) => tie.$1,
        (k, Moment.zero),
        landsAtStart,
      );
      // The lane a tie from [voice] that goes on at [on] waits in.
      (StaffId, VoiceSlot, Tone) laneOn(
        StaffId staff,
        VoiceSlot voice,
        Tone tone,
        (int, Moment) on,
      ) => (
        staff,
        on.$1 == k
            ? landsIn(staff, voice, tone, on.$2, tiesAt(staff, tone, on.$2))
            : voice,
        tone,
      );
      for (final chord in bar.heard) {
        final TimedEvent(:onset, :voice, ref: EventRef(:staff)) = chord.timed;
        final (:channel, :instrument) = sounds[staff]!;
        final written = time.of(chord.timed.ref.measure, onset);
        // A chord trills under a trill line, and on from a trilled chord
        // every note of it is tied from, as one long note trills to its
        // end. So a line that ends on a note trills all of it, however it
        // is split into tied notes.
        final continued = [
          for (final note in chord.event.notes)
            if (trilledTies.remove((staff, voice, note.tone))
                case (final at, final trilled) when at == (k, onset))
              trilled,
        ];
        final trilled =
            switch (trills[staff]?.reachFrom(written)) {
              final end? => written <= end,
              null => false,
            } ||
            continued.length == chord.event.notes.length &&
                continued.contains(true);
        for (final note in chord.event.notes) {
          if (note.tie) {
            final on = tiedOn(onset + chord.timed.duration);
            trilledTies[laneOn(staff, voice, note.tone, on)] = (on, trilled);
          }
        }
        final slurred = switch (slurs[(staff, voice)]?.reachFrom(written)) {
          final end? => written < end,
          null => false,
        };
        // Graces right after a trill end it, so they play at the end of the
        // trilled chord, in its bar, and the chord they lead to plays on its
        // beat. When play starts at that chord, its graces stay on it.
        final closing =
            (chord.event.ornament ?? (trilled ? Ornament.trill : null)) ==
                Ornament.trill
            ? _gracedAfter(chord, windows, k, bar.heard, measures, signs)
            : null;
        if (closing case (final at, final next)) {
          closed.add((at, next.timed.ref));
        }
        final graced = !closed.remove((k, chord.timed.ref));
        final glides = chord.event.notes.any(
          (note) => glissandi.containsKey(note.id),
        );
        final timeless = trilled || closing != null || !graced || glides
            ? null
            : chord.attacks;
        for (final attack
            in timeless ??
                _attacks(
                  chord.timed,
                  chord.event,
                  column,
                  trill: trilled,
                  graces: graced,
                  closing: closing?.$2,
                  played: bar,
                  glideTo: glissandi,
                )) {
          final (key, cents) = _key(attack.note, instrument);
          final start = bar.secondsAt(attack.onset);
          final end = bar.secondsAt(attack.onset + attack.length);
          final lane = (staff, voice, attack.note.tone);
          final _Sounding note;
          if (ties[lane] case (final held, final at)
              when at == (k, attack.onset)) {
            ties.remove(lane);
            note = held..end = end;
            if (attack.gate case final gate?) {
              note
                ..gate = gate
                ..gatedFrom = start;
            }
            note
              ..legato = slurred && note.gate == null
              ..joined = attack.joined;
          } else {
            note = _Sounding(
              start: start,
              end: end,
              gate: attack.gate,
              gatedFrom: start,
              legato: slurred && attack.gate == null,
              joined: attack.joined,
              key: key,
              cents: cents,
              channel: channel,
              voice: voice,
              source: attack.source,
            );
            sounding.add(note);
          }
          if (attack.note.tie) {
            final on = tiedOn(attack.onset + attack.length);
            ties[laneOn(staff, voice, attack.note.tone, on)] = (note, on);
          }
        }
      }
    }
    _join(sounding);
    return PlaybackScript._(
      timeline,
      stableSorted(
        [for (final note in sounding) note.played()],
        (a, b) => a.start.compareTo(b.start),
      ),
      totalSeconds: seconds,
      channels: channels,
      bars: [for (final bar in timeline) bar.played],
    );
  }
}

typedef _Sound = ({int channel, Instrument instrument});

/// What the measure-repeat signs of a score play, read once per compile.
final class _Signs {
  _Signs(Score score)
    : _played = [
        for (final (k, _) in score.staves.indexed)
          playedBars(score.measures, k),
      ];

  /// [playedBars] by staff index.
  final List<List<int>> _played;

  /// The bar whose notes the staff at index [k] of bar [bar] plays.
  int played(int bar, int k) => _played[k][bar];
}

typedef _Lane = (StaffId, VoiceSlot);

/// Channels for pitched parts, in order. Channel 9 is General MIDI's
/// percussion channel.
const _melodicChannels = [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15];

/// A window of one played bar: the bar's index in the score, which pass it is
/// on, and the part of it that plays.
typedef _Window = ({int index, int pass, Moment from, Moment to});

/// Where each bar of a score starts in notated time, and the points and
/// extents that the folds over the score place on that line. Positions count
/// from the start of the score.
final class _Timeline {
  _Timeline(this._score) {
    var elapsed = Length.zero;
    for (final column in _score.measures) {
      _starts.add(elapsed);
      elapsed += column.length;
    }
  }

  final Score _score;

  /// By bar index.
  final List<Length> _starts = [];

  /// How far into the score the bar at [index] starts.
  Length startOf(int index) => _starts[index];

  /// The point [offset] into [measure].
  Moment of(MeasureId measure, Moment offset) =>
      offset + _starts[_score.indexOf(measure)];

  /// Where [spanner] starts and where it reaches to, in time.
  (Moment, Moment) extentOf(Spanner spanner) => (
    of(spanner.first.measure, spanner.first.offset),
    of(spanner.last.measure, _score.endOf(spanner)),
  );
}

/// The channel and sound of every unmuted staff, and the channel setups to
/// send for the parts that are heard.
({List<ChannelSetup> channels, Map<StaffId, _Sound> sounds}) _soundSetup(
  Score score,
  PlaybackOptions options,
) {
  var melodic = 0;
  final channels = <ChannelSetup>[];
  final sounds = <StaffId, _Sound>{};
  for (final Part(:id, :instrument, :staves) in score.parts) {
    final channel = instrument.isPercussion
        ? 9
        : _melodicChannels[melodic++ % _melodicChannels.length];
    if (options.muted.contains(id)) {
      continue;
    }
    channels.add(
      ChannelSetup(
        channel: channel,
        part: id,
        program: instrument.program,
        bank: instrument.bank,
      ),
    );
    for (final staff in staves) {
      sounds[staff.id] = (channel: channel, instrument: instrument);
    }
  }
  return (channels: channels, sounds: sounds);
}

/// The spans of every trill line, by staff, from the onset of the note it
/// starts on to the onset of the note it ends on, the notes the sheet draws
/// it over.
Map<StaffId, _Spans> _trillSpans(Score score, _Timeline time) {
  final trills = <StaffId, List<(Moment, Moment)>>{};
  for (final Spanner(:kind, :staff, :first, :last) in score.spanners) {
    if (kind is TrillLine) {
      Moment onsetAt(ScorePoint point) => time.of(
        point.measure,
        score.anchorAt(staff, VoiceSlot.one, point)!.onset,
      );
      (trills[staff] ??= []).add((onsetAt(first), onsetAt(last)));
    }
  }
  return trills.map((staff, spans) => MapEntry(staff, _Spans(spans)));
}

/// Where each voice's slurs run, from the onset of the first slurred note
/// to the onset of the last.
Map<_Lane, _Spans> _slurSpans(Score score, _Timeline time) {
  final slurs = <_Lane, List<(Moment, Moment)>>{};
  for (final spanner in score.spanners) {
    if (spanner.kind is Slur) {
      Moment onsetAt({required bool last}) {
        final anchor = score.anchorOf(spanner, last: last)!;
        return time.of(anchor.ref.measure, anchor.onset);
      }

      (slurs[(spanner.staff, spanner.voice ?? VoiceSlot.one)] ??= []).add((
        onsetAt(last: false),
        onsetAt(last: true),
      ));
    }
  }
  return slurs.map((lane, spans) => MapEntry(lane, _Spans(spans)));
}

/// The note each gliding note moves toward, by the gliding note's id. Where
/// two lines start on one note, the first in the score's order plays.
Map<NoteId, Note> _glideTargets(Score score) {
  final targets = <NoteId, Note>{};
  for (final spanner in score.spanners) {
    if (score.glissandoNotes(spanner) case (:final from?, :final to?)) {
      targets.putIfAbsent(from.id, () => to);
    }
  }
  return targets;
}

/// Spans of time, kept so that a lookup costs a binary search however many
/// there are.
final class _Spans {
  factory _Spans(List<(Moment, Moment)> spans) {
    final sorted = stableSorted(spans, (a, b) => a.$1.compareTo(b.$1));
    final reach = <Moment>[];
    for (final (_, end) in sorted) {
      reach.add(reach.isEmpty || reach.last < end ? end : reach.last);
    }
    return _Spans._([for (final (start, _) in sorted) start], reach);
  }

  const _Spans._(this._starts, this._reach);

  /// In order.
  final List<Moment> _starts;

  /// The latest end of the spans up to each one.
  final List<Moment> _reach;

  /// The latest end of the spans that start at or before [at], or null
  /// when none does.
  Moment? reachFrom(Moment at) {
    final after = _partition(_starts.length, (i) => _starts[i] > at);
    return after == 0 ? null : _reach[after - 1];
  }
}

/// The MIDI key and cents [note] plays on [instrument]. A drum note plays
/// the kit sound it names.
(int, int) _key(Note note, Instrument instrument) => switch (note) {
  PitchedNote(:final pitch) => (pitch.midiKey, pitch.cents),
  DrumNote(:final drum) => (instrument.soundOf(drum)!.midiKey, 0),
};

/// A played bar with what the script needs to place times in it.
final class _Bar {
  const _Bar(
    this.played, {
    required this.from,
    required this.to,
    required this.clock,
    required this.heard,
    required this.playing,
  });

  final PlayedBar played;

  /// The part of the bar that plays: all of it, or the ends of a range.
  final Moment from;
  final Moment to;
  final _Clock clock;

  /// The chords that start in the played part, on parts not muted.
  final List<_Chord> heard;

  /// The events that start in the played part, on parts not muted, rests
  /// too.
  final List<TimedEvent> playing;

  double secondsAt(Moment offset) =>
      played.start + clock.at(offset) - clock.at(from);

  /// Whole notes into the bar at [seconds] of the script.
  double wholesAt(double seconds) =>
      clock.wholesAt(seconds - played.start + clock.at(from));
}

/// What part of a score to play, and which parts to leave silent.
final class PlaybackOptions {
  /// By default the whole score plays, repeats unrolled, with every part heard.
  const PlaybackOptions({this.from, this.to, this.muted = const {}});

  /// The start of the range. Null starts at the first bar.
  ///
  /// Once [from] or [to] is set, only `[from, to)` plays, in notated order,
  /// with repeats and jumps ignored. With both null the whole score plays
  /// with its repeats unrolled. The player loops the returned script when
  /// the user asked for a loop.
  final ScorePoint? from;

  /// The end of the range, which does not play. Null plays to the end of the
  /// last bar.
  final ScorePoint? to;

  /// The parts that get no channel and no notes. Their events do not count in
  /// [PlaybackScript.playingAt] either.
  final Set<PartId> muted;
}

/// A compiled score. Immutable.
final class PlaybackScript {
  const PlaybackScript._(
    this._timeline,
    this._notes, {
    required this.totalSeconds,
    required this.channels,
    required this.bars,
  });

  /// How long the script plays, in seconds.
  final double totalSeconds;

  /// Program to load on each channel before playing.
  final List<ChannelSetup> channels;

  /// The unrolled play order with timings. The UI can show "2nd time".
  final List<PlayedBar> bars;

  final List<_Bar> _timeline;

  /// Sorted by start.
  final List<PlaybackNote> _notes;

  /// Notes whose start falls in `[from, to)` seconds, sorted by start. The
  /// player pulls windows ahead of a monotonic clock.
  Iterable<PlaybackNote> notesBetween(double from, double to) => _notes
      .skip(_partition(_notes.length, (i) => _notes[i].start >= from))
      .takeWhile((note) => note.start < to);

  /// The bar playing at [seconds], or null outside `[0, totalSeconds)`.
  _Bar? _playing(double seconds) => switch (_playingIndex(seconds)) {
    final at? => _timeline[at],
    null => null,
  };

  /// The index in [_timeline] of the bar playing at [seconds], or null
  /// outside `[0, totalSeconds)`.
  int? _playingIndex(double seconds) {
    if (seconds < 0) {
      return null;
    }
    final at = _partition(
      _timeline.length,
      (i) => _timeline[i].played.end > seconds,
    );
    return at == _timeline.length ? null : at;
  }

  /// Events playing at [seconds], one per voice, for highlighting. An
  /// event plays for its notated length, and a rest plays like a note, so
  /// the reader keeps their place through it. The result includes events
  /// on hidden staves, because a hidden part plays.
  List<EventRef> playingAt(double seconds) {
    final bar = _playing(seconds);
    if (bar == null) {
      return const [];
    }
    final voices = <(StaffId, VoiceSlot)>{};
    return [
      for (final TimedEvent(:onset, :duration, :voice, :ref) in bar.playing)
        if (bar.secondsAt(onset) <= seconds &&
            seconds < bar.secondsAt(onset + duration) &&
            voices.add((ref.staff, voice)))
          ref,
    ];
  }

  /// When [point] is first reached, for starting playback at the cursor.
  /// Null if the point is not in the played range.
  double? secondsAt(ScorePoint point) {
    for (final bar in _timeline) {
      if (bar.played.measure == point.measure &&
          bar.from <= point.offset &&
          point.offset < bar.to) {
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
    final bar = _timeline[at];
    return PlaybackPoint(
      bar: bar.played,
      offset: bar.wholesAt(seconds),
      next: at + 1 < _timeline.length ? _timeline[at + 1].played : null,
    );
  }
}

/// Where playback is at one moment of a script.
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

/// One note for the player to send, timed in seconds of the script.
final class PlaybackNote {
  /// A note of [key] on [channel], [start] seconds into the script.
  const PlaybackNote({
    required this.start,
    required this.duration,
    required this.key,
    required this.channel,
    required this.source,
    this.cents = 0,
    this.overlap = 0,
  });

  /// Seconds from the script start.
  final double start;

  /// How long it sounds, in seconds. It sounds until its key is let go, or
  /// until the pedal that holds it lifts.
  final double duration;

  /// Seconds of real time it sounds past [duration] at any speed, into the
  /// note after it under a slur.
  final double overlap;

  /// MIDI key 0–127.
  final int key;

  /// 0 or 50, the cents above [key] for a quarter tone.
  final int cents;

  /// The MIDI channel, 0 to 15. Channel 9 plays percussion parts.
  final int channel;

  /// The event that produced this note. A tie chain reports its first
  /// event; a grace note reports the grace chord's id. Each step of a
  /// glissando reports the chord it starts on. A note a measure-repeat sign
  /// plays reports the written event it repeats.
  final EventRef source;
}

/// The program and bank one part plays with on its channel.
final class ChannelSetup {
  /// The setup of [channel] for [part].
  const ChannelSetup({
    required this.channel,
    required this.part,
    required this.program,
    this.bank = 0,
  });

  /// The MIDI channel, 0 to 15. A percussion part plays on 9, and pitched parts
  /// share channels in turn when there are more than 15.
  final int channel;

  /// The part it plays.
  final PartId part;

  /// The MIDI program, 0 to 127, of the part's instrument.
  final int program;

  /// The sound bank, 0 or more, of the part's instrument.
  final int bank;
}

/// One pass through a bar, and when in the script it plays.
final class PlayedBar {
  /// A pass through [measure] from [start] to [end] seconds.
  const PlayedBar({
    required this.measure,
    required this.pass,
    required this.start,
    required this.end,
  });

  /// The bar that plays.
  final MeasureId measure;

  /// How many times the bar has played, counting this time: 1 for the
  /// first time through.
  final int pass;

  /// Seconds from the script start to where the bar starts playing.
  final double start;

  /// Seconds from the script start to where the bar stops playing, which is
  /// where the next played bar starts.
  final double end;
}

/// A bar compiled in whole-note time relative to the bar. Depends on the
/// column alone, so it can be cached on the column. Hidden parts are
/// compiled too, because they play.
final class _Fragment {
  const _Fragment(this.events, this.chords, this.holds);

  /// Every event, rests too, in staff, voice and time order.
  final List<TimedEvent> events;

  /// In staff, voice and time order.
  final List<_Chord> chords;

  /// The time under each fermata, on any staff.
  final List<(Moment, Moment)> holds;
}

final class _Chord {
  const _Chord(this.timed, this.event, this.attacks);

  final TimedEvent timed;
  final ChordEvent event;

  /// What it plays when no trill line covers it and its graces are its own,
  /// or null when it trills, since a trill is timed as its bar plays.
  final List<_Attack>? attacks;
}

/// One note struck, in whole-note time from the bar's downbeat.
final class _Attack {
  const _Attack({
    required this.onset,
    required this.length,
    required this.note,
    required this.gate,
    required this.joined,
    required this.source,
  });

  final Moment onset;
  final Length length;

  /// As played. Inside a figure only the last note keeps its tie.
  final Note note;

  /// The share of [length] its marks make it sound, or null where none do.
  final double? gate;

  /// Whether the next note of its trill, mordent, turn or tremolo follows
  /// it, so that it sounds until that note starts.
  final bool joined;

  /// Its chord, or its grace chord.
  final EventRef source;
}

/// A note being placed in seconds. A tie chain extends it.
final class _Sounding {
  _Sounding({
    required this.start,
    required this.end,
    required this.gate,
    required this.gatedFrom,
    required this.legato,
    required this.joined,
    required this.key,
    required this.cents,
    required this.channel,
    required this.voice,
    required this.source,
  });

  final double start;
  double end;

  /// The share it sounds of the time from [gatedFrom] to its end, set by the
  /// staccato or tenuto of the chain's last note that has one, or null where
  /// none has.
  double? gate;

  /// The start of the note whose mark sets [gate], or of the chain where no
  /// note has one.
  double gatedFrom;

  /// Whether the chain's last note is slurred to the note after it and no
  /// mark sets its length.
  bool legato;

  /// Whether it ends where the next note of its figure starts.
  bool joined;

  /// Seconds cut from the end. A mark shortens the chain from the note it is
  /// on, and a chain with none is cut as the one note it stands for.
  double get release =>
      legato || joined ? 0 : (end - gatedFrom) * (1 - (gate ?? _unmarkedGate));
  double overlap = 0;
  final int key;
  final int cents;
  final int channel;
  final VoiceSlot voice;
  final EventRef source;

  _Lane get lane => (source.staff, voice);

  /// The note as it sounds.
  PlaybackNote played() => PlaybackNote(
    start: start,
    duration: end - start - release,
    overlap: overlap,
    key: key,
    cents: cents,
    channel: channel,
    source: source,
  );
}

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
  Map<(StaffId, VoiceSlot, Tone), T> waiting,
  (int, Moment) Function(T tie) goesOn,
  (int, Moment) at,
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
  final moves = <((StaffId, VoiceSlot, Tone), VoiceSlot)>[];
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
