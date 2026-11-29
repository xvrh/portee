import 'dart:math' as math;

import 'package:portee/portee.dart';
import 'package:portee/src/layout/signatures.dart';
import 'package:test/test.dart';

import '../support/build.dart';
import 'support/bars.dart';
import 'support/fake_measurer.dart';

const clarinet = Instrument(
  key: 'clarinet-b-flat',
  program: 71,
  transposition: Interval(-1, -2),
);

const Set<InkRole> _signInk = {
  InkRole.clef,
  InkRole.keySignature,
  InkRole.timeSignature,
};

SheetLayout lineOf(
  Score score, {
  EngravingStyle style = EngravingStyle.standard,
}) => SheetLayout.oneLine(score, text: const FakeMeasurer(), style: style);

SheetLayout sheetOf(Score score) =>
    SheetLayout(score, width: 200, text: const FakeMeasurer());

/// The glyphs of [drawables] on [staff] (every staff when null), left to
/// right by their origins, and top to bottom at one x.
List<GlyphDraw> glyphsOf(Iterable<Drawable> drawables, {StaffId? staff}) =>
    [
      for (final drawable in drawables)
        if (drawable is GlyphDraw && (staff == null || drawable.staff == staff))
          drawable,
    ]..sort(
      (a, b) => switch (a.origin.x.compareTo(b.origin.x)) {
        0 => a.origin.y.compareTo(b.origin.y),
        final order => order,
      },
    );

List<Glyph> printed(PinnedHead head, {StaffId? staff}) => [
  for (final draw in glyphsOf(head.drawables, staff: staff)) draw.glyph,
];

/// The clef, key and meter glyphs [system] draws before its first bar's
/// first note, moved so the head starts at x 0.
List<GlyphDraw> systemHeadOf(SystemLayout system) {
  final first = system.bars.first;
  return [
    for (final draw in glyphsOf(system.drawables))
      if (_signInk.contains(draw.ink) &&
          draw.bounds.left < first.time.xAt(Moment.zero))
        draw.shift(-first.left, 0),
  ];
}

/// [draws] of [system] as text to compare, y from the top line of each
/// one's staff, to a millionth of a staff space, in an order that does not
/// hang on rounding.
List<String> placesOf(SystemLayout system, Iterable<GlyphDraw> draws) => [
  for (final draw in draws)
    [
      draw.glyph.name,
      draw.staff,
      draw.ink.name,
      draw.origin.x.toStringAsFixed(6),
      (draw.origin.y - system.staffOf(draw.staff!)!.top).toStringAsFixed(6),
      draw.scale,
    ].join(' '),
]..sort();

/// The staff steps of [head]'s accidentals on [staff].
List<int> keyStepsOf(PinnedHead head, SystemLayout system, StaffId staff) => [
  for (final draw in glyphsOf(head.drawables, staff: staff))
    if (draw.ink == InkRole.keySignature)
      system.staffOf(staff)!.stepAt(draw.origin.y),
];

/// The glyphs of [ink] the line draws, left to right.
List<GlyphDraw> drawnOf(SystemLayout system, InkRole ink, {Glyph? glyph}) => [
  for (final draw in glyphsOf(system.drawables))
    if (draw.ink == ink && (glyph == null || draw.glyph == glyph)) draw,
];

/// The heads of system [index] pinned on either side of where the head
/// after a change whose sign starts at [sign] takes over, which is where
/// the wider of the two, pinned, ends at the sign.
({PinnedHead was, PinnedHead now}) aroundSign(
  SheetLayout layout,
  double sign, {
  int index = 0,
}) {
  final now = layout.pinnedHeadIn(index, sign);
  final was = layout.pinnedHeadIn(index, now.from - 0.01);
  expect(was.to, now.from);
  expect(now.from + math.max(was.width, now.width), closeTo(sign, 1e-9));
  return (was: was, now: now);
}

/// Every head pinned on system [index] of [layout], left to right.
List<PinnedHead> headsOf(SheetLayout layout, {int index = 0}) {
  final heads = [layout.pinnedHeadIn(index, 0)];
  while (heads.last.to < layout.systemAt(index).width) {
    heads.add(layout.pinnedHeadIn(index, heads.last.to));
  }
  return heads;
}

void main() {
  group('at the start of the line', () {
    test('the pinned head draws the clef, key and meter the line opens '
        'with, glyph for glyph from x 0, and is as wide as its head', () {
      final score = beatsScore(2, key: const KeySignature(3));
      final layout = lineOf(score);
      final system = layout.systemAt(0);
      final head = layout.pinnedHeadIn(0, 0);

      expect(system.bars.first.left, greaterThan(0), reason: 'a named part');
      expect(
        placesOf(system, glyphsOf(head.drawables)),
        placesOf(system, systemHeadOf(system)),
      );
      expect(printed(head), [
        Glyph.gClef,
        Glyph.accidentalSharp,
        Glyph.accidentalSharp,
        Glyph.accidentalSharp,
        Glyph.timeSig4,
        Glyph.timeSig4,
      ]);
      expect(
        head.width,
        closeTo(
          barHeads(viewOf(score), EngravingStyle.standard).system.width,
          1e-9,
        ),
      );
    });

    test('a line with no change has one stretch, the same object at every '
        'x, left of the line and past its end too', () {
      final layout = lineOf(beatsScore(3, key: const KeySignature(-2)));
      final width = layout.systemAt(0).width;
      final head = layout.pinnedHeadIn(0, 0);

      expect(head.from, 0);
      expect(head.to, width);
      for (final x in [-5.0, width / 3, width, width + 5]) {
        expect(
          identical(layout.pinnedHeadIn(0, x), head),
          isTrue,
          reason: '$x',
        );
      }
    });
  });

  group('after a key change', () {
    final score = after(beatsScore(3, key: const KeySignature(1)), [
      SetKey(from: barId(1), key: const KeySignature(-4)),
    ]);

    test('the head prints the new key alone, with no natural for the old, '
        'from where, pinned, it reaches the line\'s natural', () {
      final layout = lineOf(score);
      final system = layout.systemAt(0);
      final natural = drawnOf(
        system,
        InkRole.keySignature,
        glyph: Glyph.accidentalNatural,
      ).single;
      final (:was, :now) = aroundSign(layout, natural.bounds.left);

      expect(natural.bounds.left, greaterThan(system.bars[1].left));
      expect(printed(was), [
        Glyph.gClef,
        Glyph.accidentalSharp,
        Glyph.timeSig4,
        Glyph.timeSig4,
      ]);
      expect(printed(now), [
        Glyph.gClef,
        for (var i = 0; i < 4; i++) Glyph.accidentalFlat,
        Glyph.timeSig4,
        Glyph.timeSig4,
      ]);
      expect(
        was.to + was.width,
        lessThan(natural.bounds.left),
        reason: 'the narrower head before never covers the sign',
      );
    });

    test('a wider head before yields where, pinned, it would reach the '
        'naturals, so none of them is covered', () {
      final layout = lineOf(
        after(beatsScore(3, key: const KeySignature(7)), [
          SetKey(from: barId(1), key: KeySignature.cMajor),
        ]),
      );
      final naturals = drawnOf(
        layout.systemAt(0),
        InkRole.keySignature,
        glyph: Glyph.accidentalNatural,
      );
      final sign = naturals.map((draw) => draw.bounds.left).reduce(math.min);
      final (:was, :now) = aroundSign(layout, sign);

      expect(naturals, hasLength(7));
      expect(was.width, greaterThan(now.width));
      expect(was.to + was.width, closeTo(sign, 1e-9));
      expect(printed(now), [Glyph.gClef, Glyph.timeSig4, Glyph.timeSig4]);
    });

    test('the head\'s clef and key are those a system starting at the new '
        'key draws, at the same x from its head\'s left edge', () {
      final sheet = sheetOf(
        after(score, [SetBreak(barId(1), LayoutBreak.system)]),
      );
      final line = lineOf(score);
      final pinned = line.pinnedHeadIn(0, line.systemAt(0).width);

      expect(sheet.systemCount, 2);
      expect(
        placesOf(
          line.systemAt(0),
          glyphsOf(
            pinned.drawables,
          ).where((draw) => draw.ink != InkRole.timeSignature),
        ),
        placesOf(sheet.systemAt(1), systemHeadOf(sheet.systemAt(1))),
      );
    });
  });

  group('after a clef change', () {
    test('at a barline, the head prints the new clef full size from where, '
        'pinned, it reaches the small clef, with the key placed for it', () {
      final score = after(beatsScore(3, key: const KeySignature(1)), [
        SetClef(
          staff: staffId(0),
          at: ScorePoint(barId(1), Moment.zero),
          clef: Clef.bass,
        ),
      ]);
      final layout = lineOf(score);
      final system = layout.systemAt(0);
      final small = drawnOf(
        system,
        InkRole.clef,
        glyph: Glyph.fClefChange,
      ).single;
      final (:was, :now) = aroundSign(layout, small.bounds.left);

      expect(small.bounds.right, lessThan(system.bars[1].left));
      expect(printed(was).first, Glyph.gClef);
      expect(keyStepsOf(was, system, staffId(0)), [8]);
      expect(printed(now).first, Glyph.fClef);
      expect(
        keyStepsOf(now, system, staffId(0)),
        keySignatureSteps(const KeySignature(1), Clef.bass),
      );
    });

    test('inside a bar, the head prints the new clef from where, pinned, it '
        'reaches the small clef, and holds it into the next bar', () {
      final score = after(beatsScore(2), [
        SetClef(
          staff: staffId(0),
          at: ScorePoint(barId(0), at(1, 2)),
          clef: Clef.alto,
        ),
      ]);
      final layout = lineOf(score);
      final system = layout.systemAt(0);
      final small = drawnOf(
        system,
        InkRole.clef,
        glyph: Glyph.cClefChange,
      ).single;
      final (:was, :now) = aroundSign(layout, small.bounds.left);

      expect(printed(was).first, Glyph.gClef);
      expect(printed(now).first, Glyph.cClef);
      expect(identical(layout.pinnedHeadIn(0, system.width), now), isTrue);
    });
  });

  test('a clef that changes and changes back gives a head for each', () {
    final layout = lineOf(
      after(beatsScore(4), [
        for (final (bar, clef) in const [(1, Clef.bass), (2, Clef.treble)])
          SetClef(
            staff: staffId(0),
            at: ScorePoint(barId(bar), Moment.zero),
            clef: clef,
          ),
      ]),
    );

    expect(
      [for (final head in headsOf(layout)) printed(head).first],
      [
        Glyph.gClef,
        Glyph.fClef,
        Glyph.gClef,
      ],
    );
  });

  test('a clef, key and meter changing at one barline end in one head of '
      'all three, and no head covers the sign of a change it does not '
      'show', () {
    final layout = lineOf(
      after(beatsScore(3, key: const KeySignature(1)), [
        SetClef(
          staff: staffId(0),
          at: ScorePoint(barId(1), Moment.zero),
          clef: Clef.bass,
        ),
        SetKey(from: barId(1), key: const KeySignature(-3)),
        SetMeter(from: barId(1), meter: Meter.threeFour),
      ]),
    );
    final heads = headsOf(layout);
    final signs = <SignatureKind, double>{};
    for (final PlacedSignature(:signature, :bounds)
        in layout.systemAt(0).signatures) {
      if (signature.at.measure == barId(1)) {
        signs.update(
          signature.kind,
          (left) => math.min(left, bounds.left),
          ifAbsent: () => bounds.left,
        );
      }
    }
    bool shows(PinnedHead head, SignatureKind kind) => switch (kind) {
      SignatureKind.clef => printed(head).first == Glyph.fClef,
      SignatureKind.key => printed(head).contains(Glyph.accidentalFlat),
      SignatureKind.meter => !printed(head).contains(Glyph.timeSig4),
      SignatureKind.tempo => true,
    };

    expect(
      signs.keys,
      unorderedEquals(const [
        SignatureKind.clef,
        SignatureKind.key,
        SignatureKind.meter,
      ]),
    );
    expect(printed(heads.first), [
      Glyph.gClef,
      Glyph.accidentalSharp,
      Glyph.timeSig4,
      Glyph.timeSig4,
    ]);
    expect(printed(heads.last), [
      Glyph.fClef,
      for (var i = 0; i < 3; i++) Glyph.accidentalFlat,
    ]);
    for (final head in heads) {
      for (final MapEntry(key: kind, value: left) in signs.entries) {
        if (!shows(head, kind)) {
          expect(
            head.to + head.width,
            lessThanOrEqualTo(left + 1e-9),
            reason: '${printed(head)} over the $kind',
          );
        }
      }
    }
  });

  test('on a later system of a sheet, the head starts as that system does '
      'and changes at its signs', () {
    final sheet = sheetOf(
      after(beatsScore(4), [
        SetBreak(barId(2), LayoutBreak.system),
        SetClef(
          staff: staffId(0),
          at: ScorePoint(barId(3), Moment.zero),
          clef: Clef.bass,
        ),
      ]),
    );
    final system = sheet.systemAt(1);
    final small = drawnOf(system, InkRole.clef, glyph: Glyph.fClefChange);
    final (:was, :now) = aroundSign(
      sheet,
      small.single.bounds.left,
      index: 1,
    );

    expect(sheet.systemCount, 2);
    expect(identical(sheet.pinnedHeadIn(1, 0), was), isTrue);
    expect(
      placesOf(system, glyphsOf(was.drawables)),
      placesOf(system, systemHeadOf(system)),
    );
    expect(printed(now), [Glyph.fClef]);
  });

  test('a clef change on a hidden part changes no head', () {
    final score = beatsScore(
      2,
      clefs: const [Clef.treble, Clef.treble],
      instruments: const [piano, piano],
    );
    final hiddenStaff = score.parts.last.staves.single.id;
    final layout = lineOf(
      after(score, [
        SetPartHidden(score.parts.last.id, hidden: true),
        SetClef(
          staff: hiddenStaff,
          at: ScorePoint(barId(1), Moment.zero),
          clef: Clef.bass,
        ),
      ]),
    );

    expect(headsOf(layout), hasLength(1));
    expect(
      headsOf(layout).single.drawables.map((draw) => draw.staff).toSet(),
      {score.parts.first.staves.single.id},
    );
  });

  group('the meter', () {
    final score = after(beatsScore(3), [
      SetMeter(from: barId(1), meter: Meter.threeFour),
      SetMeter(from: barId(2), meter: Meter.fourFour),
    ]);

    test('is the one the line opens with until the first change of meter, '
        'and none after it', () {
      final layout = lineOf(score);
      final system = layout.systemAt(0);
      final change = drawnOf(
        system,
        InkRole.timeSignature,
      ).firstWhere((draw) => draw.bounds.left > system.bars[1].left);
      final (:was, :now) = aroundSign(layout, change.bounds.left);

      expect(printed(was), [Glyph.gClef, Glyph.timeSig4, Glyph.timeSig4]);
      expect(printed(now), [Glyph.gClef]);
      expect(identical(layout.pinnedHeadIn(0, system.width), now), isTrue);
    });

    test('is the one in force everywhere when every system prints it', () {
      final layout = lineOf(
        score,
        style: EngravingStyle.standard.copyWith(meterEverySystem: true),
      );
      final system = layout.systemAt(0);
      List<Glyph> meterAt(double x) => [
        for (final draw in glyphsOf(
          layout.pinnedHeadIn(0, x).drawables,
        )..sort((a, b) => a.origin.y.compareTo(b.origin.y)))
          if (draw.ink == InkRole.timeSignature) draw.glyph,
      ];

      expect(meterAt(0), [Glyph.timeSig4, Glyph.timeSig4]);
      expect(meterAt(system.bars[1].time.xAt(Moment.zero)), [
        Glyph.timeSig3,
        Glyph.timeSig4,
      ]);
      expect(meterAt(system.width), [Glyph.timeSig4, Glyph.timeSig4]);
    });
  });

  group('on several staves', () {
    final score = blankScoreOf(
      const [
        PartTemplate(
          name: '',
          instrument: piano,
          staves: 2,
          clefs: [Clef.treble, Clef.bass],
        ),
      ],
      bars: 3,
      key: const KeySignature(-2),
    );
    final [upper, lower] = [
      for (final staff in score.parts.single.staves) staff.id,
    ];

    test('each staff has its clef and key on itself, and the keys start '
        'together after the wider clef', () {
      final layout = lineOf(score);
      final system = layout.systemAt(0);
      final head = layout.pinnedHeadIn(0, 0);
      final upperKey = glyphsOf(
        head.drawables,
        staff: upper,
      ).where((draw) => draw.ink == InkRole.keySignature);
      final lowerKey = glyphsOf(
        head.drawables,
        staff: lower,
      ).where((draw) => draw.ink == InkRole.keySignature);

      expect(head.drawables.every((d) => d.staff != null), isTrue);
      expect(printed(head, staff: upper).first, Glyph.gClef);
      expect(printed(head, staff: lower).first, Glyph.fClef);
      expect(keyStepsOf(head, system, upper), [4, 7]);
      expect(
        keyStepsOf(head, system, lower),
        keySignatureSteps(const KeySignature(-2), Clef.bass),
      );
      expect(
        upperKey.first.bounds.left,
        closeTo(lowerKey.first.bounds.left, 1e-9),
      );
      expect(
        placesOf(system, glyphsOf(head.drawables)),
        placesOf(system, systemHeadOf(system)),
      );
    });

    test('clef changes inside a bar at two times on two staves give a head '
        'for each, in time order', () {
      final layout = lineOf(
        after(score, [
          SetClef(
            staff: upper,
            at: ScorePoint(score.measures[1].id, at(1, 4)),
            clef: Clef.bass,
          ),
          SetClef(
            staff: lower,
            at: ScorePoint(score.measures[1].id, at(3, 4)),
            clef: Clef.treble,
          ),
        ]),
      );

      expect(
        [
          for (final head in headsOf(layout))
            [
              printed(head, staff: upper).first,
              printed(head, staff: lower).first,
            ],
        ],
        [
          [Glyph.gClef, Glyph.fClef],
          [Glyph.fClef, Glyph.fClef],
          [Glyph.fClef, Glyph.gClef],
        ],
      );
    });

    test('a clef change on the lower staff changes its clef and key, and '
        'the upper staff keeps its own', () {
      final layout = lineOf(
        after(score, [
          SetClef(
            staff: lower,
            at: ScorePoint(score.measures[1].id, Moment.zero),
            clef: Clef.treble,
          ),
        ]),
      );
      final system = layout.systemAt(0);
      final first = layout.pinnedHeadIn(0, 0);
      final last = layout.pinnedHeadIn(0, system.width);
      double keyStart(PinnedHead head, StaffId staff) => glyphsOf(
        head.drawables,
        staff: staff,
      ).firstWhere((draw) => draw.ink == InkRole.keySignature).bounds.left;

      expect(identical(first, last), isFalse);
      expect(printed(last, staff: upper), printed(first, staff: upper));
      expect(keyStepsOf(last, system, upper), keyStepsOf(first, system, upper));
      expect(printed(last, staff: lower).first, Glyph.gClef);
      expect(keyStepsOf(last, system, lower), [4, 7]);
      expect(keyStart(last, upper), closeTo(keyStart(last, lower), 1e-9));
    });
  });

  test('on a transposing staff the head prints the key the staff writes, '
      'before and after a key change', () {
    final score = after(
      beatsScore(
        2,
        clefs: const [Clef.treble, Clef.treble],
        instruments: const [clarinet, piano],
        key: const KeySignature(-1),
      ),
      [SetKey(from: barId(1), key: KeySignature.cMajor)],
    );
    final layout = lineOf(score);
    final system = layout.systemAt(0);
    final [written, concert] = [for (final staff in system.staves) staff.staff];
    final first = layout.pinnedHeadIn(0, 0);
    final last = layout.pinnedHeadIn(0, system.width);

    List<Glyph> keyOf(PinnedHead head, StaffId staff) => [
      for (final draw in glyphsOf(head.drawables, staff: staff))
        if (draw.ink == InkRole.keySignature) draw.glyph,
    ];
    expect(keyOf(first, written), [Glyph.accidentalSharp]);
    expect(keyOf(first, concert), [Glyph.accidentalFlat]);
    expect(keyOf(last, written), [
      Glyph.accidentalSharp,
      Glyph.accidentalSharp,
    ]);
    expect(keyOf(last, concert), isEmpty);
  });
}
