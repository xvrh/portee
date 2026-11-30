/// Chords and rests. Heads, accidentals, dots, stems, flags, ledger lines and
/// grace notes. Not exported.
///
/// A chord is planned before spacing (which glyphs, on which steps, on
/// which side of the stem, how wide) and placed after it (against which
/// slice). The plan carries its reach, so spacing keeps slices apart
/// without knowing what a chord is. The chords that the voices of a staff
/// start together are planned as one, so that they stand clear of each other.
library;

import 'dart:math' as math;

import '../model/model.dart';
import '../model/stable_sort.dart';

import 'bar_space.dart';
import 'drawable.dart';
import 'geometry.dart';
import 'glyphs.dart';
import 'ink.dart';
import 'signatures.dart';
import 'smufl_font.dart';
import 'spacing.dart';
import 'spanners.dart';
import 'style.dart';
import 'value_glyphs.dart';
import 'voices.dart';

/// The way a stem points from its heads.
enum StemSide {
  /// Up, with the stem on the heads' right.
  up,

  /// Down, with the stem on the heads' left.
  down,
}

/// Length of a stem beyond its far head, in staff spaces.
const double stemLength = 3.5;

const double _accidentalGap = 0.25;
const double _accidentalClearance = 0.1;
const double _dotGap = 0.5;
const double _dotSpacing = 0.25;

/// Clear space between the last grace and its principal, and between
/// graces.
const double _graceGap = 0.5;
const double _graceSpacing = 0.3;

/// How far a tremolo's strokes sit from the far head along the stem, and
/// how far the stem's tip, a flag or a beam stays clear of them.
const double _tremoloRise = 2;
const double _tremoloClearance = 0.5;

/// Whether a chord's value has a stem, and whether the chord draws it or
/// leaves it to its beam.
enum _Stemming { none, drawn, byBeam }

/// One notehead as planned.
final class HeadPlan {
  /// Plans one head. [accidental] defaults to none and [cautionary] to false.
  const HeadPlan({
    required this.id,
    required this.glyph,
    required this.step,
    required this.column,
    required this.alter,
    this.accidental,
    this.cautionary = false,
    required this.ink,
  });

  /// The note this head draws.
  final NoteId id;

  /// The notehead glyph.
  final Glyph glyph;

  /// Staff step, 0 at the bottom line. A pitched note takes it from
  /// `Clef.staffStepOf` of its written pitch (`StaffView.writtenPitches`,
  /// under the clef in effect at its onset). A drum note takes it from its
  /// kit sound's position.
  final int step;

  /// 0 for a head on its own side of the stem. A head a second or less from
  /// one there stands in column 1, across the stem, and one that close to a
  /// head in each of those in column 2, beyond column 1, and so on outward.
  final int column;

  /// The alteration of the written pitch, whether or not it prints.
  final Alter alter;

  /// The accidental printed before the head, or null for none.
  final Glyph? accidental;

  /// Print the accidental in parentheses.
  final bool cautionary;

  /// [InkRole.outOfRange] for a note outside its instrument's range.
  final InkRole ink;
}

/// A chord planned against its own slice line. The plan holds the chord's
/// drawables, made once. Placing wraps them against a slice, and a beam
/// reads the stem off them.
final class ChordPlan {
  ChordPlan._(
    this._ink, {
    required this.timed,
    required this.chord,
    required this.stem,
    required this.heads,
    required this.reach,
    required this.graces,
  });

  /// The chord with its onset in its voice.
  final TimedEvent timed;

  /// The chord itself, which is [timed]'s event.
  final ChordEvent chord;

  /// The side the stem points to. A beam group sets one side for all its
  /// chords, and [stemSideFor] decides the rest.
  final StemSide stem;

  /// Sorted by step, lowest first.
  final List<HeadPlan> heads;

  /// Accidentals, grace notes and the further head columns of a downstem
  /// chord to the left of the slice line. Heads, the further head columns of
  /// an upstem chord, dots and the flag to the right, with however far the
  /// chord stands beside another voice's.
  final SliceReach reach;

  /// Grace chords in order, planned at the style's grace scale.
  final List<GracePlan> graces;

  final _ChordInk _ink;

  /// Each head's box against the slice line, by note.
  Map<NoteId, Box> get headBoxes => _ink.headBoxes;

  /// The left edge of [note]'s accidental against the slice line, or null
  /// when it prints none.
  double? accidentalLeftOf(NoteId note) {
    final owner = ElementOwner(NoteRef(timed.ref, note));
    double? left;
    for (final drawable in _ink.drawables) {
      if (drawable.ink == InkRole.accidental && drawable.owner == owner) {
        left = math.min(left ?? drawable.bounds.left, drawable.bounds.left);
      }
    }
    return left;
  }

  /// The union of [headBoxes].
  Box get headsBox => _ink.headsBox;

  /// What the chord covers against the slice line: its drawables, the stem
  /// its beam draws when it is beamed, and its graces' drawables.
  late final List<Box> boxes = [
    ..._ink.boxes,
    for (final grace in graces)
      for (final box in grace._ink.boxes) box.shift(grace.x, 0),
  ];

  /// The head the stem leaves: the lowest of an upstem chord, the highest of
  /// a downstem one. It is never a head flipped across the stem.
  HeadPlan get footHead => stem == StemSide.up ? heads.first : heads.last;

  /// [footHead]'s box against the slice line.
  Box get footBox => headBoxes[footHead.id]!;
}

/// One grace chord before a principal.
final class GracePlan {
  const GracePlan._(
    this._ink, {
    required this.source,
    required this.x,
  });

  /// The grace chord from the model.
  final GraceChord source;

  /// Where the grace's own slice line sits, left of the principal's.
  final double x;

  final _ChordInk _ink;

  /// Each head's box against the grace's own slice line, before [x].
  Map<NoteId, Box> get headBoxes => _ink.headBoxes;
}

/// A planned chord with its place in the bar. Beams, ties, tuplets and
/// spanners find their ends through it.
typedef PlacedChord = ({ChordPlan plan, int slice, int staff});

/// The stem side of [chord]. A stored `ChordEvent.stem` wins. With two or
/// more voices on the staff the voice decides (`VoiceSlot.stemsUp`). With
/// one voice the mean step against the middle line decides, under the clef
/// in effect [at] the chord's onset, and a chord centred on it stems down.
/// A beam group overrides this with one side for all its chords (see
/// `beamStemSides`).
StemSide stemSideFor(
  ChordEvent chord,
  StaffView staff,
  VoiceSlot slot, {
  required Moment at,
}) {
  switch (chord.stem) {
    case StemDirection.up:
      return StemSide.up;
    case StemDirection.down:
      return StemSide.down;
    case StemDirection.auto:
      break;
  }
  if (staff.voices.length >= 2) {
    return slot.stemsUp ? StemSide.up : StemSide.down;
  }
  final clef = staff.source.clefAt(at);
  var steps = 0;
  for (final note in chord.notes) {
    steps += clef.staffStepOf(staff.writtenPitches[note.id]!);
  }
  return _sideOfSteps(steps, chord.notes.length);
}

/// The stem side of [heads] heads whose steps add up to [steps]. Up when
/// they centre below the middle line.
StemSide _sideOfSteps(int steps, int heads) =>
    steps < 4 * heads ? StemSide.up : StemSide.down;

/// One chord of those the voices of a staff start together.
typedef ChordStart = ({
  TimedEvent timed,
  ChordEvent chord,
  StemSide stem,
  bool beamed,
});

/// Plans [starts], the chords the voices of [staff] start together, in voice
/// order. A plan has head glyphs from its value and `StaffView.headOf`,
/// steps, a column for each head so that those of a second or a unison stand
/// side by side, accidentals from `StaffView.accidentals`, dots, the flag
/// from the value, and each grace chord at its place left of the principal. A
/// beamed chord's reach leaves its flag out, because the beam replaces it.
/// The staff's [lines] decide its ledger lines.
///
/// The chords stand where [voiceOffsets] puts them. Their accidentals stack
/// right to left by descending step, left of every head level with them, and
/// their dots stand right of every head level with them, in the space of the
/// head or the next one up. A downstem chord of a staff with two voices or
/// more takes the next one down. Chords of one value on one stem draw one
/// flag, and dots in one space are one dot.
List<ChordPlan> planChords(
  List<ChordStart> starts, {
  required StaffView staff,
  required int lines,
  required EngravingStyle style,
}) {
  if (starts.length == 1) {
    return [planChord(starts.first, staff: staff, lines: lines, style: style)];
  }
  final clef = staff.source.clefAt(starts.first.timed.onset);
  final shapes = [
    for (final start in starts) _shapeOf(start, staff, clef, style),
  ];
  final inks = _drawChords(
    starts,
    shapes,
    lines: lines,
    twoVoices: staff.voices.length >= 2,
    style: style,
  );
  // Every voice's graces start from one edge, so those that sound together
  // stand together.
  final edge = inks.fold<double>(
    double.infinity,
    (edge, ink) => math.min(edge, ink.left),
  );
  return [
    for (final (i, start) in starts.indexed)
      _planOf(
        start,
        shapes[i],
        inks[i],
        staff: staff,
        clef: clef,
        lines: lines,
        before: edge,
        style: style,
      ),
  ];
}

/// Plans [start], a chord that no other voice of [staff] starts with it, as
/// [planChords] plans a slice of one chord.
ChordPlan planChord(
  ChordStart start, {
  required StaffView staff,
  required int lines,
  required EngravingStyle style,
}) {
  final clef = staff.source.clefAt(start.timed.onset);
  final shape = _shapeOf(start, staff, clef, style);
  final ink = _inkAlone(
    _draftOf(start, shape, lines: lines, style: style),
    twoVoices: staff.voices.length >= 2,
    style: style,
  );
  return _planOf(
    start,
    shape,
    ink,
    staff: staff,
    clef: clef,
    lines: lines,
    before: ink.left,
    style: style,
  );
}

/// The heads of [start] in their columns, at full size.
ChordShape _shapeOf(
  ChordStart start,
  StaffView staff,
  Clef clef,
  EngravingStyle style,
) {
  final (timed: _, :chord, :stem, :beamed) = start;
  return ChordShape.of(
    _planHeads(chord.notes, chord.value.base, stem, staff, clef, style),
    stem: stem,
    value: chord.value,
    beamed: beamed,
    scale: 1,
    style: style,
  );
}

/// The draft of [start] with its heads where [shape] stands them.
_Draft _draftOf(
  ChordStart start,
  ChordShape shape, {
  required int lines,
  required EngravingStyle style,
}) {
  final (:timed, :chord, :stem, :beamed) = start;
  return _Draft(
    shape,
    lines: lines,
    flag: _flagOf(chord.value.base, stem),
    tremolo: chord.tremolo,
    stemming: _stemmingOf(chord.value.base, beamed: beamed),
    slashed: false,
    owner: ElementOwner(timed.ref),
    headOwner: (head) => ElementOwner(NoteRef(timed.ref, head.id)),
    style: style,
  );
}

/// The plan of [start], drawn as [ink], with its graces left of [before].
ChordPlan _planOf(
  ChordStart start,
  ChordShape shape,
  _ChordInk ink, {
  required StaffView staff,
  required Clef clef,
  required int lines,
  required double before,
  required EngravingStyle style,
}) {
  final graces = _planGraces(
    start,
    staff: staff,
    clef: clef,
    lines: lines,
    before: before,
    style: style,
  );
  final left = graces.isEmpty
      ? before
      : graces.first.x + graces.first._ink.left;
  return ChordPlan._(
    ink,
    timed: start.timed,
    chord: start.chord,
    stem: start.stem,
    heads: shape.heads,
    reach: (
      left: math.max(0, -math.min(ink.left, left)),
      right: math.max(0, ink.right),
    ),
    graces: graces,
  );
}

/// The drawables of [starts], whose heads [shapes] holds, each moved beside
/// the others and given its stem, accidentals and dots.
List<_ChordInk> _drawChords(
  List<ChordStart> starts,
  List<ChordShape> shapes, {
  required int lines,
  required bool twoVoices,
  required EngravingStyle style,
}) {
  final offsets = voiceOffsets(
    [
      for (final (i, shape) in shapes.indexed)
        _withStem(shape, starts[i], style),
    ],
    accidentals: (i) => _ownAccidentals(shapes[i], lines: lines, style: style),
  );
  final drafts = [
    for (final (i, start) in starts.indexed)
      _draftOf(
        start,
        shapes[i].shift(offsets[i].x),
        lines: lines,
        style: style,
      ),
  ];
  _shareFlags(drafts);
  _placeAccidentals(drafts, offsets: offsets, font: style.font);
  _placeDots(drafts, twoVoices: twoVoices, font: style.font);
  return [for (final draft in drafts) _ChordInk.of(draft, style)];
}

/// The drawables of [draft], a chord that no other starts with it: its
/// accidentals left of its own heads and ledger lines, and its dots right of
/// its heads.
_ChordInk _inkAlone(
  _Draft draft, {
  required bool twoVoices,
  required EngravingStyle style,
}) {
  final shape = draft.shape;
  if (shape.heads.any(_hasAccidental)) {
    final signs = <_Sign>[];
    _addSigns(signs, shape, 0);
    _stackAccidentals([draft], signs, left: draft.headsLeft, font: style.font);
  }
  if (shape.value.dots > 0) {
    _placeDots([draft], twoVoices: twoVoices, font: style.font);
  }
  return _ChordInk.of(draft, style);
}

bool _hasAccidental(HeadPlan head) => head.accidental != null;

/// [shape] with the stem and the flag [start] draws where it stands alone.
ChordShape _withStem(ChordShape shape, ChordStart start, EngravingStyle style) {
  final (timed: _, :chord, :stem, :beamed) = start;
  final stemming = _stemmingOf(chord.value.base, beamed: beamed);
  final drawn = _stemFor(
    shape,
    flag: stemming == _Stemming.drawn ? _flagOf(chord.value.base, stem) : null,
    tremolo: chord.tremolo,
    stemming: stemming,
    owner: null,
    style: style,
  );
  return shape.withStem(
    run: _runOf(shape, stemming, drawn.tip),
    flag: drawn.flag?.bounds,
  );
}

/// Gives chords of one value whose stems point one way and meet on one line
/// one flag, at the furthest tip: the others leave theirs out.
void _shareFlags(List<_Draft> drafts) {
  if (drafts.length < 2) {
    return;
  }
  for (final draft in drafts) {
    final tip = draft.stem.tip;
    final up = draft.shape.stem == StemSide.up;
    final beyond = drafts.any(
      (other) =>
          other != draft &&
          other.stem.flag != null &&
          _joins(draft, other) &&
          (up ? other.stem.tip <= tip : other.stem.tip >= tip),
    );
    if (beyond) {
      draft.stem = _Stem(
        far: draft.stem.far,
        tip: tip,
        keep: draft.stem.keep,
        flag: null,
        strokes: draft.stem.strokes,
      );
    }
  }
}

/// Whether the drawn stems of [a] and [b] run on one line, for one value, and
/// meet.
bool _joins(_Draft a, _Draft b) {
  final (one, two) = (a._stemRun, b._stemRun);
  return a.stemming == _Stemming.drawn &&
      b.stemming == _Stemming.drawn &&
      a.shape.stem == b.shape.stem &&
      a.shape.value == b.shape.value &&
      one != null &&
      two != null &&
      (one.left - two.left).abs() < 1e-9 &&
      one.top <= two.bottom &&
      two.top <= one.bottom;
}

/// The grace chords of [start] at their places left of [before].
List<GracePlan> _planGraces(
  ChordStart start, {
  required StaffView staff,
  required Clef clef,
  required int lines,
  required double before,
  required EngravingStyle style,
}) {
  final (:timed, :chord, stem: _, beamed: _) = start;
  if (chord.graces.isEmpty) {
    return const [];
  }
  var left = before;
  final graces = <GracePlan>[];
  for (final grace in chord.graces.toList().reversed) {
    final draft = _Draft(
      ChordShape.of(
        _planHeads(
          grace.notes,
          grace.value.base,
          StemSide.up,
          staff,
          clef,
          style,
        ),
        stem: StemSide.up,
        value: grace.value,
        beamed: false,
        scale: style.graceScale,
        style: style,
      ),
      lines: lines,
      flag: _flagOf(grace.value.base, StemSide.up),
      tremolo: 0,
      stemming: _stemmingOf(grace.value.base),
      slashed: grace.kind == GraceKind.acciaccatura,
      owner: ElementOwner(timed.ref),
      headOwner: (head) => ElementOwner(NoteRef(timed.ref, head.id)),
      style: style,
    );
    final ink = _inkAlone(draft, twoVoices: false, style: style);
    final gap = graces.isEmpty ? _graceGap : _graceSpacing;
    final x = left - gap - ink.right;
    graces.insert(0, GracePlan._(ink, source: grace, x: x));
    left = x + ink.left;
  }
  return graces;
}

/// The chord's items against [slice]. They are heads, accidentals, dots, ledger
/// lines (for steps below 0 or above 8, extended by `legerLineExtension`, each
/// spanning the heads on it or beyond it) and tremolo strokes. A one-line staff
/// has no ledger lines, since engravers write its heads above, on or below the
/// line. A chord planned unbeamed also has its stem, from the outer head's
/// `stemUpSE` or `stemDownNW` anchor to a tip [stemLength] beyond the far head
/// and never short of the middle line, and its flag at the tip. Dots that a
/// flag would reach move past the flag. A chord planned beamed has neither stem
/// nor flag. Its stem depends on the stretch, so `placeBeam` draws it at system
/// time.
///
/// A head and its accidental are owned by the note's `NoteRef`. Everything
/// else is owned by the event's `EventRef`.
List<BarItem> placeChord(
  ChordPlan plan, {
  required int slice,
  required int staff,
}) => [
  for (final drawable in plan._ink.drawables) BarItem(slice, staff, drawable),
];

/// The grace chords of [plan], left of the principal at the style's grace
/// scale, each with its stem up and its flag, and a slash through the stem
/// of each acciaccatura, where the font's eighth flag puts it.
///
/// A tied grace note joins the head its tie lands on, by [ties]
/// (`StaffView.ties`), when that is a later grace or the principal. With no
/// head to land on the tie is a short let-ring tie. Either curve lies inside
/// the principal's slice, so it is a bar item and never crosses a barline. A
/// tie that lands elsewhere is drawn with the other ties (`barTieEnds`).
/// A slurred grace joins the principal below their lowest heads.
///
/// A grace chord has no reference of its own, so its notes are named
/// through the principal: a `NoteRef` of the principal's event and the
/// grace note's id for heads, accidentals and ties, the principal's
/// `EventRef` for the rest.
List<BarItem> graceItems(
  ChordPlan plan, {
  required int slice,
  required int staff,
  required EngravingStyle style,
  List<TieView> ties = const [],
}) {
  final owner = ElementOwner(plan.timed.ref);
  final items = <BarItem>[];
  Box? headOf(NoteId id) =>
      plan.graces
          .where((grace) => grace.headBoxes.containsKey(id))
          .map((grace) => grace.headBoxes[id]!.shift(grace.x, 0))
          .firstOrNull ??
      plan.headBoxes[id];
  for (final grace in plan.graces) {
    for (final drawable in grace._ink.drawables) {
      items.add(BarItem(slice, staff, drawable.shift(grace.x, 0)));
    }
    for (final TieView(:from, :to) in ties) {
      if (!grace.headBoxes.containsKey(from) ||
          (to != null && to.event != plan.timed.ref)) {
        continue;
      }
      items.add(
        BarItem(
          slice,
          staff,
          graceTie(
            headOf(from)!,
            to == null ? null : headOf(to.note),
            owner: ElementOwner(NoteRef(plan.timed.ref, from)),
            style: style,
          ),
        ),
      );
    }
  }
  final slurred = plan.graces.where((grace) => grace.source.slurred);
  if (slurred.firstOrNull case final grace?) {
    Box lowest(Iterable<Box> boxes) =>
        boxes.reduce((a, b) => a.bottom >= b.bottom ? a : b);
    items.add(
      BarItem(
        slice,
        staff,
        graceSlur(
          lowest(grace.headBoxes.values).shift(grace.x, 0),
          lowest(plan.headBoxes.values),
          owner: owner,
          style: style,
        ),
      ),
    );
  }
  return items;
}

/// Where a chord's stem leaves its heads, the y of the head it reaches past,
/// and the y a beam's inner edge must stay beyond (`keep`), which is the far
/// head's y, or the far edge of the tremolo strokes plus their clearance.
/// All against the chord's slice line.
({double x, double start, double far, double keep}) stemOf(ChordPlan plan) => (
  x: plan._ink.stemX,
  start: plan._ink.stemStart,
  far: plan._ink.farY,
  keep: plan._ink.keep,
);

/// How far a rest's glyph and dots reach from its slice line. A
/// `MeasureRest` is centred in its bar, and reaches its glyph's width so
/// that a bar pressed to its rods still holds it.
SliceReach restReach(Event rest, EngravingStyle style) => switch (rest) {
  RestEvent(hidden: true) => noReach,
  MeasureRest() => (left: 0, right: style.font[Glyph.restWhole].box.width),
  RestEvent(:final value) => (
    left: 0,
    right: _dotsRight(
      style.font[restGlyph(value.base)].box.right,
      value.dots,
      style.font[Glyph.augmentationDot].box.width,
    ),
  ),
  ChordEvent() => throw ArgumentError.value(rest, 'rest', 'is a chord'),
};

/// The clear space a rest that moves for another voice keeps above and below
/// itself.
const double _restClearance = 0.2;

/// The items of [rests], which the voices of one staff start together, by
/// event.
///
/// A rest's glyph is that of its value, with its dots. It stands where the
/// file puts it (`position`, read under [clef]), and otherwise on the middle
/// line, moved up a space for an upstem voice and down one for a downstem
/// voice when the staff has [voiceCount] of two or more. There it moves on
/// the same way, a space at a time, until it is clear of [beside], the boxes
/// of what other voices draw against its slice line, and of the other rests.
/// A whole or half rest that leaves the staff has a ledger line.
///
/// A hidden rest draws nothing. A `MeasureRest` is a whole rest centred
/// between its slice and the bar's end (`BarItem.centred`), hung from step
/// 6, or from the line of a one-line staff ([lines]). It has no x of its own,
/// so [beside] holds it off by height alone.
Map<EventId, List<BarItem>> placeRests(
  List<TimedEvent> rests, {
  required int slice,
  required int staff,
  required int voiceCount,
  required int lines,
  required Clef clef,
  required List<Box> beside,
  required EngravingStyle style,
}) {
  final placed = [
    for (final timed in rests)
      ?_Rest.of(
        timed,
        voiceCount: voiceCount,
        lines: lines,
        clef: clef,
        font: style.font,
      ),
  ];
  _clearRests(placed, beside);
  return {
    for (final timed in rests) timed.event.id: const [],
    for (final rest in placed)
      rest.timed.event.id: rest.items(slice: slice, staff: staff),
  };
}

/// The items of [rest], which no other voice of its staff starts with it, as
/// [placeRests] places it with nothing beside it.
List<BarItem> placeRest(
  TimedEvent rest, {
  required int slice,
  required int staff,
  required int voiceCount,
  required int lines,
  required Clef clef,
  required EngravingStyle style,
}) =>
    _Rest.of(
      rest,
      voiceCount: voiceCount,
      lines: lines,
      clef: clef,
      font: style.font,
    )?.items(slice: slice, staff: staff) ??
    const [];

/// Moves the rests that may move until each is clear of [beside] and of the
/// others. Two that meet move apart, each its own way.
void _clearRests(List<_Rest> rests, List<Box> beside) {
  var moved = true;
  while (moved) {
    moved = false;
    for (final rest in rests) {
      while (!rest.fixed && beside.any(rest.meets)) {
        rest.y += rest.away;
      }
    }
    for (final (i, a) in rests.indexed) {
      for (final b in rests.skip(i + 1)) {
        if (!a.meets(b.box)) {
          continue;
        }
        // One the file places stays, and of two that move one way the later
        // goes on.
        for (final rest in a.away != b.away ? [a, b] : [b.fixed ? a : b]) {
          if (!rest.fixed) {
            rest.y += rest.away;
            moved = true;
          }
        }
      }
    }
  }
}

/// A rest being placed.
final class _Rest {
  _Rest._(
    this.timed, {
    required this.glyph,
    required this.dots,
    required this.y,
    required this.fixed,
    required this.away,
    required this.lines,
    required this.font,
  });

  /// The rest of [timed], or null for a hidden one.
  static _Rest? of(
    TimedEvent timed, {
    required int voiceCount,
    required int lines,
    required Clef clef,
    required SmuflFont font,
  }) {
    final up = timed.voice.stemsUp;
    final (base, dots, position) = switch (timed.event) {
      RestEvent(hidden: true) => (null, 0, null),
      RestEvent(:final value, :final position) => (
        value.base,
        value.dots,
        position,
      ),
      MeasureRest(:final position) => (DurationBase.whole, 0, position),
      ChordEvent() => throw ArgumentError.value(
        timed.event,
        'timed',
        'is a chord',
      ),
    };
    if (base == null) {
      return null;
    }
    final shift = voiceCount < 2 ? 0.0 : (up ? -1.0 : 1.0);
    return _Rest._(
      timed,
      glyph: restGlyph(base),
      dots: dots,
      y: position == null
          ? _restLine(base, lines) + shift
          : yOfStep(clef.staffStepOf(position)),
      fixed: position != null,
      away: up ? -1 : 1,
      lines: lines,
      font: font,
    );
  }

  final TimedEvent timed;
  final Glyph glyph;
  final int dots;
  final int lines;
  final SmuflFont font;

  /// The y of the glyph's origin.
  double y;

  /// The file says where it stands.
  final bool fixed;

  /// The step it moves by, up the staff for an upstem voice.
  final double away;

  bool get _measure => timed.event is MeasureRest;

  /// What the rest covers against its slice line: its glyph, its dots and
  /// its ledger line. A whole-bar rest has no slice line, so it covers every
  /// x.
  Box get box {
    final ink = font[glyph].box.shift(0, y);
    final drawn = Box(
      ink.left,
      ink.top,
      _dotsRight(ink.right, dots, font[Glyph.augmentationDot].box.width),
      ink.bottom,
    );
    final own = switch (_ledger(0)) {
      final ledger? => drawn.union(ledger.bounds),
      null => drawn,
    };
    return _measure
        ? Box(double.negativeInfinity, own.top, double.infinity, own.bottom)
        : own;
  }

  /// The ledger line of a whole or half rest off the staff, against [x], the
  /// glyph's, or null. Such a rest is a block on a line, which it needs to be
  /// read.
  LineDraw? _ledger(double x) {
    if (lines < 2 ||
        (glyph != Glyph.restWhole && glyph != Glyph.restHalf) ||
        (y >= 0 && y <= staffHeight) ||
        y != y.roundToDouble()) {
      return null;
    }
    final ink = font[glyph].box;
    final defaults = font.defaults;
    return LineDraw(
      SpPoint(x + ink.left - defaults.legerLineExtension, y),
      SpPoint(x + ink.right + defaults.legerLineExtension, y),
      thickness: defaults.legerLineThickness,
      ink: InkRole.ledgerLine,
      owner: ElementOwner(timed.ref),
    );
  }

  /// Whether [other] is under the rest or within its clearance above or
  /// below.
  bool meets(Box other) {
    final own = box;
    return own.left < other.right &&
        other.left < own.right &&
        own.top - _restClearance < other.bottom &&
        other.top < own.bottom + _restClearance;
  }

  List<BarItem> items({required int slice, required int staff}) {
    final owner = ElementOwner(timed.ref);
    final ink = font[glyph].box;
    final x = _measure ? -ink.width / 2 - ink.left : 0.0;
    final ledger = _ledger(x);
    final span = ledger == null
        ? null
        : (start: ledger.from.x, end: ledger.to.x);
    final dot = font[Glyph.augmentationDot].box;
    BarItem item(Drawable drawable) =>
        BarItem(slice, staff, drawable, centred: _measure, mark: span);
    return [
      item(
        glyphAt(font, glyph, SpPoint(x, y), ink: InkRole.rest, owner: owner),
      ),
      for (var i = 0; i < dots; i++)
        item(_dot(dot, ink.right, i, _restDotY(glyph, y, lines), 1, owner)),
      if (ledger != null) item(ledger),
    ];
  }
}

/// The y of the dots of a rest whose origin is at [y]. A rest on a space has
/// them in that space. A rest on a line has them where they are in the space
/// above the middle line from where it stands by itself, moved as far as it
/// moved.
double _restDotY(Glyph glyph, double y, int lines) => y != y.roundToDouble()
    ? y
    : y +
          yOfStep(5) -
          _restLine(
            glyph == Glyph.restWhole
                ? DurationBase.whole
                : DurationBase.quarter,
            lines,
          );

/// How far the sign of a bar under [sign] reaches from slice [slice] of
/// [end], the bar's end slice, in place of its whole-bar rest. A one-bar
/// sign is centred in its bar and reaches its width. A two-bar sign is
/// centred on the barline between its bars, so it reaches half its width
/// back from the first bar's end and half on from the second bar's start.
SliceReach measureRepeatReach(
  MeasureRepeat sign,
  int slice,
  int end,
  EngravingStyle style,
) {
  final half = style.font[Glyph.repeat2Bars].box.width / 2;
  return switch (sign) {
    MeasureRepeat.oneBar => (
      left: 0,
      right: style.font[Glyph.repeat1Bar].box.width,
    ),
    MeasureRepeat.twoBarsFirst when slice == end => (left: half, right: 0),
    MeasureRepeat.twoBarsSecond when slice == 0 => (left: 0, right: half),
    _ => noReach,
  };
}

/// The sign of a bar under [sign], drawn for its whole-bar rest [timed] in
/// place of the rest, on the middle line. A one-bar sign is centred in its
/// bar. A two-bar sign is drawn once, from the first bar, centred on its
/// end slice [end], which is the barline into the second bar, with a 2 in
/// `timeSig` digits over it, as high as a rest run's count. The second bar
/// draws nothing.
List<BarItem> placeMeasureRepeat({
  required MeasureRepeat sign,
  required TimedEvent timed,
  required int slice,
  required int end,
  required int staff,
  required EngravingStyle style,
}) {
  final (glyph, at, centred) = switch (sign) {
    MeasureRepeat.oneBar => (Glyph.repeat1Bar, slice, true),
    MeasureRepeat.twoBarsFirst => (Glyph.repeat2Bars, end, false),
    MeasureRepeat.twoBarsSecond => (null, slice, false),
  };
  if (glyph == null) {
    return const [];
  }
  final font = style.font;
  final owner = ElementOwner(timed.ref);
  final box = font[glyph].box;
  final items = [
    BarItem(
      at,
      staff,
      glyphAt(
        font,
        glyph,
        SpPoint(-box.width / 2 - box.left, yOfStep(4)),
        ink: InkRole.rest,
        owner: owner,
      ),
      centred: centred,
    ),
  ];
  if (sign.bars > 1) {
    final digits = [...digitGlyphs(sign.bars)];
    var x = -digits.fold<double>(0, (w, d) => w + font[d].advance) / 2;
    for (final digit in digits) {
      items.add(
        BarItem(
          at,
          staff,
          glyphAt(
            font,
            digit,
            SpPoint(x, _countY),
            ink: InkRole.rest,
            owner: owner,
          ),
        ),
      );
      x += font[digit].advance;
    }
  }
  return items;
}

/// The y a rest's origin sits on. A whole rest hangs from the line above
/// the middle, which a one-line staff does not have.
double _restLine(DurationBase base, int lines) =>
    yOfStep(base == DurationBase.whole && lines != 1 ? 6 : 4);

/// y of the origin of a rest run's count from the top line of its staff.
/// The digits reach one space each way from it, so they stand one space
/// clear of the staff.
const double _countY = -2;

/// A run of [count] rest-only bars as one multi-measure rest on every
/// staff. It is an H-bar on the middle line from [left] to [right], less a
/// bar pad at each end to stand clear of the head before it and the barline
/// after it, with the count centred above it in `timeSig` digits.
///
/// The H-bar is the font's two end pieces joined by a line as thick as its
/// middle piece, so it is as long as the system makes it.
List<Drawable> placeRestRun(
  int count, {
  required double left,
  required double right,
  required List<double> tops,
  required List<StaffId> staves,
  required EngravingStyle style,
}) {
  final font = style.font;
  final from = left + style.spacing.barPad;
  final to = right - style.spacing.barPad;
  final leftBox = font[Glyph.restHBarLeft].box;
  final rightBox = font[Glyph.restHBarRight].box;
  final middle = font[Glyph.restHBarMiddle].box;
  final digits = [...digitGlyphs(count)];
  final digitsWidth = digits.fold<double>(
    0,
    (width, glyph) => width + font[glyph].advance,
  );
  final drawables = <Drawable>[];
  for (final (index, top) in tops.indexed) {
    final staff = staves[index];
    final line = top + yOfStep(4);
    final leftEnd = SpPoint(from - leftBox.left, line);
    final rightEnd = SpPoint(to - rightBox.right, line);
    drawables
      ..add(
        glyphAt(
          font,
          Glyph.restHBarLeft,
          leftEnd,
          ink: InkRole.rest,
        ).onStaff(staff),
      )
      ..add(
        LineDraw(
          SpPoint(
            from + leftBox.width,
            line + (middle.top + middle.bottom) / 2,
          ),
          SpPoint(to - rightBox.width, line + (middle.top + middle.bottom) / 2),
          thickness: middle.height,
          ink: InkRole.rest,
          staff: staff,
        ),
      )
      ..add(
        glyphAt(
          font,
          Glyph.restHBarRight,
          rightEnd,
          ink: InkRole.rest,
        ).onStaff(staff),
      );
    var x = (from + to - digitsWidth) / 2;
    for (final glyph in digits) {
      final origin = SpPoint(x, top + _countY);
      drawables.add(
        glyphAt(font, glyph, origin, ink: InkRole.rest).onStaff(staff),
      );
      x += font[glyph].advance;
    }
  }
  return drawables;
}

/// How far the count of a rest run reaches above the top line of its staff.
double restRunRise(EngravingStyle style) =>
    timeSigDigits.fold<double>(
      0,
      (rise, glyph) => math.max(rise, -style.font[glyph].box.top),
    ) -
    _countY;

typedef _HeadGlyphs = ({Glyph breve, Glyph whole, Glyph half, Glyph black});

const Map<NoteHead, _HeadGlyphs> _headGlyphs = {
  NoteHead.normal: (
    breve: Glyph.noteheadDoubleWhole,
    whole: Glyph.noteheadWhole,
    half: Glyph.noteheadHalf,
    black: Glyph.noteheadBlack,
  ),
  NoteHead.cross: (
    breve: Glyph.noteheadXDoubleWhole,
    whole: Glyph.noteheadXWhole,
    half: Glyph.noteheadXHalf,
    black: Glyph.noteheadXBlack,
  ),
  NoteHead.diamond: (
    breve: Glyph.noteheadDiamondDoubleWhole,
    whole: Glyph.noteheadDiamondWhole,
    half: Glyph.noteheadDiamondHalf,
    black: Glyph.noteheadDiamondBlack,
  ),
  NoteHead.slash: (
    breve: Glyph.noteheadSlashWhiteDoubleWhole,
    whole: Glyph.noteheadSlashWhiteWhole,
    half: Glyph.noteheadSlashWhiteHalf,
    black: Glyph.noteheadSlashHorizontalEnds,
  ),
  NoteHead.triangle: (
    breve: Glyph.noteheadTriangleUpDoubleWhole,
    whole: Glyph.noteheadTriangleUpWhole,
    half: Glyph.noteheadTriangleUpHalf,
    black: Glyph.noteheadTriangleUpBlack,
  ),
  NoteHead.circleCross: (
    breve: Glyph.noteheadCircleXDoubleWhole,
    whole: Glyph.noteheadCircleXWhole,
    half: Glyph.noteheadCircleXHalf,
    black: Glyph.noteheadCircleX,
  ),
};

/// The head glyph for a value and a head shape. A breve takes the
/// `DoubleWhole` glyph of the shape, a whole and a half their own, and a
/// quarter or shorter the black one.
Glyph noteheadGlyph(DurationBase base, NoteHead head) {
  final glyphs = _headGlyphs[head]!;
  return switch (base) {
    DurationBase.breve => glyphs.breve,
    DurationBase.whole => glyphs.whole,
    DurationBase.half => glyphs.half,
    _ => glyphs.black,
  };
}

const List<({Glyph up, Glyph down})> _flags = [
  (up: Glyph.flag8thUp, down: Glyph.flag8thDown),
  (up: Glyph.flag16thUp, down: Glyph.flag16thDown),
  (up: Glyph.flag32ndUp, down: Glyph.flag32ndDown),
  (up: Glyph.flag64thUp, down: Glyph.flag64thDown),
  (up: Glyph.flag128thUp, down: Glyph.flag128thDown),
];

Glyph? _flagOf(DurationBase base, StemSide side) {
  final beams = base.beams;
  if (beams == 0) {
    return null;
  }
  final flag = _flags[beams - 1];
  return side == StemSide.up ? flag.up : flag.down;
}

const List<Glyph> _tremolos = [
  Glyph.tremolo1,
  Glyph.tremolo2,
  Glyph.tremolo3,
  Glyph.tremolo4,
];

/// The heads of one chord or grace chord, lowest first, each in its column.
/// The walk starts at the head the stem leaves, and a head takes the first
/// column that holds no earlier head a second or less away.
List<HeadPlan> _planHeads(
  Iterable<Note> notes,
  DurationBase base,
  StemSide stem,
  StaffView staff,
  Clef clef,
  EngravingStyle style,
) {
  final instrument = staff.part.instrument;
  final stepped = [
    for (final note in notes)
      if (staff.writtenPitches[note.id]! case final written)
        (note: note, step: clef.staffStepOf(written), alter: written.alter),
  ]..sort((a, b) => a.step.compareTo(b.step));
  final column = List.filled(stepped.length, 0);
  final up = stem == StemSide.up;
  final last = <int>[];
  for (var n = 0; n < stepped.length; n++) {
    final i = up ? n : stepped.length - 1 - n;
    final step = stepped[i].step;
    var free = last.indexWhere((taken) => (step - taken).abs() > 1);
    if (free < 0) {
      free = last.length;
      last.add(step);
    } else {
      last[free] = step;
    }
    column[i] = free;
  }
  return [
    for (final (i, head) in stepped.indexed)
      () {
        final mark = staff.accidentals[head.note.id];
        return HeadPlan(
          id: head.note.id,
          glyph: noteheadGlyph(base, staff.headOf(head.note)),
          step: head.step,
          column: column[i],
          alter: head.alter,
          accidental: mark == null
              ? null
              : accidentalGlyph(mark.alter, style.quarterTones),
          cautionary: mark?.cautionary ?? false,
          ink: _inkOf(head.note, instrument),
        );
      }(),
  ];
}

InkRole _inkOf(Note note, Instrument instrument) {
  if (note is! PitchedNote) {
    return InkRole.notehead;
  }
  final low = instrument.lowest;
  final high = instrument.highest;
  final outside =
      (low != null && note.pitch.compareTo(low) < 0) ||
      (high != null && note.pitch.compareTo(high) > 0);
  return outside ? InkRole.outOfRange : InkRole.notehead;
}

_Stemming _stemmingOf(DurationBase base, {bool beamed = false}) => beamed
    ? _Stemming.byBeam
    : base == DurationBase.whole || base == DurationBase.breve
    ? _Stemming.none
    : _Stemming.drawn;

/// Where a flag meets the stem: its `stemUpNW` or `stemDownSW` anchor, or
/// the matching corner of its box when the font has none.
SpPoint _flagStemAnchor(GlyphMetrics metrics, bool up) =>
    metrics.anchors[up ? GlyphAnchor.stemUpNW : GlyphAnchor.stemDownSW] ??
    SpPoint(metrics.box.left, up ? metrics.box.top : metrics.box.bottom);

/// How far a flag hung from the stem's tip reaches back toward the heads.
double _flagReach(SmuflFont font, Glyph flag, bool up, double scale) {
  final metrics = font[flag];
  final anchor = _scaledPoint(_flagStemAnchor(metrics, up), scale);
  final box = metrics.box.scaled(scale);
  return up ? box.bottom - anchor.y : anchor.y - box.top;
}

/// Accidentals that share one column left of a chord, because none of
/// them overlaps another vertically.
final class _AccidentalColumn {
  final entries = <({_Sign sign, double y, double top, double bottom})>[];
  double width = 0;

  bool fits(double top, double bottom) => entries.every(
    (entry) =>
        bottom + _accidentalClearance <= entry.top ||
        top - _accidentalClearance >= entry.bottom,
  );
}

/// A chord's heads in their columns about a slice line, and the stem side
/// that set them there. A chord that another voice starts with is moved
/// sideways before it is drawn.
final class ChordShape {
  ChordShape._({
    required this.heads,
    required this.origins,
    required this.boxes,
    required this.stem,
    required this.stemLeft,
    required this.stemThickness,
    required this.stemStart,
    required this.value,
    required this.beamed,
    required this.scale,
    this.stemRun,
    this.flag,
  });

  /// Stands [heads] in their columns against a slice line at x 0, with the
  /// stem on the side [stem] at [scale].
  factory ChordShape.of(
    List<HeadPlan> heads, {
    required StemSide stem,
    required NoteValue value,
    required bool beamed,
    required double scale,
    required EngravingStyle style,
  }) {
    final font = style.font;
    final up = stem == StemSide.up;
    final thickness = font.defaults.stemThickness * scale;
    final start = up ? heads.first : heads.last;
    final metrics = font[start.glyph];
    final anchor = _scaledPoint(
      metrics.anchors[up ? GlyphAnchor.stemUpSE : GlyphAnchor.stemDownNW] ??
          SpPoint(up ? metrics.box.right : metrics.box.left, 0),
      scale,
    );
    final stemLeft = up ? anchor.x - thickness : anchor.x;
    final origins = _headOrigins(
      heads,
      up ? stemLeft + thickness : stemLeft,
      up: up,
      scale: scale,
      font: font,
    );
    return ChordShape._(
      heads: heads,
      origins: origins,
      boxes: [
        for (var i = 0; i < heads.length; i++)
          font[heads[i].glyph].box
              .scaled(scale)
              .shift(origins[i].x, origins[i].y),
      ],
      stem: stem,
      stemLeft: stemLeft,
      stemThickness: thickness,
      stemStart: yOfStep(start.step) + anchor.y,
      value: value,
      beamed: beamed,
      scale: scale,
    );
  }

  /// Sorted by step, lowest first.
  final List<HeadPlan> heads;

  /// Each head's origin, in the order of [heads].
  final List<SpPoint> origins;

  /// Each head's box, in the order of [heads].
  final List<Box> boxes;

  /// The side the stem points to.
  final StemSide stem;

  /// The left edge of the stem.
  final double stemLeft;

  /// The stem's thickness.
  final double stemThickness;

  /// The y where the stem leaves its head.
  final double stemStart;

  /// The written value.
  final NoteValue value;

  /// Whether a beam draws the stem.
  final bool beamed;

  /// The size against a full one, below 1 for a grace chord.
  final double scale;

  /// Where the stem runs, where it was given one ([withStem]).
  final Box? stemRun;

  /// The box of the flag, where it was given one ([withStem]).
  final Box? flag;

  /// Whether the value has a stem.
  bool get stemmed => _stemmingOf(value.base) != _Stemming.none;

  /// The union of [boxes].
  late final Box headsBox = boxes.reduce((a, b) => a.union(b));

  /// The left edge of the heads.
  double get left => headsBox.left;

  /// The right edge of the heads.
  double get right => headsBox.right;

  /// This chord moved [dx] to the right.
  ChordShape shift(double dx) => dx == 0
      ? this
      : ChordShape._(
          heads: heads,
          origins: [for (final origin in origins) origin.shift(dx, 0)],
          boxes: [for (final box in boxes) box.shift(dx, 0)],
          stem: stem,
          stemLeft: stemLeft + dx,
          stemThickness: stemThickness,
          stemStart: stemStart,
          value: value,
          beamed: beamed,
          scale: scale,
          stemRun: stemRun?.shift(dx, 0),
          flag: flag?.shift(dx, 0),
        );

  /// This chord with its stem running over [run] and [flag] as its flag.
  ChordShape withStem({required Box? run, required Box? flag}) => ChordShape._(
    heads: heads,
    origins: origins,
    boxes: boxes,
    stem: stem,
    stemLeft: stemLeft,
    stemThickness: stemThickness,
    stemStart: stemStart,
    value: value,
    beamed: beamed,
    scale: scale,
    stemRun: run,
    flag: flag,
  );
}

/// Where each of [heads] stands. Column 0 is on the slice line, column 1
/// starts at [stemEdge], the stem's far edge, and each column after it where
/// the widest head of the one before ends.
List<SpPoint> _headOrigins(
  List<HeadPlan> heads,
  double stemEdge, {
  required bool up,
  required double scale,
  required SmuflFont font,
}) {
  final outermost = heads.fold(0, (most, head) => math.max(most, head.column));
  final origins = [for (final head in heads) SpPoint(0, yOfStep(head.step))];
  var from = stemEdge;
  for (var column = 1; column <= outermost; column++) {
    var end = from;
    for (final (i, head) in heads.indexed) {
      if (head.column != column) {
        continue;
      }
      final box = font[head.glyph].box.scaled(scale);
      final x = up ? from - box.left : from - box.right;
      origins[i] = SpPoint(x, origins[i].y);
      end = up ? math.max(end, x + box.right) : math.min(end, x + box.left);
    }
    from = end;
  }
  return origins;
}

/// A chord's drawables as they are made: what is its own, and the accidentals
/// and dots placed once the chords that start with it are known.
final class _Draft {
  _Draft(
    this.shape, {
    required int lines,
    required Glyph? flag,
    required int tremolo,
    required this.stemming,
    required this.slashed,
    required this.owner,
    required this.headOwner,
    required EngravingStyle style,
  }) : ledgers = _ledgerLines(shape, lines: lines, owner: owner, style: style),
       stem = _stemFor(
         shape,
         flag: stemming == _Stemming.drawn ? flag : null,
         tremolo: tremolo,
         stemming: stemming,
         owner: owner,
         style: style,
       );

  final ChordShape shape;
  final _Stemming stemming;
  final bool slashed;
  final Owner? owner;
  final Owner? Function(HeadPlan head) headOwner;
  final List<LineDraw> ledgers;
  _Stem stem;

  /// The accidentals and dots placed, null before the first.
  List<GlyphDraw>? accidentals;
  List<Drawable>? dots;

  /// The left edge of the heads and their ledger lines.
  double get headsLeft => _leftOfLedgers(shape, ledgers);

  /// What another chord's accidental must not be drawn over: the heads, the
  /// ledger lines, the stem and the flag.
  Iterable<Box> get solid => [
    ...shape.boxes,
    for (final line in ledgers)
      Box(line.from.x, line.from.y, line.to.x, line.to.y),
    ?_stemRun,
    ?stem.flag?.bounds,
  ];

  /// What another chord's dots must not be drawn over: [solid] and the
  /// accidentals.
  Iterable<Box> get inked => [
    ...solid,
    for (final accidental in accidentals ?? const <GlyphDraw>[])
      accidental.bounds,
  ];

  Box? get _stemRun => _runOf(shape, stemming, stem.tip);
}

/// Where the stem of [shape] runs to [tip], or null without one. A beam
/// decides how far a beamed stem goes, so it runs on without end.
Box? _runOf(ChordShape shape, _Stemming stemming, double tip) {
  if (stemming == _Stemming.none) {
    return null;
  }
  final endless = shape.stem == StemSide.up
      ? double.negativeInfinity
      : double.infinity;
  final end = stemming == _Stemming.byBeam ? endless : tip;
  return Box(
    shape.stemLeft,
    math.min(shape.stemStart, end),
    shape.stemLeft + shape.stemThickness,
    math.max(shape.stemStart, end),
  );
}

/// The ledger lines of [shape], each spanning the heads on it or beyond it. A
/// one-line staff has none.
List<LineDraw> _ledgerLines(
  ChordShape shape, {
  required int lines,
  required Owner? owner,
  required EngravingStyle style,
}) {
  if (lines <= 1 ||
      (shape.heads.first.step > -2 && shape.heads.last.step < 10)) {
    return const [];
  }
  final defaults = style.font.defaults;
  final extension = defaults.legerLineExtension * shape.scale;
  LineDraw line(int at, bool Function(int step) served) {
    Box? span;
    for (var i = 0; i < shape.heads.length; i++) {
      if (served(shape.heads[i].step)) {
        span = span?.union(shape.boxes[i]) ?? shape.boxes[i];
      }
    }
    return LineDraw(
      SpPoint(span!.left - extension, yOfStep(at)),
      SpPoint(span.right + extension, yOfStep(at)),
      thickness: defaults.legerLineThickness * shape.scale,
      ink: InkRole.ledgerLine,
      owner: owner,
    );
  }

  return [
    for (var at = -2; at >= shape.heads.first.step; at -= 2)
      line(at, (step) => step <= at),
    for (var at = 10; at <= shape.heads.last.step; at += 2)
      line(at, (step) => step >= at),
  ];
}

/// A chord's stem: the y of the head it reaches past and of its tip, the y a
/// beam's inner edge must stay beyond, and its flag and tremolo strokes.
final class _Stem {
  const _Stem({
    required this.far,
    required this.tip,
    required this.keep,
    required this.flag,
    required this.strokes,
  });

  final double far;
  final double tip;
  final double keep;
  final GlyphDraw? flag;
  final GlyphDraw? strokes;
}

/// The [tremolo] strokes of [shape], through its stem near the far head, or
/// centred on a chord without one. Null for no strokes.
GlyphDraw? _tremoloStrokes(
  ChordShape shape, {
  required int tremolo,
  required _Stemming stemming,
  required Owner? owner,
  required SmuflFont font,
}) {
  if (tremolo == 0) {
    return null;
  }
  final up = shape.stem == StemSide.up;
  final scale = shape.scale;
  final farY = yOfStep((up ? shape.heads.last : shape.heads.first).step);
  final glyph = _tremolos[math.min(tremolo, _tremolos.length) - 1];
  final origin = SpPoint(
    stemming == _Stemming.none
        ? (shape.left + shape.right) / 2
        : shape.stemLeft + shape.stemThickness / 2,
    up ? farY - _tremoloRise * scale : farY + _tremoloRise * scale,
  );
  return GlyphDraw(
    glyph,
    origin,
    bounds: font[glyph].box.scaled(scale).shift(origin.x, origin.y),
    ink: InkRole.ornament,
    scale: scale,
    owner: owner,
  );
}

/// The stem of [shape], with [flag] at its tip when there is one.
_Stem _stemFor(
  ChordShape shape, {
  required Glyph? flag,
  required int tremolo,
  required _Stemming stemming,
  required Owner? owner,
  required EngravingStyle style,
}) {
  final font = style.font;
  final up = shape.stem == StemSide.up;
  final scale = shape.scale;
  final farY = yOfStep((up ? shape.heads.last : shape.heads.first).step);
  final clearance = _tremoloClearance * scale;
  final strokes = _tremoloStrokes(
    shape,
    tremolo: tremolo,
    stemming: stemming,
    owner: owner,
    font: font,
  );
  var length = stemLength * scale;
  if (strokes != null) {
    length = math.max(
      length,
      (up ? farY - strokes.bounds.top : strokes.bounds.bottom - farY) +
          clearance +
          (flag == null ? 0 : _flagReach(font, flag, up, scale)),
    );
  }
  var tip = up ? farY - length : farY + length;
  if (scale == 1) {
    tip = up ? math.min(tip, yOfStep(4)) : math.max(tip, yOfStep(4));
  }
  GlyphDraw? flagDraw;
  if (flag != null) {
    final anchor = _scaledPoint(_flagStemAnchor(font[flag], up), scale);
    flagDraw = glyphAt(
      font,
      flag,
      SpPoint(shape.stemLeft - anchor.x, tip - anchor.y),
      ink: InkRole.flag,
      scale: scale,
      owner: owner,
    );
  }
  return _Stem(
    far: farY,
    tip: tip,
    keep: strokes == null
        ? farY
        : up
        ? strokes.bounds.top - clearance
        : strokes.bounds.bottom + clearance,
    flag: flagDraw,
    strokes: strokes,
  );
}

/// The accidental of one head, with its parentheses, and the chord it is of.
/// A class, not a record: a list takes a record with a list in it only after
/// a slow check of each of its fields.
final class _Sign {
  const _Sign(this.chord, this.head, this.run);

  final int chord;
  final HeadPlan head;
  final List<Glyph> run;
}

/// Adds to [signs] the accidentals of [shape], the chord at index [chord],
/// from its top head down. A sign another chord has on the same step is not
/// added again.
void _addSigns(List<_Sign> signs, ChordShape shape, int chord) {
  for (var i = shape.heads.length - 1; i >= 0; i--) {
    final head = shape.heads[i];
    final accidental = head.accidental;
    if (accidental == null ||
        signs.any(
          (sign) =>
              sign.chord != chord &&
              sign.head.step == head.step &&
              sign.head.accidental == accidental &&
              sign.head.cautionary == head.cautionary,
        )) {
      continue;
    }
    signs.add(
      _Sign(chord, head, [
        if (head.cautionary) Glyph.accidentalParensLeft,
        accidental,
        if (head.cautionary) Glyph.accidentalParensRight,
      ]),
    );
  }
}

/// [signs] at [scale] in columns from the heads outward, top step first, each
/// column holding those that clear each other.
List<_AccidentalColumn> _accidentalColumns(
  List<_Sign> signs,
  double scale,
  SmuflFont font,
) {
  // One chord's signs run from the top as they are.
  final topDown = signs.every((sign) => sign.chord == signs.first.chord)
      ? signs
      : stableSorted<_Sign>(
          signs,
          (a, b) => b.head.step.compareTo(a.head.step),
        );
  final columns = <_AccidentalColumn>[];
  for (final sign in topDown) {
    final y = yOfStep(sign.head.step);
    var width = 0.0;
    var top = double.infinity;
    var bottom = double.negativeInfinity;
    for (final glyph in sign.run) {
      final box = font[glyph].box.scaled(scale);
      width += box.width;
      top = math.min(top, y + box.top);
      bottom = math.max(bottom, y + box.bottom);
    }
    final column =
        columns.where((c) => c.fits(top, bottom)).firstOrNull ??
        (() {
          final fresh = _AccidentalColumn();
          columns.add(fresh);
          return fresh;
        })();
    column
      ..entries.add((sign: sign, y: y, top: top, bottom: bottom))
      ..width = math.max(column.width, width);
  }
  return columns;
}

/// The accidentals of [shape] stacked against its own heads alone: the room
/// they take between its heads and a head left of them, clear of both and of
/// its ledger lines, and their boxes. No room and no boxes without any.
OwnAccidentals _ownAccidentals(
  ChordShape shape, {
  required int lines,
  required EngravingStyle style,
}) {
  final signs = <_Sign>[];
  _addSigns(signs, shape, 0);
  if (signs.isEmpty) {
    return (room: 0, boxes: const []);
  }
  final font = style.font;
  final scale = shape.scale;
  final columns = _accidentalColumns(signs, scale, font);
  final ledgers = _ledgerLines(shape, lines: lines, owner: null, style: style);
  final left = _leftOfLedgers(shape, ledgers);
  final gap = _accidentalGap * scale;
  return (
    room: columns.fold(
      gap + shape.left - left,
      (room, column) => room + column.width + gap,
    ),
    boxes: [
      for (final (sign: _, :glyph, :at) in _stacked(columns, left, scale, font))
        font[glyph].box.scaled(scale).shift(at.x, at.y),
    ],
  );
}

/// The left edge of [shape]'s heads and of its [ledgers].
double _leftOfLedgers(ChordShape shape, List<LineDraw> ledgers) => ledgers.fold(
  shape.left,
  (left, line) => math.min(left, line.from.x),
);

/// Gives [drafts] their accidentals: those of a draft whose offset says it
/// has its own, left of its own heads, and those of chords that share
/// columns left of what [_leftOf] says they clear.
void _placeAccidentals(
  List<_Draft> drafts, {
  required List<VoiceOffset> offsets,
  required SmuflFont font,
}) {
  for (var i = 0; i < drafts.length; i++) {
    if (offsets[i].ownAccidentals) {
      final signs = <_Sign>[];
      _addSigns(signs, drafts[i].shape, i);
      _stackAccidentals(drafts, signs, left: drafts[i].headsLeft, font: font);
    }
  }
  final shared = <_Sign>[];
  for (var i = 0; i < drafts.length; i++) {
    if (!offsets[i].ownAccidentals) {
      _addSigns(shared, drafts[i].shape, i);
    }
  }
  if (shared.isNotEmpty) {
    final left = _leftOf(drafts, shared, font);
    _stackAccidentals(drafts, shared, left: left, font: font);
  }
}

/// The edge [signs] stand left of: the heads and ledger lines of their own
/// chords, and what is [_Draft.inked] in any of [drafts] level with them.
double _leftOf(List<_Draft> drafts, List<_Sign> signs, SmuflFont font) {
  var left = double.infinity;
  var top = double.infinity;
  var bottom = double.negativeInfinity;
  for (final sign in signs) {
    final draft = drafts[sign.chord];
    left = math.min(left, draft.headsLeft);
    for (final glyph in sign.run) {
      final box = font[glyph].box.scaled(draft.shape.scale);
      top = math.min(top, yOfStep(sign.head.step) + box.top);
      bottom = math.max(bottom, yOfStep(sign.head.step) + box.bottom);
    }
  }
  if (drafts.length == 1) {
    return left;
  }
  for (final draft in drafts) {
    for (final box in draft.inked) {
      if (box.top < bottom && box.bottom > top) {
        left = math.min(left, box.left);
      }
    }
  }
  return left;
}

/// Places [signs] in columns left of [left], each in the draft of its chord.
/// Nothing for no signs.
void _stackAccidentals(
  List<_Draft> drafts,
  List<_Sign> signs, {
  required double left,
  required SmuflFont font,
}) {
  if (signs.isEmpty) {
    return;
  }
  final scale = drafts.first.shape.scale;
  final columns = _accidentalColumns(signs, scale, font);
  for (final (:sign, :glyph, :at) in _stacked(columns, left, scale, font)) {
    final draft = drafts[sign.chord];
    (draft.accidentals ??= []).add(
      glyphAt(
        font,
        glyph,
        at,
        ink: InkRole.accidental,
        scale: scale,
        owner: draft.headOwner(sign.head),
      ),
    );
  }
}

/// Where each glyph of [columns] stands, the first column right against
/// [left] past the accidental gap and each next one left of it.
List<({_Sign sign, Glyph glyph, SpPoint at})> _stacked(
  List<_AccidentalColumn> columns,
  double left,
  double scale,
  SmuflFont font,
) {
  final glyphs = <({_Sign sign, Glyph glyph, SpPoint at})>[];
  var edge = left - _accidentalGap * scale;
  for (final column in columns) {
    for (final (:sign, :y, top: _, bottom: _) in column.entries) {
      var x = edge;
      for (final glyph in sign.run.reversed) {
        final box = font[glyph].box.scaled(scale);
        x -= box.right;
        glyphs.add((sign: sign, glyph: glyph, at: SpPoint(x, y)));
        x += box.left;
      }
    }
    edge -= column.width + _accidentalGap * scale;
  }
  return glyphs;
}

/// Gives [drafts] their dots, right of their own heads, past the head of
/// another chord or a flag that reaches the dot's row, and past another chord
/// whose ink a dot would be drawn over. Dots in one space, and those of
/// chords on one stem, stand at one x.
void _placeDots(
  List<_Draft> drafts, {
  required bool twoVoices,
  required SmuflFont font,
}) {
  final dotted = [
    for (final draft in drafts)
      if (draft.shape.value.dots > 0) draft,
  ];
  if (dotted.isEmpty) {
    return;
  }
  final rows = [
    for (final draft in dotted)
      _dotRows(draft.shape.heads, below: _dotsBelow(draft, drafts, twoVoices)),
  ];
  final from = [
    for (final (i, draft) in dotted.indexed)
      _dotsBeside(draft, rows[i], drafts, font),
  ];
  for (var moved = drafts.length > 1; moved;) {
    moved = false;
    for (final (i, draft) in dotted.indexed) {
      var x = _dotsPast(draft, rows[i], from[i], drafts, font);
      for (final (j, other) in dotted.indexed) {
        if (rows[j].any(rows[i].contains) || _joins(draft, other)) {
          x = math.max(x, from[j]);
        }
      }
      if (x > from[i]) {
        from[i] = x;
        moved = true;
      }
    }
  }
  for (final (i, draft) in dotted.indexed) {
    final shape = draft.shape;
    final dot = font[Glyph.augmentationDot].box.scaled(shape.scale);
    for (final y in rows[i]) {
      for (var k = 0; k < shape.value.dots; k++) {
        (draft.dots ??= []).add(
          _dot(dot, from[i], k, y, shape.scale, draft.owner),
        );
      }
    }
  }
}

/// Whether the dots of [draft] take the space under a head on a line: those
/// of a downstem chord of a staff with two voices or more, unless it writes
/// a head with another chord, which has one dot for both.
bool _dotsBelow(_Draft draft, List<_Draft> drafts, bool twoVoices) =>
    twoVoices &&
    draft.shape.stem == StemSide.down &&
    (drafts.length == 1 ||
        !drafts.any(
          (other) => other != draft && sharesHead(draft.shape, other.shape),
        ));

/// Where the dots of [draft] in [rows] start from: right of its heads, of
/// the heads of another chord a space or less from a row, and of a flag that
/// reaches a row.
double _dotsBeside(
  _Draft draft,
  List<double> rows,
  List<_Draft> drafts,
  SmuflFont font,
) {
  final dot = font[Glyph.augmentationDot].box.scaled(draft.shape.scale);
  var from = draft.shape.right;
  for (final other in drafts) {
    if (other != draft &&
        other.shape.heads.any(
          (head) => rows.any((y) => (yOfStep(head.step) - y).abs() <= 1),
        )) {
      from = math.max(from, other.shape.right);
    }
    final flag = other.stem.flag?.bounds;
    if (flag != null &&
        rows.any(
          (y) => y + dot.top < flag.bottom && y + dot.bottom > flag.top,
        )) {
      from = math.max(from, flag.right);
    }
  }
  return from;
}

/// [from], or past the heads and the ink of another chord of [drafts] that a
/// dot of [draft] in [rows] after [from] would be drawn over.
double _dotsPast(
  _Draft draft,
  List<double> rows,
  double from,
  List<_Draft> drafts,
  SmuflFont font,
) {
  if (drafts.length == 1) {
    return from;
  }
  final shape = draft.shape;
  final dot = font[Glyph.augmentationDot].box.scaled(shape.scale);
  final dots = [
    for (final y in rows)
      for (var k = 0; k < shape.value.dots; k++)
        _dot(dot, from, k, y, shape.scale, null).bounds,
  ];
  var past = from;
  for (final other in drafts) {
    if (other == draft) {
      continue;
    }
    for (final box in other.inked) {
      if (dots.any(
        (dot) =>
            dot.left < box.right &&
            box.left < dot.right &&
            dot.top < box.bottom &&
            box.top < dot.bottom,
      )) {
        past = math.max(past, math.max(box.right, other.shape.right));
      }
    }
  }
  return past;
}

/// The y of each row of dots of [heads]: the head's space, or for a head on
/// a line the space above it. [below] takes the space under the line, unless
/// two heads would then share a row that they have apart above.
List<double> _dotRows(List<HeadPlan> heads, {required bool below}) {
  final above = _dotSpaces(heads, 1);
  final under = below ? _dotSpaces(heads, -1) : null;
  final steps = under != null && under.length >= above.length ? under : above;
  return [for (final step in steps) yOfStep(step)];
}

/// The spaces of [heads], a head on a line taking the one [toLine] of it.
Set<int> _dotSpaces(List<HeadPlan> heads, int toLine) => {
  for (final head in heads) head.step.isOdd ? head.step : head.step + toLine,
};

/// The drawables of one chord or grace chord against its own slice line,
/// at one scale, and what later steps read off them.
final class _ChordInk {
  const _ChordInk({
    required this.drawables,
    required this.headBoxes,
    required this.headsBox,
    required this.left,
    required this.right,
    required this.stemX,
    required this.stemStart,
    required this.farY,
    required this.keep,
    required this.beamStem,
  });

  factory _ChordInk.of(_Draft draft, EngravingStyle style) {
    final shape = draft.shape;
    final heads = shape.heads;
    final stemX = shape.stemLeft + shape.stemThickness / 2;
    final stemmed = draft.stemming == _Stemming.drawn;
    final drawables = <Drawable>[
      for (var i = 0; i < heads.length; i++)
        glyphAt(
          style.font,
          heads[i].glyph,
          shape.origins[i],
          scale: shape.scale,
          owner: draft.headOwner(heads[i]),
          ink: heads[i].ink,
        ),
      ...draft.ledgers,
      ...?draft.accidentals,
      ...?draft.dots,
      if (stemmed)
        LineDraw(
          SpPoint(stemX, shape.stemStart),
          SpPoint(stemX, draft.stem.tip),
          thickness: shape.stemThickness,
          ink: InkRole.stem,
          owner: draft.owner,
        ),
      if (stemmed) ?draft.stem.flag,
      if (stemmed && draft.slashed) ?_graceSlash(draft, style.font),
      ?draft.stem.strokes,
    ];

    var left = double.infinity;
    var right = double.negativeInfinity;
    for (final drawable in drawables) {
      left = math.min(left, drawable.bounds.left);
      right = math.max(right, drawable.bounds.right);
    }
    return _ChordInk(
      drawables: drawables,
      headBoxes: {
        for (var i = 0; i < heads.length; i++) heads[i].id: shape.boxes[i],
      },
      headsBox: shape.headsBox,
      left: left,
      right: right,
      stemX: stemX,
      stemStart: shape.stemStart,
      farY: draft.stem.far,
      keep: draft.stem.keep,
      beamStem: draft.stemming == _Stemming.byBeam
          ? Box(
              shape.stemLeft,
              math.min(shape.stemStart, draft.stem.tip),
              shape.stemLeft + shape.stemThickness,
              math.max(shape.stemStart, draft.stem.tip),
            )
          : null,
    );
  }

  final List<Drawable> drawables;

  final Map<NoteId, Box> headBoxes;
  final Box headsBox;

  /// The leftmost and rightmost ink.
  final double left;
  final double right;

  /// The stem's centre line.
  final double stemX;

  /// Where the stem leaves its head, and the y of the head it reaches past.
  final double stemStart;
  final double farY;

  /// The y a beam's inner edge must stay beyond: [farY], or the far edge of
  /// the tremolo strokes plus their clearance.
  final double keep;

  /// The stem a beam draws, or null when the chord draws its own or has
  /// none.
  final Box? beamStem;

  /// The drawables' boxes, and [beamStem].
  Iterable<Box> get boxes => [
    for (final drawable in drawables) drawable.bounds,
    ?beamStem,
  ];
}

/// The slash through an acciaccatura's stem, where the font's eighth flag
/// puts it, or null for a font that does not say.
LineDraw? _graceSlash(_Draft draft, SmuflFont font) {
  final up = draft.shape.stem == StemSide.up;
  final eighth = font[up ? Glyph.flag8thUp : Glyph.flag8thDown];
  final meets = _flagStemAnchor(eighth, up);
  final low =
      eighth.anchors[up
          ? GlyphAnchor.graceNoteSlashSW
          : GlyphAnchor.graceNoteSlashNW];
  final high =
      eighth.anchors[up
          ? GlyphAnchor.graceNoteSlashNE
          : GlyphAnchor.graceNoteSlashSE];
  if (low == null || high == null) {
    return null;
  }
  SpPoint at(SpPoint anchor) => SpPoint(
    draft.shape.stemLeft + (anchor.x - meets.x) * draft.shape.scale,
    draft.stem.tip + (anchor.y - meets.y) * draft.shape.scale,
  );
  return LineDraw(
    at(low),
    at(high),
    thickness: draft.shape.stemThickness,
    ink: InkRole.flag,
    owner: draft.owner,
  );
}

/// Dot [index] of a row that starts [_dotGap] right of [from], at [y].
GlyphDraw _dot(
  Box dot,
  double from,
  int index,
  double y,
  double scale,
  Owner? owner,
) {
  final x =
      from +
      _dotGap * scale +
      index * (dot.width + _dotSpacing * scale) -
      dot.left;
  return GlyphDraw(
    Glyph.augmentationDot,
    SpPoint(x, y),
    bounds: dot.shift(x, y),
    ink: InkRole.dot,
    scale: scale,
    owner: owner,
  );
}

/// The right edge of [dots] dots after ink that ends at [from].
double _dotsRight(double from, int dots, double dotWidth) => dots == 0
    ? from
    : from + _dotGap + dots * dotWidth + (dots - 1) * _dotSpacing;

SpPoint _scaledPoint(SpPoint point, double scale) =>
    scale == 1 ? point : SpPoint(point.x * scale, point.y * scale);
