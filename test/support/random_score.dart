/// Seeded random scores with every kind of mark layout draws, for tests of
/// properties that hold on any score.
library;

import 'dart:math';

import 'package:portee/portee.dart';
import 'package:portee/src/model/rules.dart' show spannerProblem;

import 'build.dart';

/// [bars] bars for [parts], drawn from [random].
Score randomScore(
  Random random, {
  required List<PartTemplate> parts,
  int bars = 4,
}) => _Draw(random, blankScoreOf(parts, bars: bars)).score();

const List<Meter> _meters = [
  Meter.fourFour,
  Meter.threeFour,
  Meter.twoFour,
  Meter.sixEight,
  Meter.common,
  Meter.cut,
  Meter([3, 2], 8),
];

const List<NoteValue> _values = [
  NoteValue.whole,
  NoteValue(DurationBase.half, dots: 1),
  NoteValue.half,
  NoteValue(DurationBase.quarter, dots: 1),
  NoteValue.quarter,
  NoteValue.quarter,
  NoteValue.eighth,
  NoteValue.eighth,
  NoteValue.sixteenth,
  NoteValue.thirtySecond,
];

const List<(TupletRatio, NoteValue)> _tuplets = [
  (TupletRatio.triplet, NoteValue.eighth),
  (TupletRatio.triplet, NoteValue.quarter),
  (TupletRatio.duplet, NoteValue.eighth),
  (TupletRatio.quintuplet, NoteValue.sixteenth),
];

const List<String> _words = [
  'a',
  'dolce',
  'Тайван',
  '月',
  'Lie',
  'sun',
  'a < b & "c"',
];

/// Every quarter of a bar of [length].
Iterable<Moment> _beats(Length length) sync* {
  for (
    var beat = Moment.zero;
    beat < Moment.zero + length;
    beat += NoteValue.quarter.length
  ) {
    yield beat;
  }
}

const _navigations = <List<NavigationMark>>[
  [Segno()],
  [Coda()],
  [ToCoda()],
  [Fine()],
  [Segno(), Fine()],
  [Jump(JumpTarget.start)],
  [Jump(JumpTarget.segno, then: JumpThen.toCoda)],
  [Jump(JumpTarget.start, then: JumpThen.toFine, text: 'Да капо')],
];

final class _Draw {
  _Draw(this.random, this.blank) : ids = FreshIds(blank);

  final Random random;
  final Score blank;
  final FreshIds ids;

  late final Map<StaffId, Clef> clefs = {
    for (final staff in blank.measures.first.staves) staff.staff: staff.clef,
  };

  T pick<T>(List<T> options) => options[random.nextInt(options.length)];

  bool chance(int percent) => random.nextInt(100) < percent;

  T? sometimes<T>(int percent, T Function() make) =>
      chance(percent) ? make() : null;

  Score score() {
    var meter = pick(_meters);
    var key = KeySignature(random.nextInt(9) - 4);
    final columns = <MeasureColumn>[];
    for (final column in blank.measures) {
      if (chance(20)) {
        meter = pick(_meters);
      }
      if (chance(20)) {
        key = KeySignature(random.nextInt(15) - 7);
      }
      columns.add(_column(column.id, meter, key));
    }
    var drawn = blank.copyWith(measures: Seq(columns));
    drawn = drawn.copyWith(spanners: Seq(_spanners(drawn)));
    for (var bar = 1; bar < columns.length; bar++) {
      if (chance(5) && columns[bar].meter == columns[bar - 1].meter) {
        drawn = SetMeasureRepeat(columns[bar].id, bars: 1).apply(drawn);
      }
    }
    if (drawn.parts.length > 1 && chance(10)) {
      drawn = SetPartHidden(
        pick(drawn.parts.toList()).id,
        hidden: true,
      ).apply(drawn);
    }
    return drawn;
  }

  MeasureColumn _column(MeasureId id, Meter meter, KeySignature key) {
    final length = meter.length;
    final restOnly = chance(8);
    return MeasureColumn(
      id: id,
      meter: meter,
      key: key,
      staves: Seq([
        for (final part in blank.parts)
          for (final staff in part.staves)
            _staff(part, staff.id, meter, restOnly: restOnly),
      ]),
      barline: chance(10) ? pick(Barline.values) : Barline.regular,
      repeatStart: chance(8),
      repeatEnd: sometimes(8, () => RepeatEnd(times: 2 + random.nextInt(2))),
      volta: sometimes(
        8,
        () => Volta([1 + random.nextInt(2)], open: chance(50)),
      ),
      navigation: Seq(chance(10) ? pick(_navigations) : const []),
      rehearsal: sometimes(10, () => pick(const ['', 'A', 'B2', 'Б'])),
      tempos: Seq([
        for (final beat in _beats(length))
          if (chance(6)) _tempo(beat),
      ]),
      breakBefore: sometimes(8, () => pick(LayoutBreak.values)),
      keyDisplay: chance(6)
          ? pick(SignatureDisplay.values)
          : SignatureDisplay.auto,
      meterDisplay: chance(6)
          ? pick(SignatureDisplay.values)
          : SignatureDisplay.auto,
    );
  }

  TempoMark _tempo(Moment offset) => TempoMark(
    offset: offset,
    tempo: Tempo(
      pick(const [60, 96.5, 132]),
      beat: pick(const [
        NoteValue.quarter,
        NoteValue(DurationBase.quarter, dots: 1),
        NoteValue.half,
        NoteValue.eighth,
      ]),
    ),
    text: sometimes(40, () => pick(_words)),
    showMetronome: chance(70),
  );

  StaffMeasure _staff(
    Part part,
    StaffId staff,
    Meter meter, {
    required bool restOnly,
  }) {
    final length = meter.length;
    final instrument = part.instrument;
    var clef = clefs[staff]!;
    final pitched = !instrument.isPercussion;
    if (pitched && chance(8)) {
      clef = pick(const [Clef.treble, Clef.bass, Clef.alto, Clef.tenor]);
    }
    final middle = Moment.zero + length * Fraction(1, 2);
    final changes = [
      if (pitched && !restOnly && meter.unit <= 4 && chance(5))
        ClefChange(middle, clef == Clef.bass ? Clef.treble : Clef.bass),
    ];
    clefs[staff] = changes.lastOrNull?.clef ?? clef;
    final voices = restOnly
        ? [
            Voice(
              slot: VoiceSlot.one,
              items: Seq([
                MeasureRest(id: EventId(ids.take()), span: length),
              ]),
            ),
          ]
        : [
            _voice(VoiceSlot.one, instrument, clef, meter),
            if (chance(30)) _voice(VoiceSlot.two, instrument, clef, meter),
            if (chance(4)) _voice(VoiceSlot.three, instrument, clef, meter),
          ];
    final directions = [
      for (final beat in _beats(length))
        if (chance(10)) _direction(beat),
    ];
    return StaffMeasure(
      staff: staff,
      clef: clef,
      clefChanges: Seq(changes),
      voices: Seq(voices),
      directions: Seq(directions),
    );
  }

  /// [level] at [offset], some levels with words or a second sign, chosen
  /// without drawing another random number.
  DynamicMark _dynamic(Moment offset, Dynamic level) => DynamicMark(
    offset,
    level,
    more: [if (level == Dynamic.f) Dynamic.pp],
    before: level == Dynamic.mf ? 'molto più' : '',
    after: level == Dynamic.p ? 'sempre' : '',
    above: level == Dynamic.mf,
  );

  StaffDirection _direction(Moment offset) => switch (random.nextInt(3)) {
    0 => _dynamic(offset, pick(Dynamic.values)),
    1 => TextMark(offset, pick(_words), above: chance(50)),
    _ => ChordSymbol(
      offset,
      root: PitchName(
        pick(Step.values),
        pick(const [Alter.natural, Alter.flat]),
      ),
      quality: pick(const ['', 'm7', 'sus4']),
      bass: sometimes(20, () => PitchName(pick(Step.values))),
    ),
  };

  Voice _voice(
    VoiceSlot slot,
    Instrument instrument,
    Clef clef,
    Meter meter,
  ) {
    final items = <VoiceItem>[];
    var left = meter.length;
    while (left.isPositive) {
      final tuplet = chance(8) ? pick(_tuplets) : null;
      final span = tuplet == null
          ? null
          : tuplet.$2.length * Fraction(tuplet.$1.normal);
      if (tuplet != null && span! <= left) {
        items.add(
          Tuplet(
            id: TupletId(ids.take()),
            ratio: tuplet.$1,
            unit: tuplet.$2,
            members: Seq([
              for (var i = 0; i < tuplet.$1.actual; i++)
                _event(instrument, clef, tuplet.$2, sung: false),
            ]),
          ),
        );
        left -= span;
        continue;
      }
      final value = pick(_values.where((v) => v.length <= left).toList());
      items.add(
        slot != VoiceSlot.one && chance(20)
            ? Gap(value.length)
            : _event(instrument, clef, value, sung: slot == VoiceSlot.one),
      );
      left -= value.length;
    }
    return Voice(slot: slot, items: Seq(items));
  }

  Event _event(
    Instrument instrument,
    Clef clef,
    NoteValue value, {
    required bool sung,
  }) {
    final id = EventId(ids.take());
    if (chance(18)) {
      return RestEvent(
        id: id,
        value: value,
        hidden: chance(8),
        articulations: chance(5) ? {Articulation.fermata} : const {},
      );
    }
    final ornament = sometimes(10, () => pick(Ornament.values));
    final graced = chance(8);
    return ChordEvent(
      id: id,
      value: value,
      notes: Seq(_notes(instrument, clef)),
      articulations: {
        if (chance(30))
          for (var i = chance(75) ? 1 : 3; i > 0; i--)
            pick(Articulation.values),
      },
      ornament: ornament,
      ornamentAbove: ornament == null
          ? null
          : sometimes(20, () => pick(const [Alter.sharp, Alter.flat])),
      bowing: sometimes(10, () => pick(Bowing.values)),
      graces: Seq([
        for (var i = graced ? 1 + random.nextInt(2) : 0; i > 0; i--)
          GraceChord(
            id: EventId(ids.take()),
            kind: pick(GraceKind.values),
            value: pick(const [NoteValue.eighth, NoteValue.sixteenth]),
            notes: Seq(_notes(instrument, clef).take(1)),
            slurred: chance(30),
          ),
      ]),
      stem: chance(10) ? pick(StemDirection.values) : StemDirection.auto,
      beam: chance(10) ? pick(BeamMode.values) : BeamMode.auto,
      tremolo: chance(5) ? 1 + random.nextInt(4) : 0,
      lyrics: Seq([
        if (sung && chance(30))
          Lyric(
            verse: 1 + random.nextInt(3),
            text: pick(_words),
            syllabic: pick(Syllabic.values),
            extend: chance(20),
          ),
      ]),
    );
  }

  List<Note> _notes(Instrument instrument, Clef clef) {
    final count = chance(70) ? 1 : 2 + random.nextInt(3);
    final notes = <Note>[];
    for (var i = 0; i < count; i++) {
      final note = instrument.isPercussion
          ? DrumNote(
              id: NoteId(ids.take()),
              drum: Drum(pick(instrument.drums).name),
              tie: chance(5),
            )
          : _pitched(instrument, clef);
      if (notes.every((other) => other.tone.compareTo(note.tone) != 0)) {
        notes.add(note);
      }
    }
    return notes..sort((a, b) => a.tone.compareTo(b.tone));
  }

  PitchedNote _pitched(Instrument instrument, Clef clef) {
    final middle = switch (clef) {
      Clef.bass => 22,
      Clef.alto => 28,
      Clef.tenor => 26,
      _ => 34,
    };
    final diatonic = middle + random.nextInt(19) - 9;
    final tie = chance(10);
    final alter = chance(80)
        ? Alter.natural
        : pick(const [Alter.sharp, Alter.flat, Alter.doubleSharp]);
    return PitchedNote(
      id: NoteId(ids.take()),
      pitch: Pitch(Step.values[diatonic % 7], diatonic ~/ 7, alter),
      tie: tie,
      letRing: !tie && chance(3),
      accidental: chance(5)
          ? pick(AccidentalRequest.values)
          : AccidentalRequest.auto,
      head: chance(5) ? pick(NoteHead.values) : NoteHead.normal,
      fingering: sometimes(8, () => random.nextInt(6)),
      string: instrument.strings.isEmpty
          ? null
          : sometimes(10, () => random.nextInt(instrument.strings.length)),
    );
  }

  List<Spanner> _spanners(Score score) => [
    for (final staff in score.staves)
      for (var i = random.nextInt(4); i > 0; i--) ?_spanner(score, staff.id),
  ];

  /// A line from one event of the staff's first voice to one a few events
  /// on, or null where the model refuses it.
  Spanner? _spanner(Score score, StaffId staff) {
    final points = [
      for (final column in score.measures)
        for (final timed
            in score
                .measureView(column.id)
                .staves
                .where((s) => s.source.staff == staff)
                .expand((s) => s.voices)
                .where((voice) => voice.slot == VoiceSlot.one)
                .expand((voice) => voice.events))
          ScorePoint(column.id, timed.onset),
    ];
    final from = random.nextInt(points.length);
    final to = min(from + random.nextInt(8), points.length - 1);
    final kind = pick<SpannerKind>(const [
      Slur(),
      Slur(dashed: true),
      Slur(side: SlurSide.below),
      Hairpin(crescendo: true),
      Hairpin(crescendo: false, above: true),
      OctaveLine(OctaveShift.up8),
      OctaveLine(OctaveShift.down8),
      PedalLine(),
      TrillLine(),
      TempoLine.ritardando,
      Glissando(),
    ]);
    final spanner = Spanner(
      id: SpannerId(ids.take()),
      kind: kind,
      staff: staff,
      voice: kind.joinsNotes ? VoiceSlot.one : null,
      first: points[from],
      last: points[to],
    );
    return spannerProblem(score, spanner) == null ? spanner : null;
  }
}
