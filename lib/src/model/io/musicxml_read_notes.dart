part of 'musicxml_read.dart';

/// What the bar's last note that was not a grace left for a `<chord/>` note
/// to join.
sealed class _Last {
  const _Last();
}

final class _LastChord extends _Last {
  const _LastChord(this.record);

  final ChordRecord record;
}

final class _LastRest extends _Last {
  const _LastRest();
}

final class _LastCue extends _Last {
  const _LastCue();
}

/// A grace chord waiting for its principal chord. Its line ends wait with
/// it, since they attach to that chord.
final class _PendingGrace {
  _PendingGrace(this.record);

  final GraceRecord record;
  final marks = <void Function(EventRecord)>[];

  /// The slurs that start on it, by number, each with its line start in
  /// case its stop is not on the principal.
  final slurs = <String, void Function(EventRecord)>{};
}

/// A tuplet whose members are still being read.
final class _Frame {
  _Frame({
    required this.id,
    required this.ratio,
    required this.unit,
    required this.bracket,
    required this.onset,
    required this.source,
    required this.number,
    required this.scale,
  });

  final TupletId id;
  final TupletRatio ratio;

  /// Null until the members show it, when the file does not state it.
  final NoteValue? unit;

  final TupletBracket bracket;
  final Moment onset;

  /// The `<tuplet>` that opened it, or the `<time-modification>` of its
  /// first note when none did.
  final Source source;

  /// The number its stop must name, or null when the file marks no start
  /// and it closes once full.
  final String? number;

  /// Sounding length over written length inside it, enclosing tuplets
  /// included.
  final Fraction scale;

  final members = <LaneItem>[];

  /// The written length of [members].
  Length written = Length.zero;

  bool get implicit => number == null;
}

typedef _Modification = ({TupletRatio ratio, NoteValue? unit, Source source});

final List<NoteValue> _values = [
  for (final base in DurationBase.values)
    for (var dots = 0; dots <= 3; dots++)
      if (valueProblem(NoteValue(base, dots: dots)) == null)
        NoteValue(base, dots: dots),
];

NoteValue? _valueOf(Length length) =>
    _values.where((value) => value.length == length).firstOrNull;

extension on _BarReader {
  void _note(XmlElement note) {
    final index = part.notes++;
    if (note.getElement('grace') case final grace?) {
      _grace(note, grace, index);
      return;
    }
    lastGrace = null;
    final duration = _duration(note);
    if (!_hasTone(note) && note.getElement('rest') == null) {
      _warn(Source(note), 'a note with no pitch; read as a rest');
    }
    final chord = note.getElement('chord');
    if (note.getElement('cue') != null) {
      if (chord == null) {
        final staff = _staff(note);
        lanes[_voice(note, staff)]?.graces.clear();
        _advance(duration.length, Source(duration.element));
      }
      last = const _LastCue();
      return;
    }
    if (chord != null) {
      switch (last) {
        case _LastCue():
          return;
        case _LastRest():
          _warn(Source(chord), 'a chord note follows a rest; left out');
          return;
        // The chord lasts as long as its first note. Exporters such as
        // Sibelius write the other notes' durations without dots or tuplets.
        case _LastChord(:final record):
          if (_hasTone(note) && note.getElement('rest') == null) {
            _addNote(record, note, index);
          }
          return;
        case null:
          break;
      }
    }
    _event(note, index, duration);
  }

  void _event(
    XmlElement note,
    int index,
    ({XmlElement element, Fraction raw, Length length}) duration,
  ) {
    final staff = _staff(note);
    var lane = _lane(
      _voice(note, staff),
      staff,
      Source(note.getElement('voice') ?? note),
    );
    final modification = _modification(note);
    final marks = _notations(note);
    final starts = [
      for (final mark in marks)
        if (mark.name == 'tuplet' && mark.getAttribute('type') == 'start') mark,
    ];
    lane = _placed(lane, note, modification?.ratio, starts.isNotEmpty);
    final record = lane.record;
    final onset = cursor;
    for (final start in starts) {
      _open(lane, start, modification, onset);
    }
    final scale =
        lane.frames.lastOrNull?.scale ??
        modification?.ratio.scale ??
        Fraction.one;
    final inTuplet = lane.frames.isNotEmpty || modification != null;

    final rest = note.getElement('rest') ?? (_hasTone(note) ? null : note);
    final type = note.getElement('type');
    final at = Source(duration.element);
    final timed = _timing(
      note,
      duration,
      scale: scale,
      inTuplet: inTuplet,
      isRest: rest != null,
    );
    final value = timed.value;
    final next = timed.next;
    if (value != null && lane.frames.isEmpty && modification != null) {
      lane.frames.add(
        _Frame(
          id: TupletId(part.ids.take()),
          ratio: modification.ratio,
          unit: modification.unit ?? value,
          bracket: TupletBracket.auto,
          onset: onset,
          source: modification.source,
          number: null,
          scale: scale,
        ),
      );
    }

    final end = _storable(timed.end, at);
    final id = EventId(part.ids.take());
    final EventRecord event;
    if (rest != null) {
      lane.graces.clear();
      event = _restRecord(
        note,
        rest,
        (onset: onset, end: end, id: id, lane: record, value: value),
        typed: type != null,
        at: at,
      );
      for (final emit in _lineMarks(marks, index)) {
        emit(event);
      }
      last = const _LastRest();
    } else {
      final chord = ChordRecord(
        onset: onset,
        end: end,
        id: id,
        note: Source(note),
        lane: record,
        value: value!,
        graces: [for (final grace in lane.graces) grace.record],
      );
      _readChord(lane, chord, note, index);
      last = _LastChord(chord);
      event = chord;
    }

    final frame = lane.frames.lastOrNull;
    if (frame == null) {
      record.items.add(event);
    } else {
      frame
        ..members.add(event)
        ..written += value!.length;
    }
    cursor = next ?? end;
    if (cursor > furthest) {
      furthest = cursor;
    }
    record.end = end;
    if (frame
        case _Frame(implicit: true, :final unit?, :final written, :final ratio)
        when written >= unit.length * Fraction(ratio.actual)) {
      if (written == unit.length * Fraction(ratio.actual)) {
        _close(lane, unit);
      } else {
        _closeFilled(lane);
      }
    }
    _stopTuplets(lane, marks);
  }

  /// The value a note lasts and where it ends, from its `<type>` and its
  /// duration. A `next` apart from the end is where the following note
  /// starts, when the value is shorter than the file's duration.
  ({NoteValue? value, Moment end, Moment? next}) _timing(
    XmlElement note,
    ({XmlElement element, Fraction raw, Length length}) duration, {
    required Fraction scale,
    required bool inTuplet,
    required bool isRest,
  }) {
    final type = note.getElement('type');
    final at = Source(duration.element);
    var value = type == null
        ? _valueOf(Length(duration.length.wholeNotes / scale))
        : _value(type, note.findElements('dot').length);
    var end = cursor + duration.length;
    Moment? next;
    if (type != null && value != null) {
      var exact = value.length.wholeNotes * scale;
      if (!storable(exact)) {
        _warn(at, '$unstorable; rounded');
        exact = storableNear(exact);
      }
      final agrees = inTuplet
          ? _near(duration.raw, exact)
          : exact == duration.length.wholeNotes;
      final keepsWritten = agrees || (!isRest && !inTuplet);
      final shortened = value.dots < note.findElements('dot').length;
      if (shortened &&
          !agrees &&
          !inTuplet &&
          startProblem(end) == null &&
          exact < duration.length.wholeNotes) {
        // The dots the model could not hold leave a gap, so the notes after
        // it keep the file's times.
        next = end;
        end = cursor + Length(exact);
      } else if (keepsWritten || inTuplet) {
        if (!keepsWritten) {
          _warn(at, 'the duration does not match the written value');
        }
        end = cursor + Length(exact);
        if (!agrees) {
          ahead += exact - duration.length.wholeNotes;
        }
      } else {
        value = null;
      }
    }
    if (value == null && isRest && !inTuplet) {
      end = _onGrid(end, at);
    }
    if (value == null && (!isRest || inTuplet)) {
      value = _nearestValue(
        Length(duration.length.wholeNotes / scale),
        Source(note),
      );
      end = cursor + Length(value.length.wholeNotes * scale);
    }
    return (value: value, end: end, next: next);
  }

  RestRecord _restRecord(
    XmlElement note,
    XmlElement rest,
    ({
      Moment onset,
      Moment end,
      EventId id,
      LaneRecord lane,
      NoteValue? value,
    })
    record, {
    required bool typed,
    required Source at,
  }) =>
      RestRecord(
          onset: record.onset,
          end: record.end,
          id: record.id,
          note: Source(note),
          lane: record.lane,
          value: record.value,
          typed: typed,
          hidden:
              note.getAttribute('print-object') == 'no' ||
              identical(rest, note),
          measure: rest.getAttribute('measure') == 'yes',
          rest: Source(rest),
          durationSource: at,
          position: _restPosition(rest),
        )
        ..fermatas.addAll([
          for (final mark in _notations(note))
            if (mark.name == 'fermata') fermataOf(mark.getAttribute('type')),
        ]);

  Pitch? _restPosition(XmlElement rest) {
    final step = rest.getElement('display-step');
    final octave = rest.getElement('display-octave');
    return step == null || octave == null
        ? null
        : Pitch(_step(part.warnings, step), _octave(part.warnings, octave));
  }

  /// Gives [chord] the graces waiting for it, its beam and its first note.
  void _readChord(_Lane lane, ChordRecord chord, XmlElement note, int index) {
    final stops = {
      for (final mark in _notations(note))
        if (mark.name == 'slur' && mark.getAttribute('type') == 'stop')
          mark.getAttribute('number') ?? '1',
    };
    final ending = <String>{};
    for (final grace in lane.graces) {
      for (final emit in grace.marks) {
        emit(chord);
      }
      for (final MapEntry(key: number, value: start) in grace.slurs.entries) {
        if (stops.contains(number) && ending.add(number)) {
          grace.record.slurred = true;
        } else {
          start(chord);
        }
      }
    }
    lane.graces.clear();
    if (part.joins case final joins?) {
      final beam = note
          .findElements('beam')
          .where((beam) => (beam.getAttribute('number') ?? '1') == '1')
          .firstOrNull
          ?.innerText
          .trim();
      joins[chord.id] = beam == 'continue' || beam == 'end';
    }
    _addNote(chord, note, index, ending);
  }

  /// Closes the tuplets the note's `<tuplet type="stop">` marks end. A note
  /// that ends nested tuplets may list their stops in any order, so they
  /// close innermost first.
  void _stopTuplets(_Lane lane, List<XmlElement> marks) {
    final depths = {
      for (final mark in marks)
        if (mark.name == 'tuplet' && mark.getAttribute('type') == 'stop')
          mark: lane.frames.lastIndexWhere(
            (frame) => frame.number == (mark.getAttribute('number') ?? '1'),
          ),
    };
    final stops =
        depths.keys
            .where(
              (stop) =>
                  depths[stop]! >= 0 ||
                  !lane.ignoredTuplets.remove(
                    stop.getAttribute('number') ?? '1',
                  ),
            )
            .toList()
          ..sort((a, b) => depths[b]!.compareTo(depths[a]!));
    for (final stop in stops) {
      _stop(lane, stop);
    }
  }

  /// The lane the note at the cursor goes in: [lane], or a voice beside it
  /// where it would overlap, once that lane's tuplets are closed or bridged
  /// up to the cursor. In no tuplet the note starts on the 128th grid.
  _Lane _placed(
    _Lane lane,
    XmlElement note,
    TupletRatio? ratio,
    bool starts,
  ) {
    var placed = lane;
    while (true) {
      if (cursor < placed.record.end) {
        placed = _overflow(placed, note);
      }
      final record = placed.record;
      if (placed.frames.lastOrNull
          case _Frame(implicit: true, ratio: final open)
          when cursor > record.end || ratio != open || starts) {
        _closeFilled(placed);
      }
      while (cursor > record.end && placed.frames.isNotEmpty) {
        _bridge(placed, cursor);
      }
      if (cursor >= record.end) {
        break;
      }
    }
    if (placed.frames.isEmpty) {
      final snapped = _onGrid(cursor, Source(note));
      cursor = snapped < placed.record.end ? placed.record.end : snapped;
    }
    return placed;
  }

  bool _hasTone(XmlElement note) =>
      note.getElement('pitch') != null || note.getElement('unpitched') != null;

  /// The lane for a note that starts before its voice's last note ends: a
  /// voice of its own beside it, which takes a free slot.
  _Lane _overflow(_Lane lane, XmlElement note) {
    for (var n = 1; ; n++) {
      final key = -(1000000 + lane.record.voice * 100 + n);
      final other = lanes[key];
      if (other == null) {
        _warn(
          Source(note),
          'overlaps the previous note in its voice; drawn as another voice',
        );
        return lanes[key] = _Lane(
          LaneRecord(
            voice: lane.record.voice,
            staff: lane.record.staff,
            voiceSource: Source(note),
          ),
        );
      }
      if (other.record.staff == lane.record.staff &&
          cursor >= other.record.end) {
        return other;
      }
    }
  }

  /// Fills a hole in the innermost tuplet with a hidden rest up to [onset],
  /// or closes the tuplet when no value writes the hole.
  void _bridge(_Lane lane, Moment onset) {
    final frame = lane.frames.last;
    final hole = Length(lane.record.end.until(onset).wholeNotes / frame.scale);
    _warn(frame.source, 'a gap inside a tuplet; filled with a hidden rest');
    if (_valueOf(hole) case final value?) {
      _rest(lane, frame, value);
    } else {
      _closeFilled(lane);
    }
  }

  /// A hidden rest of [value] at the end of [frame].
  void _rest(_Lane lane, _Frame frame, NoteValue value) {
    final record = lane.record;
    final onset = record.end;
    final end = onset + Length(value.length.wholeNotes * frame.scale);
    frame
      ..members.add(
        RestRecord(
          onset: onset,
          end: end,
          id: EventId(part.ids.take()),
          note: frame.source,
          lane: record,
          value: value,
          typed: true,
          hidden: true,
          measure: false,
          rest: frame.source,
          durationSource: frame.source,
        ),
      )
      ..written += value.length;
    record.end = end;
    if (end > furthest) {
      furthest = end;
    }
  }

  /// The value nearest below [length], or the shortest, for a duration no
  /// value writes.
  NoteValue _nearestValue(Length length, Source at) {
    final below = _values.where((value) => value.length <= length);
    final value = below.isEmpty
        ? NoteValue.quarter
        : below.reduce((a, b) => b.length > a.length ? b : a);
    _warn(at, 'no note value has this duration; drawn as a $value');
    return value;
  }

  /// Whether [raw] divisions are less than one division from [exact] whole
  /// notes, which is as close as a file can write a tuplet's length when
  /// its divisions do not divide it.
  bool _near(Fraction raw, Fraction exact) {
    final expected = exact * part.perWhole!;
    if (!storable(expected)) {
      return false;
    }
    final off = raw - expected;
    return (off.isNegative ? -off : off) < Fraction.one;
  }

  /// The value [type] and [dots] write, or the one with the most dots the
  /// model holds: at most three, and a whole number of 128th notes. Null for
  /// a type the model has no value for.
  NoteValue? _value(XmlElement type, int dots) {
    final base = baseByTypeName[type.innerText.trim()];
    if (base == null) {
      _warn(Source(type), 'no such note type; read from the duration');
      return null;
    }
    var kept = dots > 3 ? 3 : dots;
    while (kept > 0 && valueProblem(NoteValue(base, dots: kept)) != null) {
      kept--;
    }
    final value = NoteValue(base, dots: kept);
    if (valueProblem(value) case final problem?) {
      _warn(Source(type), '$problem; read from the duration');
      return null;
    }
    if (kept != dots) {
      part.warnings.add(
        Source(type).warning('drawn with $kept dots instead of $dots'),
      );
    }
    return value;
  }

  _Modification? _modification(XmlElement note) {
    final element = note.getElement('time-modification');
    if (element == null) {
      return null;
    }
    final type = element.getElement('normal-type');
    final actual = _term(
      element.getElement('actual-notes'),
      element,
      'actual-notes',
    );
    final normal = _term(
      element.getElement('normal-notes'),
      element,
      'normal-notes',
    );
    if (actual == null || normal == null) {
      return null;
    }
    return (
      ratio: TupletRatio(actual, normal),
      unit: type == null
          ? null
          : _value(type, element.findElements('normal-dot').length),
      source: Source(element),
    );
  }

  /// One term of a tuplet ratio, from [parent]'s child [element], or null
  /// when it states none.
  int? _term(XmlElement? element, XmlElement parent, String name) {
    final term = element == null ? null : integerOf(element.innerText);
    final problem = term == null ? 'no $name' : ratioTermProblem(term);
    if (problem != null) {
      _warn(Source(element ?? parent), '$problem; the tuplet is left out');
      return null;
    }
    return term;
  }

  void _open(
    _Lane lane,
    XmlElement tuplet,
    _Modification? modification,
    Moment onset,
  ) {
    final ratio = _openRatio(lane, tuplet, modification);
    if (ratio == null) {
      lane.ignoredTuplets.add(tuplet.getAttribute('number') ?? '1');
      return;
    }
    final scale = (lane.frames.lastOrNull?.scale ?? Fraction.one) * ratio.scale;
    final actual = tuplet.getElement('tuplet-actual');
    final type = actual?.getElement('tuplet-type');
    lane.frames.add(
      _Frame(
        id: TupletId(part.ids.take()),
        ratio: ratio,
        unit: type == null
            ? null
            : _value(type, actual!.findElements('tuplet-dot').length),
        bracket: switch (tuplet.getAttribute('bracket')) {
          'yes' => TupletBracket.shown,
          'no' => TupletBracket.hidden,
          _ => TupletBracket.auto,
        },
        onset: onset,
        source: Source(tuplet),
        number: tuplet.getAttribute('number') ?? '1',
        scale: scale,
      ),
    );
  }

  /// The ratio of the tuplet [tuplet] opens, or null when its notes are read
  /// as plain notes.
  TupletRatio? _openRatio(
    _Lane lane,
    XmlElement tuplet,
    _Modification? modification,
  ) {
    final at = Source(tuplet);
    if (tupletDepthProblem(lane.frames.length + 1) case final problem?) {
      _warn(at, '$problem; its notes are read as plain notes');
      return null;
    }
    final actual = tuplet.getElement('tuplet-actual');
    final normal = tuplet.getElement('tuplet-normal');
    TupletRatio? ratio;
    if ((
          actual?.getElement('tuplet-number'),
          normal?.getElement('tuplet-number'),
        )
        case (final actualNumber?, final normalNumber?)) {
      final a = _term(actualNumber, actual!, 'tuplet-number');
      final n = _term(normalNumber, normal!, 'tuplet-number');
      ratio = a == null || n == null ? null : TupletRatio(a, n);
    } else if (modification == null) {
      _warn(at, 'a tuplet with no ratio; its notes are read as plain notes');
    } else {
      ratio = _within(modification.ratio, lane.frames);
    }
    if (ratio == null) {
      return null;
    }
    final scale = (lane.frames.lastOrNull?.scale ?? Fraction.one) * ratio.scale;
    if (!storable(scale)) {
      _warn(at, '$unstorable; its notes are read as plain notes');
      return null;
    }
    return ratio;
  }

  /// The ratio of a tuplet inside [frames] whose notes carry [whole], the
  /// ratio of every enclosing tuplet multiplied together.
  TupletRatio? _within(TupletRatio whole, List<_Frame> frames) {
    var actual = 1;
    var normal = 1;
    for (final frame in frames) {
      actual *= frame.ratio.actual;
      normal *= frame.ratio.normal;
      if (!storable(Fraction(actual)) || !storable(Fraction(normal))) {
        return null;
      }
    }
    if (whole.actual % actual == 0 && whole.normal % normal == 0) {
      return TupletRatio(whole.actual ~/ actual, whole.normal ~/ normal);
    }
    final scale = whole.scale / Fraction(normal, actual);
    return TupletRatio(scale.denominator, scale.numerator);
  }

  void _stop(_Lane lane, XmlElement stop) {
    final frame = lane.frames.lastOrNull;
    if (frame == null || frame.number != (stop.getAttribute('number') ?? '1')) {
      _warn(Source(stop), 'stops a tuplet that is not open');
      return;
    }
    final filled = Fraction(frame.ratio.actual);
    final stated = frame.unit;
    if (stated != null && stated.length * filled != frame.written) {
      _warn(frame.source, "the tuplet's notes do not fill it");
    } else if (stated == null && _filling(frame) == null) {
      _warn(frame.source, 'no note value fits the tuplet');
    }
    _closeFilled(lane);
  }

  /// The unit [frame]'s members fill exactly, if one value is it.
  NoteValue? _filling(_Frame frame) => _values
      .where(
        (value) => value.length * Fraction(frame.ratio.actual) == frame.written,
      )
      .firstOrNull;

  /// Closes the innermost tuplet. Its unit is the one the file states when
  /// its members fit it, else the one they fill, else the shortest they fit
  /// in; a tuplet the file never marks takes the one they fill first, since
  /// its unit is a guess. What its members leave of it is filled with hidden
  /// rests.
  void _closeFilled(_Lane lane) {
    final frame = lane.frames.last;
    final unit = _unitOf(frame);
    final count = Fraction(frame.ratio.actual);
    var left = unit.length * count - frame.written;
    while (left.isPositive) {
      final value = _values
          .where((value) => value.length <= left)
          .fold<NoteValue?>(
            null,
            (best, value) =>
                best == null || value.length > best.length ? value : best,
          );
      if (value == null) {
        break;
      }
      _rest(lane, frame, value);
      left -= value.length;
    }
    _close(lane, unit);
  }

  NoteValue _unitOf(_Frame frame) {
    final count = Fraction(frame.ratio.actual);
    bool fits(NoteValue unit) => unit.length * count >= frame.written;
    final stated = switch (frame.unit) {
      final unit? when fits(unit) => unit,
      _ => null,
    };
    final filled = _filling(frame);
    return (frame.implicit ? filled ?? stated : stated ?? filled) ??
        _values
            .where((value) => value.dots == 0 && fits(value))
            .fold<NoteValue?>(
              null,
              (best, value) =>
                  best == null || value.length < best.length ? value : best,
            ) ??
        const NoteValue(DurationBase.breve);
  }

  void _close(_Lane lane, NoteValue unit) {
    final frame = lane.frames.removeLast();
    final span = Length(
      storableNear(unit.length.wholeNotes * Fraction(frame.ratio.normal)),
    );
    final tuplet = TupletRecord(
      onset: frame.onset,
      end: lane.record.end,
      id: frame.id,
      ratio: frame.ratio,
      unit: unit,
      members: frame.members,
      bracket: frame.bracket,
    );
    final parent = lane.frames.lastOrNull;
    if (parent == null) {
      lane.record.items.add(tuplet);
    } else {
      parent
        ..members.add(tuplet)
        ..written += span;
    }
  }

  void _grace(XmlElement note, XmlElement grace, int index) {
    if (note.getElement('cue') != null ||
        note.getElement('rest') != null ||
        !_hasTone(note)) {
      return;
    }
    final marks = _notations(note);
    var pending = note.getElement('chord') == null ? null : lastGrace;
    if (pending == null) {
      final staff = _staff(note);
      final lane = _lane(
        _voice(note, staff),
        staff,
        Source(note.getElement('voice') ?? note),
      );
      final type = note.getElement('type');
      pending = _PendingGrace(
        GraceRecord(
          id: EventId(part.ids.take()),
          kind: grace.getAttribute('slash') == 'yes'
              ? GraceKind.acciaccatura
              : GraceKind.appoggiatura,
          value:
              (type == null
                  ? null
                  : _value(type, note.findElements('dot').length)) ??
              NoteValue.eighth,
        ),
      );
      lane.graces.add(pending);
      lastGrace = pending;
    }
    pending.record.notes.add(_tone(note, marks));
    for (final mark in marks) {
      if (mark.name == 'slur' && mark.getAttribute('type') == 'start') {
        if (_lineMark(mark, index, null) case final start?) {
          pending.slurs[mark.getAttribute('number') ?? '1'] = start;
        }
      }
    }
    pending.marks.addAll(
      _lineMarks([
        for (final mark in marks)
          if (mark.name != 'slur' || mark.getAttribute('type') != 'start') mark,
      ], index),
    );
  }

  List<XmlElement> _notations(XmlElement note) => [
    for (final notations in note.findElements('notations'))
      ...notations.childElements,
  ];

  /// Reads [note] into [chord]: its tone, and the marks the chord holds
  /// once, where the first note to state one decides.
  void _addNote(
    ChordRecord chord,
    XmlElement note,
    int index, [
    Set<String> graceSlurs = const {},
  ]) {
    final marks = _notations(note);
    final head = _tone(note, marks);
    chord.notes.add(head);
    _ornaments(chord, marks);
    _chordMarks(chord, marks);
    if (chord.stem == StemDirection.auto) {
      chord.stem = switch (note.getElement('stem')?.innerText.trim()) {
        'up' => StemDirection.up,
        'down' => StemDirection.down,
        _ => StemDirection.auto,
      };
    }
    _lyrics(chord, note);
    final lines = [
      for (final mark in marks)
        if (mark.name != 'slur' ||
            mark.getAttribute('type') != 'stop' ||
            !graceSlurs.contains(mark.getAttribute('number') ?? '1'))
          mark,
    ];
    for (final emit in _lineMarks(lines, index, head)) {
      emit(chord);
    }
  }

  void _ornaments(ChordRecord chord, List<XmlElement> marks) {
    final ornaments = [
      for (final mark in marks)
        if (mark.name == 'ornaments') ...mark.childElements,
    ];
    // A trill-mark beside the start of a wavy line is that line's sign.
    final lined = ornaments.any(
      (ornament) =>
          ornament.name == 'wavy-line' &&
          ornament.getAttribute('type') == 'start',
    );
    // Accidental marks after a sign belong to it.
    var marked = false;
    for (final ornament in ornaments) {
      final name = ornament.name;
      if (name == 'accidental-mark') {
        final alter = marked
            ? accidentalByName[ornament.innerText.trim()]
            : null;
        if (alter != null && ornament.getAttribute('placement') == 'below') {
          chord.ornamentBelow ??= alter;
        } else if (alter != null) {
          chord.ornamentAbove ??= alter;
        }
        continue;
      }
      marked = false;
      if (name == 'tremolo') {
        _tremolo(chord, ornament);
      } else if (lined && name == 'trill-mark') {
        chord.lineSign = true;
      } else if (chord.ornament == null && ornamentByName[name] != null) {
        chord.ornament = ornamentByName[name];
        marked = true;
      }
    }
  }

  void _tremolo(ChordRecord chord, XmlElement tremolo) {
    if ((tremolo.getAttribute('type') ?? 'single') != 'single') {
      return;
    }
    var strokes = integerOf(tremolo.innerText);
    if (strokes == null) {
      _warn(Source(tremolo), 'expected an integer; no strokes');
      return;
    }
    if (strokes > 4) {
      _warn(Source(tremolo), 'more than 4 tremolo strokes; drawn as 4');
      strokes = 4;
    }
    if (chord.tremolo == 0 && strokes > 0) {
      chord.tremolo = strokes;
    }
  }

  void _chordMarks(ChordRecord chord, List<XmlElement> marks) {
    for (final mark in marks) {
      switch (mark.name) {
        case 'fermata':
          chord.articulations.add(fermataOf(mark.getAttribute('type')));
        case 'articulations':
          chord.articulations.addAll(
            mark.childElements
                .map((child) => articulationByName[child.name])
                .nonNulls,
          );
        case 'technical':
          for (final child in mark.childElements) {
            if (bowingByName[child.name] case final bowing?) {
              chord.bowing ??= bowing;
            } else if (child.name == 'harmonic') {
              chord.articulations.add(Articulation.harmonic);
            }
          }
      }
    }
  }

  void _lyrics(ChordRecord chord, XmlElement note) {
    for (final (i, lyric) in note.findElements('lyric').indexed) {
      final texts = [
        for (final text in lyric.findElements('text')) text.innerText,
      ];
      final number = integerOf(lyric.getAttribute('number'));
      final verse = number != null && number >= 1 ? number : i + 1;
      if (texts.isEmpty || chord.lyrics.any((lyric) => lyric.verse == verse)) {
        continue;
      }
      chord.lyrics.add(
        Lyric(
          verse: verse,
          text: texts.join('‿'),
          syllabic:
              Syllabic.values.asNameMap()[lyric
                  .getElement('syllabic')
                  ?.innerText
                  .trim()] ??
              Syllabic.single,
          extend: lyric
              .findElements('extend')
              .any((extend) => extend.getAttribute('type') != 'stop'),
        ),
      );
    }
  }

  /// The pitch or drum of [note], which has one, with the marks each note of
  /// a chord holds for itself among its notation [marks].
  NoteRecord _tone(XmlElement note, List<XmlElement> marks) {
    final id = NoteId(part.ids.take());
    final NoteRecord record;
    if (note.getElement('pitch') case final pitch?) {
      record = part.kit.isEmpty
          ? _pitched(id, note, pitch, marks)
          : DrumRecord(id: id, drum: _pitchedDrum(note, pitch));
    } else {
      final unpitched = note.getElement('unpitched')!;
      record = part.kit.isEmpty
          ? _unpitchedAsPitched(id, note, unpitched)
          : DrumRecord(id: id, drum: _drum(note, unpitched));
    }
    for (final tie in [
      ...note.findElements('tie'),
      ...marks.where((mark) => mark.name == 'tied'),
    ]) {
      switch (tie.getAttribute('type')) {
        case 'start':
          record.tieStart = Source(note);
        case 'stop':
          record.tieStop = true;
        case 'continue':
          record
            ..tieStart = Source(note)
            ..tieStop = true;
        case 'let-ring':
          record.letRing = true;
      }
    }
    return record;
  }

  PitchedRecord _pitched(
    NoteId id,
    XmlElement note,
    XmlElement pitch,
    List<XmlElement> marks,
  ) {
    final record = PitchedRecord(
      id: id,
      written: _pitch(part.warnings, pitch),
      source: Source(pitch),
      head:
          headByName[note.getElement('notehead')?.innerText.trim()] ??
          NoteHead.normal,
    );
    if (note.getElement('accidental') case final accidental?) {
      part.printed[id] =
          accidental.getAttribute('parentheses') == 'yes' ||
          accidental.getAttribute('cautionary') == 'yes';
    }
    for (final mark in marks) {
      if (mark.name != 'technical') {
        continue;
      }
      for (final child in mark.childElements) {
        final number = integerOf(child.innerText);
        if (number == null) {
          continue;
        }
        switch (child.name) {
          case 'fingering' when fingerProblem(number) == null:
            record.fingering ??= number;
          case 'string' when number >= 1 && number <= part.strings.length:
            record.string ??= number;
        }
      }
    }
    return record;
  }

  /// A stray unpitched note in a pitched part, as the pitch it is drawn at.
  PitchedRecord _unpitchedAsPitched(
    NoteId id,
    XmlElement note,
    XmlElement unpitched,
  ) {
    final at = Source(unpitched);
    part.warnings.add(
      at.warning('an unpitched note in a pitched part; read as its position'),
    );
    return PitchedRecord(
      id: id,
      written: _displayed(unpitched, at),
      source: at,
      head:
          headByName[note.getElement('notehead')?.innerText.trim()] ??
          NoteHead.normal,
    );
  }

  Pitch _displayed(XmlElement unpitched, Source at) {
    final step = unpitched.getElement('display-step');
    final octave = unpitched.getElement('display-octave');
    return _playable(
      Pitch(
        step == null ? Step.b : _step(part.warnings, step),
        octave == null ? 4 : _octave(part.warnings, octave),
      ),
      at,
    );
  }

  /// [pitch], moved by octaves into the MIDI range when outside it.
  Pitch _playable(Pitch pitch, Source at) {
    if (pitchProblem(pitch) case final problem?) {
      _warn(at, '$problem; moved an octave');
      return Pitch(pitch.step, pitch.midiKey < 0 ? 0 : 8, pitch.alter);
    }
    return pitch;
  }

  Drum _drum(XmlElement note, XmlElement unpitched) {
    final at = Source(unpitched);
    final instrument = note.getElement('instrument');
    var drum = instrument == null
        ? (part.kit.length == 1 ? part.kit.single : null)
        : part.kit
              .where((drum) => drum.id == instrument.getAttribute('id'))
              .firstOrNull;
    if (drum == null) {
      _warn(at, 'the note names no drum of the kit; read as its first');
      drum = part.kit.first;
    }
    if (drum.position == null) {
      drum
        ..position = _displayed(unpitched, at)
        ..head =
            headByName[note.getElement('notehead')?.innerText.trim()] ??
            NoteHead.normal;
    }
    return Drum(drum.name);
  }

  /// A pitched note in a percussion part, as a drum at the line it is
  /// written on, added to the kit once.
  Drum _pitchedDrum(XmlElement note, XmlElement pitch) {
    final at = Source(pitch);
    _warn(at, 'a pitched note in a percussion part; read as a drum there');
    final written = _playable(_pitch(part.warnings, pitch), at);
    final name = 'Pitched $written';
    if (!part.kit.any((drum) => drum.name == name)) {
      part.kit.add(
        _KitDrum(id: null, name: name, midiKey: written.midiKey)
          ..position = written,
      );
    }
    return Drum(name);
  }

  /// The slur, glissando and trill line ends among a note's notation
  /// [marks], each waiting for the event its note belongs to. [index] is
  /// the note's place among the part's notes, and [head] the note when it
  /// is one of that event's own.
  List<void Function(EventRecord)> _lineMarks(
    List<XmlElement> marks,
    int index, [
    NoteRecord? head,
  ]) => [
    for (final mark in marks)
      for (final line
          in mark.name == 'ornaments' ? mark.findElements('wavy-line') : [mark])
        ?_lineMark(line, index, head),
  ];

  /// The side `<slur>` [slur] states. Its `orientation` says which way the
  /// curve bulges, and `placement` which side of the notes it stands on.
  SlurSide _slurSide(XmlElement slur) => switch ((
    slur.getAttribute('orientation'),
    slur.getAttribute('placement'),
  )) {
    ('over', _) => SlurSide.above,
    ('under', _) => SlurSide.below,
    (_, 'above') => SlurSide.above,
    (_, 'below') => SlurSide.below,
    _ => SlurSide.auto,
  };

  void Function(EventRecord)? _lineMark(
    XmlElement line,
    int index,
    NoteRecord? head,
  ) {
    final name = line.name;
    final number = line.getAttribute('number') ?? '1';
    final kind = switch (name) {
      'slur' => Slur(
        dashed: line.getAttribute('line-type') == 'dashed',
        side: _slurSide(line),
      ),
      'glissando' || 'slide' => const Glissando(),
      'wavy-line' => const TrillLine(),
      _ => null,
    };
    if (kind == null) {
      return null;
    }
    return switch (line.getAttribute('type')) {
      'start' => (event) => part.start(
        name,
        number,
        kind,
        EventAnchor(bar, event, index, head),
      ),
      'stop' => (event) => part.stop(
        name,
        number,
        EventAnchor(bar, event, index, head),
      ),
      _ => null,
    };
  }
}
