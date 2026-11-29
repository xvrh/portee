import 'package:portee/portee.dart';
import 'package:test/test.dart';

import '../model/support.dart';
import 'support/fake_measurer.dart';

const FakeMeasurer text = FakeMeasurer();

SheetLayout sheetOf(Score score, {double width = 120}) =>
    SheetLayout(score, width: width, text: text);

EventRef eventRef(Score score, int bar, int event) => EventRef(
  measure: score.measures[bar].id,
  staff: score.staves.first.id,
  id: EventId(event),
);

double lineEndY(SheetLayout sheet, Score score) => [
  for (var i = 0; i < sheet.systemCount; i++)
    ...sheet
        .systemAt(i)
        .drawables
        .whereType<LineDraw>()
        .where(
          (line) => line.owner == SpannerOwner(score.spanners.single.id),
        ),
].last.to.y;

double headMiddleY(
  SheetLayout sheet,
  Score score,
  int bar,
  int event,
  int note,
) {
  final head = [
    for (var i = 0; i < sheet.systemCount; i++)
      ...sheet
          .systemAt(i)
          .drawables
          .whereType<GlyphDraw>()
          .where(
            (glyph) =>
                glyph.ink == InkRole.notehead &&
                glyph.owner ==
                    ElementOwner(
                      NoteRef(eventRef(score, bar, event), NoteId(note)),
                    ),
          ),
  ].single.bounds;
  return (head.top + head.bottom) / 2;
}

Score bars(List<List<VoiceItem>> bars, {List<VoiceItem>? lastBarTwo}) {
  var score = blankScore(parts: const [clarinet], bars: bars.length);
  for (final (index, items) in bars.indexed) {
    if (items.isNotEmpty) {
      score = fill(score, index, items);
    }
  }
  return lastBarTwo == null
      ? score
      : fill(score, bars.length - 1, lastBarTwo, slot: VoiceSlot.two);
}

void main() {
  test('a glissando that names no end note runs into a crossing chord on '
      'the head of its lowest line', () {
    final plain = bars([
      [
        chordOf(1, 'C4'),
        chordOf(2, 'Cb4 B#3'),
        chordOf(3, 'C5', value: NoteValue.half),
      ],
    ]);
    final score = withSpanner(
      plain,
      const Glissando(),
      pointAt(plain, 0, Moment.zero),
      pointAt(plain, 0, at(1, 4)),
    );
    final sheet = sheetOf(score);

    expect(
      lineEndY(sheet, score),
      closeTo(headMiddleY(sheet, score, 0, 2, 21), 1e-9),
    );
  });
}
