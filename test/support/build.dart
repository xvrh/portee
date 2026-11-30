/// Changes a test makes to a score it built, each a plain rewrite of the
/// values it names, with no rules beyond those the model's constructors
/// check.
library;

import 'package:portee/portee.dart';

/// What a test makes a part from.
final class PartTemplate {
  const PartTemplate({
    required this.name,
    required this.instrument,
    this.shortName = '',
    this.staves = 1,
    this.clefs,
  });

  final String name;
  final String shortName;
  final Instrument instrument;
  final int staves;

  /// The clef of each staff; the instrument's on each when null.
  final List<Clef>? clefs;
}

/// A score of [bars] empty bars for [parts], with a tempo mark at the start
/// and ids 1, 2, 3… in document order.
Score blankScoreOf(
  List<PartTemplate> parts, {
  int bars = 2,
  Meter meter = Meter.fourFour,
  KeySignature key = KeySignature.cMajor,
}) {
  var next = 1;
  final built = <Part>[];
  final clefs = <(StaffId, Clef)>[];
  for (final template in parts) {
    final id = PartId(next++);
    final staves = <Staff>[];
    for (var i = 0; i < template.staves; i++) {
      final staff = Staff(id: StaffId(next++));
      staves.add(staff);
      clefs.add((staff.id, template.clefs?[i] ?? template.instrument.clef));
    }
    built.add(
      Part(
        id: id,
        name: template.name,
        shortName: template.shortName,
        instrument: template.instrument,
        staves: Seq(staves),
      ),
    );
  }
  return Score(
    meta: const ScoreMeta(),
    parts: Seq(built),
    measures: Seq([
      for (var bar = 0; bar < bars; bar++)
        MeasureColumn(
          id: MeasureId(next++),
          meter: meter,
          key: key,
          tempos: bar == 0
              ? Seq([
                  const TempoMark(offset: Moment.zero, tempo: Tempo.unmarked),
                ])
              : const Seq.empty(),
          staves: Seq([
            for (final (staff, clef) in clefs)
              StaffMeasure(
                staff: staff,
                clef: clef,
                voices: Seq([
                  Voice(
                    slot: VoiceSlot.one,
                    items: Seq([
                      MeasureRest(id: EventId(next++), span: meter.length),
                    ]),
                  ),
                ]),
              ),
          ]),
        ),
    ]),
  );
}

abstract interface class Change {
  Score apply(Score score);
}

/// [score] after [changes], one after the other.
Score changed(Score score, Iterable<Change> changes) =>
    changes.fold(score, (score, change) => change.apply(score));

/// Ids above every id of a score.
final class FreshIds {
  FreshIds(Score score) : _next = _largestId(score);

  int _next;

  int take() => ++_next;
}

int _largestId(Score score) {
  var largest = 0;
  void see(int id) => largest = id > largest ? id : largest;
  for (final part in score.parts) {
    see(part.id.value);
    for (final staff in part.staves) {
      see(staff.id.value);
    }
  }
  for (final column in score.measures) {
    see(column.id.value);
    for (final staff in column.staves) {
      for (final voice in staff.voices) {
        for (final event in eventsOf(voice.items)) {
          see(event.id.value);
          if (event is ChordEvent) {
            for (final chord in [
              event.notes,
              for (final g in event.graces) g.notes,
            ]) {
              for (final note in chord) {
                see(note.id.value);
              }
            }
            for (final grace in event.graces) {
              see(grace.id.value);
            }
          }
        }
        for (final tuplet in voice.items.whereType<Tuplet>()) {
          see(tuplet.id.value);
        }
      }
    }
  }
  for (final spanner in score.spanners) {
    see(spanner.id.value);
  }
  return largest;
}

/// Every event of [items], tuplet members included, in order.
Iterable<Event> eventsOf(Iterable<VoiceItem> items) => items.expand(
  (item) => switch (item) {
    Event() => [item],
    Tuplet() => eventsOf(item.members),
    Gap() => const <Event>[],
  },
);

Score _columns(
  Score score,
  bool Function(int bar) at,
  MeasureColumn Function(MeasureColumn column) rewrite,
) => score.copyWith(
  measures: Seq([
    for (final (i, column) in score.measures.indexed)
      at(i) ? rewrite(column) : column,
  ]),
);

Score _column(
  Score score,
  MeasureId id,
  MeasureColumn Function(MeasureColumn column) rewrite,
) => _columns(score, (i) => i == score.indexOf(id), rewrite);

Score _staffOfBar(
  Score score,
  MeasureId id,
  StaffId staff,
  StaffMeasure Function(StaffMeasure staff) rewrite,
) => _column(
  score,
  id,
  (column) => column.withStaff(rewrite(column.staff(staff))),
);

/// [score] with [rewrite] in place of every event it returns another for.
Score _events(Score score, Event Function(Event event) rewrite) {
  Content content(Content item) => switch (item) {
    Event() => rewrite(item),
    Tuplet() => Tuplet(
      id: item.id,
      ratio: item.ratio,
      unit: item.unit,
      members: Seq(item.members.map(content)),
      bracket: item.bracket,
    ),
  };
  StaffMeasure staffOf(StaffMeasure staff) => staff.copyWith(
    voices: Seq([
      for (final voice in staff.voices)
        Voice(
          slot: voice.slot,
          items: Seq([
            for (final item in voice.items)
              switch (item) {
                Gap() => item,
                Content() => content(item),
              },
          ]),
        ),
    ]),
  );
  return _columns(
    score,
    (_) => true,
    (column) => column.copyWith(staves: Seq(column.staves.map(staffOf))),
  );
}

/// The [items] that fit in [length], padded to it with rests in voice one
/// and a gap in the others.
List<VoiceItem> fitted(
  List<VoiceItem> items,
  Length length,
  Meter meter,
  VoiceSlot slot,
  FreshIds ids,
) {
  if (items case [
    MeasureRest(:final id, :final articulations, :final position),
  ]) {
    return [
      MeasureRest(
        id: id,
        span: length,
        articulations: articulations,
        position: position,
      ),
    ];
  }
  final kept = <VoiceItem>[];
  var used = Length.zero;
  for (final item in items) {
    if (used + item.span > length) {
      break;
    }
    kept.add(item);
    used += item.span;
  }
  return [
    ...kept,
    ...rests(Moment.zero + used, length - used, meter, slot, ids),
  ];
}

/// Rests over [gap] from [from] in voice one, or a gap in the others.
List<VoiceItem> rests(
  Moment from,
  Length gap,
  Meter meter,
  VoiceSlot slot,
  FreshIds ids,
) => !gap.isPositive
    ? const []
    : slot != VoiceSlot.one
    ? [Gap(gap)]
    : [
        for (final value in meter.spell(from, gap, rest: true))
          RestEvent(id: EventId(ids.take()), value: value),
      ];

final class SetKey implements Change {
  const SetKey({required this.from, required this.key});

  final MeasureId from;
  final KeySignature key;

  @override
  Score apply(Score score) {
    final first = score.indexOf(from);
    final was = score.measures[first].key;
    final end = score.measures.toList().indexWhere((c) => c.key != was, first);
    return _columns(
      score,
      (i) => i >= first && (end < 0 || i < end),
      (column) => column.copyWith(key: key),
    );
  }
}

final class SetMeter implements Change {
  const SetMeter({required this.from, required this.meter});

  final MeasureId from;
  final Meter meter;

  @override
  Score apply(Score score) {
    final first = score.indexOf(from);
    final was = score.measures[first].meter;
    final end = score.measures.toList().indexWhere(
      (c) => c.meter != was,
      first,
    );
    final ids = FreshIds(score);
    return _columns(
      score,
      (i) => i >= first && (end < 0 || i < end),
      (column) => _resized(column, meter, meter.length, ids),
    );
  }
}

MeasureColumn _resized(
  MeasureColumn column,
  Meter meter,
  Length length,
  FreshIds ids,
) => column.copyWith(
  meter: meter,
  irregularLength: () => length == meter.length ? null : length,
  staves: Seq([
    for (final staff in column.staves)
      staff.copyWith(
        voices: Seq([
          for (final voice in staff.voices)
            Voice(
              slot: voice.slot,
              items: Seq(
                fitted(voice.items.toList(), length, meter, voice.slot, ids),
              ),
            ),
        ]),
      ),
  ]),
);

final class SetBarLength implements Change {
  const SetBarLength(this.measure, this.length);

  final MeasureId measure;
  final Length? length;

  @override
  Score apply(Score score) {
    final ids = FreshIds(score);
    return _column(
      score,
      measure,
      (column) => _resized(
        column,
        column.meter,
        length ?? column.meter.length,
        ids,
      ),
    );
  }
}

/// Puts [clef] on [staff] from [at], up to the next clef stated after it.
final class SetClef implements Change {
  const SetClef({required this.staff, required this.at, required this.clef});

  final StaffId staff;
  final ScorePoint at;
  final Clef clef;

  @override
  Score apply(Score score) {
    final first = score.indexOf(at.measure);
    final measure = score.measures[first].staff(staff);
    final was = measure.clefAtEnd;
    var next = _staffOfBar(score, at.measure, staff, (own) {
      final changes = [
        for (final change in own.clefChanges)
          if (change.offset != at.offset) change,
        if (at.offset.isPositive) ClefChange(at.offset, clef),
      ]..sort((a, b) => a.offset.compareTo(b.offset));
      return own.copyWith(
        clef: at.offset.isZero ? clef : null,
        clefChanges: Seq(changes),
      );
    });
    if (next.measures[first].staff(staff).clefAtEnd == was) {
      return next;
    }
    final now = next.measures[first].staff(staff).clefAtEnd;
    for (var i = first + 1; i < next.measures.length; i++) {
      final own = next.measures[i].staff(staff);
      if (own.clef != was) {
        break;
      }
      next = _staffOfBar(
        next,
        next.measures[i].id,
        staff,
        (own) => own.copyWith(clef: now),
      );
      if (own.clefChanges.isNotEmpty) {
        break;
      }
    }
    return next;
  }
}

final class SetBreak implements Change {
  const SetBreak(this.measure, this.breakBefore);

  final MeasureId measure;
  final LayoutBreak? breakBefore;

  @override
  Score apply(Score score) => _column(
    score,
    measure,
    (column) => column.copyWith(breakBefore: () => breakBefore),
  );
}

final class SetVolta implements Change {
  const SetVolta(this.from, this.to, this.volta);

  final MeasureId from;
  final MeasureId to;
  final Volta? volta;

  @override
  Score apply(Score score) {
    final first = score.indexOf(from);
    final last = score.indexOf(to);
    return _columns(
      score,
      (i) => i >= first && i <= last,
      (column) => column.copyWith(volta: () => volta),
    );
  }
}

final class SetRepeatStart implements Change {
  const SetRepeatStart(this.measure, {required this.start});

  final MeasureId measure;
  final bool start;

  @override
  Score apply(Score score) =>
      _column(score, measure, (c) => c.copyWith(repeatStart: start));
}

final class SetRepeatEnd implements Change {
  const SetRepeatEnd(this.measure, this.end);

  final MeasureId measure;
  final RepeatEnd? end;

  @override
  Score apply(Score score) =>
      _column(score, measure, (c) => c.copyWith(repeatEnd: () => end));
}

final class SetBarline implements Change {
  const SetBarline(this.measure, this.barline);

  final MeasureId measure;
  final Barline barline;

  @override
  Score apply(Score score) =>
      _column(score, measure, (c) => c.copyWith(barline: barline));
}

final class SetKeyDisplay implements Change {
  const SetKeyDisplay(this.measure, this.display);

  final MeasureId measure;
  final SignatureDisplay display;

  @override
  Score apply(Score score) =>
      _column(score, measure, (c) => c.copyWith(keyDisplay: display));
}

final class SetMeterDisplay implements Change {
  const SetMeterDisplay(this.measure, this.display);

  final MeasureId measure;
  final SignatureDisplay display;

  @override
  Score apply(Score score) =>
      _column(score, measure, (c) => c.copyWith(meterDisplay: display));
}

final class SetTempoMarks implements Change {
  const SetTempoMarks(this.measure, this.tempos);

  final MeasureId measure;
  final Seq<TempoMark> tempos;

  @override
  Score apply(Score score) =>
      _column(score, measure, (c) => c.copyWith(tempos: tempos));
}

/// Puts [measure] under a sign repeating [bars] bars, on [staff] or every
/// staff. The two bars of a two-bar sign are [measure] and the one after.
final class SetMeasureRepeat implements Change {
  const SetMeasureRepeat(this.measure, {required this.bars, this.staff});

  final MeasureId measure;
  final int bars;
  final StaffId? staff;

  @override
  Score apply(Score score) {
    final first = score.indexOf(measure);
    final signs = bars == 1
        ? const [MeasureRepeat.oneBar]
        : const [MeasureRepeat.twoBarsFirst, MeasureRepeat.twoBarsSecond];
    final ids = FreshIds(score);
    var next = score;
    for (final (i, sign) in signs.indexed) {
      final column = next.measures[first + i];
      for (final own in column.staves) {
        if (staff != null && own.staff != staff) {
          continue;
        }
        next = _staffOfBar(
          next,
          column.id,
          own.staff,
          (own) => own.copyWith(
            clefChanges: const Seq.empty(),
            voices: Seq([
              Voice(
                slot: VoiceSlot.one,
                items: Seq([
                  MeasureRest(id: EventId(ids.take()), span: column.length),
                ]),
              ),
            ]),
            measureRepeat: () => sign,
          ),
        );
      }
    }
    return next;
  }
}

/// [count] bars of rests before [before], or at the end, in the meter, key
/// and clefs in effect there.
final class InsertMeasures implements Change {
  const InsertMeasures({this.before, this.count = 1});

  final MeasureId? before;
  final int count;

  @override
  Score apply(Score score) {
    final at = before == null ? score.measures.length : score.indexOf(before!);
    final like = score.measures[at == 0 ? 0 : at - 1];
    final ids = FreshIds(score);
    MeasureColumn bar() => MeasureColumn(
      id: MeasureId(ids.take()),
      meter: like.meter,
      key: like.key,
      staves: Seq([
        for (final staff in like.staves)
          StaffMeasure(
            staff: staff.staff,
            clef: at == 0 ? staff.clef : staff.clefAtEnd,
            voices: Seq([
              Voice(
                slot: VoiceSlot.one,
                items: Seq([
                  MeasureRest(
                    id: EventId(ids.take()),
                    span: like.meter.length,
                  ),
                ]),
              ),
            ]),
          ),
      ]),
    );
    final measures = score.measures.toList()
      ..insertAll(at, [for (var i = 0; i < count; i++) bar()]);
    return score.copyWith(measures: Seq(measures));
  }
}

final class SetLyric implements Change {
  const SetLyric(this.event, this.verse, this.lyric);

  final EventRef event;
  final int verse;
  final Lyric? lyric;

  @override
  Score apply(Score score) => _events(
    score,
    (own) => own is! ChordEvent || own.id != event.id
        ? own
        : own.copyWith(
            lyrics: Seq(
              [
                for (final other in own.lyrics)
                  if (other.verse != verse) other,
                ?lyric,
              ]..sort((a, b) => a.verse - b.verse),
            ),
          ),
  );
}

final class AddSpanner implements Change {
  const AddSpanner({
    required this.kind,
    required this.staff,
    required this.first,
    required this.last,
    this.voice,
  });

  final SpannerKind kind;
  final StaffId staff;
  final ScorePoint first;
  final ScorePoint last;
  final VoiceSlot? voice;

  @override
  Score apply(Score score) => score.copyWith(
    spanners: Seq([
      ...score.spanners,
      Spanner(
        id: SpannerId(FreshIds(score).take()),
        kind: kind,
        staff: staff,
        voice: voice,
        first: first,
        last: last,
      ),
    ]),
  );
}

final class SetPartHidden implements Change {
  const SetPartHidden(this.part, {required this.hidden});

  final PartId part;
  final bool hidden;

  @override
  Score apply(Score score) => score.copyWith(
    parts: Seq([
      for (final own in score.parts)
        own.id == part ? own.copyWith(hidden: hidden) : own,
    ]),
  );
}

/// Writes a note of [value] at [at], over whatever the voice holds there,
/// splitting what it cuts into rests. Top-level items only, no tuplets.
final class EnterNote implements Change {
  const EnterNote({required this.at, required this.tone, required this.value});

  final VoicePoint at;
  final Tone tone;
  final NoteValue value;

  @override
  Score apply(Score score) {
    final column = score.measures[score.indexOf(at.at.measure)];
    final own = column.staff(at.staff);
    final items = own.voice(at.voice)?.items.toList() ?? [Gap(column.length)];
    final ids = FreshIds(score);
    final start = at.at.offset;
    final end = start + value.length;
    final before = <VoiceItem>[];
    final after = <VoiceItem>[];
    var onset = Moment.zero;
    for (final item in items) {
      final span = item is MeasureRest ? column.length : item.span;
      final next = onset + span;
      if (next <= start) {
        before.add(item);
      } else if (onset >= end) {
        after.add(item);
      } else {
        if (onset < start) {
          before.addAll(
            rests(onset, onset.until(start), column.meter, at.voice, ids),
          );
        }
        if (next > end) {
          after.addAll(
            rests(end, end.until(next), column.meter, at.voice, ids),
          );
        }
      }
      onset = next;
    }
    final note = switch (tone) {
      Pitch() => PitchedNote(id: NoteId(ids.take()), pitch: tone as Pitch),
      Drum() => DrumNote(id: NoteId(ids.take()), drum: tone as Drum),
    };
    final chord = ChordEvent(
      id: EventId(ids.take()),
      value: value,
      notes: Seq([note]),
    );
    return _staffOfBar(
      score,
      column.id,
      at.staff,
      (own) => own.withVoice(
        Voice(slot: at.voice, items: Seq([...before, chord, ...after])),
      ),
    );
  }
}

final class AddToChord implements Change {
  const AddToChord({required this.event, required this.tone});

  final EventRef event;
  final Pitch tone;

  @override
  Score apply(Score score) {
    final note = PitchedNote(id: NoteId(FreshIds(score).take()), pitch: tone);
    return _events(
      score,
      (own) => own is! ChordEvent || own.id != event.id
          ? own
          : own.copyWith(
              notes: Seq(
                [...own.notes, note]..sort((a, b) => a.tone.compareTo(b.tone)),
              ),
            ),
    );
  }
}

/// Every mark of [kind] taken out of the score, which a layout that omits
/// [kind] reads as if it had been.
final class RemoveMarks implements Change {
  const RemoveMarks(this.kind);

  final MarkKind kind;

  @override
  Score apply(Score score) => switch (kind) {
    MarkKind.chordSymbols => _withoutDirections<ChordSymbol>(score),
    MarkKind.lyrics => _events(
      score,
      (event) => event is ChordEvent
          ? event.copyWith(lyrics: const Seq.empty())
          : event,
    ),
    MarkKind.dynamics => _withoutDirections<DynamicMark>(score).copyWith(
      spanners: Seq([
        for (final spanner in score.spanners)
          if (spanner.kind is! Hairpin) spanner,
      ]),
    ),
    MarkKind.textDirections => _withoutDirections<TextMark>(score),
    MarkKind.tempos =>
      _columns(
        score,
        (_) => true,
        (column) => column.copyWith(tempos: const Seq.empty()),
      ).copyWith(
        spanners: Seq([
          for (final spanner in score.spanners)
            if (spanner.kind is! TempoLine) spanner,
        ]),
      ),
    MarkKind.fingerings => _events(
      score,
      (event) => event is ChordEvent
          ? event.copyWith(
              notes: Seq([
                for (final note in event.notes)
                  note is PitchedNote
                      ? note.copyWith(fingering: () => null)
                      : note,
              ]),
            )
          : event,
    ),
    MarkKind.articulations => _events(score, _unmarked),
  };
}

Score _withoutDirections<T extends StaffDirection>(Score score) => _columns(
  score,
  (_) => true,
  (column) => column.copyWith(
    staves: Seq([
      for (final staff in column.staves)
        staff.copyWith(
          directions: Seq([
            for (final direction in staff.directions)
              if (direction is! T) direction,
          ]),
        ),
    ]),
  ),
);

Event _unmarked(Event event) => switch (event) {
  ChordEvent() => event.copyWith(articulations: const {}),
  RestEvent(:final id, :final value, :final hidden, :final position) =>
    RestEvent(id: id, value: value, hidden: hidden, position: position),
  MeasureRest(:final id, :final span, :final position) => MeasureRest(
    id: id,
    span: span,
    position: position,
  ),
};
