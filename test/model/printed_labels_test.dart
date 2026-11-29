import 'package:portee/portee.dart';
import 'package:test/test.dart';

import '../support/build.dart';
import 'support.dart';

List<String> numbers(Score score) => [
  for (final column in score.measures) score.barNumberOf(column.id),
];

/// [score] with its bar [bar], counted from 0, made [length] long.
Score withBarLength(Score score, int bar, Length length) =>
    SetBarLength(score.measures[bar].id, length).apply(score);

const jumps = [
  (Jump(JumpTarget.start), 'D.C.'),
  (Jump(JumpTarget.start, then: JumpThen.toFine), 'D.C. al Fine'),
  (Jump(JumpTarget.start, then: JumpThen.toCoda), 'D.C. al Coda'),
  (Jump(JumpTarget.segno), 'D.S.'),
  (Jump(JumpTarget.segno, then: JumpThen.toFine), 'D.S. al Fine'),
  (Jump(JumpTarget.segno, then: JumpThen.toCoda), 'D.S. al Coda'),
  (Jump(JumpTarget.segno, then: JumpThen.toCoda, text: 'Da capo'), 'Da capo'),
];

const _numbered = '''
<score-partwise version="4.0">
  <part-list><score-part id="P1"><part-name/></score-part></part-list>
  <part id="P1">
    <measure number="7"/>
    <measure number="8" text="8bis"/>
    <measure number="X1" implicit="yes"/>
    <measure number="9"/>
  </part>
</score-partwise>
''';

void main() {
  group('Score.barNumberOf', () {
    test('counts from 1', () {
      expect(numbers(blankScore(bars: 3)), ['1', '2', '3']);
    });

    test('numbers a pickup 0 and the bars after it from 1', () {
      final score = withBarLength(blankScore(bars: 3), 0, len(1, 4));

      expect(numbers(score), ['0', '1', '2']);
    });

    test('takes only a short first bar for a pickup', () {
      final shortLater = withBarLength(blankScore(bars: 3), 1, len(1, 4));
      final longFirst = withBarLength(blankScore(bars: 3), 0, len(5, 4));

      expect(numbers(shortLater), ['1', '2', '3']);
      expect(numbers(longFirst), ['1', '2', '3']);
    });

    test('is the number the file prints, its text before its number, and an '
        'implicit bar keeps the one before it', () {
      final score = scoreFromMusicXml(_numbered);

      expect(numbers(score), ['7', '8bis', '8bis', '9']);
    });

    test('refuses a bar the score lacks', () {
      expect(
        () => blankScore().barNumberOf(const MeasureId(999)),
        throwsArgumentError,
      );
    });
  });

  group('Jump.label', () {
    test('names where the jump goes and where it then ends, or is its '
        'own text', () {
      expect(
        [for (final (jump, _) in jumps) jump.label],
        [for (final (_, label) in jumps) label],
      );
    });
  });
}
