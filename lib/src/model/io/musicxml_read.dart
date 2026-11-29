/// The Read stage of MusicXML import: walks a `score-partwise` document into
/// the records assembly builds a score from. Only this stage touches the
/// XML. Internal to the package.
library;

import 'dart:math';

import '../events.dart';
import '../measure.dart';
import '../pitch.dart';
import '../refs.dart';
import '../rules.dart';
import '../score.dart';
import '../stable_sort.dart';
import '../time.dart';
import 'import_messages.dart';
import 'musicxml_names.dart';
import 'musicxml_records.dart';
import 'musicxml_spanners.dart';
import 'xml.dart';

part 'musicxml_read_marks.dart';
part 'musicxml_read_notes.dart';

/// Reads the `score-partwise` element [root] into records, minting every id.
/// What the model cannot hold is approximated and warned about. Throws
/// `ScoreFormatException` only for a document with no music, or one too large
/// to hold.
DocumentRecord readDocument(XmlElement root) {
  final ids = Ids();
  final warnings = <ImportWarning>[];
  final identification = root.getElement('identification');
  bool supports(String element) =>
      identification
          ?.getElement('encoding')
          ?.findElements('supports')
          .any(
            (supports) =>
                supports.getAttribute('element') == element &&
                supports.getAttribute('type') == 'yes',
          ) ??
      false;
  final declared = <String?, XmlElement>{};
  for (final scorePart
      in root.getElement('part-list')?.findElements('score-part') ??
          const <XmlElement>[]) {
    declared.putIfAbsent(scorePart.getAttribute('id'), () => scorePart);
  }
  final playing = _partsWithMusic(root, warnings);
  final printed = <NoteId, bool>{};
  final statesBeams =
      supports('beam') ||
      root.descendantElements.any((element) => element.name == 'beam');
  final joins = statesBeams ? <EventId, bool>{} : null;
  final readers = _headers(
    playing,
    declared,
    ids: ids,
    printed: printed,
    joins: joins,
    warnings: warnings,
  );
  final staffBars =
      readers.fold(0, (staves, reader) => staves + reader.staves.length) *
      readers.first.measures.length;
  if (staffBars > _mostStaffBars) {
    Source(root).refuse(
      'a score has at most $_mostStaffBars bars over all its staves, '
      'not $staffBars',
    );
  }
  final measures = <MeasureId>[];
  final numbers = <String?>[];
  for (final (p, reader) in readers.indexed) {
    for (final (bar, measure) in reader.measures.indexed) {
      if (p == 0) {
        measures.add(MeasureId(ids.take()));
        numbers.add(_printedNumber(measure, numbers.lastOrNull));
      }
      reader.bars.add(_BarReader(reader, bar).read(measure));
    }
  }
  final parts = [for (final reader in readers) reader.record()]
    ..forEach(keepSignsOfUnclosedTrills);
  return DocumentRecord(
    meta: _meta(root),
    parts: parts,
    measures: measures,
    numbers: numbers,
    printed: printed,
    supportsAccidentals: supports('accidental'),
    joins: joins,
    ids: ids,
    warnings: warnings,
  );
}

/// A reader per part, each with its `<score-part>`, and as many measures as
/// the longest part has.
List<_PartReader> _headers(
  List<({XmlElement element, List<XmlElement> measures})> parts,
  Map<String?, XmlElement> declared, {
  required Ids ids,
  required Map<NoteId, bool> printed,
  required Map<EventId, bool>? joins,
  required List<ImportWarning> warnings,
}) {
  final bars = parts.fold(0, (most, part) => max(most, part.measures.length));
  final readers = <_PartReader>[];
  for (final (index, (:element, :measures)) in parts.indexed) {
    final id = element.getAttribute('id');
    if (declared[id] == null) {
      warnings.add(
        Source(element)
            .warning('no score-part ${id ?? 'id'}; matched by place'),
      );
    }
    if (measures.length < bars) {
      warnings.add(
        Source(element).warning(
          'has ${measures.length} bars where another part has $bars; the '
          'missing bars are empty',
        ),
      );
    }
    readers.add(
      _header(
        declared[id] ?? declared.values.elementAtOrNull(index) ?? element,
        [
          ...measures,
          for (var bar = measures.length; bar < bars; bar++)
            XmlElement('measure'),
        ],
        ids: ids,
        printed: printed,
        joins: joins,
        warnings: warnings,
      ),
    );
  }
  return readers;
}

/// What the file prints for [measure]. An implicit bar has no number of its
/// own, only an internal one such as `X1`, so it keeps [before].
String? _printedNumber(XmlElement measure, String? before) =>
    measure.getAttribute('text') ??
    (measure.getAttribute('implicit') == 'yes' ? before : null) ??
    measure.getAttribute('number');

/// The `<part>`s with measures, with them.
List<({XmlElement element, List<XmlElement> measures})> _partsWithMusic(
  XmlElement root,
  List<ImportWarning> warnings,
) {
  final elements = root.findElements('part').toList();
  if (elements.isEmpty) {
    Source(root).missing('part');
  }
  final parts = [
    for (final element in elements)
      (element: element, measures: element.findElements('measure').toList()),
  ];
  final playing = [
    for (final part in parts)
      if (part.measures.isNotEmpty) part,
  ];
  if (playing.isEmpty) {
    Source(elements.first).missing('measure');
  }
  for (final part in parts) {
    if (part.measures.isEmpty) {
      warnings.add(
        Source(part.element).warning('a part with no measures; left out'),
      );
    }
  }
  return playing;
}

ScoreMeta _meta(XmlElement root) {
  String? credit(String type) => root
      .findElements('credit')
      .where(
        (credit) => credit
            .findElements('credit-type')
            .any((element) => element.innerText.trim() == type),
      )
      .map(
        (credit) => credit
            .findElements('credit-words')
            .map((words) => words.innerText)
            .join(),
      )
      .firstOrNull;
  final identification = root.getElement('identification');
  String creator(String type) =>
      identification
          ?.findElements('creator')
          .where((creator) => creator.getAttribute('type') == type)
          .firstOrNull
          ?.innerText ??
      '';
  return ScoreMeta(
    title:
        root.getElement('work')?.getElement('work-title')?.innerText ??
        root.getElement('movement-title')?.innerText ??
        credit('title') ??
        '',
    subtitle: credit('subtitle') ?? '',
    composer: creator('composer'),
    lyricist: creator('lyricist'),
    copyright: identification?.getElement('rights')?.innerText ?? '',
  );
}

/// One drum of a part's kit. Its staff position and head come from the
/// first note that plays it, since the file states them nowhere else.
final class _KitDrum {
  _KitDrum({required this.id, required this.name, required this.midiKey});

  final String? id;
  final String name;
  final int midiKey;
  Pitch? position;
  NoteHead head = NoteHead.normal;

  DrumSound get sound => DrumSound(
    name: name,
    position: position ?? const Pitch(Step.b, 4),
    midiKey: midiKey,
    head: head,
  );
}

/// A part's header, and what reading its bars carries from one to the next.
final class _PartReader {
  _PartReader({
    required this.ids,
    required this.printed,
    required this.joins,
    required this.measures,
    required this.id,
    required this.staves,
    required this.name,
    required this.shortName,
    required this.program,
    required this.bank,
    required this.transposition,
    required this.strings,
    required this.lines,
    required this.hidden,
    required this.kit,
    required this.warnings,
  });

  final Ids ids;
  final List<ImportWarning> warnings;
  final Map<NoteId, bool> printed;
  final Map<EventId, bool>? joins;
  final List<XmlElement> measures;
  final PartId id;
  final List<StaffId> staves;
  final String name;
  final String shortName;
  final int program;
  final int bank;
  final Interval transposition;
  final List<Pitch> strings;
  final List<int> lines;
  final bool hidden;
  final List<_KitDrum> kit;

  final bars = <BarRecord>[];
  final marks = <(String, String), List<LineMark>>{};
  var _marks = 0;

  /// Divisions of a whole note, once the part has declared them.
  Fraction? perWhole;

  /// How many `<note>`s have been read.
  int notes = 0;

  /// A start of [element] and [number]. With no [kind] it opens nothing
  /// the model keeps.
  void start(
    String element,
    String number,
    SpannerKind? kind,
    Anchor anchor, {
    Source? source,
  }) => marks
      .putIfAbsent((element, number), () => [])
      .add(LineMark.start(kind, anchor, _marks++, source: source));

  void stop(String element, String number, Anchor anchor) => marks
      .putIfAbsent((element, number), () => [])
      .add(LineMark.stop(anchor, _marks++));

  PartRecord record() => PartRecord(
    id: id,
    staves: staves,
    name: name,
    shortName: shortName,
    program: program,
    bank: bank,
    transposition: transposition,
    strings: strings,
    lines: lines,
    hidden: hidden,
    drums: [for (final drum in kit) drum.sound],
    bars: bars,
    marks: marks,
  );
}

/// The most bars a score read from a file holds, counted once for each
/// staff. Every staff holds a bar for each measure, empty or not, so a
/// file of a few hundred kilobytes that states 99 staves and thousands of
/// empty measures would take gigabytes to read. The longest orchestral
/// scores hold well under half of this.
const _mostStaffBars = 200000;

_PartReader _header(
  XmlElement scorePart,
  List<XmlElement> measures, {
  required Ids ids,
  required Map<NoteId, bool> printed,
  required Map<EventId, bool>? joins,
  required List<ImportWarning> warnings,
}) {
  final name = scorePart.getElement('part-name');
  if (name == null) {
    warnings.add(Source(scorePart).warning('no part-name; left blank'));
  }
  final midi = scorePart.findElements('midi-instrument').toList();
  final program = switch (midi.firstOrNull?.getElement('midi-program')) {
    final element? => _midiNumber(warnings, element, most: 128) ?? 0,
    null => 0,
  };
  final bank = switch (midi.firstOrNull?.getElement('midi-bank')) {
    final element? => _midiNumber(warnings, element) ?? 0,
    null => 0,
  };
  final kit = _kit(warnings, scorePart, midi);
  if (kit.isEmpty) {
    final notes = measures.expand((measure) => measure.findElements('note'));
    final unpitched = notes
        .expand((note) => note.findElements('unpitched'))
        .firstOrNull;
    if (unpitched != null &&
        !notes.any((note) => note.getElement('pitch') != null)) {
      kit.add(
        _KitDrum(id: null, name: name?.innerText ?? '', midiKey: _woodBlock),
      );
      warnings.add(
        Source(scorePart).warning(
          'unpitched notes and no drum instrument; they play a wood block',
        ),
      );
    }
  }

  Iterable<XmlElement> attributes(String name) => measures
      .expand((measure) => measure.findElements('attributes'))
      .expand((attributes) => attributes.findElements(name));
  final staves = _staffCount(warnings, attributes('staves'));
  final lines = List.filled(staves, 5);
  final lined = <int>{};
  List<Pitch>? strings;
  for (final details in attributes('staff-details')) {
    final staff = _staffNumber(
      warnings,
      details.getAttributeNode('number'),
      staves,
    );
    final staffLines = details.getElement('staff-lines');
    if (staffLines != null && lined.add(staff)) {
      final stated = integerOf(staffLines.innerText);
      if (stated == null || stated < 1) {
        warnings.add(
          Source(staffLines).warning('a staff has 1 or more lines; drawn as 5'),
        );
      } else {
        lines[staff] = stated;
      }
    }
    final tunings = details.findElements('staff-tuning').toList();
    if (strings == null && tunings.isNotEmpty) {
      final byLine = stableSorted([
        for (final (i, tuning) in tunings.indexed)
          (integerOf(tuning.getAttribute('line')) ?? i + 1, tuning),
      ], (a, b) => a.$1 - b.$1);
      strings = [
        for (final (_, tuning) in byLine) ?_tuning(warnings, tuning),
      ];
    }
  }

  // The model hides whole parts, so a staff that is hidden in the first bar
  // but shown later, as optical recognition writes a part that has no
  // notes in the first system, is shown throughout.
  final shown = {
    for (final details in attributes('staff-details'))
      if (details.getAttribute('print-object') == 'yes')
        _staffNumber(warnings, details.getAttributeNode('number'), staves),
  };
  final unprinted = {
    for (final attributes in measures.first.findElements('attributes'))
      for (final details in attributes.findElements('staff-details'))
        if (details.getAttribute('print-object') == 'no')
          _staffNumber(warnings, details.getAttributeNode('number'), staves),
  }.difference(shown);

  Interval? transposition;
  for (final child in measures.first.childElements) {
    if (const {'note', 'backup', 'forward'}.contains(child.name)) {
      break;
    }
    if (child.name == 'attributes') {
      transposition ??= child
          .findElements('transpose')
          .map((transpose) => _interval(warnings, transpose))
          .firstOrNull;
    }
  }

  return _PartReader(
    ids: ids,
    printed: printed,
    joins: joins,
    measures: measures,
    id: PartId(ids.take()),
    staves: [for (var i = 0; i < staves; i++) StaffId(ids.take())],
    name: name?.innerText ?? '',
    shortName: scorePart.getElement('part-abbreviation')?.innerText ?? '',
    program: program,
    bank: bank,
    transposition: transposition ?? Interval.unison,
    strings: strings ?? const [],
    lines: lines,
    hidden: unprinted.length == staves,
    kit: kit,
    warnings: warnings,
  );
}

/// The drums the part's instruments declare, each named once.
List<_KitDrum> _kit(
  List<ImportWarning> warnings,
  XmlElement scorePart,
  List<XmlElement> midi,
) {
  final keys = {
    for (final instrument in midi)
      if (instrument.getElement('midi-unpitched') case final element?)
        instrument.getAttribute('id'): _midiNumber(
          warnings,
          element,
          most: 128,
        ),
  };
  final kit = <_KitDrum>[];
  for (final instrument in scorePart.findElements('score-instrument')) {
    final id = instrument.getAttribute('id');
    final midiKey = keys[id];
    if (midiKey == null) {
      continue;
    }
    final drumName = instrument.getElement('instrument-name');
    final stated = drumName?.innerText ?? '';
    var name = stated;
    for (var n = 2; kit.any((drum) => drum.name == name); n++) {
      name = '$stated $n';
    }
    if (name != stated) {
      warnings.add(
        Source(drumName ?? instrument).warning(
          'the kit names $stated twice; this one is $name',
        ),
      );
    }
    kit.add(_KitDrum(id: id, name: name, midiKey: midiKey));
  }
  return kit;
}

/// The part's staff count: the most any `<staves>` states from 1 to 99.
int _staffCount(List<ImportWarning> warnings, Iterable<XmlElement> stated) {
  int? count;
  for (final staves in stated) {
    final value = integerOf(staves.innerText);
    if (value == null || value < 1 || value > 99) {
      warnings.add(
        Source(staves).warning('a part has 1 to 99 staves; left out'),
      );
      continue;
    }
    if (count != null && value != count) {
      warnings.add(
        Source(staves).warning(
          'a part keeps one staff count; the larger is kept',
        ),
      );
    }
    count = count == null ? value : max(count, value);
  }
  return count ?? 1;
}

/// A string's pitch, or null when no MIDI key plays it.
Pitch? _tuning(List<ImportWarning> warnings, XmlElement tuning) {
  final pitch = _pitch(warnings, tuning, prefix: 'tuning-');
  if (pitchProblem(pitch) case final problem?) {
    warnings.add(Source(tuning).warning('$problem; the string is left out'));
    return null;
  }
  return pitch;
}

/// General MIDI's high wood block: a part's unpitched notes play it when
/// the file names no drum for them, as a rhythm exercise does.
const _woodBlock = 76;

/// A MIDI number written from 1, as the model's number from 0, or null when
/// the file writes none in range.
int? _midiNumber(
  List<ImportWarning> warnings,
  XmlElement element, {
  int? most,
}) {
  final value = integerOf(element.innerText);
  if (value == null || value < 1 || (most != null && value > most)) {
    warnings.add(Source(element).warning('outside 1..128; left out'));
    return null;
  }
  return value - 1;
}

/// The staff, from 0, that a `number` attribute or `<staff>` names among
/// [staves]. Without one it is the first.
int _staffNumber(List<ImportWarning> warnings, XmlNode? number, int staves) {
  if (number == null) {
    return 0;
  }
  final value = integerOf(switch (number) {
    XmlAttribute(:final value) => value,
    XmlElement(:final innerText) => innerText,
  });
  if (value == null || value < 1 || value > staves) {
    final staff = (value ?? 1).clamp(1, staves);
    warnings.add(Source(number).warning('no such staff; read as $staff'));
    return staff - 1;
  }
  return value - 1;
}

Interval _interval(List<ImportWarning> warnings, XmlElement transpose) {
  int number(XmlElement? element) {
    if (element == null) {
      return 0;
    }
    final value = integerOf(element.innerText);
    if (value == null) {
      warnings.add(Source(element).warning('expected an integer; read as 0'));
    }
    return value ?? 0;
  }

  final diatonic = transpose.getElement('diatonic');
  final octaves = number(transpose.getElement('octave-change'));
  final chromatic = transpose.getElement('chromatic');
  if (chromatic == null) {
    warnings.add(
      Source(transpose).warning('no chromatic transposition; read as 0'),
    );
  }
  final semitones = number(chromatic) + 12 * octaves;
  final steps = diatonic == null
      ? (semitones * 7 / 12).round()
      : number(diatonic) + 7 * octaves;
  // KeySignature.transpose has no key for a tonic that needs a double sharp
  // or flat, which is what an interval like a doubly augmented unison asks
  // of it, so the interval is respelled by a step.
  for (final step in [steps, steps + 1, steps - 1]) {
    final interval = Interval(step, semitones);
    if (_hasKey(interval)) {
      if (step != steps) {
        warnings.add(
          Source(transpose)
              .warning('no key fits this transposition; respelled'),
        );
      }
      return interval;
    }
  }
  warnings.add(
    Source(transpose).warning('no key fits this transposition; left out'),
  );
  return Interval.unison;
}

bool _hasKey(Interval interval) => [interval, -interval].every(
  (way) => const Pitch(Step.c, 4).transpose(way).alter.quarterTones.abs() <= 2,
);

Step _step(List<ImportWarning> warnings, XmlElement element) {
  final name = element.innerText.trim().toUpperCase();
  final step = Step.values
      .where((step) => step.name.toUpperCase() == name)
      .firstOrNull;
  if (step == null) {
    warnings.add(Source(element).warning('no such step; read as B'));
  }
  return step ?? Step.b;
}

Alter _alter(List<ImportWarning> warnings, XmlElement? element) {
  if (element == null) {
    return Alter.natural;
  }
  final semitones = decimalOf(element.innerText);
  final quarters = semitones == null ? null : semitones * Fraction(2);
  if (quarters != null &&
      quarters.denominator == 1 &&
      quarters.numerator.abs() <= 4) {
    return Alter.fromQuarterTones(quarters.numerator);
  }
  final near = (quarters?.toDouble() ?? 0).round().clamp(-4, 4);
  warnings.add(
    Source(element).warning('not a quarter-tone alteration in -2..2; rounded'),
  );
  return Alter.fromQuarterTones(near);
}

int _octave(List<ImportWarning> warnings, XmlElement element) {
  final octave = integerOf(element.innerText);
  if (octave == null || octave < 0 || octave > 9) {
    final near = (octave ?? 4).clamp(0, 9);
    warnings.add(Source(element).warning('an octave is 0 to 9; read as $near'));
    return near;
  }
  return octave;
}

/// The pitch [element] spells with its `step`, `alter` and `octave`
/// children, each named after [prefix].
Pitch _pitch(
  List<ImportWarning> warnings,
  XmlElement element, {
  String prefix = '',
}) {
  final step = element.getElement('${prefix}step');
  final octave = element.getElement('${prefix}octave');
  for (final (child, name, fallback) in [
    (step, 'step', 'B'),
    (octave, 'octave', '4'),
  ]) {
    if (child == null) {
      warnings.add(
        Source(element).warning('no $prefix$name; read as $fallback'),
      );
    }
  }
  return Pitch(
    step == null ? Step.b : _step(warnings, step),
    octave == null ? 4 : _octave(warnings, octave),
    _alter(warnings, element.getElement('${prefix}alter')),
  );
}

PitchName? _pitchName(
  List<ImportWarning> warnings,
  XmlElement? element,
  String prefix,
) {
  final step = element?.getElement('$prefix-step');
  return step == null
      ? null
      : PitchName(
          _step(warnings, step),
          _alter(warnings, element?.getElement('$prefix-alter')),
        );
}

/// One part's reader state while a voice of a bar is being read.
final class _Lane {
  _Lane(this.record);

  final LaneRecord record;

  /// Open tuplets, outermost first.
  final frames = <_Frame>[];

  /// Graces waiting for the voice's next chord.
  final graces = <_PendingGrace>[];

  /// The numbers of tuplet starts read as plain notes, whose stops are
  /// passed over.
  final ignoredTuplets = <String>{};
}

final class _BarReader {
  _BarReader(this.part, this.bar);

  final _PartReader part;
  final int bar;

  Moment cursor = Moment.zero;
  Moment furthest = Moment.zero;

  /// How far notes that keep a written value their duration disagrees with
  /// have moved the cursor past where the durations put it.
  Fraction ahead = Fraction.zero;
  final lanes = <int, _Lane>{};

  /// What a `<chord/>` note joins.
  _Last? last;
  _PendingGrace? lastGrace;

  ({KeySignature key, bool printed})? key;
  ({Meter meter, Source source})? meter;
  final clefs = <({int staff, Moment at, Clef clef})>[];
  final directions = <({int staff, StaffDirection direction})>[];
  final tempos = <TempoMark>[];
  final tempoReturns = <TempoReturn>[];
  final rehearsals = <({Moment at, String text})>[];
  final navigation = <NavigationMark>[];

  /// The directions whose `<offset>` moves where they are drawn and not
  /// when they sound.
  final nudges = <_Nudge>[];
  String? style;
  bool repeatStart = false;
  RepeatEnd? repeatEnd;
  List<int>? endingStart;
  String? endingStop;
  LayoutBreak? breakBefore;

  /// The staff each voice of the bar is drawn on: the one most of its
  /// notes name, rests aside, since a voice keeps one staff and the model
  /// has no cross-staff notes.
  final homes = <int, int>{};

  /// The voices that cross staves outside tuplets. Their notes on another
  /// staff than their home are a voice of their own there.
  final split = <int>{};

  BarRecord read(XmlElement measure) {
    _findHomes(measure);
    for (final child in measure.childElements) {
      switch (child.name) {
        case 'note':
          _note(child);
        case 'backup':
          final (:element, raw: _, :length) = _duration(child);
          final target = cursor.wholeNotes - ahead - length.wholeNotes;
          ahead = Fraction.zero;
          cursor = target.isNegative
              ? Moment.zero
              : _storable(Moment(target), Source(element));

        case 'forward':
          final (:element, raw: _, :length) = _duration(child);
          final voice = child.getElement('voice');
          if (voice != null) {
            final staff = _staff(child);
            _lane(
              _voice(child, staff),
              staff,
              Source(voice),
            ).record.lastForward = Source(
              child,
            );
          }
          _advance(length, Source(element));
        case 'attributes':
          _attributes(child);
        case 'direction':
          _direction(child);
        case 'harmony':
          _harmony(child);
        case 'sound':
          _marks(child, at: cursor);
        case 'barline':
          _barline(child);
        case 'print':
          breakBefore = child.getAttribute('new-page') == 'yes'
              ? LayoutBreak.page
              : child.getAttribute('new-system') == 'yes'
              ? LayoutBreak.system
              : breakBefore;
      }
    }
    final lanes = _finishedLanes();
    _settle(lanes);
    return BarRecord(
      source: Source(measure),
      end: furthest,
      lanes: lanes,
      key: key,
      meter: meter,
      clefs: clefs,
      directions: directions,
      tempos: tempos,
      tempoReturns: tempoReturns,
      rehearsals: rehearsals,
      navigation: navigation,
      barline: BarlineRecord(
        style: style,
        repeatStart: repeatStart,
        repeatEnd: repeatEnd,
        endingStart: endingStart,
        endingStop: endingStop,
      ),
      breakBefore: breakBefore,
    );
  }

  void _warn(Source at, String message) =>
      part.warnings.add(at.warning(message));

  Moment _storable(Moment time, Source at) {
    if (storable(time.wholeNotes)) {
      return time;
    }
    _warn(at, '$unstorable; rounded');
    return Moment(storableNear(time.wholeNotes));
  }

  /// [time] on the 128th grid a note outside a tuplet starts on.
  Moment _onGrid(Moment time, Source at) {
    if (startProblem(time) case final problem?) {
      _warn(at, '$problem; moved to the nearest');
      return onGrid(time);
    }
    return time;
  }

  void _advance(Length length, Source at) {
    cursor = _storable(cursor + length, at);
    if (cursor > furthest) {
      furthest = cursor;
    }
  }

  /// The `<duration>` of [parent], as written and in whole notes. A missing
  /// or unreadable one is zero, so a note then lasts what its type says.
  ({XmlElement element, Fraction raw, Length length}) _duration(
    XmlElement parent,
  ) {
    final element = parent.getElement('duration');
    if (element == null) {
      _warn(Source(parent), 'no duration');
      return (element: parent, raw: Fraction.zero, length: Length.zero);
    }
    var perWhole = part.perWhole;
    if (perWhole == null) {
      _warn(Source(element), 'a duration before any divisions; read as 1');
      perWhole = part.perWhole = Fraction(4);
    }
    var raw = decimalOf(element.innerText);
    if (raw == null || raw.isNegative) {
      _warn(Source(element), 'a duration is a number of divisions from 0');
      raw = Fraction.zero;
    }
    var length = raw / perWhole;
    if (!storable(length)) {
      _warn(Source(element), '$unstorable; rounded');
      length = storableNear(length);
    }
    return (element: element, raw: raw, length: Length(length));
  }

  int _staff(XmlElement parent) => _staffNumber(
    part.warnings,
    parent.getElement('staff'),
    part.staves.length,
  );

  /// The voice [parent] names. Without one it is the first voice of its
  /// [staff].
  int _voice(XmlElement parent, int staff) {
    final voice = parent.getElement('voice');
    if (voice == null) {
      return voiceNumber(staff, VoiceSlot.one);
    }
    final number = integerOf(voice.innerText);
    if (number == null || number < 1) {
      _warn(Source(voice), 'a voice is a number from 1; read as 1');
      return 1;
    }
    return number;
  }

  _Lane _lane(int voice, int staff, Source source) {
    final home = homes[voice] ?? staff;
    final away = staff != home && split.contains(voice);
    return lanes.putIfAbsent(
      away ? -(voice * 100 + staff + 1) : voice,
      () => _Lane(
        LaneRecord(
          voice: voice,
          staff: away ? staff : home,
          voiceSource: source,
        ),
      ),
    );
  }

  void _findHomes(XmlElement measure) {
    final counts = <int, Map<int, int>>{};
    final inTuplets = <int>{};
    for (final note in measure.findElements('note')) {
      final staff = _staff(note);
      final voice = _voice(note, staff);
      final byStaff = counts.putIfAbsent(voice, () => {});
      final heads = note.getElement('rest') == null ? 1 : 0;
      byStaff[staff] = (byStaff[staff] ?? 0) + heads;
      if (note.getElement('time-modification') != null) {
        inTuplets.add(voice);
      }
    }
    for (final MapEntry(key: voice, value: byStaff) in counts.entries) {
      var home = byStaff.keys.first;
      for (final MapEntry(key: staff, value: count) in byStaff.entries) {
        if (count > byStaff[home]!) {
          home = staff;
        }
      }
      homes[voice] = home;
      if (byStaff.length < 2) {
        continue;
      }
      if (inTuplets.contains(voice)) {
        part.warnings.add(
          Source(measure).warning(
            'voice $voice crosses staves; drawn on staff ${home + 1}',
          ),
        );
      } else {
        split.add(voice);
        part.warnings.add(
          Source(measure).warning(
            'voice $voice crosses staves; split into a voice on each',
          ),
        );
      }
    }
  }

  /// The lanes that hold events, once their tuplets are closed and no two
  /// of them claim one voice slot.
  List<LaneRecord> _finishedLanes() {
    final kept = <LaneRecord>[];
    for (final lane in lanes.values) {
      while (lane.frames.isNotEmpty) {
        final frame = lane.frames.last;
        if (!frame.implicit) {
          _warn(
            frame.source,
            'the tuplet never stops in its bar; closed there',
          );
        }
        _closeFilled(lane);
      }
      final record = lane.record;
      final events = eventsIn(record.items).toList();
      if (events.length > 1) {
        for (final event in events) {
          if (event case RestRecord(measure: true, :final rest)) {
            _warn(rest, 'a measure rest shares its voice; read as a rest');
            event.measure = false;
          }
        }
      }
      if (events.isEmpty) {
        continue;
      }
      if (kept.any(
            (other) => other.staff == record.staff && other.slot == record.slot,
          ) &&
          !_moveToFreeSlot(record, kept)) {
        continue;
      }
      kept.add(record);
    }
    return kept;
  }

  /// Gives [record] a slot no lane of its staff in [kept] holds, preferring
  /// one no other voice of the bar would take, since the model keeps one
  /// voice per slot. False when all four of the staff are held, so the
  /// voice is left out.
  bool _moveToFreeSlot(LaneRecord record, List<LaneRecord> kept) {
    final held = {
      for (final other in kept)
        if (other.staff == record.staff) other.slot,
    };
    final wanted = {
      for (final lane in lanes.values)
        if (lane.record.staff == record.staff) lane.record.slot,
    };
    final slot =
        VoiceSlot.values
            .where((slot) => !held.contains(slot) && !wanted.contains(slot))
            .firstOrNull ??
        VoiceSlot.values.where((slot) => !held.contains(slot)).firstOrNull;
    if (slot == null) {
      _warn(
        record.voiceSource,
        'more than four voices on staff ${record.staff + 1}; '
        'voice ${record.voice} is left out',
      );
      return false;
    }
    _warn(
      record.voiceSource,
      'voice ${record.voice} shares its slot on staff ${record.staff + 1}; '
      'drawn as voice ${slot.index + 1} there',
    );
    record.slot = slot;
    return true;
  }

  void _attributes(XmlElement attributes) {
    for (final child in attributes.childElements) {
      switch (child.name) {
        case 'divisions':
          _divisions(child);
        case 'key' when key == null:
          if (_key(child) case final stated?) {
            key = (
              key: stated,
              printed: child.getAttribute('print-object') != 'no',
            );
          }
        case 'time' when meter == null:
          if (_time(child) case final stated?) {
            meter = (meter: stated, source: Source(child));
          }
        case 'key' when cursor.isPositive:
          _warn(Source(child), 'a second key in the bar; left out');
        case 'time' when cursor.isPositive:
          _warn(Source(child), 'a second meter in the bar; left out');
        case 'clef':
          clefs.add((
            staff: _staffNumber(
              part.warnings,
              child.getAttributeNode('number'),
              part.staves.length,
            ),
            at: cursor,
            clef: _clef(child),
          ));
        case 'transpose':
          if (_interval(part.warnings, child) != part.transposition) {
            _warn(
              Source(child),
              'a part keeps one transposition; this change is left out',
            );
          }
      }
    }
  }

  void _divisions(XmlElement element) {
    final divisions = decimalOf(element.innerText);
    final perWhole = divisions == null ? null : divisions * Fraction(4);
    if (perWhole == null || !perWhole.isPositive || !storable(perWhole)) {
      _warn(Source(element), 'divisions are a number above 0; left out');
      return;
    }
    part.perWhole = perWhole;
  }

  KeySignature? _key(XmlElement key) {
    if (cursor.isPositive) {
      _warn(Source(key), 'a key changes at a bar start; it takes effect there');
    }
    final fifths = key.getElement('fifths');
    if (fifths == null) {
      _warn(Source(key), 'only a key of fifths is read; left out');
      return null;
    }
    var stated = integerOf(fifths.innerText) ?? 0;
    if (keyProblem(stated) != null) {
      _warn(Source(fifths), 'fifths outside -7..7; clamped');
      stated = stated.clamp(-7, 7);
    }
    return KeySignature(stated, switch (key
        .getElement('mode')
        ?.innerText
        .trim()) {
      'major' => KeyMode.major,
      'minor' => KeyMode.minor,
      _ => KeyMode.none,
    });
  }

  Meter? _time(XmlElement time) {
    if (cursor.isPositive) {
      _warn(
        Source(time),
        'a meter changes at a bar start; it takes effect there',
      );
    }
    if (time.getElement('senza-misura') != null) {
      _warn(Source(time), 'senza-misura; the meter before stands');
      return null;
    }
    final beats = time.findElements('beats').toList();
    final beatTypes = time.findElements('beat-type').toList();
    if (beats.isEmpty || beatTypes.length != beats.length) {
      _warn(Source(time), 'beats without beat types; left out');
      return null;
    }
    final units = [for (final beatType in beatTypes) _unit(beatType)];
    final unit = units.reduce((a, b) => a > b ? a : b);
    if (units.length > 1) {
      _warn(Source(time), 'several meters at once; written as one over $unit');
    }
    final meter = Meter(
      [
        for (final (i, groups) in beats.indexed)
          for (final group in groups.innerText.split('+'))
            (integerOf(group) ?? 0) * (unit ~/ units[i]),
      ],
      unit,
      symbol: switch (time.getAttribute('symbol')) {
        'common' => MeterSymbol.common,
        'cut' => MeterSymbol.cut,
        _ => MeterSymbol.numeric,
      },
    );
    if (meterProblem(meter) case final problem?) {
      _warn(Source(time), '$problem; left out');
      return null;
    }
    return meter;
  }

  /// The beat type, or the power of two nearest it.
  int _unit(XmlElement beatType) {
    final stated = integerOf(beatType.innerText);
    if (stated != null && unitProblem(stated) == null) {
      return stated;
    }
    var near = 1;
    while (near < 128 && near * 3 <= (stated ?? 4) * 2) {
      near *= 2;
    }
    _warn(Source(beatType), 'not a power of two up to 128; read as $near');
    return near;
  }

  /// The model's clef, or for one it has not, the one of its sign, or a
  /// treble clef for a sign it has none for (tablature, jianpu).
  Clef _clef(XmlElement clef) {
    final sign = clefSignByName[clef.getElement('sign')?.innerText.trim()];
    final line = switch (clef.getElement('line')) {
      final element? => integerOf(element.innerText),
      null => switch (sign) {
        ClefSign.g => 2,
        ClefSign.f => 4,
        ClefSign.c => 3,
        ClefSign.percussion || null => null,
      },
    };
    final octave = switch (clef.getElement('clef-octave-change')) {
      final element? => integerOf(element.innerText),
      null => 0,
    };
    final known = Clef.values
        .where(
          (known) =>
              known.sign == sign &&
              known.octave == octave &&
              (sign == ClefSign.percussion || known.line == line),
        )
        .firstOrNull;
    if (known != null) {
      return known;
    }
    final near =
        Clef.values
            .where((known) => known.sign == sign && known.octave == 0)
            .firstOrNull ??
        Clef.treble;
    _warn(Source(clef), 'no such clef; drawn as ${near.name}');
    return near;
  }
}
