import 'package:portee/portee.dart';
import 'package:portee/src/layout/played_line.dart';
import 'package:test/test.dart';

import '../support/build.dart';
import 'support/bars.dart';
import 'support/fake_measurer.dart';

SheetLayout unrolled(Score score) =>
    SheetLayout.unrolled(score, Timeline(score), text: const FakeMeasurer());

SheetLayout lineOf(Score score) =>
    SheetLayout.oneLine(score, text: const FakeMeasurer());

/// [bars] bars of four quarters on B4. Beat `k` of bar `b`, from 0, is event
/// `b * 10 + k + 1`. The last beat of each bar numbered in [tiedOn], from 1,
/// ties on.
Score quarters(int bars, {Set<int> tiedOn = const {}}) => scoreOf([
  for (var b = 0; b < bars; b++)
    [
      staffOf([
        for (var k = 0; k < 4; k++)
          k == 3 && tiedOn.contains(b + 1)
              ? tied(chordOf(b * 10 + k + 1, 'B4'))
              : chordOf(b * 10 + k + 1, 'B4'),
      ]),
    ],
]);

ChordEvent tied(ChordEvent chord) => chord.copyWith(
  notes: Seq([
    for (final note in chord.notes) (note as PitchedNote).copyWith(tie: true),
  ]),
);

/// [score] with each of [marks] made to the bar it is keyed by, from 1.
Score marked(
  Score score,
  Map<int, MeasureColumn Function(MeasureColumn column)> marks,
) => marks.entries.fold(
  score,
  (score, mark) => score.copyWith(
    measures: score.measures.replaceAt(
      mark.key - 1,
      mark.value(score.measures[mark.key - 1]),
    ),
  ),
);

MeasureColumn Function(MeasureColumn) repeatStart() =>
    (c) => c.copyWith(repeatStart: true);

MeasureColumn Function(MeasureColumn) repeatEnd() =>
    (c) => c.copyWith(repeatEnd: () => const RepeatEnd());

MeasureColumn Function(MeasureColumn) ending(
  List<int> endings, {
  bool repeat = false,
}) =>
    (c) => c.copyWith(
      volta: () => Volta(endings),
      repeatEnd: repeat ? () => const RepeatEnd() : null,
    );

MeasureColumn Function(MeasureColumn) navigation(
  List<NavigationMark> marks, {
  Barline barline = Barline.regular,
}) =>
    (c) => c.copyWith(navigation: Seq(marks), barline: barline);

/// A repeat from bar 1 with a first ending on bar 2 and a second on bar 3.
Score endings() => marked(quarters(4), {
  1: repeatStart(),
  2: ending([1], repeat: true),
  3: ending([2]),
});

/// D.C. al Fine from bar 4, the written end, to the Fine of bar 2.
Score alFine() => marked(quarters(4), {
  2: navigation([const Fine()], barline: Barline.doubleBar),
  4: navigation([
    const Jump(JumpTarget.start, then: JumpThen.toFine),
  ], barline: Barline.finalBar),
});

/// D.S. al Coda from bar 5 to the segno of bar 2, leaving for the coda of
/// bar 6 at the end of bar 3.
Score alCoda() => marked(quarters(6), {
  2: navigation([const Segno()]),
  3: navigation([const ToCoda()]),
  5: navigation([const Jump(JumpTarget.segno, then: JumpThen.toCoda)]),
  6: navigation([const Coda()]),
});

/// Bars 1 and 2 in G major, treble, 4/4, and bars 3 and 4 in B flat major,
/// bass, 3/4, with [marks].
Score changing(Map<int, MeasureColumn Function(MeasureColumn column)> marks) =>
    marked(
      after(quarters(4), [
        SetKey(from: barId(0), key: const KeySignature(1)),
        SetKey(from: barId(2), key: const KeySignature(-2)),
        SetMeter(from: barId(2), meter: Meter.threeFour),
        SetClef(
          staff: staffId(0),
          at: ScorePoint(barId(2), Moment.zero),
          clef: Clef.bass,
        ),
      ]),
      marks,
    );

/// [changing], played again from bar 2 after bar 4.
Score backOverTheChange() => changing({2: repeatStart(), 4: repeatEnd()});

String label(Score score, MeasureId measure, int? pass) =>
    '${score.indexOf(measure) + 1}${pass == null || pass == 1 ? '' : '#$pass'}';

/// The drawn bars as numbers from 1, with `#pass` from the second time.
List<String> drawn(SheetLayout layout) => [
  for (final bar in layout.systemAt(0).bars)
    label(layout.score, bar.measure, bar.pass),
];

/// The timeline's bars as [drawn] names them.
List<String> played(Score score) => [
  for (final bar in Timeline(score).bars) label(score, bar.measure, bar.pass),
];

/// Where each sign of [kind] stands, as [drawn] names its bar.
List<String> signsOf(SheetLayout layout, SignatureKind kind) => [
  for (final placed in layout.systemAt(0).signatures)
    if (placed.signature.kind == kind)
      label(layout.score, placed.signature.at.measure, placed.signature.pass),
];

/// The bar drawn for [pass] through bar [bar], from 1.
PlacedBar barFor(SheetLayout layout, int bar, int pass) => layout
    .systemAt(0)
    .bars
    .singleWhere((placed) => placed.drawnFor(barId(bar - 1), pass));

double middleOf(PlacedBar bar) => (bar.left + bar.right) / 2;

/// The clef and key glyphs of [head].
List<Glyph> signs(PinnedHead head) => [
  for (final drawable in head.drawables)
    if (drawable case GlyphDraw(
      :final glyph,
      ink: InkRole.clef || InkRole.keySignature,
    ))
      glyph,
];

void main() {
  group('the bars', () {
    test('are the bars the timeline plays, in its order, each once per pass: '
        'the ending each pass takes, D.C. to the Fine, D.S. to the coda', () {
      expect(drawn(unrolled(endings())), ['1', '2', '1#2', '3', '4']);
      expect(drawn(unrolled(alFine())), ['1', '2', '3', '4', '1#2', '2#2']);
      expect(drawn(unrolled(alCoda())), [
        '1',
        '2',
        '3',
        '4',
        '5',
        '2#2',
        '3#2',
        '6',
      ]);
      for (final score in [endings(), alFine(), alCoda()]) {
        expect(drawn(unrolled(score)), played(score));
      }
    });

    test('carry the number printed on the page and the pass', () {
      final bars = unrolled(endings()).systemAt(0).bars;

      expect([for (final bar in bars) bar.number], ['1', '2', '1', '3', '4']);
      expect([for (final bar in bars) bar.pass], [1, 1, 2, 1, 1]);
      expect(lineOf(endings()).systemAt(0).bars.map((bar) => bar.pass), [
        null,
        null,
        null,
        null,
      ]);
    });

    test('are laid out once for each pair of bars played around them', () {
      final score = marked(quarters(5), {4: repeatEnd()});
      final line = layOutPlayed(
        score,
        Timeline(score).bars,
        EngravingStyle.standard,
        const FakeMeasurer(),
      );

      expect(line.passes, [1, 1, 1, 1, 2, 2, 2, 2, 1]);
      expect(line.bars[5], same(line.bars[1]));
      expect(line.bars[6], same(line.bars[2]));
      expect(line.bars[4], isNot(same(line.bars[0])));
      expect(line.bars[7], isNot(same(line.bars[3])));
    });

    test('are refused a timeline of another score', () {
      expect(
        () => SheetLayout.unrolled(
          endings(),
          Timeline(quarters(6)),
          text: const FakeMeasurer(),
        ),
        throwsArgumentError,
      );
    });
  });

  group('the line', () {
    test('draws repeats as plain barlines, with no ending bracket and no '
        'navigation mark', () {
      expect(
        lineOf(endings())
            .systemAt(0)
            .drawables
            .whereType<GlyphDraw>()
            .any(
              (glyph) => glyph.glyph == Glyph.repeatDots,
            ),
        isTrue,
      );
      for (final score in [endings(), alCoda()]) {
        final page = lineOf(score).systemAt(0);
        final line = unrolled(score).systemAt(0);
        Iterable<InkRole> inks(SystemLayout system) =>
            system.drawables.map((drawable) => drawable.ink);
        bool dots(SystemLayout system) => system.drawables.any(
          (drawable) =>
              drawable is GlyphDraw && drawable.glyph == Glyph.repeatDots,
        );

        expect(
          inks(page).any(
            (ink) => ink == InkRole.volta || ink == InkRole.navigation,
          ),
          isTrue,
        );
        expect(inks(line), isNot(contains(InkRole.volta)));
        expect(inks(line), isNot(contains(InkRole.navigation)));
        expect(dots(line), isFalse);
        for (final bar in line.bars) {
          expect(bar.repeatStart, isFalse);
          expect(bar.repeatEnd, isNull);
          expect(bar.barline, Barline.regular);
        }
      }
    });

    test('ends the written last bar with a double barline where the line '
        'plays on from it, and the line with a final one at the Fine', () {
      final bars = unrolled(alFine()).systemAt(0).bars;

      expect(
        [for (final bar in bars) bar.barline],
        [
          Barline.regular,
          Barline.doubleBar,
          Barline.regular,
          Barline.doubleBar,
          Barline.regular,
          Barline.finalBar,
        ],
      );
    });

    test('restates clef, key and meter where the play order meets a change '
        'the page does not, and only there', () {
      final back = backOverTheChange();
      final within = changing({3: repeatStart(), 4: repeatEnd()});

      expect(drawn(unrolled(back)), ['1', '2', '3', '4', '2#2', '3#2', '4#2']);
      expect(drawn(unrolled(within)), ['1', '2', '3', '4', '3#2', '4#2']);
      for (final kind in [
        SignatureKind.clef,
        SignatureKind.key,
        SignatureKind.meter,
      ]) {
        expect(signsOf(unrolled(back), kind), [
          '1',
          '3',
          '2#2',
          '3#2',
        ], reason: '$kind');
        expect(signsOf(lineOf(back), kind), ['1', '3'], reason: '$kind');
        expect(signsOf(unrolled(within), kind), ['1', '3'], reason: '$kind');
      }
    });

    test('pins over its left edge the clef and key the bar returned to reads '
        'in', () {
      final line = unrolled(backOverTheChange());
      List<Glyph> pinnedAt(int bar, int pass) =>
          signs(line.pinnedHeadIn(0, middleOf(barFor(line, bar, pass))));

      expect(pinnedAt(1, 1), isNot(pinnedAt(3, 1)));
      expect(pinnedAt(2, 2), pinnedAt(1, 1));
      expect(pinnedAt(3, 2), pinnedAt(3, 1));
      expect(pinnedAt(4, 2), pinnedAt(3, 1));
    });

    test('ties a note into the bar played next, as playback holds it', () {
      final score = marked(quarters(3, tiedOn: {2}), {2: repeatEnd()});
      final line = unrolled(score);
      final system = line.systemAt(0);
      final ties = [
        for (final drawable in system.drawables)
          if (drawable.ink == InkRole.tie) drawable.bounds,
      ];
      double firstHead(int bar, int pass) => line
          .boundsOf(eventRef((bar - 1) * 10 + 1, bar: bar - 1), pass: pass)!
          .left;

      expect(drawn(line), ['1', '2', '1#2', '2#2', '3']);
      expect(ties, hasLength(2));
      expect(ties[0].left, greaterThan(barFor(line, 2, 1).left));
      expect(ties[0].right, closeTo(firstHead(1, 2), 1));
      expect(ties[1].left, greaterThan(barFor(line, 2, 2).left));
      expect(ties[1].right, closeTo(firstHead(3, 1), 1));
    });

    test('cuts a slur written across a barline it leaves at that barline', () {
      final score = after(marked(quarters(3), {2: repeatEnd()}), [
        AddSpanner(
          kind: const Slur(),
          staff: staffId(0),
          first: ScorePoint(barId(1), at(2, 4)),
          last: ScorePoint(barId(2), at(1, 4)),
        ),
      ]);
      final line = unrolled(score);
      final slurs = [
        for (final drawable in line.systemAt(0).drawables)
          if (drawable.ink == InkRole.slur) drawable.bounds,
      ];
      final back = barFor(line, 1, 2);

      expect(drawn(line), ['1', '2', '1#2', '2#2', '3']);
      expect(slurs, hasLength(2));
      expect(slurs[0].left, greaterThan(barFor(line, 2, 1).left));
      expect(slurs[0].right, lessThan(back.left));
      expect(slurs[1].left, greaterThan(barFor(line, 2, 2).left));
      expect(slurs[1].right, greaterThan(barFor(line, 3, 1).left));
    });
  });

  test('lays out without the kinds of marks the style omits', () {
    final score = after(marked(quarters(3), {2: repeatEnd()}), [
      SetLyric(eventRef(1), 1, const Lyric(verse: 1, text: 'la')),
      AddSpanner(
        kind: const Hairpin(crescendo: true),
        staff: staffId(0),
        first: ScorePoint(barId(1), at(1, 4)),
        last: ScorePoint(barId(2), at(1, 4)),
      ),
    ]);
    List<InkRole> inks(EngravingStyle style) => [
      for (final drawable in SheetLayout.unrolled(
        score,
        Timeline(score),
        text: const FakeMeasurer(),
        style: style,
      ).systemAt(0).drawables)
        if (drawable.ink == InkRole.lyric || drawable.ink == InkRole.hairpin)
          drawable.ink,
    ];

    final drawn = inks(EngravingStyle.standard);
    expect(drawn.where((ink) => ink == InkRole.lyric), hasLength(2));
    expect(drawn, contains(InkRole.hairpin));
    expect(
      inks(
        const EngravingStyle(omit: {MarkKind.lyrics, MarkKind.dynamics}),
      ),
      isEmpty,
    );
  });

  group('the track', () {
    test('has one knot per stop, x and time only growing', () {
      for (final score in [
        endings(),
        alFine(),
        alCoda(),
        backOverTheChange(),
      ]) {
        final timeline = Timeline(score);
        final knots = LineTrack(unrolled(score), timeline).knots;
        final stops = timeline.bars.fold(
          1,
          (count, bar) => count + bar.length.toDouble().round(),
        );

        expect(knots, hasLength(stops));
        for (var i = 1; i < knots.length; i++) {
          expect(knots[i].x, greaterThan(knots[i - 1].x));
          expect(knots[i].seconds, greaterThan(knots[i - 1].seconds));
        }
      }
    });

    test('moves the playhead right at every moment, where the layout draws '
        'it', () {
      final score = alCoda();
      final layout = unrolled(score);
      final timeline = Timeline(score);
      final track = LineTrack(layout, timeline);
      var last = double.negativeInfinity;

      for (var ms = 0; ms < timeline.totalSeconds * 1000; ms += 10) {
        final point = timeline.pointAt(ms / 1000)!;
        final x = track.xAt(ms / 1000);

        expect(x, layout.playheadIn(0, point));
        expect(layout.playheadAt(point)!.left, x);
        expect(x, greaterThanOrEqualTo(last));
        last = x;
      }
    });
  });

  group('a note', () {
    test('has its bounds in the bar of each pass, and none past its last', () {
      final line = unrolled(endings());
      final ref = eventRef(1);

      for (final pass in [1, 2]) {
        final bounds = line.boundsOf(ref, pass: pass)!;
        final bar = barFor(line, 1, pass);

        expect(bounds.left, greaterThan(bar.left));
        expect(bounds.right, lessThan(bar.right));
      }
      expect(line.boundsOf(ref, pass: 3), isNull);
      expect(line.boundsOf(eventRef(21, bar: 2), pass: 2), isNull);
    });

    test('draws in the bar of each pass, its passes together all it draws, '
        'and nothing past its last', () {
      final line = unrolled(endings());
      final ref = eventRef(1);
      final drawn = [
        for (final pass in [1, 2]) line.drawablesOf(ref, pass: pass).toList(),
      ];

      for (final (index, drawables) in drawn.indexed) {
        final bar = barFor(line, 1, index + 1);
        expect(drawables, isNotEmpty);
        for (final drawable in drawables) {
          expect(drawable.bounds.left, greaterThan(bar.left));
          expect(drawable.bounds.right, lessThan(bar.right));
        }
      }
      expect(
        drawn.expand((drawables) => drawables),
        unorderedEquals(line.systemAt(0).drawablesOf(ElementOwner(ref))),
      );
      expect(line.drawablesOf(ref, pass: 3), isEmpty);
      expect(line.drawablesOf(eventRef(21, bar: 2), pass: 2), isEmpty);
    });

    test('keeps a tie into the bar played next with the pass it starts on', () {
      final score = marked(quarters(3, tiedOn: {2}), {2: repeatEnd()});
      final line = unrolled(score);
      final ref = eventRef(14, bar: 1);

      for (final pass in [1, 2]) {
        final bar = barFor(line, 2, pass);
        final ties = line
            .drawablesOf(ref, pass: pass)
            .where((drawable) => drawable.ink == InkRole.tie)
            .map((drawable) => drawable.bounds);

        expect(ties, hasLength(1));
        expect(ties.single.left, greaterThan(bar.left));
        expect(ties.single.right, greaterThan(bar.right));
      }
    });

    test('draws all of itself on a page whatever the pass, moved down to its '
        'system as its bounds are', () {
      final score = endings().copyWith(meta: const ScoreMeta(title: 'Title'));
      final page = SheetLayout(score, width: 40, text: const FakeMeasurer());
      final ref = eventRef(1);
      final index = page.systemOfRef(ref)!;
      final top = page.tops[index];
      final drawn = [
        for (final drawable
            in page
                .systemAt(index)
                .drawablesOf(
                  ElementOwner(ref),
                ))
          drawable.shift(0, top),
      ];

      expect(top, greaterThan(0));
      for (final pass in [1, 2, 3]) {
        expect(page.drawablesOf(ref, pass: pass).toList(), drawn);
      }
      expect(
        lineOf(score).drawablesOf(ref, pass: 2).toList(),
        lineOf(score).systemAt(0).drawablesOf(ElementOwner(ref)).toList(),
      );
    });

    test('has as bounds the box of what it draws on the pass', () {
      final score = endings().copyWith(meta: const ScoreMeta(title: 'Title'));
      final layouts = [
        unrolled(score),
        SheetLayout(score, width: 40, text: const FakeMeasurer()),
      ];
      var drawnSome = 0;

      for (final layout in layouts) {
        for (var bar = 0; bar < score.measures.length; bar++) {
          for (var beat = 0; beat < 4; beat++) {
            final ref = eventRef(bar * 10 + beat + 1, bar: bar);
            for (final pass in [1, 2, 3]) {
              final boxes = layout
                  .drawablesOf(ref, pass: pass)
                  .map((drawable) => drawable.bounds);
              if (boxes.isNotEmpty) {
                drawnSome++;
              }
              expect(
                layout.boundsOf(ref, pass: pass),
                boxes.isEmpty ? isNull : boxes.reduce((a, b) => a.union(b)),
                reason: '$ref on pass $pass',
              );
            }
          }
        }
      }
      expect(drawnSome, 5 * 4 + 16 * 3);
    });

    test('tapped names the pass of the bar it is drawn in', () {
      final line = unrolled(endings());
      final ref = eventRef(2);

      for (final pass in [1, 2]) {
        final bounds = line.boundsOf(ref, pass: pass)!;
        final hit = line.hitTest(
          SpPoint((bounds.left + bounds.right) / 2, bounds.top + 0.5),
        )!;

        expect(hit.pass, pass);
        expect(hit.at, ScorePoint(barId(0), at(1, 4)));
        expect(hit.target, isA<ElementOwner>());
      }
      final page = lineOf(endings());
      final bounds = page.boundsOf(ref)!;
      expect(
        page.hitTest(SpPoint(bounds.left, bounds.top + 0.5))!.pass,
        isNull,
      );
    });

    test('playing lights the bar of the pass that plays it', () {
      final score = endings();
      final line = unrolled(score);
      final timeline = Timeline(score);

      for (final bar in timeline.bars) {
        final seconds = (bar.start + bar.end) / 2;
        final point = timeline.pointAt(seconds)!;
        final column = line.playingIn(
          0,
          timeline.playingAt(seconds),
          pass: point.bar.pass,
        )!;
        final drawnBar = line.systemAt(0).bars[bar.index];

        expect(column.left, greaterThan(drawnBar.left));
        expect(column.right, lessThan(drawnBar.right));
      }
    });
  });
}
