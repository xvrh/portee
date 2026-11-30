import 'dart:io';

import 'package:portee/portee.dart';
import 'package:test/test.dart';

import '../model/support.dart';
import '../support/build.dart';
import 'support/fake_measurer.dart';
import 'support/sheets.dart';

const FakeMeasurer text = FakeMeasurer();
const double tolerance = 1e-9;
const double width = 120;

/// The roles the marks of [kind] are drawn in.
Set<InkRole> inksOf(MarkKind kind) => switch (kind) {
  MarkKind.chordSymbols => {InkRole.chordSymbol},
  MarkKind.lyrics => {InkRole.lyric},
  MarkKind.dynamics => {InkRole.dynamics, InkRole.hairpin},
  MarkKind.textDirections => {InkRole.expression},
  MarkKind.tempos => {InkRole.tempo},
  MarkKind.fingerings => {InkRole.fingering},
  MarkKind.articulations => {InkRole.articulation},
};

EngravingStyle omitting(MarkKind kind) => EngravingStyle(omit: {kind});

/// Four bars of eighths on A4 and E5 that carry every kind of mark where it
/// takes room. Each note sings a long syllable, has a fingering, a staccato
/// and an accent, and the last of each bar a fermata and a breath mark.
/// Each bar has chord symbols on its first and third beats and one between
/// two notes, a dynamic with words, a hairpin to a dynamic of two signs,
/// a text above and one below between two notes, and a tempo mark with
/// words and a metronome mark between two notes. A rit. line runs from
/// between the last two notes of each bar but the last into the next bar.
Score markedScore() {
  var score = blankScore(bars: 4);
  for (var bar = 0; bar < 4; bar++) {
    score = fill(score, bar, [
      for (var i = 0; i < 8; i++)
        ChordEvent(
          id: EventId(bar * 100 + i + 1),
          value: NoteValue.eighth,
          notes: Seq([
            PitchedNote(
              id: NoteId((bar * 100 + i + 1) * 10),
              pitch: Pitch.parse(i.isEven ? 'A4' : 'E5'),
              fingering: 1 + i % 4,
            ),
          ]),
          articulations: {
            Articulation.staccato,
            Articulation.accent,
            if (i == 7) ...{Articulation.fermata, Articulation.breathMark},
          },
          lyrics: Seq(const [Lyric(verse: 1, text: 'syllable')]),
        ),
    ]);
    score = changeBar(
      score,
      bar,
      (column) => column.withStaff(
        column.staves.first.copyWith(
          directions: Seq([
            const DynamicMark(
              Moment.zero,
              Dynamic.p,
              before: 'più',
              after: 'sempre',
            ),
            const ChordSymbol(
              Moment.zero,
              root: PitchName(Step.b, Alter.flat),
              quality: 'm7b5',
            ),
            TextMark(at(1, 16), 'dolce espressivo'),
            TextMark(at(3, 16), 'pizz.', above: false),
            ChordSymbol(
              at(5, 16),
              root: const PitchName(Step.e, Alter.flat),
              quality: 'sus4',
            ),
            ChordSymbol(
              at(1, 2),
              root: const PitchName(Step.a),
              quality: 'maj7',
            ),
            DynamicMark(at(3, 4), Dynamic.sf, more: const [Dynamic.mp]),
          ]),
        ),
      ),
    );
    score = withSpanner(
      score,
      const Hairpin(crescendo: true),
      pointAt(score, bar, at(1, 2)),
      pointAt(score, bar, at(3, 4)),
    );
    score = changeBar(
      score,
      bar,
      (column) => column.copyWith(
        tempos: Seq([
          TempoMark(
            offset: at(7, 16),
            tempo: const Tempo(108),
            text: 'Poco più mosso',
          ),
        ]),
      ),
    );
  }
  for (var bar = 0; bar < 3; bar++) {
    score = withSpanner(
      score,
      TempoLine.ritardando,
      pointAt(score, bar, at(13, 16)),
      pointAt(score, bar + 1, at(1, 8)),
    );
  }
  return score;
}

/// The x of every notehead of [system], by its note.
Map<Owner?, double> headXs(SystemLayout system) => {
  for (final drawable in system.drawables)
    if (drawable case GlyphDraw(ink: InkRole.notehead, :final origin))
      drawable.owner: origin.x,
};

/// The signs a tap on [system] can find.
Set<SignatureHit> signaturesOf(SystemLayout system) => {
  for (final placed in system.signatures) placed.signature,
};

/// Every role [layout] draws in.
Set<InkRole> inksDrawn(SheetLayout layout) => {
  for (var i = 0; i < layout.systemCount; i++)
    for (final drawable in layout.systemAt(i).drawables) drawable.ink,
};

/// Expects [actual] to break, stack and place its noteheads and signs as
/// [expected] does.
void expectSameRoom(SheetLayout actual, SheetLayout expected) {
  expect(actual.systemCount, expected.systemCount);
  expect(actual.width, closeTo(expected.width, tolerance));
  expect(actual.height, closeTo(expected.height, tolerance));
  for (var i = 0; i < expected.systemCount; i++) {
    expect(actual.firstBarOf(i), expected.firstBarOf(i), reason: 'system $i');
    expect(
      actual.systemAt(i).height,
      closeTo(expected.systemAt(i).height, tolerance),
      reason: 'system $i',
    );
    final heads = headXs(actual.systemAt(i));
    final placed = headXs(expected.systemAt(i));
    expect(heads.length, placed.length, reason: 'system $i');
    for (final MapEntry(key: owner, value: x) in placed.entries) {
      expect(heads[owner], closeTo(x, tolerance), reason: '$owner, system $i');
    }
    expect(
      signaturesOf(actual.systemAt(i)),
      signaturesOf(expected.systemAt(i)),
      reason: 'system $i',
    );
  }
}

/// A sheet and a line of [score] under [style].
List<SheetLayout> layoutsOf(
  Score score, [
  EngravingStyle style = EngravingStyle.standard,
]) => [
  SheetLayout(score, width: width, text: text, style: style),
  SheetLayout.oneLine(score, text: text, style: style),
];

void main() {
  test('a style omits no kind of mark unless asked, and lays out the kinds '
      'it does not omit', () {
    const some = EngravingStyle(
      omit: {MarkKind.lyrics, MarkKind.fingerings},
    );

    expect(EngravingStyle.standard.omit, isEmpty);
    for (final kind in MarkKind.values) {
      expect(EngravingStyle.standard.laysOut(kind), isTrue, reason: kind.name);
      expect(
        some.laysOut(kind),
        kind != MarkKind.lyrics && kind != MarkKind.fingerings,
        reason: kind.name,
      );
    }
  });

  group('without a kind of mark, a sheet and a line lay out as the score with '
      'none, the notes and rows closed up,', () {
    final score = markedScore();
    final full = layoutsOf(score);
    for (final kind in MarkKind.values) {
      test(kind.name, () {
        final omitted = layoutsOf(score, omitting(kind));
        final bare = layoutsOf(RemoveMarks(kind).apply(score));

        for (final (index, layout) in omitted.indexed) {
          expectSameRoom(layout, bare[index]);
          final drawn = inksDrawn(layout);
          expect(drawn.intersection(inksOf(kind)), isEmpty);
          for (final other in MarkKind.values.where((other) => other != kind)) {
            expect(drawn.containsAll(inksOf(other)), isTrue, reason: '$other');
          }
          expect(
            full[index].height + full[index].width,
            greaterThan(layout.height + layout.width + 0.5),
          );
        }
      });
    }
  });

  test('without every kind of mark, a sheet and a line lay out as the score '
      'with none', () {
    final score = markedScore();
    final bare = MarkKind.values.fold(
      score,
      (score, kind) => RemoveMarks(kind).apply(score),
    );
    final omitted = layoutsOf(
      score,
      EngravingStyle(omit: MarkKind.values.toSet()),
    );

    for (final (index, layout) in layoutsOf(bare).indexed) {
      expectSameRoom(omitted[index], layout);
      expect(
        inksDrawn(omitted[index]).intersection(
          MarkKind.values.expand(inksOf).toSet(),
        ),
        isEmpty,
      );
    }
  });

  test('the line without a kind of mark plays the score\'s own timeline: '
      'each attack is where the line of the score without the kind has '
      'it', () {
    final score = markedScore();
    final timeline = Timeline(score);

    for (final kind in MarkKind.values) {
      final track = LineTrack(
        SheetLayout.oneLine(score, text: text, style: omitting(kind)),
        timeline,
      );
      final bare = RemoveMarks(kind).apply(score);
      final bareTimeline = Timeline(bare);
      final bareTrack = LineTrack(
        SheetLayout.oneLine(bare, text: text),
        bareTimeline,
      );

      expect(
        [for (final attack in bareTimeline.attacks) attack.note],
        [for (final attack in timeline.attacks) attack.note],
        reason: kind.name,
      );
      for (final (index, attack) in timeline.attacks.indexed) {
        expect(
          track.xAt(attack.start),
          closeTo(bareTrack.xAt(bareTimeline.attacks[index].start), tolerance),
          reason: '${kind.name}, ${attack.note}',
        );
      }
    }
  });

  test('one score laid out again under another choice of kinds lays out as a '
      'fresh copy of it does', () {
    final score = markedScore();
    for (final style in [
      omitting(MarkKind.lyrics),
      EngravingStyle.standard,
      EngravingStyle(omit: MarkKind.values.toSet()),
      omitting(MarkKind.dynamics),
      omitting(MarkKind.tempos),
      EngravingStyle.standard,
    ]) {
      expectSameSheet(
        SheetLayout(score, width: width, text: text, style: style),
        SheetLayout(markedScore(), width: width, text: text, style: style),
      );
    }
  });

  test('without tempo marks, no tempo mark is left for a tap to find', () {
    final score = markedScore();
    bool hasTempo(SheetLayout layout) => [
      for (var i = 0; i < layout.systemCount; i++)
        ...signaturesOf(layout.systemAt(i)),
    ].any((signature) => signature.kind == SignatureKind.tempo);

    for (final (index, layout) in layoutsOf(score).indexed) {
      expect(hasTempo(layout), isTrue);
      expect(
        hasTempo(layoutsOf(score, omitting(MarkKind.tempos))[index]),
        isFalse,
      );
    }
  });

  test('without tempo marks, whole-bar rests under a tempo mark fold into a '
      'multi-measure rest as if it were not there', () {
    final score = changeBar(
      blankScore(bars: 4),
      2,
      (column) => column.copyWith(
        tempos: Seq(const [
          TempoMark(offset: Moment.zero, tempo: Tempo(60), text: 'Adagio'),
        ]),
      ),
    );
    const folding = EngravingStyle(multiMeasureRests: true);
    final omitted = SheetLayout.oneLine(
      score,
      text: text,
      style: folding.copyWith(omit: {MarkKind.tempos}),
    );

    expectSameSheet(
      omitted,
      SheetLayout.oneLine(
        const RemoveMarks(MarkKind.tempos).apply(score),
        text: text,
        style: folding,
      ),
    );
    expect(
      SheetLayout.oneLine(score, text: text, style: folding).width,
      greaterThan(omitted.width + 1),
    );
  });

  test('the line in play order without a kind of mark is that line of the '
      'score without it, drawable for drawable', () {
    final marked = markedScore();
    final score = SetRepeatEnd(
      marked.measures[2].id,
      const RepeatEnd(),
    ).apply(marked);

    for (final kind in MarkKind.values) {
      final bare = RemoveMarks(kind).apply(score);
      expectSameSheet(
        SheetLayout.unrolled(
          score,
          Timeline(score),
          text: text,
          style: omitting(kind),
        ),
        SheetLayout.unrolled(bare, Timeline(bare), text: text),
      );
    }
  });

  test('every corpus piece laid out on one line without a kind of mark is '
      'the line of the piece without it, drawable for drawable', () {
    final pieces = [
      for (final file in Directory('tool/check/corpus').listSync(
        recursive: true,
      ))
        if (file is File && file.path.endsWith('.musicxml')) file,
    ]..sort((a, b) => a.path.compareTo(b.path));

    expect(pieces, isNotEmpty);
    for (final piece in pieces) {
      final score = scoreFromMusicXml(piece.readAsStringSync());
      for (final kind in MarkKind.values) {
        expectSameSheet(
          SheetLayout.oneLine(score, text: text, style: omitting(kind)),
          SheetLayout.oneLine(RemoveMarks(kind).apply(score), text: text),
        );
      }
    }
  });
}
