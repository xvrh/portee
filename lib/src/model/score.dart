/// The score root: parts, the global column list, and cross-bar spanners.
library;

import 'dart:math';

import 'events.dart';
import 'marked_tempo.dart';
import 'measure.dart';
import 'measure_view.dart';
import 'pitch.dart';
import 'refs.dart';
import 'seq.dart';
import 'spanner_ends.dart';
import 'stable_sort.dart';
import 'time.dart';
import 'views.dart';
import 'voice_walk.dart';

/// What is wrong with how the pieces of a score fit together, or null.
///
/// Checked in debug builds only; MusicXML import keeps it by construction.
String? _shapeProblem(
  Seq<Part> parts,
  Seq<MeasureColumn> measures,
  Seq<Spanner> spanners,
) {
  final staves = [
    for (final part in parts)
      for (final staff in part.staves) staff.id,
  ];
  final indexOf = <MeasureId, int>{};
  for (final (index, column) in measures.indexed) {
    if (indexOf.containsKey(column.id)) {
      return 'measure id ${column.id} is used twice';
    }
    indexOf[column.id] = index;
    final listed = [for (final staff in column.staves) staff.staff];
    if (listed.length != staves.length ||
        listed.indexed.any((staff) => staves[staff.$1] != staff.$2)) {
      return 'bar ${index + 1} does not list the staves of the parts in '
          'system order';
    }
  }
  for (final spanner in spanners) {
    final first = indexOf[spanner.first.measure];
    final last = indexOf[spanner.last.measure];
    if (first == null || last == null || !staves.contains(spanner.staff)) {
      return 'spanner ${spanner.id} names a bar or staff the score lacks';
    }
    if (first > last ||
        first == last && spanner.first.offset > spanner.last.offset) {
      return 'spanner ${spanner.id} ends before it starts';
    }
  }
  return null;
}

/// An immutable score.
///
/// Three children, each owning one kind of fact:
/// - [parts]: who plays (instruments, staves, visibility).
/// - [measures]: what is played, bar by bar. Every bar-level fact and every
///   event lives inside exactly one [MeasureColumn].
/// - [spanners]: marks that cross barlines (slurs, hairpins, 8va lines,
///   pedal, trill lines), anchored to [ScorePoint]s.
///
/// Ties are not spanners: where a tie ends follows from the notes after it, so
/// it is a flag on the starting [Note] and its end is derived ([Note.tie]).
///
/// Equality is identity. Two scores are "the same" only if they are the same
/// object.
final class Score {
  /// A score from its children. Debug builds assert that it has a part and
  /// a bar, that bar ids are unique, that every bar lists the staves of
  /// [parts] in system order, and that every spanner names a bar and staff
  /// of the score and does not end before it starts.
  Score({
    required ScoreMeta meta,
    required Seq<Part> parts,
    required Seq<MeasureColumn> measures,
    Seq<Spanner> spanners = const Seq.empty(),
  }) : this._(
         _Places(),
         meta: meta,
         parts: parts,
         measures: measures,
         spanners: spanners,
       );

  Score._(
    this._places, {
    required this.meta,
    required this.parts,
    required this.measures,
    required this.spanners,
  }) : assert(parts.isNotEmpty, 'a score has at least one part'),
       assert(measures.isNotEmpty, 'a score has at least one measure'),
       assert(
         _shapeProblem(parts, measures, spanners) == null,
         _shapeProblem(parts, measures, spanners),
       );

  /// Title and credits.
  final ScoreMeta meta;

  /// The parts, top to bottom in system order. Never empty.
  final Seq<Part> parts;

  /// The global, ordered list of bars. Bar *numbers* are derived from
  /// position; bar *identity* is [MeasureColumn.id].
  final Seq<MeasureColumn> measures;

  /// Cross-bar marks, in no particular order.
  final Seq<Spanner> spanners;

  /// Replaces children. Everything not passed is shared with this score.
  Score copyWith({
    ScoreMeta? meta,
    Seq<Part>? parts,
    Seq<MeasureColumn>? measures,
    Seq<Spanner>? spanners,
  }) => Score._(
    measures == null || identical(measures, this.measures)
        ? _places
        : _Places(),
    meta: meta ?? this.meta,
    parts: parts ?? this.parts,
    measures: measures ?? this.measures,
    spanners: spanners ?? this.spanners,
  );

  /// Staves in system order: parts top to bottom, then each part's staves
  /// top to bottom. Every column's `staves` follows this order.
  late final List<Staff> staves = [for (final part in parts) ...part.staves];

  /// Where the place of each bar by its id is kept once it is built. A copy
  /// with the same bars shares it.
  final _Places _places;

  Map<MeasureId, int> get _indexById => _places.byId ??= {
    for (var i = 0; i < measures.length; i++) measures[i].id: i,
  };

  /// Position of [id] in [measures]. Throws if [id] is not in this score.
  int indexOf(MeasureId id) =>
      _indexById[id] ??
      (throw ArgumentError.value(id, 'id', 'no such measure'));

  /// Whether bar [id] is in this score.
  bool contains(MeasureId id) => _indexById.containsKey(id);

  /// The printed number of bar [id]: the file's, else counted from 1, a
  /// first bar shorter than its meter being a pickup numbered 0. Throws if
  /// [id] is not in this score.
  String barNumberOf(MeasureId id) {
    final index = indexOf(id);
    final first = measures[0];
    final from = first.length < first.meter.length ? 0 : 1;
    return measures[index].number ?? '${index + from}';
  }

  /// Bar [id]. Throws if [id] is not in this score.
  MeasureColumn column(MeasureId id) => measures[indexOf(id)];

  /// The part that holds [staff]. Throws if no part does.
  Part partOf(StaffId staff) {
    for (final part in parts) {
      if (part.staves.any((s) => s.id == staff)) {
        return part;
      }
    }
    throw ArgumentError.value(staff, 'staff', 'no such staff');
  }

  /// Resolves a reference. Null when the score has no such event.
  ///
  /// [EventRef.measure] is a hint, not part of the identity. The fast path
  /// is one map lookup plus a walk of one staff of one measure. When the
  /// event is not in the hinted measure (a meter change re-barred it into
  /// a neighbour), the lookup falls back to [locate]. The result's `ref`
  /// always carries the current measure, so a caller that stores it gets
  /// the fast path next time.
  TimedEvent? lookup(EventRef ref) {
    final hit = _find(ref);
    if (hit != null) {
      return hit;
    }
    final located = locate(ref.id);
    return located == null ? null : _find(located);
  }

  TimedEvent? _find(EventRef ref) {
    final staff = _staffMeasure(ref.measure, ref.staff);
    if (staff == null) {
      return null;
    }
    for (final voice in staff.voices) {
      for (final timed in timedEvents(
        voice,
        measure: ref.measure,
        staff: ref.staff,
      )) {
        if (timed.event.id == ref.id) {
          return timed;
        }
      }
    }
    return null;
  }

  StaffMeasure? _staffMeasure(MeasureId measure, StaffId staff) {
    final index = _indexById[measure];
    if (index == null) {
      return null;
    }
    return measures[index].staves.where((s) => s.staff == staff).firstOrNull;
  }

  /// Where [id] lives in this score, or null when it does not exist.
  ///
  /// Backed by an index from event id to measure id, built lazily on the
  /// first miss for this score value (one pass over every event, about
  /// 16k at 500 bars and 4 staves). Only re-barring moves events between
  /// measures, so ordinary editing never builds it.
  EventRef? locate(EventId id) => _refById[id];

  late final Map<EventId, EventRef> _refById = {
    for (var bar = 0; bar < measures.length; bar++)
      for (final staff in measures[bar].staves)
        for (final voice in staff.voices)
          for (final timed in timedEvents(
            voice,
            measure: measures[bar].id,
            staff: staff.staff,
          ))
            timed.event.id: timed.ref,
  };

  /// The event whose sounding time covers [at] in that voice, or null when
  /// the voice is absent or the point falls in a gap.
  TimedEvent? eventAt(VoicePoint at) {
    final voice = _staffMeasure(at.at.measure, at.staff)?.voice(at.voice);
    if (voice == null) {
      return null;
    }
    final offset = at.at.offset;
    return timedEvents(voice, measure: at.at.measure, staff: at.staff)
        .where((e) => e.onset <= offset && offset < e.onset + e.duration)
        .firstOrNull;
  }

  /// The events of [voice] on [staff] in every bar, in score order. Each
  /// [TimedEvent.onset] counts from the start of the bar that
  /// [TimedEvent.ref] names. A bar where the voice is absent adds nothing,
  /// and gaps are skipped. Walks only that voice, so it is much cheaper than
  /// building a [measureView] per bar. Throws if [staff] is not in this
  /// score.
  Iterable<TimedEvent> laneOf(StaffId staff, VoiceSlot voice) sync* {
    for (var bar = 0; bar < measures.length; bar++) {
      final column = measures[bar];
      if (column.staff(staff).voice(voice) case final lane?) {
        yield* timedEvents(lane, measure: column.id, staff: staff);
      }
    }
  }

  /// The event before [timed] in its staff and voice, skipping gaps. It is
  /// the one before in the bar of [timed], or the last of the voice in the
  /// bar before when [timed] opens its bar. Null at the start of the score,
  /// and where the bar before has no such voice or no event in it. Reads
  /// only those two bars.
  TimedEvent? eventBefore(TimedEvent timed) {
    final bar = indexOf(timed.ref.measure);
    TimedEvent? earlier;
    for (final event in _voiceEvents(bar, timed)) {
      if (event.ref == timed.ref) {
        break;
      }
      earlier = event;
    }
    return earlier ?? _voiceEvents(bar - 1, timed).lastOrNull;
  }

  /// The events of the voice and staff of [like] in the bar at index [bar],
  /// or nothing where this score has no such bar or the bar no such voice.
  Iterable<TimedEvent> _voiceEvents(int bar, TimedEvent like) sync* {
    if (bar < 0 || bar >= measures.length) {
      return;
    }
    final column = measures[bar];
    if (column.staff(like.ref.staff).voice(like.voice) case final lane?) {
      yield* timedEvents(lane, measure: column.id, staff: like.ref.staff);
    }
  }

  /// Orders two points in time: negative when [a] comes before [b], zero
  /// when they are the same point, positive when [a] comes after. Bars
  /// order by their place in [measures], not by their ids, and points in
  /// one bar order by offset. Throws if either bar is not in this score.
  int compare(ScorePoint a, ScorePoint b) {
    final byBar = indexOf(a.measure).compareTo(indexOf(b.measure));
    return byBar != 0 ? byBar : a.offset.compareTo(b.offset);
  }

  /// The event sounding at [at] on [staff] in [voice], else in voice one.
  /// [anchorOf] gives the event an end of a spanner attaches to.
  TimedEvent? anchorAt(StaffId staff, VoiceSlot voice, ScorePoint at) =>
      eventAt(VoicePoint(staff: staff, voice: voice, at: at)) ??
      eventAt(VoicePoint(staff: staff, voice: VoiceSlot.one, at: at));

  /// Where [spanner] stops in its last bar: the end of the event its last
  /// point falls in for a spanner of [SpannerReach.time], its last point
  /// for one of [SpannerReach.events].
  Moment endOf(Spanner spanner) => spannerEnds(spanner).stop;

  /// The event [spanner], of [SpannerReach.events], attaches to at its
  /// first end, or at its last when [last].
  ///
  /// An end of a [Glissando] that names a note is on the chord that holds
  /// the note, in whichever voice sounds it at that end. The last end of a
  /// [Slur] that names a voice ([Slur.endVoice]) is on the chord that voice
  /// sounds there, when that chord starts after the event the slur starts
  /// on. Every other end, and one whose note or voice sounds no such chord
  /// there, is on the event of the spanner's voice, or of voice one when
  /// that voice has none there.
  ///
  /// A last end that falls to an event voice one has held since before the
  /// event the spanner starts on would run the line backward. It is on the
  /// chord another voice starts at that end instead, the first such voice,
  /// and on the event of voice one only when there is none. Voice one has
  /// held its event since before that event when the event at the end, or
  /// an event it is tied from through any number of ties and barlines,
  /// starts before it. For a [Glissando], which may not end on an event
  /// that starts with its first, starting with that event counts too. A
  /// line that starts on the held note itself ends on voice one's event.
  ///
  /// A last end of a [Glissando] that names no note and falls on a rest stays
  /// on that rest.
  TimedEvent? anchorOf(Spanner spanner, {required bool last}) {
    final ends = spannerEnds(spanner);
    return last ? ends.endsOn : ends.startsOn;
  }

  /// The notes a glissando [spanner] starts and ends on, by
  /// [Glissando.notesOn] from the events [anchorOf] finds at its ends, or
  /// null where that end is on a rest. Both are null for a spanner that is
  /// not a glissando.
  ({Note? from, Note? to}) glissandoNotes(Spanner spanner) {
    final ends = spannerEnds(spanner);
    return (from: ends.startNote, to: ends.endNote);
  }

  /// Everything in effect at a point on a staff.
  ScoreContext contextAt(StaffId staff, ScorePoint at) {
    final index = indexOf(at.measure);
    final column = measures[index];
    final octaveLine = spannersTouching(at.measure)
        .where(
          (s) =>
              s.staff == staff &&
              s.kind is OctaveLine &&
              compare(s.first, at) <= 0 &&
              compare(at, ScorePoint(s.last.measure, endOf(s))) < 0,
        )
        .map((s) => s.kind)
        .whereType<OctaveLine>()
        .firstOrNull;
    return ScoreContext(
      clef: column.staff(staff).clefAt(at.offset),
      key: column.key,
      writtenKey: partOf(staff).instrument.writtenKey(column.key),
      meter: column.meter,
      tempo: _tempoAt(index, at.offset),
      octaveShift: octaveLine?.shift.octaves ?? 0,
    );
  }

  late final List<MarkedTempo> _markedTempos = markedTempos(measures);

  Tempo _tempoAt(int index, Moment offset) =>
      _markedTempos
          .where(
            (place) =>
                place.bar < index ||
                place.bar == index && place.offset <= offset,
          )
          .lastOrNull
          ?.tempo ??
      Tempo.unmarked;

  /// Everything layout needs to draw bar [id]. It is built on the first ask
  /// and kept: a later ask gives the same object, so laying the score out
  /// again under another style builds no view.
  ///
  /// Building costs in proportion to the bar's content plus the spanner
  /// count. It reads the previous column for printed changes and tie
  /// arrivals, and the next column for outgoing tie targets. For a slur,
  /// glissando or trill line that ends in the bar it may also read every bar
  /// from the one before the line's first, to find the events the line starts
  /// and ends on ([anchorOf]), at a cost proportional to the ties it follows
  /// back. No other measure is touched.
  MeasureView measureView(MeasureId id) {
    final index = indexOf(id);
    return _views[index] ??= buildMeasureView(this, index);
  }

  late final List<MeasureView?> _views = List.filled(measures.length, null);

  /// The spanners touching each bar, by the bar's index, in the order of
  /// [spanners]. Null for a bar that none touches. Built on first use, so a
  /// score pays for it once, however many bars are then viewed.
  late final List<List<Spanner>?> _spannersByBar = () {
    final byBar = List<List<Spanner>?>.filled(measures.length, null);
    for (final spanner in spanners) {
      final last = indexOf(spanner.last.measure);
      for (var i = indexOf(spanner.first.measure); i <= last; i++) {
        (byBar[i] ??= []).add(spanner);
      }
    }
    return byBar;
  }();

  /// Spanners with at least one point inside bar [id], in the order of
  /// [spanners].
  Iterable<Spanner> spannersTouching(MeasureId id) =>
      _spannersByBar[indexOf(id)] ?? const [];
}

/// The index of each bar of a score by its id. Null until it is first asked
/// for.
final class _Places {
  Map<MeasureId, int>? byId;
}

/// The title and credits of a score. An empty string means the score has
/// none of that kind, and layout prints nothing for it.
final class ScoreMeta {
  /// Credits that default to empty.
  const ScoreMeta({
    this.title = '',
    this.subtitle = '',
    this.composer = '',
    this.lyricist = '',
    this.copyright = '',
  });

  /// Printed centred above the first system.
  final String title;

  /// Printed centred under [title].
  final String subtitle;

  /// Printed flush right on the line under the titles.
  final String composer;

  /// Printed flush left on the line of [composer].
  final String lyricist;

  /// Layout does not print it.
  final String copyright;
}

/// One player's part: its names, its instrument and its staves.
final class Part {
  /// A part, shown and with no short name unless told otherwise.
  const Part({
    required this.id,
    required this.name,
    required this.instrument,
    required this.staves,
    this.shortName = '',
    this.hidden = false,
  });

  /// The part's identity.
  final PartId id;

  /// Printed before the first system. Empty prints none.
  final String name;

  /// Printed before every system after the first. Empty prints none.
  final String shortName;

  /// What the part plays: its sound, transposition, clef and kit.
  final Instrument instrument;

  /// One for most instruments, two for piano.
  final Seq<Staff> staves;

  /// Hidden parts stay in the score and play, but layout skips them.
  final bool hidden;

  /// This part with [hidden] replaced when given.
  Part copyWith({bool? hidden}) => Part(
    id: id,
    name: name,
    shortName: shortName,
    instrument: instrument,
    staves: staves,
    hidden: hidden ?? this.hidden,
  );
}

/// One staff of a part. Its music lives in the bars, one `StaffMeasure` per
/// bar.
final class Staff {
  /// A staff of [lines] lines, five unless given.
  const Staff({required this.id, this.lines = 5});

  /// The staff's identity.
  final StaffId id;

  /// 5 for pitched staves, 1 for one-line percussion.
  final int lines;
}

/// A part's instrument. Parts copy it by value.
final class Instrument {
  /// An instrument that, unless told otherwise, sounds as written in bank
  /// 0, reads treble clef, and has no strings, kit or known range.
  const Instrument({
    required this.key,
    required this.program,
    this.bank = 0,
    this.transposition = Interval.unison,
    this.clef = Clef.treble,
    this.strings = const [],
    this.drums = const [],
    this.lowest,
    this.highest,
  });

  /// Stable catalogue key, for example `violin`.
  final String key;

  /// General MIDI program 0–127. The app's SoundFont decides the sound.
  final int program;

  /// The SoundFont bank [program] is in, 0 or more. 0 is the melodic bank,
  /// and 128 is a SoundFont's percussion bank.
  final int bank;

  /// Written to sounding: B♭ clarinet is (−1 step, −2 semitones). Unison for
  /// concert-pitch instruments. Display only; pitches are stored concert.
  final Interval transposition;

  /// The clef a new staff of this instrument starts in.
  final Clef clef;

  /// Open strings, lowest first. Violin: G3, D4, A4, E5.
  final List<Pitch> strings;

  /// The kit, non-empty only for percussion. Names are unique, because a
  /// [Drum] names its sound.
  final List<DrumSound> drums;

  /// Bottom of the comfortable range, in concert pitch, for out-of-range
  /// colouring. Null when unknown.
  final Pitch? lowest;

  /// Top of the comfortable range, in concert pitch. Null when unknown.
  final Pitch? highest;

  /// Whether this is a drum kit, an instrument with [drums].
  bool get isPercussion => drums.isNotEmpty;

  /// The kit sound that [drum] names, or null when the kit has none.
  DrumSound? soundOf(Drum drum) =>
      drums.where((sound) => sound.name == drum.name).firstOrNull;

  /// The key signature this instrument prints in concert [key]. Percussion
  /// prints none.
  KeySignature writtenKey(KeySignature key) =>
      isPercussion ? const KeySignature(0) : key.transpose(transposition);
}

/// One sound of a drum kit: where it sits on the staff, the head it is
/// drawn with and which MIDI key plays it.
final class DrumSound {
  /// A sound drawn with a normal head unless [head] says otherwise.
  const DrumSound({
    required this.name,
    required this.position,
    required this.midiKey,
    this.head = NoteHead.normal,
  });

  /// The name a [Drum] uses to pick this sound. Unique within a kit.
  final String name;

  /// Where the sound's notes print, given as the written pitch that sits
  /// there in the staff's clef.
  final Pitch position;

  /// The MIDI note number that plays the sound, 0 to 127.
  final int midiKey;

  /// The notehead the sound's notes are drawn with.
  final NoteHead head;
}

/// A mark that crosses barlines, on one staff.
///
/// Anchored by time, not by event: [first] and [last] are the onsets of the
/// first and last events the spanner covers.
///
/// An anchor is never dangling. The measure exists and the
/// offset lies inside it. If an overwrite leaves no event starting exactly
/// at an anchor, the view attaches that end to the event sounding at that
/// offset in [voice], or to an event of another voice where [voice] holds a
/// gap ([Score.anchorOf]). Voice one fills every bar, so such an event
/// always exists.
final class Spanner {
  /// A spanner of the whole staff unless [voice] is given. It checks
  /// nothing itself; [Score] asserts its anchors in debug builds.
  const Spanner({
    required this.id,
    required this.kind,
    required this.staff,
    required this.first,
    required this.last,
    this.voice,
  });

  /// The spanner's identity.
  final SpannerId id;

  /// What the spanner is and draws.
  final SpannerKind kind;

  /// The staff it is written on.
  final StaffId staff;

  /// Slurs and glissandi belong to a voice; lines and hairpins to the staff.
  final VoiceSlot? voice;

  /// The start anchor, the onset of the first event covered.
  final ScorePoint first;

  /// The end anchor, the onset of the last event covered. A spanner of
  /// [SpannerReach.time] runs on to the end of that event.
  final ScorePoint last;
}

/// What a spanner's ends attach to.
enum SpannerReach {
  /// The events sounding at its points, in its voice or else in another
  /// ([Score.anchorOf]): a slur, glissando or trill line. A glissando end
  /// that names a note is on that note's event in any voice, and a slur's
  /// last end that names a voice is on that voice's chord.
  events,

  /// Its points in time, the last one running to the end of the voice-one
  /// event it falls in: a hairpin, octave, pedal or tempo line.
  time,
}

/// The kind of a [Spanner]: what it draws and the fields of that kind.
sealed class SpannerKind {
  /// Lets the subclasses be constant.
  const SpannerKind();

  /// Whether the spanner joins notes of one voice, as a slur or glissando
  /// does. It then belongs to that voice and covers at least two events.
  /// Lines and hairpins mark a stretch of the staff and may cover one.
  bool get joinsNotes => false;

  /// What the spanner's ends attach to.
  SpannerReach get reach => switch (this) {
    Slur() || Glissando() || TrillLine() => SpannerReach.events,
    Hairpin() ||
    OctaveLine() ||
    PedalLine() ||
    TempoLine() => SpannerReach.time,
  };

  /// Kinds without fields are equal when they are the same kind.
  @override
  bool operator ==(Object other) => other.runtimeType == runtimeType;

  @override
  int get hashCode => runtimeType.hashCode;
}

/// Which side of its notes a slur curves to.
enum SlurSide {
  /// Layout decides, from the voices of the staff and the stems under the
  /// slur.
  auto,

  /// Over the notes.
  above,

  /// Under the notes.
  below,
}

/// A slur over notes of one voice. Where that voice has no event at an end,
/// the end is on an event of another voice ([Score.anchorOf]). The event a
/// slur ends on starts no sooner than the event it starts on, as in each
/// slur MuseScore 4's editor builds. A tied part of a note is an event of its
/// own, so a slur may end on one of its own voice that starts after its
/// first event even when the note it is tied from started before. Where the
/// last end only falls to voice one's event, and voice one has held that
/// event through any ties since before the slur's first event, the end is on
/// the chord another voice starts there instead, when there is one. MusicXML
/// import leaves out a slur that would end before it starts.
final class Slur extends SpannerKind {
  /// A solid slur, or a dashed one when [dashed]. Its last end is on the
  /// chord of [endVoice] when that is given.
  const Slur({this.dashed = false, this.endVoice, this.side = SlurSide.auto});

  /// Draw the curve as a dashed line.
  final bool dashed;

  /// The side the file puts the curve on.
  final SlurSide side;

  /// The voice whose chord the slur ends on, when it is not the slur's own.
  /// MusicXML import sets it when the stop is written on a chord another
  /// voice starts there, or the slur would end on another chord than the one
  /// its stop is on, as MuseScore 4 keeps a slur on the chord it ends on. The
  /// end is on the chord that voice sounds at the last end, while that chord
  /// starts after the event the slur starts on, so a note that another voice
  /// starts or ties there does not take the end. While the voice sounds no
  /// such chord there, the end is where it falls without a name
  /// ([Score.anchorOf]).
  final VoiceSlot? endVoice;

  @override
  bool get joinsNotes => true;

  @override
  bool operator ==(Object other) =>
      other is Slur &&
      other.dashed == dashed &&
      other.endVoice == endVoice &&
      other.side == side;

  @override
  int get hashCode => Object.hash(dashed, endVoice, side);
}

/// A crescendo or diminuendo wedge.
final class Hairpin extends SpannerKind {
  /// A crescendo when [crescendo], else a diminuendo, below the staff unless
  /// [above].
  const Hairpin({required this.crescendo, this.above = false});

  /// The wedge opens toward its end (crescendo) rather than closing
  /// (diminuendo).
  final bool crescendo;

  /// Whether it prints above the staff.
  final bool above;

  @override
  bool operator ==(Object other) =>
      other is Hairpin && other.crescendo == crescendo && other.above == above;

  @override
  int get hashCode => Object.hash(crescendo, above);
}

/// 8va, 8vb, 15ma, 15mb, 22ma, 22mb. Notes under it keep their sounding
/// pitch; layout prints them [OctaveShift.octaves] octaves lower (8va) or
/// higher (8vb).
final class OctaveLine extends SpannerKind {
  /// A line for [shift].
  const OctaveLine(this.shift);

  /// How many octaves, and which way, the music sounds from where it
  /// prints.
  final OctaveShift shift;

  @override
  bool operator ==(Object other) => other is OctaveLine && other.shift == shift;

  @override
  int get hashCode => shift.hashCode;
}

/// A trill sign with a wavy line, for a trill held over several notes.
/// Playback trills the notes from the one it starts on to the one it ends
/// on, as the sheet draws it, and a trilled note on through its tie.
final class TrillLine extends SpannerKind {
  /// The trill line, which has no fields.
  const TrillLine();
}

/// rit., rall., accel. and the like: the tempo moves gradually under the
/// line. It sets the tempo for every part, whichever staff it is written on,
/// as a fermata holds every part.
final class TempoLine extends SpannerKind {
  /// A line printing [text] that moves the tempo to [factor] of its start.
  /// Asserts that [factor] is positive.
  const TempoLine({required this.text, required this.factor})
    : assert(factor > 0, 'factor is positive');

  /// "rit.", slowing to three quarters of the tempo at its start.
  static const ritardando = TempoLine(text: 'rit.', factor: 0.75);

  /// "accel.", speeding up to four thirds of the tempo at its start.
  static const accelerando = TempoLine(text: 'accel.', factor: 4 / 3);

  /// What prints, as "rit." or "poco accel.".
  final String text;

  /// The tempo the line reaches, as a share of the tempo at its start, when
  /// no tempo mark is written inside it. Below 1 slows down.
  final double factor;

  @override
  bool operator ==(Object other) =>
      other is TempoLine && other.text == text && other.factor == factor;

  @override
  int get hashCode => Object.hash(text, factor);
}

/// A sustain pedal line. Playback holds the pedal down for the whole part
/// under it, whichever of the part's staves it is written on.
final class PedalLine extends SpannerKind {
  /// The pedal line, which has no fields.
  const PedalLine();
}

/// A glissando line from one note to another on one staff. Playback moves
/// the note it starts on toward the note it ends on in semitone steps, each
/// an equal share of the note, as MuseScore 4 plays a chromatic glissando.
/// The other notes of the chord hold, and a chord with two lines glides
/// each note along its own. A trill, mordent, turn or tremolo on the first
/// chord plays instead, and a note that ties on plays its tie.
///
/// [from] and [to] name the two notes. A named end is on its note in
/// whichever voice of the staff sounds it at that end, so a line of voice two
/// can end on a note of voice one while voice two plays under it
/// ([Score.anchorOf]). An end that names no note is on the event the
/// spanner's voice has there. When that voice has none, it is on an event of
/// another voice. [notesOn] picks the note of that event.
///
/// The event a line ends on starts after the event it starts on, as in each
/// line MuseScore 4's editor builds, so a line cannot end on an event of
/// another voice that starts with its first event or before it. MusicXML
/// import leaves out such a line. A tied part of a note is an event of its
/// own. Where the last end only falls to voice one's event, and voice one has
/// held that event through any ties since the line's first event or before,
/// the end is on the chord another voice starts there instead, when there is
/// one.
final class Glissando extends SpannerKind {
  /// A line from note [from] of the chord it starts on to note [to] of the
  /// chord it ends on. [notesOn] gives the note of an end whose id is null.
  const Glissando({this.from, this.to});

  /// The note the line starts on, or null for the top note of its chord.
  final NoteId? from;

  /// The note the line ends on, or null for the note of its chord at the
  /// start note's place ([notesOn]).
  final NoteId? to;

  /// The notes this line joins, where [first] and [last] are the events
  /// [Score.anchorOf] finds at its ends, on a staff of [instrument]. An end
  /// on a rest has no note.
  ///
  /// The start is on the note [from] names, or on the chord's top note when
  /// [from] is null or names no note of the chord. The end is on the note
  /// [to] names. When [to] is null or names no note of the chord, the end is
  /// on the note as far from the bottom of its chord as the start note is
  /// from the bottom of its own, or on the top note when the chord has fewer
  /// notes. MuseScore 4 picks the end of a new glissando that way. A line
  /// that starts on a rest ends on the top note.
  ///
  /// Top and bottom are by staff line, as MuseScore 4 orders a chord's
  /// notes, and by sound for notes on one line. A pitched note's line is its
  /// letter and octave, so B sharp 3 is below C flat 4 although it sounds
  /// higher. A drum's line is where [instrument] prints its sound, and drums
  /// on one line go by their MIDI keys.
  ({Note? from, Note? to}) notesOn(
    Event? first,
    Event? last, {
    required Instrument instrument,
  }) {
    final start = first is ChordEvent ? _byLine(first.notes, instrument) : null;
    final end = last is ChordEvent ? _byLine(last.notes, instrument) : null;
    final place = start == null
        ? null
        : _indexOf(start, from) ?? start.length - 1;
    return (
      from: place == null ? null : start![place],
      to: end == null
          ? null
          : end[_indexOf(end, to) ??
                min(place ?? end.length - 1, end.length - 1)],
    );
  }

  static List<Note> _byLine(Seq<Note> notes, Instrument instrument) {
    DrumSound sound(Drum drum) => instrument.soundOf(drum)!;
    int line(Note note) => switch (note) {
      PitchedNote(:final pitch) => pitch.diatonic,
      DrumNote(:final drum) => sound(drum).position.diatonic,
    };
    int height(Note a, Note b) => switch ((a, b)) {
      (final PitchedNote x, final PitchedNote y) => x.pitch.compareTo(y.pitch),
      (final DrumNote x, final DrumNote y) =>
        sound(x.drum).midiKey - sound(y.drum).midiKey,
      _ => 0,
    };
    return stableSorted(notes, (a, b) {
      final byLine = line(a) - line(b);
      return byLine != 0 ? byLine : height(a, b);
    });
  }

  static int? _indexOf(List<Note> notes, NoteId? id) {
    final index = id == null ? -1 : notes.indexWhere((note) => note.id == id);
    return index < 0 ? null : index;
  }

  @override
  bool get joinsNotes => true;

  @override
  bool operator ==(Object other) =>
      other is Glissando && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(Glissando, from, to);
}

/// How far an [OctaveLine] moves the sound from the print.
enum OctaveShift {
  /// 8va: sounds one octave above where it prints.
  up8(1),

  /// 8vb: sounds one octave below where it prints.
  down8(-1),

  /// 15ma: sounds two octaves above where it prints.
  up15(2),

  /// 15mb: sounds two octaves below where it prints.
  down15(-2),

  /// 22ma: sounds three octaves above where it prints.
  up22(3),

  /// 22mb: sounds three octaves below where it prints.
  down22(-3);

  OctaveShift(this.octaves);

  /// Octaves the sound lies above the print, negative for below.
  final int octaves;
}
