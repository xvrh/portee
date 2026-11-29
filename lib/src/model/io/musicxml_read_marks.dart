part of 'musicxml_read.dart';

/// A direction written at `cursor` and drawn at the time of `drawn`.
typedef _Nudge = ({
  Moment cursor,
  TimeAnchor drawn,
  _Counts from,
  _Counts to,
});

typedef _Counts = ({int directions, int tempos, int returns, int rehearsals});

extension on _BarReader {
  _Counts get _counts => (
    directions: directions.length,
    tempos: tempos.length,
    returns: tempoReturns.length,
    rehearsals: rehearsals.length,
  );

  void _direction(XmlElement direction) {
    final staff = _staff(direction);
    final offset = direction.getElement('offset');
    final at = _moved(offset);
    final from = _counts;
    final types = [
      for (final type in direction.findElements('direction-type'))
        ...type.childElements,
    ];
    final written = [
      for (final type in types)
        if (type.name == 'words') type.innerText,
    ];
    var words = written.isEmpty ? null : written.join();
    if (_marks(
      direction.getElement('sound'),
      at: at,
      types: types,
      words: words,
    )) {
      words = null;
    }
    final anchor = TimeAnchor(bar, staff, at);
    final unmoved = TimeAnchor(bar, staff, cursor);
    for (final type in types) {
      final name = type.name;
      final number = type.getAttribute('number') ?? '1';
      final kind = type.getAttribute('type');
      switch (name) {
        case 'dashes' when kind == 'start':
          final text = words == null ? null : _oneSpaced(words);
          words = null;
          part.start(
            name,
            number,
            text == null ? null : TempoLine(text: text, factor: _factor(text)),
            anchor,
          );
        case 'wedge' when kind == 'crescendo' || kind == 'diminuendo':
          final hairpin = Hairpin(
            crescendo: kind == 'crescendo',
            above: direction.getAttribute('placement') == 'above',
          );
          part.start(name, number, hairpin, anchor, source: Source(type));
        case 'octave-shift' when kind == 'up' || kind == 'down':
          part.start(
            name,
            number,
            _octaveLine(type, down: kind == 'down'),
            unmoved,
          );
        case 'octave-shift' when kind == 'stop':
          part.stop(name, number, unmoved);
        case 'pedal' when kind == 'start':
          part.start(name, number, const PedalLine(), anchor);
        case 'pedal' when kind == 'change':
          part
            ..stop(name, number, anchor)
            ..start(name, number, const PedalLine(), anchor);
        case 'dashes' || 'wedge' || 'pedal' when kind == 'stop':
          part.stop(name, number, anchor);
        case 'rehearsal':
          rehearsals.add((at: at, text: type.innerText));
        case 'dynamics':
          final above = direction.getAttribute('placement') == 'above';
          if (_dynamics(type, at, above: above) case final mark?) {
            directions.add((staff: staff, direction: mark));
          }
      }
    }
    if (words != null) {
      directions.add((
        staff: staff,
        direction: TextMark(
          at,
          words,
          above: direction.getAttribute('placement') != 'below',
        ),
      ));
    }
    if (at != cursor && offset?.getAttribute('sound') != 'yes') {
      nudges.add((cursor: cursor, drawn: anchor, from: from, to: _counts));
    }
  }

  /// The signs of [dynamics] as one marking with the words written with
  /// them, or with no sign its words, below the staff unless [above].
  StaffDirection? _dynamics(
    XmlElement dynamics,
    Moment at, {
    required bool above,
  }) {
    final levels = Dynamic.values.asNameMap();
    final signs = <Dynamic>[];
    final before = <String>[];
    final after = <String>[];
    for (final child in dynamics.childElements) {
      final written = child.name == 'other-dynamics'
          ? child.innerText
          : child.name;
      if (levels[written.trim()] case final level?) {
        if (after.isNotEmpty) {
          _warn(
            Source(child),
            'words between dynamic signs; written after them',
          );
        }
        signs.add(level);
        continue;
      }
      if (_signLetters.hasMatch(written.trim())) {
        _warn(Source(child), 'no such dynamic sign; written as words');
      }
      if (written.trim().isNotEmpty) {
        (signs.isEmpty ? before : after).add(written);
      }
    }
    final first = _joined(before).trim();
    if (signs.isNotEmpty) {
      return DynamicMark(
        at,
        signs.first,
        more: signs.sublist(1),
        before: _oneSpaced(first),
        after: _oneSpaced(_joined(after)),
        above: above,
      );
    }
    if (first.isNotEmpty) {
      return TextMark(at, first, above: above);
    }
    _warn(Source(dynamics), 'a dynamics with nothing to print; left out');
    return null;
  }

  /// Moves each nudged direction to where it sounds. A dynamic or words
  /// written where their staff has no event have only the offset to time
  /// them, so they keep its time when an event of the part starts there.
  /// A line end that its offset moved nearer another event stays where it
  /// is drawn, since a line may end inside an event.
  void _settle(List<LaneRecord> lanes) {
    bool starts(Iterable<LaneRecord> lanes, Moment at) =>
        lanes.any((lane) => lane.startingAt.containsKey(at));

    for (final (:cursor, :drawn, :from, :to) in nudges) {
      final staff = drawn.staff;
      final own = lanes.where((lane) => lane.staff == staff);
      final onStaff = _nearest(drawn.at, cursor, own);
      final onAny = _nearest(drawn.at, cursor, lanes);
      final timedByOffset = !starts(own, cursor) && starts(lanes, drawn.at);
      final sounds = timedByOffset ? drawn.at : onStaff;
      if (onStaff == cursor) {
        drawn.at = cursor;
      }
      for (var i = from.directions; i < to.directions; i++) {
        directions[i] = (
          staff: staff,
          direction: directionAt(directions[i].direction, sounds),
        );
      }
      for (var i = from.tempos; i < to.tempos; i++) {
        tempos[i] = tempoAt(tempos[i], onAny);
      }
      for (var i = from.returns; i < to.returns; i++) {
        tempoReturns[i] = TempoReturn(
          offset: onAny,
          target: tempoReturns[i].target,
        );
      }
      for (var i = from.rehearsals; i < to.rehearsals; i++) {
        rehearsals[i] = (at: onAny, text: rehearsals[i].text);
      }
    }
  }

  /// The time nearest to [drawn] among [cursor], the bar's end and the
  /// onsets in [lanes]. Of two equally near, the one nearer [cursor].
  Moment _nearest(Moment drawn, Moment cursor, Iterable<LaneRecord> lanes) {
    Fraction apart(Moment a, Moment b) {
      final apart = a.wholeNotes - b.wholeNotes;
      return apart.isNegative ? -apart : apart;
    }

    var best = cursor;
    for (final time in [
      furthest,
      for (final lane in lanes)
        for (final event in eventsIn(lane.items)) event.onset,
    ]) {
      final nearer = apart(time, drawn).compareTo(apart(best, drawn));
      if (nearer < 0 ||
          (nearer == 0 && apart(time, cursor) < apart(best, cursor))) {
        best = time;
      }
    }
    return best;
  }

  /// The cursor moved by [offset] divisions, and no further back than the
  /// bar's start.
  Moment _moved(XmlElement? offset) {
    final divisions = decimalOf(offset?.innerText);
    final perWhole = part.perWhole;
    if (divisions == null || perWhole == null) {
      return cursor;
    }
    final moved = cursor.wholeNotes + divisions / perWhole;
    if (!storable(moved)) {
      return cursor;
    }
    return moved.isNegative ? Moment.zero : Moment(moved);
  }

  OctaveLine _octaveLine(XmlElement shift, {required bool down}) {
    final size = shift.getAttributeNode('size');
    final written = size == null ? 8 : integerOf(size.value);
    return OctaveLine(
      OctaveShift.values
              .where(
                (shift) =>
                    octaveShiftSize(shift) == written &&
                    shift.octaves > 0 == down,
              )
              .firstOrNull ??
          _size8(size!, down: down),
    );
  }

  OctaveShift _size8(XmlAttribute size, {required bool down}) {
    _warn(Source(size), 'size is 8, 15 or 22; read as 8');
    return down ? OctaveShift.up8 : OctaveShift.down8;
  }

  /// Reads the navigation and tempo marks of a `<sound>` and, inside a
  /// direction, of its [types], and the tempo its [words] go back to. Returns
  /// whether a mark took the words.
  bool _marks(
    XmlElement? sound, {
    required Moment at,
    List<XmlElement> types = const [],
    String? words,
  }) {
    final mark = _navigation(sound, types, words);
    if (mark != null) {
      navigation.add(mark);
    }
    if (tempoReturnIn(words ?? '') case final target?) {
      tempoReturns.add(TempoReturn(offset: at, target: target));
    }
    final tempo = _tempo(types, sound);
    if (tempo != null) {
      tempos.add(
        TempoMark(
          offset: at,
          tempo: tempo.tempo,
          text: mark == null ? words : null,
          showMetronome: tempo.shown,
        ),
      );
    }
    return mark != null || tempo != null;
  }

  void _harmony(XmlElement harmony) {
    final root = _pitchName(part.warnings, harmony.getElement('root'), 'root');
    final kind = harmony.getElement('kind');
    final name = kind?.innerText.trim();
    if (root == null || name == 'none') {
      return;
    }
    directions.add((
      staff: _staff(harmony),
      direction: ChordSymbol(
        cursor,
        root: root,
        quality: kind?.getAttribute('text') ?? qualityByKind[name] ?? '',
        bass: _pitchName(part.warnings, harmony.getElement('bass'), 'bass'),
      ),
    ));
  }

  void _barline(XmlElement barline) {
    for (final child in barline.childElements) {
      switch (child.name) {
        case 'bar-style'
            when (barline.getAttribute('location') ?? 'right') == 'right':
          style = child.innerText.trim();
        case 'repeat' when child.getAttribute('direction') == 'forward':
          repeatStart = true;
        case 'repeat' when child.getAttribute('direction') == 'backward':
          var times = 2;
          if (child.getAttributeNode('times') case final stated?) {
            final read = integerOf(stated.value);
            if (read == null || repeatProblem(read) != null) {
              _warn(Source(stated), 'a repeat plays twice or more; read as 2');
            } else {
              times = read;
            }
          }
          repeatEnd = RepeatEnd(times: times);
        case 'ending' when child.getAttribute('type') == 'start':
          endingStart = _endings(child);
        case 'ending':
          endingStop = switch (child.getAttribute('type')) {
            'stop' => 'stop',
            'discontinue' => 'discontinue',
            _ => endingStop,
          };
      }
    }
  }
}

extension on _BarReader {
  /// The pass numbers of an `<ending>`, or the first when it names none.
  List<int> _endings(XmlElement ending) {
    final number = ending.getAttributeNode('number');
    final endings = {
      for (final part
          in number?.value.trim().split(RegExp(r'[,\s]+')) ?? const <String>[])
        if (integerOf(part) case final pass? when pass >= 1) pass,
    };
    if (endings.isEmpty) {
      _warn(Source(number ?? ending), 'ending numbers are integers from 1');
      return const [1];
    }
    return endings.toList()..sort();
  }
}

/// The letters dynamic signs are spelled with.
final _signLetters = RegExp(r'^[fmnprsz]+$');

/// [pieces] one after another, with a space wherever two would else run
/// together.
String _joined(List<String> pieces) => pieces.fold(
  '',
  (all, piece) =>
      all.isEmpty || all.trimRight() != all || piece.trimLeft() != piece
      ? '$all$piece'
      : '$all $piece',
);

/// [words] on one line, with one space between any two of them.
String _oneSpaced(String words) => words.trim().replaceAll(RegExp(r'\s+'), ' ');

double _factor(String words) {
  final lower = words.toLowerCase();
  if (const ['rit', 'rall', 'allarg'].any(lower.contains)) {
    return 0.75;
  }
  return const ['accel', 'string', 'stretto'].any(lower.contains) ? 4 / 3 : 1;
}

/// The navigation mark a direction's `<sound>` states, else the one its
/// segno or coda symbol among [types] draws.
NavigationMark? _navigation(
  XmlElement? sound,
  List<XmlElement> types,
  String? words,
) {
  if (sound?.getAttribute('dacapo') == 'yes') {
    return _jump(JumpTarget.start, types, words);
  }
  if (sound?.getAttribute('dalsegno') != null) {
    return _jump(JumpTarget.segno, types, words);
  }
  if (sound?.getAttribute('tocoda') != null) {
    return const ToCoda();
  }
  if (sound?.getAttribute('fine') != null) {
    return const Fine();
  }
  if (sound?.getAttribute('segno') != null) {
    return const Segno();
  }
  if (sound?.getAttribute('coda') != null) {
    return const Coda();
  }
  for (final type in types) {
    switch (type.name) {
      case 'segno':
        return const Segno();
      case 'coda':
        return const Coda();
    }
  }
  return null;
}

/// The jump to [target] that prints [words]. It ends where its standard
/// words in an `<other-direction>` among [types] say, else where [words]
/// say.
Jump _jump(JumpTarget target, List<XmlElement> types, String? words) {
  final beside = {
    for (final type in types)
      if (type.name == 'other-direction') type.innerText.trim(),
  };
  final plain =
      JumpThen.values
          .map((then) => Jump(target, then: then))
          .where((jump) => beside.contains(jump.label))
          .firstOrNull ??
      Jump(target, then: jumpEndingIn(words ?? ''));
  return words == plain.label
      ? plain
      : Jump(target, then: plain.then, text: words);
}

/// The tempo of the first metronome among [types] that states one, else of
/// [sound], and whether the metronome prints.
({Tempo tempo, bool shown})? _tempo(List<XmlElement> types, XmlElement? sound) {
  for (final metronome in types) {
    if (metronome.name != 'metronome') {
      continue;
    }
    final base =
        baseByTypeName[metronome.getElement('beat-unit')?.innerText.trim()];
    final dots = metronome.findElements('beat-unit-dot').length;
    final bpm = _bpm(metronome.getElement('per-minute')?.innerText);
    if (base == null || dots > 3 || bpm == null) {
      continue;
    }
    final tempo = Tempo(bpm, beat: NoteValue(base, dots: dots));
    if (tempoMarkProblem(tempo) == null) {
      return (
        tempo: tempo,
        shown: metronome.getAttribute('print-object') != 'no',
      );
    }
  }
  final bpm = _bpm(sound?.getAttribute('tempo'));
  return bpm == null ? null : (tempo: Tempo(bpm), shown: false);
}

double? _bpm(String? text) {
  final exact = decimalOf(text);
  return exact != null && exact.isPositive ? exact.toDouble() : null;
}
