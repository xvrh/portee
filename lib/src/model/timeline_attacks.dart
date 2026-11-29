part of 'timeline.dart';

/// What the measure-repeat signs of a score play, read once.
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

final class _Chord {
  const _Chord(this.timed, this.event);

  final TimedEvent timed;
  final ChordEvent event;
}

/// What plays in one bar: its events, its chords and the time under each of
/// its fermatas.
typedef _Content = ({
  List<TimedEvent> events,
  List<_Chord> chords,
  List<(Moment, Moment)> holds,
});

/// The content of [column], hidden parts included, because they play.
_Content _compileBar(MeasureColumn column) {
  final events = <TimedEvent>[];
  final chords = <_Chord>[];
  final holds = <(Moment, Moment)>[];
  for (final measure in column.staves) {
    for (final voice in measure.voices) {
      for (final timed in timedEvents(
        voice,
        measure: column.id,
        staff: measure.staff,
      )) {
        events.add(timed);
        final TimedEvent(:event, :onset, :duration) = timed;
        if (holdsPause(event.articulations)) {
          holds.add((onset, onset + duration));
        }
        if (event is ChordEvent) {
          chords.add(_Chord(timed, event));
        }
      }
    }
  }
  return (events: events, chords: chords, holds: holds);
}

/// What bar [index] plays. A staff under a measure-repeat sign plays the
/// chords and fermatas of the bar the sign repeats on that staff, and keeps
/// its own whole-bar rest as the event playing, so the sheet marks the sign.
_Content _contentOf(Seq<MeasureColumn> measures, _Signs signs, int index) {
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
  List<(Moment, Moment)> held(_Content of, bool Function(StaffId) on) => [
    for (final timed in of.events)
      if (on(timed.ref.staff) && holdsPause(timed.event.articulations))
        (timed.onset, timed.onset + timed.duration),
  ];
  final holds = held(own, (staff) => !from.containsKey(staff));
  for (final staff in column.staves) {
    final source = from[staff.staff];
    final content = source == null ? own : _compileBar(source);
    chords.addAll(
      content.chords.where((c) => c.timed.ref.staff == staff.staff),
    );
    if (source != null) {
      holds.addAll(held(content, (id) => id == staff.staff));
    }
  }
  return (events: own.events, chords: chords, holds: holds);
}

/// One note struck, in whole-note time from its bar's downbeat.
typedef _Strike = ({Note note, NoteRef ref, Moment onset, Length length});

/// What [chord] of [column] strikes. Its graces play first, on the beat, in
/// the time [_graceTime] gives them, each its written share, and its notes
/// take the rest. Ornaments, tremolos and glissandos are not realized: each
/// written note is struck once.
Iterable<_Strike> _strikes(_Chord chord, MeasureColumn column) sync* {
  final TimedEvent(:onset, :duration, :ref) = chord.timed;
  final graces = chord.event.graces;
  final written = graces.fold(Length.zero, (sum, g) => sum + g.value.length);
  final steal = graces.isEmpty
      ? Length.zero
      : _shorter(written, _graceTime(graces, duration, column.meter));
  var at = onset;
  for (final grace in graces) {
    final length = grace.value.length * (steal / written);
    for (final note in grace.notes) {
      yield (note: note, ref: NoteRef(ref, note.id), onset: at, length: length);
    }
    at += length;
  }
  for (final note in chord.event.notes) {
    yield (
      note: note,
      ref: NoteRef(ref, note.id),
      onset: onset + steal,
      length: duration - steal,
    );
  }
}

/// The most time [graces] may take from a principal of [duration] in
/// [meter], as MuseScore 4 plays them. A lone appoggiatura may lean on
/// half its principal, or two thirds of one longer than an eighth in a
/// compound meter, where the principal is dotted. Any other graces are
/// quick, a 64th each, and together at most half the principal. Graces
/// written shorter than that take their written length.
Length _graceTime(Seq<GraceChord> graces, Length duration, Meter meter) =>
    graces.length == 1 && graces.single.kind == GraceKind.appoggiatura
    ? duration *
          (meter.isCompound && duration > NoteValue.eighth.length
              ? Fraction(2, 3)
              : Fraction(1, 2))
    : _shorter(
        DurationBase.sixtyFourth.length * Fraction(graces.length),
        duration * Fraction(1, 2),
      );

Length _shorter(Length a, Length b) => a < b ? a : b;

/// The MIDI key and cents [note] plays on [instrument]. A drum note plays
/// the kit sound it names.
(int, int) _key(Note note, Instrument instrument) => switch (note) {
  PitchedNote(:final pitch) => (pitch.midiKey, pitch.cents),
  DrumNote(:final drum) => (instrument.soundOf(drum)!.midiKey, 0),
};

/// A note being placed in time. A tie chain holds it on.
final class _Sounding {
  _Sounding(
    this.note,
    this._bar,
    Moment onset,
    Moment end,
    this.key,
    this.cents,
  ) : onset = _quarters(_bar, onset),
      _end = _quarters(_bar, end),
      start = _bar.secondsAt(onset),
      seconds = _bar.secondsAt(end);

  final NoteRef note;
  final List<NoteRef> tied = [];
  final _Bar _bar;
  final Fraction onset;
  Fraction _end;
  final double start;
  double seconds;
  final int key;
  final int cents;

  static Fraction _quarters(_Bar bar, Moment offset) =>
      bar.played.onset + offset.wholeNotes * _quartersPerWhole;

  /// The attack a tie has made this one a part of, or null.
  _Sounding? _into;

  bool get absorbed => _into != null;

  /// The attack this note sounds in.
  _Sounding get chain => _into?.chain ?? this;

  /// Holds on through [by], which ends at [end] of [bar].
  void holdOn(NoteRef by, _Bar bar, Moment end) {
    tied.add(by);
    _lastUntil(_quarters(bar, end), bar.secondsAt(end));
  }

  /// Holds on through [other], struck in the same bar, that a tie joins this
  /// attack to.
  void absorb(_Sounding other) {
    other._into = this;
    tied
      ..add(other.note)
      ..addAll(other.tied);
    _lastUntil(other._end, other.seconds);
  }

  void _lastUntil(Fraction end, double at) {
    if (end > _end) {
      _end = end;
      seconds = at;
    }
  }

  Attack attack() => Attack(
    note: note,
    tied: tied,
    bar: _bar.played,
    onset: onset,
    duration: _end - onset,
    start: start,
    end: seconds,
    key: key,
    cents: cents,
  );
}
