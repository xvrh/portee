/// Where ties end. Internal to the package.
library;

import 'events.dart';
import 'measure.dart';
import 'pitch.dart';
import 'refs.dart';
import 'stable_sort.dart';
import 'time.dart';
import 'views.dart';
import 'voice_walk.dart';

/// A head with a tie or a let-ring tie, and where its tie ends.
///
/// `to` is null when the head lets ring or no head is left for it. `crosses`
/// says `to` is in the bar after. `plain` says `to` is spelled as `from`, on
/// its staff, and starts where its note ends. `respelled` says `to` sounds as
/// `from` and is spelled otherwise.
typedef TieLink = ({
  NoteRef from,
  NoteRef? to,
  bool crosses,
  bool plain,
  bool respelled,
});

/// Whether a head of [column] has a tie or a let-ring tie. It spares the many
/// bars that have none the timing of their chords and of their neighbours'.
bool startsTies(MeasureColumn column) {
  bool tied(Note note) => note.tie || note.letRing;
  bool holds(Content content) => switch (content) {
    ChordEvent(:final notes, :final graces) =>
      notes.any(tied) || graces.any((grace) => grace.notes.any(tied)),
    RestEvent() || MeasureRest() => false,
    Tuplet(:final members) => members.any(holds),
  };
  return column.staves.any(
    (staff) => staff.voices.any(
      (voice) => voice.items.any(
        (item) => switch (item) {
          Gap() => false,
          Content() => holds(item),
        },
      ),
    ),
  );
}

/// The chords of [column], each staff's and each voice's in time order.
Iterable<TimedEvent> chordsOf(MeasureColumn column) sync* {
  for (final staff in column.staves) {
    for (final voice in staff.voices) {
      for (final timed in timedEvents(
        voice,
        measure: column.id,
        staff: staff.staff,
      )) {
        if (timed.event is ChordEvent) {
          yield timed;
        }
      }
    }
  }
}

/// Where every tie of [here], the chords of a bar [length] long, ends: on a
/// head of [here], or of [next], the chords of the bar played after it, which
/// are read only when a head of [here] has a tie. [jumps] says that bar is
/// not the one written after, so that a tie reaches only what opens it. The
/// links come in the order of [here] and of each chord's heads.
///
/// This is the one rule of where a tie ends, which the view, playback and the
/// MusicXML import read. A tie ends on a head of its pitch:
///
/// - on its staff where its note ends, in its voice, else in the lowest other
///   voice that no tie of its own lands on, as MusicXML lets a tie end in
///   another voice;
/// - else on its staff on the next head after that, in this bar or the one
///   after, as a note held over others into its chord;
/// - else where its note ends on another staff of its part ([samePart]).
///
/// A head that sounds the same under another spelling is one of its pitch,
/// after one spelled alike. A grace note's tie first takes the next grace of
/// its principal, or the principal, that has its pitch, and otherwise ends as
/// a note that stops where the principal starts. A head takes one tie.
List<TieLink> tieLinks(
  Iterable<TimedEvent> here,
  Length length, {
  required Iterable<TimedEvent> next,
  required bool Function(StaffId a, StaffId b) samePart,
  bool jumps = false,
}) {
  final chords = [...here];
  final sources = _sources(chords);
  final open = [
    for (final source in sources)
      if (source.to == null && source.note.tie) source,
  ];
  if (open.isNotEmpty) {
    _land(
      open,
      [
        ..._heads(chords, bar: 0),
        ..._heads(
          jumps ? next.where((timed) => timed.onset.isZero) : next,
          bar: 1,
        ),
      ],
      length,
      samePart,
    );
  }
  return [for (final source in sources) source.link];
}

/// A head a tie can end on.
final class _Head {
  _Head(this.bar, this.timed, this.note);

  /// 0 for the tie's own bar, 1 for the one after.
  final int bar;
  final TimedEvent timed;
  final Note note;
}

/// A tied head, where its note ends, and the head it ends on once found.
final class _Source {
  _Source(this.timed, this.note, this.end, [this.to]);

  final TimedEvent timed;
  final Note note;
  final Moment end;
  _Head? to;

  /// Whether [to] starts where the note ends; set with [to].
  bool adjacent = true;

  TieLink get link {
    final head = to;
    final respelled = head != null && head.note.tone != note.tone;
    return (
      from: NoteRef(timed.ref, note.id),
      to: head == null ? null : NoteRef(head.timed.ref, head.note.id),
      crosses: head?.bar == 1,
      plain:
          head != null &&
          adjacent &&
          !respelled &&
          head.timed.ref.staff == timed.ref.staff,
      respelled: respelled,
    );
  }
}

/// The tied heads of [chords], graces before their principal. A grace whose
/// tie stays among its principal's heads has its end already.
List<_Source> _sources(Iterable<TimedEvent> chords) {
  final sources = <_Source>[];
  for (final timed in chords) {
    final chord = timed.event as ChordEvent;
    for (final (i, grace) in chord.graces.indexed) {
      for (final note in grace.notes) {
        if (note.tie || note.letRing) {
          final later = [
            for (final other in chord.graces.skip(i + 1)) ...other.notes,
            ...chord.notes,
          ];
          final own = note.tie ? _ofPitch(later, note.tone) : null;
          sources.add(
            _Source(
              timed,
              note,
              timed.onset,
              own == null ? null : _Head(0, timed, own),
            ),
          );
        }
      }
    }
    for (final note in chord.notes) {
      if (note.tie || note.letRing) {
        sources.add(_Source(timed, note, timed.onset + timed.duration));
      }
    }
  }
  return sources;
}

Iterable<_Head> _heads(Iterable<TimedEvent> chords, {required int bar}) => [
  for (final timed in chords)
    for (final note in (timed.event as ChordEvent).notes)
      _Head(bar, timed, note),
];

/// Gives each of [open] its head among [heads]. The ties that end on their
/// own voice's next note take it first; the rest choose in the order their
/// notes end.
void _land(
  List<_Source> open,
  List<_Head> heads,
  Length length,
  bool Function(StaffId, StaffId) samePart,
) {
  final barEnd = Moment.zero + length;
  final taken = <(int, NoteId)>{};
  (int, Moment) endOf(_Source source) =>
      source.end < barEnd ? (0, source.end) : (1, Moment.zero);
  void take(_Source source, _Head head) {
    final (bar, at) = endOf(source);
    source
      ..to = head
      ..adjacent = head.bar == bar && head.timed.onset == at;
    taken.add((head.bar, head.note.id));
  }

  for (final source in open) {
    final (bar, at) = endOf(source);
    final own = heads.where(
      (head) =>
          head.bar == bar &&
          head.timed.onset == at &&
          head.timed.voice == source.timed.voice &&
          head.timed.ref.staff == source.timed.ref.staff &&
          head.note.tone == source.note.tone,
    );
    if (own.firstOrNull case final head?) {
      take(source, head);
    }
  }
  final rest = stableSorted(
    [
      for (final source in open)
        if (source.to == null) source,
    ],
    (a, b) {
      final byEnd = a.end.compareTo(b.end);
      return byEnd != 0 ? byEnd : a.timed.voice.index - b.timed.voice.index;
    },
  );
  for (final source in rest) {
    _Head? best;
    for (final head in heads) {
      if (!taken.contains((head.bar, head.note.id)) &&
          _reaches(source, head, endOf(source), samePart) &&
          (best == null || _prefer(source, head, best) < 0)) {
        best = head;
      }
    }
    if (best != null) {
      take(source, best);
    }
  }
}

/// Whether the tie of [source], whose note ends at [end], may end on [head].
bool _reaches(
  _Source source,
  _Head head,
  (int, Moment) end,
  bool Function(StaffId, StaffId) samePart,
) {
  final (bar, at) = end;
  final after = head.bar != bar
      ? head.bar - bar
      : head.timed.onset.compareTo(at);
  final from = source.timed.ref.staff;
  final on = head.timed.ref.staff;
  return after >= 0 &&
      (on == from || (after == 0 && samePart(from, on))) &&
      _sameSound(head.note.tone, source.note.tone);
}

/// Orders two heads [source] reaches, the better one first: on its staff,
/// then the earlier, then in its voice, then spelled as it is, then in the
/// lower voice.
int _prefer(_Source source, _Head a, _Head b) {
  int flag(bool good) => good ? 0 : 1;
  for (final order in [
    () =>
        flag(a.timed.ref.staff == source.timed.ref.staff) -
        flag(b.timed.ref.staff == source.timed.ref.staff),
    () => a.bar - b.bar,
    () => a.timed.onset.compareTo(b.timed.onset),
    () =>
        flag(a.timed.voice == source.timed.voice) -
        flag(b.timed.voice == source.timed.voice),
    () =>
        flag(a.note.tone == source.note.tone) -
        flag(b.note.tone == source.note.tone),
    () => a.timed.voice.index - b.timed.voice.index,
  ]) {
    final result = order();
    if (result != 0) {
      return result;
    }
  }
  return 0;
}

/// The head of [notes] with [tone], else one that sounds as it does.
Note? _ofPitch(List<Note> notes, Tone tone) =>
    notes.where((note) => note.tone == tone).firstOrNull ??
    notes.where((note) => _sameSound(note.tone, tone)).firstOrNull;

bool _sameSound(Tone a, Tone b) => switch ((a, b)) {
  (final Pitch a, final Pitch b) =>
    a.midiKey == b.midiKey && a.cents == b.cents,
  _ => a == b,
};
