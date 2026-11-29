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
/// are read only when a head of [here] has a tie. The links come in the order
/// of [here] and of each chord's heads.
///
/// [jumps] says of a staff that what it plays next is not what is written
/// after these chords, as after a repeat or under a measure-repeat sign. A
/// tie from it then crosses only from a note that ends the bar, to what opens
/// the next.
///
/// This is the one rule of where a tie ends, which the view, playback and the
/// MusicXML import read. A tie ends on a head of its pitch:
///
/// - on its staff where its note ends, in its voice, else in the lowest other
///   voice, as MusicXML lets a tie end in another voice;
/// - else on its staff on the next head after that, in this bar or the one
///   after, as a note held over others into its chord;
/// - else where its note ends on another staff of its part ([samePart]).
///
/// A head that sounds the same under another spelling is one of its pitch,
/// after one spelled alike. A grace note that ties on is a head like any
/// other, before the chord it leads to. A grace note's own tie first takes
/// the next grace of its principal, or the principal, that has its pitch, and
/// otherwise ends as a note that stops where the principal starts.
///
/// A head takes one tie. A tie inside its bar has its head before a tie from
/// the bar before, and a tie that ends where its note does before one held
/// over other notes.
List<TieLink> tieLinks(
  Iterable<TimedEvent> here,
  Length length, {
  required Iterable<TimedEvent> next,
  required bool Function(StaffId a, StaffId b) samePart,
  bool Function(StaffId staff) jumps = _never,
}) {
  final chords = [...here];
  final sources = _sources(chords);
  final open = _open(sources);
  if (open.isNotEmpty) {
    final after = [...next];
    final heads = [..._heads(chords, bar: 0), ..._heads(after, bar: 1)];
    _Landing(heads, open, Moment.zero + length, samePart, jumps)
      ..takeAll(sources, bar: 0)
      ..takeAll(_within(after, samePart), bar: 1)
      ..land(open);
  }
  return [for (final source in sources) source.link];
}

bool _never(StaffId staff) => false;

/// The tied heads of [chords] with the ends they have inside their bar.
List<_Source> _within(
  List<TimedEvent> chords,
  bool Function(StaffId, StaffId) samePart,
) {
  final sources = _sources(chords);
  final open = _open(sources);
  if (open.isNotEmpty) {
    _Landing(_heads(chords, bar: 0), open, null, samePart, _never)
      ..takeAll(sources, bar: 0)
      ..land(open);
  }
  return sources;
}

/// Those of [sources] whose end is still to be found.
List<_Source> _open(List<_Source> sources) => [
  for (final source in sources)
    if (source.to == null && source.note.tie) source,
];

/// A head a tie can end on.
final class _Head {
  _Head(this.bar, this.timed, this.note, {this.grace = false});

  /// 0 for the tie's own bar, 1 for the one after.
  final int bar;
  final TimedEvent timed;
  final Note note;

  /// Whether it is a grace note of [timed].
  final bool grace;

  (int, Moment) get time => (bar, timed.onset);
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

  StaffId get staff => timed.ref.staff;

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
          head.timed.ref.staff == staff,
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
          final own = note.tie ? _amongOwn(chord, i, note.tone) : null;
          sources.add(_Source(timed, note, timed.onset, own?.call(timed)));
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

/// The head of [tone] among the graces of [chord] after the one at [index],
/// else among its own heads: the first spelled alike, or the first that
/// sounds the same. Null when there is none.
_Head Function(TimedEvent)? _amongOwn(ChordEvent chord, int index, Tone tone) {
  final later = [
    for (final grace in chord.graces.skip(index + 1))
      for (final note in grace.notes) (note, true),
    for (final note in chord.notes) (note, false),
  ];
  final found =
      later.where((head) => head.$1.tone == tone).firstOrNull ??
      later.where((head) => _sound(head.$1.tone) == _sound(tone)).firstOrNull;
  return found == null
      ? null
      : (timed) => _Head(0, timed, found.$1, grace: found.$2);
}

/// The heads of [chords] that a tie from elsewhere can end on: each chord's,
/// after those of its graces that tie on.
List<_Head> _heads(Iterable<TimedEvent> chords, {required int bar}) => [
  for (final timed in chords)
    if (timed.event case ChordEvent(:final graces, :final notes)) ...[
      for (final grace in graces)
        for (final note in grace.notes)
          if (note.tie) _Head(bar, timed, note, grace: true),
      for (final note in notes) _Head(bar, timed, note),
    ],
];

/// What a tie matches on: the sound of a pitch, however spelled, or a drum.
Object _sound(Tone tone) => switch (tone) {
  Pitch(:final midiKey, :final cents) => midiKey * 100 + cents,
  Drum() => tone,
};

int _compare((int, Moment) a, (int, Moment) b) =>
    a.$1 != b.$1 ? a.$1 - b.$1 : a.$2.compareTo(b.$2);

/// Gives tied heads their ends among the heads of a bar and of the one after,
/// found by staff and sound so that a bar of many ties stays quick.
final class _Landing {
  /// Of [heads], only those that sound as one of [open] does are kept.
  _Landing(
    List<_Head> heads,
    List<_Source> open,
    this.barEnd,
    this.samePart,
    this.jumps,
  ) {
    final wanted = {for (final source in open) _sound(source.note.tone)};
    for (final head in heads) {
      final sound = _sound(head.note.tone);
      if (wanted.contains(sound)) {
        (_heads[(head.timed.ref.staff, sound)] ??= []).add(head);
        (_staves[sound] ??= {}).add(head.timed.ref.staff);
      }
    }
    _heads.updateAll(
      (_, list) => stableSorted(list, (a, b) => _compare(a.time, b.time)),
    );
  }

  /// The end of the ties' bar, or null when no bar follows it.
  final Moment? barEnd;
  final bool Function(StaffId, StaffId) samePart;
  final bool Function(StaffId) jumps;

  /// Each staff's heads of each sound, in time order.
  final Map<(StaffId, Object), List<_Head>> _heads = {};

  /// The staves that have a head of each sound.
  final Map<Object, Set<StaffId>> _staves = {};

  /// The heads that have their tie, by bar and note.
  final Set<(int, NoteId)> _taken = {};

  /// Holds the heads that [sources], ties of the bar at [bar], end on.
  void takeAll(List<_Source> sources, {required int bar}) {
    for (final source in sources) {
      if (source.to case final head?) {
        _taken.add((bar, head.note.id));
      }
    }
  }

  /// Gives each of [open] its head: first those that end on their own
  /// voice's next note, then those that end where their note does on their
  /// staff, then the rest, each in the order their notes end.
  void land(List<_Source> open) {
    final ordered = stableSorted(open, (a, b) {
      final byEnd = a.end.compareTo(b.end);
      return byEnd != 0 ? byEnd : a.timed.voice.index - b.timed.voice.index;
    });
    void give(_Head? Function(_Source) find) {
      for (final source in ordered) {
        if (source.to == null) {
          if (find(source) case final head?) {
            _take(source, head);
          }
        }
      }
    }

    give((source) {
      final head = _onStaff(source, source.staff, onlyAtEnd: true);
      return head != null &&
              head.timed.voice == source.timed.voice &&
              head.note.tone == source.note.tone
          ? head
          : null;
    });
    give((source) => _onStaff(source, source.staff, onlyAtEnd: true));
    give(
      (source) =>
          _onStaff(source, source.staff, onlyAtEnd: false) ??
          _onOtherStaff(source),
    );
  }

  (int, Moment) _endOf(_Source source) => switch (barEnd) {
    final end? when source.end >= end => (1, Moment.zero),
    _ => (0, source.end),
  };

  void _take(_Source source, _Head head) {
    source
      ..to = head
      ..adjacent = _compare(head.time, _endOf(source)) == 0;
    _taken.add((head.bar, head.note.id));
  }

  /// The best head of [staff] for [source] at the first time that has one
  /// free, from where its note ends, or only there.
  _Head? _onStaff(_Source source, StaffId staff, {required bool onlyAtEnd}) {
    final heads = _heads[(staff, _sound(source.note.tone))];
    if (heads == null) {
      return null;
    }
    final end = _endOf(source);
    var i = _firstFrom(heads, end);
    while (i < heads.length) {
      final time = heads[i].time;
      if (onlyAtEnd && _compare(time, end) != 0 || _jumped(source, time)) {
        return null;
      }
      _Head? best;
      for (; i < heads.length && _compare(heads[i].time, time) == 0; i++) {
        if (_free(source, heads[i]) &&
            (best == null || _prefer(source, heads[i], best) < 0)) {
          best = heads[i];
        }
      }
      if (best != null) {
        return best;
      }
    }
    return null;
  }

  /// The best head for [source] on another staff of its part, where its note
  /// ends.
  _Head? _onOtherStaff(_Source source) {
    _Head? best;
    for (final staff
        in _staves[_sound(source.note.tone)] ?? const <StaffId>{}) {
      if (staff != source.staff && samePart(source.staff, staff)) {
        final head = _onStaff(source, staff, onlyAtEnd: true);
        if (head != null && (best == null || _prefer(source, head, best) < 0)) {
          best = head;
        }
      }
    }
    return best;
  }

  /// Whether [time] is out of reach of [source] because what plays next is not
  /// what is written after it.
  bool _jumped(_Source source, (int, Moment) time) =>
      time.$1 == 1 &&
      jumps(source.staff) &&
      (!time.$2.isZero || _compare(_endOf(source), (1, Moment.zero)) != 0);

  /// Whether [head] may still take the tie of [source].
  bool _free(_Source source, _Head head) =>
      !_taken.contains((head.bar, head.note.id)) &&
      !(head.grace && head.timed.ref == source.timed.ref);
}

/// The index of the first of [heads], in time order, at or after [time].
int _firstFrom(List<_Head> heads, (int, Moment) time) {
  var low = 0;
  var high = heads.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (_compare(heads[mid].time, time) < 0) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  return low;
}

/// Orders two heads at one time, the better one for [source] first: in its
/// voice, then spelled as it is, then a grace note, then in the lower voice.
int _prefer(_Source source, _Head a, _Head b) {
  int flag(bool good) => good ? 0 : 1;
  final byVoice =
      flag(a.timed.voice == source.timed.voice) -
      flag(b.timed.voice == source.timed.voice);
  if (byVoice != 0) {
    return byVoice;
  }
  final bySpelling =
      flag(a.note.tone == source.note.tone) -
      flag(b.note.tone == source.note.tone);
  if (bySpelling != 0) {
    return bySpelling;
  }
  final byGrace = flag(a.grace) - flag(b.grace);
  return byGrace != 0 ? byGrace : a.timed.voice.index - b.timed.voice.index;
}
