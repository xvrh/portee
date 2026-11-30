/// Ties, spanners and volta brackets. Everything that can cross a barline. Not
/// exported.
///
/// A cross-bar piece is drawn by the system, because only the system knows
/// where it starts and ends on the line. It is decided by the bar. Each bar
/// a piece passes through stores a stub with its resolved anchors and
/// reserves the piece's room in its own skyline, so the bar's extents, and
/// through them the system's planned height, already hold the piece. The
/// system then draws inside that room and never outside it.
library;

import 'dart:math' as math;

import '../model/model.dart';

import 'bar_layout.dart' show BarLayout;
import 'bar_space.dart';
import 'chords.dart';
import 'drawable.dart';
import 'geometry.dart';
import 'glyphs.dart';
import 'ink.dart';
import 'marks.dart' show dynamicDepth, dynamicMiddle, dynamicRise, dynamicSpan;
import 'slurs.dart';
import 'smufl_font.dart';
import 'spacing.dart';
import 'style.dart';
import 'text.dart';

/// The most a tie's arc rises from its ends, in staff spaces.
const double tieRise = 0.75;

/// The room a bar reserves outside its notes and marks for a slur passing
/// over it, in staff spaces. A slur's arc is kept inside it, so a long slur
/// is flatter than an engraver would draw it and never leaves its band.
const double slurRise = 2;

/// The length of a let-ring tie, which has no head to land on.
const double letRingLength = 1.5;

/// The least length spacing leaves a tie that stops before an accidental.
const double _shortestTie = 1;

/// Clear space between a head's edge and the end of a tie or a glissando.
const double _tieGap = 0.2;

/// Clear space between a slur's end and the outline of its chord.
const double _slurGap = 0.5;

/// Clear space between a line or a volta and what it clears.
const double _lineGap = 0.5;

/// The least length a hairpin keeps beside a dynamic's words or further
/// signs.
const double _shortestHairpin = 3;

/// How far apart a hairpin's lines are at its open end.
const double _hairpinOpening = 1.2;

/// Clear space after the glyph or text a line starts with.
const double _startGap = 0.3;

/// How far a line's end stays before the slice it ends at.
const double _endPad = 0.5;

/// The least height of a volta bracket's hooks.
const double _voltaHook = 2;

/// Clear space between a volta's line and its label.
const double _voltaPad = 0.3;

/// One end of a tie, or both, as one bar sees it.
sealed class TieEnd {
  const TieEnd({required this.owner, required this.side});

  /// The note the tie starts from, or for [TieArriving] the note it lands
  /// on.
  final Owner owner;

  /// The side the tie's arc bulges to.
  final Side side;
}

/// Both heads are in this bar.
final class TieWithin extends TieEnd {
  /// Makes a tie between two heads of this bar.
  const TieWithin({
    required this.from,
    required this.to,
    required super.owner,
    required super.side,
  });

  /// Where the tie starts, beside its first head.
  final BarAnchor from;

  /// Where the tie ends, beside its second head.
  final BarAnchor to;

  @override
  bool operator ==(Object other) =>
      other is TieWithin &&
      other.from == from &&
      other.to == to &&
      other.owner == owner &&
      other.side == side;

  @override
  int get hashCode => Object.hash(from, to, owner, side);
}

/// The tie leaves for note [to] in the next bar (`TieView.crossesBarline`).
final class TieLeaving extends TieEnd {
  /// Makes a tie that leaves this bar.
  const TieLeaving({
    required this.from,
    required this.to,
    required super.owner,
    required super.side,
  });

  /// Where the tie starts, beside its head in this bar.
  final BarAnchor from;

  /// The note in the next bar that the tie lands on.
  final NoteId to;

  @override
  bool operator ==(Object other) =>
      other is TieLeaving &&
      other.from == from &&
      other.to == to &&
      other.owner == owner &&
      other.side == side;

  @override
  int get hashCode => Object.hash(from, to, owner, side);
}

/// A tie from the previous bar lands on [note] (`StaffView.tiedIn`).
final class TieArriving extends TieEnd {
  /// Makes a tie that arrives in this bar.
  const TieArriving({
    required this.note,
    required this.to,
    required super.owner,
    required super.side,
  });

  /// The note the tie lands on.
  final NoteId note;

  /// Where the tie ends, beside [note]'s head.
  final BarAnchor to;

  @override
  bool operator ==(Object other) =>
      other is TieArriving &&
      other.note == note &&
      other.to == to &&
      other.owner == owner &&
      other.side == side;

  @override
  int get hashCode => Object.hash(note, to, owner, side);
}

/// The end of a tie from another staff of this bar: a stub before its head.
final class TieInto extends TieEnd {
  /// Makes the stub into a head.
  const TieInto({required this.to, required super.owner, required super.side});

  /// Where the stub ends, beside its head.
  final BarAnchor to;

  @override
  bool operator ==(Object other) =>
      other is TieInto &&
      other.to == to &&
      other.owner == owner &&
      other.side == side;

  @override
  int get hashCode => Object.hash(to, owner, side);
}

/// No head to land on, which is a let-ring tie of [letRingLength].
final class TieOpen extends TieEnd {
  /// Makes a let-ring tie.
  const TieOpen({
    required this.from,
    required super.owner,
    required super.side,
  });

  /// Where the tie starts, beside its head.
  final BarAnchor from;

  @override
  bool operator ==(Object other) =>
      other is TieOpen &&
      other.from == from &&
      other.owner == owner &&
      other.side == side;

  @override
  int get hashCode => Object.hash(from, owner, side);
}

/// The tie ends of every staff of a bar, each staff's reserving its room.
List<TieEnd> barTieEnds(
  MeasureView view,
  Map<EventId, PlacedChord> chords,
  List<Skyline> skylines, {
  required List<double> xs,
  required double left,
  required EngravingStyle style,
}) => [
  for (final (staff, staffView) in view.staves.indexed)
    ..._tieEnds(
      staffView,
      chords,
      skylines,
      staff: staff,
      xs: xs,
      left: left,
      style: style,
    ),
];

/// The tie ends of one staff of a bar, from `StaffView.ties` and
/// `StaffView.tiedIn`. Each anchor is at the head's vertical middle, a little
/// outside the head, or outside the accidental of a head a tie lands on. A
/// tie's end may be on another staff of the part. Each end reserves [tieRise]
/// in the skyline of its staff from its head to the bar's edge, or between
/// its two heads; a tie to another staff is a let-ring length of tie at each
/// head. [left] is the bar's content start in bar space, where an arriving
/// half tie begins.
///
/// The ties of grace notes that stay at their principal are drawn with them
/// (`graceItems`).
List<TieEnd> _tieEnds(
  StaffView view,
  Map<EventId, PlacedChord> chords,
  List<Skyline> skylines, {
  required int staff,
  required List<double> xs,
  required double left,
  required EngravingStyle style,
}) {
  if (view.ties.isEmpty && view.tiedIn.isEmpty) {
    return const [];
  }
  final holders = _holders(view, chords);

  double x(BarAnchor anchor) => xs[anchor.slice] + anchor.dx;
  void reserve(double x0, double x1, double y, Side side, {int? on}) {
    skylines[on ?? staff].reserve(
      side,
      x0,
      x1,
      clear: y,
      limit: side == Side.above ? y - tieRise : y + tieRise,
    );
  }

  final ends = <TieEnd>[];
  for (final tie in view.ties) {
    final start = _tieStart(tie, holders[tie.from]!, style: style);
    if (start == null) {
      continue;
    }
    final (:from, :side, :owner) = start;
    if (_letsRing(tie, chords)) {
      ends.add(TieOpen(from: from, owner: owner, side: side));
      reserve(x(from), x(from) + letRingLength, from.dy, side);
      continue;
    }
    final target = tie.to!;
    if (tie.crossesBarline) {
      ends.add(
        TieLeaving(from: from, to: target.note, owner: owner, side: side),
      );
      reserve(x(from), xs.last, from.dy, side);
      continue;
    }
    final placed = chords[target.event.id]!;
    final to = _tieAnchor(
      placed,
      target.note,
      staff: placed.staff,
      leaving: false,
    );
    if (to.staff != staff) {
      final landing = ElementOwner(NoteRef(target.event, target.note));
      ends
        ..add(TieOpen(from: from, owner: owner, side: side))
        ..add(TieInto(to: to, owner: landing, side: side));
      reserve(x(from), x(from) + letRingLength, from.dy, side);
      reserve(x(to) - letRingLength, x(to), to.dy, side, on: to.staff);
      continue;
    }
    ends.add(TieWithin(from: from, to: to, owner: owner, side: side));
    final y = switch (side) {
      Side.above => math.min(from.dy, to.dy),
      Side.below => math.max(from.dy, to.dy),
    };
    reserve(x(from), x(to), y, side);
  }
  for (final note in view.tiedIn) {
    final placed = holders[note]!;
    final to = _tieAnchor(placed, note, staff: staff, leaving: false);
    ends.add(
      TieArriving(
        note: note,
        to: to,
        owner: ElementOwner(NoteRef(placed.plan.timed.ref, note)),
        side: _tieSide(placed.plan, note),
      ),
    );
    for (final side in Side.values) {
      reserve(left, x(to), to.dy, side);
    }
  }
  return ends;
}

/// Where [tie], from a head of [placed], leaves it, the side it curves to and
/// its owner, or null for the tie of a grace note that its principal draws.
({BarAnchor from, Side side, Owner owner})? _tieStart(
  TieView tie,
  PlacedChord placed, {
  required EngravingStyle style,
}) {
  final owner = ElementOwner(NoteRef(placed.plan.timed.ref, tie.from));
  final grace = !placed.plan.headBoxes.containsKey(tie.from);
  if (grace && (tie.to == null || tie.to!.event == placed.plan.timed.ref)) {
    return null;
  }
  final head = _headBox(placed, tie.from)!;
  final gap = grace ? _tieGap * style.graceScale : _tieGap;
  return (
    from: (
      slice: placed.slice,
      dx: head.right + gap,
      staff: placed.staff,
      dy: _middle(head),
    ),
    side: _tieSide(placed.plan, tie.from),
    owner: owner,
  );
}

/// Widens [reach] for what a bar's ties need between its slices. A tie that
/// is a stub after its head, a let-ring tie or one to another staff, is
/// content to the right of its chord, like a dot or a flag. A tie into the
/// next slice's head that prints an accidental ends before the accidental,
/// and needs room to be seen.
void holdTieRoom(
  MeasureView view,
  Map<EventId, PlacedChord> chords,
  List<SliceReach> reach,
) {
  for (final staff in view.staves) {
    if (staff.ties.isEmpty) {
      continue;
    }
    final holders = _holders(staff, chords);
    for (final tie in staff.ties) {
      final placed = holders[tie.from];
      final head = placed?.plan.headBoxes[tie.from];
      if (placed == null || head == null) {
        continue;
      }
      final double room;
      if (_letsRing(tie, chords) || _crossesStaff(tie, placed, chords)) {
        room = _tieGap + letRingLength;
      } else if (_meetsAccidental(tie, placed, chords)) {
        room = 2 * _tieGap + _shortestTie;
      } else {
        continue;
      }
      reach[placed.slice] = widest(reach[placed.slice], (
        left: 0,
        right: head.right + room,
      ));
    }
  }
}

/// Whether [tie], from [placed], ends in the next slice on a head that prints
/// an accidental.
bool _meetsAccidental(
  TieView tie,
  PlacedChord placed,
  Map<EventId, PlacedChord> chords,
) {
  final target = tie.to;
  if (target == null || tie.crossesBarline) {
    return false;
  }
  final to = chords[target.event.id];
  return to != null &&
      to.slice == placed.slice + 1 &&
      to.plan.accidentalLeftOf(target.note) != null;
}

/// The slice and right reach of what every line starting in [view] starts
/// with: a tempo line's text, a pedal line's "Ped.", an octave line's glyph
/// and a trill line's sign. It is content right of the line's start, like a
/// dot or a flag, so spacing makes room for it before the next slice, and a
/// line that starts on a system's last beat has room for its text inside
/// the system.
List<({int slice, double right})> lineStartReach(
  MeasureView view,
  Map<EventId, PlacedChord> chords, {
  required List<Moment> times,
  required EngravingStyle style,
  required TextMeasurer text,
}) => [
  for (final segment in view.spanners)
    if (segment.startsHere &&
        view.staves.any(
          (staff) => staff.source.staff == segment.spanner.staff,
        ))
      ?_startReach(segment, chords, times: times, style: style, text: text),
];

/// The room each hairpin of [view] needs between two slices, so that a
/// dynamic with words or several signs at an end leaves it a length.
List<({int from, int to, double width})> hairpinRoom(
  MeasureView view, {
  required List<Moment> times,
  required EngravingStyle style,
  required TextMeasurer text,
}) => [
  for (final segment in view.spanners)
    if (segment.spanner.kind case final Hairpin hairpin)
      ?_roomBeside(
        segment,
        hairpin,
        view,
        times: times,
        style: style,
        text: text,
      ),
];

({int from, int to, double width})? _roomBeside(
  SpannerSegment segment,
  Hairpin hairpin,
  MeasureView view, {
  required List<Moment> times,
  required EngravingStyle style,
  required TextMeasurer text,
}) {
  final dynamics = [
    for (final staff in view.staves)
      if (staff.source.staff == segment.spanner.staff)
        ...staff.source.directions.whereType<DynamicMark>(),
  ];
  final start = pieceStart(segment);
  final end = pieceEnd(segment, view.column.length);
  final first = segment.startsHere
      ? _dynamicAt(dynamics, start.at, hairpin)
      : null;
  final last = segment.endsHere ? _dynamicAt(dynamics, end.at, hairpin) : null;
  bool wide(DynamicMark? mark) =>
      mark != null &&
      (mark.before.isNotEmpty || mark.after.isNotEmpty || mark.more.isNotEmpty);
  if (!wide(first) && !wide(last)) {
    return null;
  }
  final left = _startPast(first, 0, style, text);
  final right = _endBefore(
    last,
    segment.endsHere ? -_endPad : 0,
    style,
    text,
  );
  return (
    from: segment.startsHere ? times.indexOf(start.at) : 0,
    to: segment.endsHere ? times.indexOf(end.at) : times.length - 1,
    width: left - right + _shortestHairpin,
  );
}

/// The dynamic of [dynamics] at [at] on the side of [hairpin].
DynamicMark? _dynamicAt(
  List<DynamicMark> dynamics,
  Moment at,
  Hairpin hairpin,
) => dynamics
    .where((mark) => mark.offset == at && mark.above == hairpin.above)
    .firstOrNull;

/// Where a hairpin starts from its slice: [dx], or past [mark] there.
double _startPast(
  DynamicMark? mark,
  double dx,
  EngravingStyle style,
  TextMeasurer text,
) => mark == null
    ? dx
    : math.max(dx, dynamicSpan(mark, style, text).right + _lineGap);

/// Where a hairpin ends from its slice: [dx], or before [mark] there.
double _endBefore(
  DynamicMark? mark,
  double dx,
  EngravingStyle style,
  TextMeasurer text,
) => mark == null
    ? dx
    : math.min(dx, dynamicSpan(mark, style, text).left - _lineGap);

/// The slice and right reach of what the line of [segment] starts with, or
/// null for a kind that starts with nothing.
({int slice, double right})? _startReach(
  SpannerSegment segment,
  Map<EventId, PlacedChord> chords, {
  required List<Moment> times,
  required EngravingStyle style,
  required TextMeasurer text,
}) {
  final kind = segment.spanner.kind;
  final width = switch (kind) {
    TempoLine(text: final label) =>
      text.measure(label, style.specOf(TextRole.expression)).width,
    OctaveLine() || PedalLine() || TrillLine() => _rowWidth(
      _startGlyphs(kind),
      style.font,
    ),
    Slur() || Glissando() || Hairpin() => null,
  };
  if (width == null) {
    return null;
  }
  final start = pieceStart(segment);
  final chord = start.event == null ? null : chords[start.event];
  final (:slice, :dx) = _lineStart(start, chord, times);
  return (slice: slice, right: dx + width);
}

/// The width the system head grows by when a tie, slur or octave line
/// arrives in the bar from an earlier system. An arriving tie or slur gets
/// a stub at least [letRingLength] long before the head it lands on. An
/// arriving octave line restates its glyph in parentheses, which ends at or
/// before the bar's first slice. Both start where the head glyphs end and
/// run through the bar's [lead] in front of its first slice.
double arrivingRoom(
  List<TieEnd> ends,
  List<SpannerPiece> pieces, {
  required List<double> xs,
  required double lead,
  required EngravingStyle style,
}) {
  final defaults = style.font.defaults;
  double shortfall(BarAnchor to, double inset) =>
      letRingLength - (xs[to.slice] + to.dx + lead - inset);
  return [
    0.0,
    for (final end in ends)
      if (end case TieArriving(:final to)) shortfall(to, _tieInset(defaults)),
    for (final piece in pieces)
      if (!piece.startsHere)
        switch (piece.kind) {
          Slur() => shortfall(piece.until, _inset(piece.kind, defaults)),
          OctaveLine() =>
            _inset(piece.kind, defaults) +
                _rowWidth(_restatedGlyphs(piece.kind), style.font) -
                lead,
          Hairpin() ||
          PedalLine() ||
          TrillLine() ||
          TempoLine() ||
          Glissando() => 0.0,
        },
  ].reduce(math.max);
}

double _tieInset(EngravingDefaults defaults) =>
    (defaults.tieMidpointThickness + defaults.tieEndpointThickness) / 2;

/// Whether [tie] has no head to land on, which is when the model gives it
/// no target, or its target's chord is in this bar but has no head of that
/// note.
bool _letsRing(TieView tie, Map<EventId, PlacedChord> chords) =>
    switch (tie.to) {
      null => true,
      final target => !tie.crossesBarline && !_holds(chords, target),
    };

/// Whether [tie], from [placed], ends in this bar on another staff.
bool _crossesStaff(
  TieView tie,
  PlacedChord placed,
  Map<EventId, PlacedChord> chords,
) => switch (tie.to) {
  final target? when !tie.crossesBarline =>
    chords[target.event.id]?.staff != placed.staff,
  _ => false,
};

/// The chord of [view] holding each note, its graces' notes too.
Map<NoteId, PlacedChord> _holders(
  StaffView view,
  Map<EventId, PlacedChord> chords,
) {
  final holders = <NoteId, PlacedChord>{};
  for (final voice in view.voices) {
    for (final timed in voice.events) {
      if (timed.event case ChordEvent(:final id, :final notes, :final graces)) {
        final placed = chords[id];
        if (placed != null) {
          for (final grace in graces) {
            for (final note in grace.notes) {
              holders[note.id] = placed;
            }
          }
          for (final note in notes) {
            holders[note.id] = placed;
          }
        }
      }
    }
  }
  return holders;
}

/// The box, against the slice line of [placed], of the head of [note], one of
/// its own or of its graces', or null when it has no such head.
Box? _headBox(PlacedChord placed, NoteId note) {
  if (placed.plan.headBoxes[note] case final box?) {
    return box;
  }
  for (final grace in placed.plan.graces) {
    if (grace.headBoxes[note] case final box?) {
      return box.shift(grace.x, 0);
    }
  }
  return null;
}

/// Whether the chord of [target] is in this bar and has its head.
bool _holds(Map<EventId, PlacedChord> chords, NoteRef target) {
  final placed = chords[target.event.id];
  return placed != null && _headBox(placed, target.note) != null;
}

BarAnchor _tieAnchor(
  PlacedChord placed,
  NoteId note, {
  required int staff,
  required bool leaving,
}) {
  final head = _headBox(placed, note)!;
  return (
    slice: placed.slice,
    dx: leaving
        ? head.right + _tieGap
        : (placed.plan.accidentalLeftOf(note) ?? head.left) - _tieGap,
    staff: staff,
    dy: (head.top + head.bottom) / 2,
  );
}

/// The side a tie from [note] curves to. A single note curves away from its
/// stem. In a chord the lower half of the heads curve down, the upper half
/// up, and an odd middle head away from the stem. A grace note's tie curves
/// down, since its stem is up.
Side _tieSide(ChordPlan plan, NoteId note) {
  final count = plan.heads.length;
  final index = plan.heads.indexWhere((head) => head.id == note);
  if (index < 0 || index < count ~/ 2) {
    return Side.below;
  }
  if (index > (count - 1) ~/ 2) {
    return Side.above;
  }
  return plan.stem == StemSide.up ? Side.below : Side.above;
}

/// The ties of one system. A tie leaving it stops at [right] of its staff.
List<Drawable> placeTies(
  List<Framed<List<TieEnd>>> bars, {
  required double left,
  required List<double> right,
  required EngravingStyle style,
}) {
  final inset = _tieInset(style.font.defaults);
  final drawables = <Drawable>[];
  for (final (index, (:of, :frame)) in bars.indexed) {
    for (final end in of) {
      final run = _tieRun(bars, index, end, left, right, inset);
      if (run case (:final from, :final to, :final staff)) {
        final tie = _tie(
          from,
          to,
          side: end.side,
          owner: end.owner,
          style: style,
        );
        drawables.add(tie.onStaff(frame.staffAt(staff)));
      }
    }
  }
  return drawables;
}

/// Where [end], of the bar at [index], draws its curve and on which staff,
/// or null when the bar before drew it. A tie to another staff is a stub at
/// each of its heads.
({SpPoint from, SpPoint to, int staff})? _tieRun(
  List<Framed<List<TieEnd>>> bars,
  int index,
  TieEnd end,
  double left,
  List<double> right,
  double inset,
) {
  final frame = bars[index].frame;
  ({SpPoint from, SpPoint to, int staff}) after(BarAnchor from) {
    final start = frame.at(from);
    final stop = SpPoint(start.x + letRingLength, start.y);
    return (from: start, to: stop, staff: from.staff);
  }

  // It may reach back over the barline, as the tie it stands for does.
  ({SpPoint from, SpPoint to, int staff}) before(BarAnchor to) {
    final stop = frame.at(to);
    final x = math.max(left + inset, stop.x - letRingLength);
    return (from: SpPoint(x, stop.y), to: stop, staff: to.staff);
  }

  switch (end) {
    case TieWithin(:final from, :final to):
      return (from: frame.at(from), to: frame.at(to), staff: from.staff);
    case TieLeaving(:final from, :final to):
      final start = frame.at(from);
      var stop = SpPoint(right[from.staff] - inset, start.y);
      if (bars.elementAtOrNull(index + 1) case (
        of: final nextEnds,
        frame: final nextFrame,
      )) {
        final arriving = nextEnds
            .whereType<TieArriving>()
            .where((end) => end.note == to)
            .firstOrNull;
        if (arriving != null && arriving.to.staff != from.staff) {
          return after(from);
        }
        if (arriving != null) {
          stop = nextFrame.at(arriving.to);
        }
      }
      return (from: start, to: stop, staff: from.staff);
    case TieArriving(:final to) when index == 0:
      final stop = frame.at(to);
      return (from: SpPoint(left + inset, stop.y), to: stop, staff: to.staff);
    case TieArriving(:final note, :final to):
      // The bar before drew the whole tie, unless it came from another staff.
      final across = bars[index - 1].of.whereType<TieLeaving>().any(
        (end) => end.to == note && end.from.staff != to.staff,
      );
      return across ? before(to) : null;
    case TieInto(:final to):
      return before(to);
    case TieOpen(:final from):
      return after(from);
  }
}

/// The tie of a grace note from its head [from] to the head [to] of the
/// same tone, or a let-ring tie when [to] is null. Both boxes are in one
/// space. It curves below, since grace stems are up, at the style's grace
/// scale.
CurveDraw graceTie(
  Box from,
  Box? to, {
  required Owner owner,
  required EngravingStyle style,
}) {
  final scale = style.graceScale;
  final start = SpPoint(from.right + _tieGap * scale, _middle(from));
  final stop = to == null
      ? SpPoint(start.x + letRingLength * scale, start.y)
      : SpPoint(to.left - _tieGap * scale, _middle(to));
  return _tie(
    start,
    stop,
    side: Side.below,
    owner: owner,
    style: style,
    scale: scale,
  );
}

/// The slur from a grace head [from] to its principal's head [to], below
/// both, since grace stems are up, at the style's grace scale.
CurveDraw graceSlur(
  Box from,
  Box to, {
  required Owner owner,
  required EngravingStyle style,
}) {
  final scale = style.graceScale;
  return _tie(
    SpPoint((from.left + from.right) / 2, from.bottom + _tieGap * scale),
    SpPoint(to.left + to.width / 3, to.bottom + _tieGap),
    side: Side.below,
    owner: owner,
    style: style,
    scale: scale,
    ink: InkRole.slur,
  );
}

double _middle(Box box) => (box.top + box.bottom) / 2;

/// A tie from [from] to [to], outside its own anchors by at most [tieRise]
/// at [scale].
CurveDraw _tie(
  SpPoint from,
  SpPoint to, {
  required Side side,
  required Owner owner,
  required EngravingStyle style,
  double scale = 1,
  InkRole ink = InkRole.tie,
}) {
  final defaults = style.font.defaults;
  final rise = tieRise * scale;
  final clear = switch (side) {
    Side.above => math.min(from.y, to.y),
    Side.below => math.max(from.y, to.y),
  };
  return curveBetween(
    from,
    to,
    side: side,
    rise: rise,
    clear: clear,
    limit: side == Side.above ? clear - rise : clear + rise,
    endThickness: defaults.tieEndpointThickness * scale,
    midThickness: defaults.tieMidpointThickness * scale,
    ink: ink,
    owner: owner,
  );
}

/// The part of one spanner inside one bar, resolved from the bar's
/// `SpannerSegment` alone.
final class SpannerPiece {
  /// Makes a piece.
  const SpannerPiece({
    required this.owner,
    required this.kind,
    required this.from,
    required this.until,
    required this.startsHere,
    required this.endsHere,
    required this.side,
    required this.clear,
    required this.limit,
    required this.textExtent,
    this.ground = const [],
  });

  /// The spanner the piece is part of.
  final SpannerOwner owner;

  /// The spanner's kind, which says how the piece is drawn.
  final SpannerKind kind;

  /// Where the piece starts in this bar, by [pieceStart].
  final BarAnchor from;

  /// Where the piece ends in this bar, by [pieceEnd].
  final BarAnchor until;

  /// Whether the spanner starts in this bar. Otherwise it runs in from the
  /// bar before.
  final bool startsHere;

  /// Whether the spanner ends in this bar. Otherwise it runs on past the
  /// barline.
  final bool endsHere;

  /// The same in every bar the spanner crosses.
  final Side side;

  /// The y, from the top line of the piece's staff, of the inner edge of
  /// the room this bar reserved for the piece. Everything the bar has on
  /// [side] over the piece's x range lies inside it, so a curve that stays
  /// outside it touches no note and no mark of this bar.
  final double clear;

  /// The y of the outer edge of that room. Nothing of the piece is drawn
  /// past it.
  final double limit;

  /// A tempo line's text as the bar measured it.
  final TextExtent? textExtent;

  /// What the bar has under a slur, for each slice from [from]'s to
  /// [until]'s. Empty for any other kind.
  final List<SlurGround> ground;

  @override
  bool operator ==(Object other) =>
      other is SpannerPiece &&
      other.owner == owner &&
      other.kind == kind &&
      other.from == from &&
      other.until == until &&
      other.startsHere == startsHere &&
      other.endsHere == endsHere &&
      other.side == side &&
      other.clear == clear &&
      other.limit == limit &&
      other.textExtent == textExtent &&
      _sameGround(other.ground, ground);

  @override
  int get hashCode => Object.hash(
    owner,
    kind,
    from,
    until,
    startsHere,
    endsHere,
    side,
    clear,
    limit,
    textExtent,
    Object.hashAll(ground),
  );
}

/// Whether [a] and [b] hold the same ground, slice by slice.
bool _sameGround(List<SlurGround> a, List<SlurGround> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

/// The spanner pieces of a bar, one per `SpannerSegment` on a visible
/// staff, in reservation order. Each reserves its room in the skyline of
/// its staff. [curveSideOf] gives the side of each slur and trill line.
List<SpannerPiece> spannerPieces(
  MeasureView view,
  List<Skyline> skylines,
  Map<EventId, PlacedChord> chords, {
  required List<Moment> times,
  required List<double> xs,
  required List<SliceReach> reach,
  required EngravingStyle style,
  required TextMeasurer text,
  required Side Function(Spanner) curveSideOf,
}) {
  final segments = <(SpannerSegment, int)>[];
  for (final segment in view.spanners) {
    final staff = view.staves.indexWhere(
      (staff) => staff.source.staff == segment.spanner.staff,
    );
    if (staff >= 0) {
      segments.add((segment, staff));
    }
  }
  final order = [
    for (var i = 0; i < segments.length; i++)
      (_rank(segments[i].$1.spanner.kind), i),
  ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  return [
    for (final (_, index) in order)
      _piece(
        segments[index].$1,
        skylines[segments[index].$2],
        chords,
        side: _sideOf(segments[index].$1.spanner, curveSideOf),
        dynamics: [
          ...view.staves[segments[index].$2].source.directions
              .whereType<DynamicMark>(),
        ],
        staff: segments[index].$2,
        barLength: view.column.length,
        times: times,
        xs: xs,
        reach: reach,
        style: style,
        text: text,
      ),
  ];
}

/// The reservation order of the kinds.
int _rank(SpannerKind kind) => switch (kind) {
  Slur() => 0,
  Hairpin() => 1,
  OctaveLine() => 2,
  PedalLine() => 3,
  TrillLine() => 4,
  TempoLine() => 5,
  Glissando() => 6,
};

SpannerPiece _piece(
  SpannerSegment segment,
  Skyline sky,
  Map<EventId, PlacedChord> chords, {
  required Side side,
  required List<DynamicMark> dynamics,
  required int staff,
  required Length barLength,
  required List<Moment> times,
  required List<double> xs,
  required List<SliceReach> reach,
  required EngravingStyle style,
  required TextMeasurer text,
}) {
  final spanner = segment.spanner;
  final kind = spanner.kind;
  final s = side == Side.above ? -1.0 : 1.0;
  final start = pieceStart(segment);
  final end = pieceEnd(segment, barLength);
  final startChord = start.event == null ? null : chords[start.event];
  final endChord = end.event == null ? null : chords[end.event];
  double free(double x0, double x1) =>
      sky.free(side, math.min(x0, x1), math.max(x0, x1));
  void reserve(double x0, double x1, double clear, double limit) =>
      sky.reserve(side, x0, x1, clear: clear, limit: limit);

  SpannerPiece piece({
    required BarAnchor from,
    required BarAnchor until,
    required double clear,
    required double limit,
    TextExtent? textExtent,
    List<SlurGround> ground = const [],
  }) => SpannerPiece(
    owner: SpannerOwner(spanner.id),
    kind: kind,
    from: from,
    until: until,
    startsHere: segment.startsHere,
    endsHere: segment.endsHere,
    side: side,
    clear: clear,
    limit: limit,
    textExtent: textExtent,
    ground: ground,
  );

  switch (kind) {
    case Slur():
      final (slice: fromSlice, dx: fromDx) = _lineStart(
        start,
        startChord,
        times,
      );
      final untilSlice = endChord?.slice ?? times.indexOf(end.at);
      final untilDx = endChord == null ? 0.0 : _centre(endChord.plan);
      final x0 = xs[fromSlice] + fromDx;
      final x1 = xs[untilSlice] + untilDx;
      Box? headsOf(PlacedChord? chord) =>
          chord?.plan.headsBox.shift(xs[chord.slice], 0);
      final ends = [?headsOf(startChord), ?headsOf(endChord)];
      // An end stands clear of its chord's whole heads box, which reaches
      // past the head's centre to a stem on its far side. The room covers
      // both boxes, so no end lies past its limit.
      final clear = free(
        ends.fold(math.min(x0, x1), (x, box) => math.min(x, box.left)),
        ends.fold(math.max(x0, x1), (x, box) => math.max(x, box.right)),
      );
      // Thick ink at an end can need more room than the arc does.
      final ink = _inset(kind, style.font.defaults);
      final limit = clear + s * math.max(slurRise, _slurGap + ink);
      double dy(PlacedChord? chord) {
        final heads = headsOf(chord);
        return heads == null
            ? clear + s * _slurGap
            : free(heads.left, heads.right) + s * _slurGap;
      }

      final from = (
        slice: fromSlice,
        dx: fromDx,
        staff: staff,
        dy: dy(startChord),
      );
      final until = (
        slice: untilSlice,
        dx: untilDx,
        staff: staff,
        dy: dy(endChord),
      );
      final ground = _groundOf(
        sky,
        side,
        fromSlice: fromSlice,
        untilSlice: untilSlice,
        from: segment.startsHere ? x0 : null,
        until: segment.endsHere ? x1 : null,
        xs: xs,
        reach: reach,
      );
      reserve(x0, x1, clear, limit);
      return piece(
        from: from,
        until: until,
        clear: clear,
        limit: limit,
        ground: ground,
      );
    case Glissando():
      final from = startChord == null
          ? (
              slice: times.indexOf(start.at),
              dx: 0.0,
              staff: staff,
              dy: yOfStep(4),
            )
          : (
              slice: startChord.slice,
              dx: startChord.plan.headsBox.right + _tieGap,
              staff: staff,
              dy: _middle(startChord.plan.headBoxes[segment.startNote]!),
            );
      final until = endChord == null
          ? (
              slice: times.indexOf(end.at),
              dx: 0.0,
              staff: staff,
              dy: yOfStep(4),
            )
          : (
              slice: endChord.slice,
              dx: endChord.plan.headsBox.left - _tieGap,
              staff: staff,
              dy: _middle(endChord.plan.headBoxes[segment.endNote]!),
            );
      return piece(from: from, until: until, clear: from.dy, limit: from.dy);
    case Hairpin() || OctaveLine() || PedalLine() || TrillLine() || TempoLine():
      final extent = kind is TempoLine
          ? text.measure(kind.text, style.specOf(TextRole.expression))
          : null;
      final room = _roomOf(kind, style, extent)!;
      // A hairpin starts after a dynamic at its start and stops before one
      // at its end, so it can share the dynamic's line.
      DynamicMark? beside(Moment at) =>
          kind is Hairpin ? _dynamicAt(dynamics, at, kind) : null;
      var (slice: fromSlice, dx: fromDx) = _lineStart(
        start,
        startChord,
        times,
      );
      if (segment.startsHere) {
        fromDx = _startPast(beside(start.at), fromDx, style, text);
      }
      final untilSlice = segment.endsHere
          ? endChord?.slice ?? times.indexOf(end.at)
          : times.length - 1;
      var untilDx = endChord != null
          ? _centre(endChord.plan)
          : segment.endsHere
          ? -_endPad
          : 0.0;
      if (segment.endsHere) {
        untilDx = _endBefore(beside(end.at), untilDx, style, text);
      }
      final x0 = xs[fromSlice] + fromDx;
      final x1 = xs[untilSlice] + untilDx;
      final clear = free(x0, x1);
      final limit = clear + s * (_lineGap + room.bottom - room.top);
      reserve(x0, x1, clear, limit);
      return piece(
        from: (slice: fromSlice, dx: fromDx, staff: staff, dy: clear),
        until: (slice: untilSlice, dx: untilDx, staff: staff, dy: clear),
        clear: clear,
        limit: limit,
        textExtent: extent,
      );
  }
}

/// What [sky] has on [side] at each slice from [fromSlice] to [untilSlice]
/// and between them. The outline starts at [from] and ends at [until]
/// where the slur does, and takes the whole of its first or last slice
/// otherwise.
List<SlurGround> _groundOf(
  Skyline sky,
  Side side, {
  required int fromSlice,
  required int untilSlice,
  required double? from,
  required double? until,
  required List<double> xs,
  required List<SliceReach> reach,
}) {
  final edges = <double>[];
  for (var slice = fromSlice; slice <= untilSlice; slice++) {
    final left = slice == fromSlice && from != null
        ? from
        : xs[slice] - reach[slice].left;
    final right = slice == untilSlice && until != null
        ? until
        : xs[slice] + reach[slice].right;
    final start = edges.isEmpty ? left : math.max(left, edges.last);
    edges
      ..add(start)
      ..add(math.max(right, start));
  }
  if (edges.isEmpty) {
    return const [];
  }
  final frees = sky.frees(side, edges);
  return [
    for (var slice = fromSlice; slice <= untilSlice; slice++)
      (
        left: edges[2 * (slice - fromSlice)] - xs[slice],
        right: edges[2 * (slice - fromSlice) + 1] - xs[slice],
        at: frees[2 * (slice - fromSlice)],
        after: frees[math.min(2 * (slice - fromSlice) + 1, frees.length - 1)],
      ),
  ];
}

/// Where a piece starts in its bar, as its slice and the offset from that
/// slice's line, from where [pieceStart] put it and the [chord] it anchors
/// on. A piece anchored on a chord starts at the chord's centre. The others
/// start on the line.
({int slice, double dx}) _lineStart(
  ({Moment at, EventId? event}) start,
  PlacedChord? chord,
  List<Moment> times,
) => (
  slice: chord?.slice ?? times.indexOf(start.at),
  dx: chord == null ? 0.0 : _centre(chord.plan),
);

/// The side every piece of [spanner] reserves on and is drawn on.
Side _sideOf(Spanner spanner, Side Function(Spanner) curveSideOf) =>
    switch (spanner.kind) {
      Slur() || TrillLine() => curveSideOf(spanner),
      OctaveLine(:final shift) => shift.octaves > 0 ? Side.above : Side.below,
      Hairpin(:final above) => above ? Side.above : Side.below,
      PedalLine() => Side.below,
      TempoLine() || Glissando() => Side.above,
    };

/// The x of the middle of a chord's heads against its slice line.
double _centre(ChordPlan plan) =>
    (plan.headsBox.left + plan.headsBox.right) / 2;

/// The vertical extent of everything a line of [kind] can draw, from its
/// baseline. Every piece of the kind reserves it, so a continuation's
/// restated glyph has room too.
({double top, double bottom})? _roomOf(
  SpannerKind kind,
  EngravingStyle style,
  TextExtent? extent,
) {
  final font = style.font;
  final defaults = font.defaults;
  switch (kind) {
    case Slur() || Glissando():
      return null;
    case Hairpin(:final above):
      // Away from the staff it keeps room for a dynamic moved onto the line.
      final half = (_hairpinOpening + defaults.hairpinThickness) / 2;
      return above
          ? (top: -math.max(half, dynamicRise(font)), bottom: half)
          : (top: -half, bottom: math.max(half, dynamicDepth(font)));
    case OctaveLine(:final shift):
      return _glyphRoom(font, [
        _octaveGlyph(shift),
        Glyph.octaveParensLeft,
        Glyph.octaveParensRight,
      ], lineThickness: defaults.octaveLineThickness);
    case PedalLine():
      return _glyphRoom(font, [
        Glyph.keyboardPedalPed,
      ], lineThickness: defaults.pedalLineThickness);
    case TrillLine():
      return _glyphRoom(font, [Glyph.ornamentTrill, Glyph.wiggleTrill]);
    case TempoLine():
      return (top: -extent!.ascent, bottom: extent.descent);
  }
}

/// The vertical union of [glyphs] on one baseline, and of a line
/// [lineThickness] thick on it.
({double top, double bottom}) _glyphRoom(
  SmuflFont font,
  List<Glyph> glyphs, {
  double lineThickness = 0,
}) {
  var top = -lineThickness / 2;
  var bottom = lineThickness / 2;
  for (final glyph in glyphs) {
    top = math.min(top, font[glyph].box.top);
    bottom = math.max(bottom, font[glyph].box.bottom);
  }
  return (top: top, bottom: bottom);
}

Glyph _octaveGlyph(OctaveShift shift) => switch (shift) {
  OctaveShift.up8 => Glyph.ottavaAlta,
  OctaveShift.down8 => Glyph.ottavaBassaVb,
  OctaveShift.up15 => Glyph.quindicesimaAlta,
  OctaveShift.down15 => Glyph.quindicesimaBassaMb,
  OctaveShift.up22 => Glyph.ventiduesimaAlta,
  OctaveShift.down22 => Glyph.ventiduesimaBassaMb,
};

/// The glyphs a line of [kind] starts with at its own start. A tempo line
/// starts with text instead.
List<Glyph> _startGlyphs(SpannerKind kind) => switch (kind) {
  OctaveLine(:final shift) => [_octaveGlyph(shift)],
  PedalLine() => const [Glyph.keyboardPedalPed],
  TrillLine() => const [Glyph.ornamentTrill],
  Slur() || Hairpin() || TempoLine() || Glissando() => const [],
};

/// The glyphs a line of [kind] restates when it continues onto a new system.
List<Glyph> _restatedGlyphs(SpannerKind kind) => switch (kind) {
  OctaveLine(:final shift) => [
    Glyph.octaveParensLeft,
    _octaveGlyph(shift),
    Glyph.octaveParensRight,
  ],
  Slur() ||
  Hairpin() ||
  PedalLine() ||
  TrillLine() ||
  TempoLine() ||
  Glissando() => const [],
};

/// Where the piece of [segment] starts in its bar, and on which event.
///
/// A segment's `to` is already `Score.endOf` its spanner.
({Moment at, EventId? event}) pieceStart(SpannerSegment segment) {
  if (!segment.startsHere) {
    return (at: Moment.zero, event: null);
  }
  final on = segment.startsOn;
  return (at: on?.onset ?? segment.from, event: on?.event.id);
}

/// Where the piece of [segment] ends in its bar, and on which event.
({Moment at, EventId? event}) pieceEnd(
  SpannerSegment segment,
  Length barLength,
) {
  if (!segment.endsHere) {
    return (at: Moment.zero + barLength, event: null);
  }
  final on = segment.endsOn;
  return (at: on?.onset ?? segment.to, event: on?.event.id);
}

/// The spanners of one system.
///
/// Pieces of one spanner in consecutive bars form one run. A run starts at
/// its first piece's `from` when that piece `startsHere`, else at [left],
/// and ends at its last piece's `until` when that piece `endsHere`, else
/// at [right] of its staff. On a line laid out in play order, a run that
/// the bar before or after it does not carry on, where the line leaves the
/// order of the page, is cut at that bar's own edge instead: after the
/// barline before it, or before its end barline.
///
/// A line is straight across its run, at the outermost baseline its pieces
/// ask for, which is inside the room every one of them reserved or further
/// out and never past the system's band. Every x stays inside [left] to
/// [right] of its staff, and a cut end stops inside them by its ink's half
/// thickness.
List<Drawable> placeSpanners(
  List<Framed<List<SpannerPiece>>> bars, {
  required double left,
  required List<double> right,
  required EngravingStyle style,
  Map<SpannerOwner, double> lines = const {},
}) => [
  for (final run in _runs(bars))
    for (final drawable in _placeRun(
      run,
      left: _cutAfter(run.first, bars.first) ? run.first.frame.left : left,
      right: _cutBefore(run.last, bars.last)
          ? run.last.frame.barline
          : right[run.first.piece.from.staff],
      style: style,
      line: lines[run.first.piece.owner],
    ))
      drawable.onStaff(run.first.frame.staffAt(run.first.piece.from.staff)),
];

/// How far a dynamic, the words on its baseline or a hairpin may reach above
/// and below the line they share.
({double rise, double depth}) dynamicLineRoom(
  EngravingStyle style,
  TextMeasurer text,
) {
  final font = style.font;
  final half = (_hairpinOpening + font.defaults.hairpinThickness) / 2;
  final words = text.measure('f', style.specOf(TextRole.expression));
  final middle = dynamicMiddle(font);
  return (
    rise: [half, dynamicRise(font), words.ascent + middle].reduce(math.max),
    depth: [half, dynamicDepth(font), words.descent - middle].reduce(math.max),
  );
}

/// How far [room] about a line on [side] reaches away from the staff.
double _outward(({double top, double bottom}) room, Side side) =>
    side == Side.above ? room.top : room.bottom;

/// The line each hairpin of a system is drawn on, and how far each dynamic
/// moves to stand on it, as Verovio does. Positive is down.
///
/// A hairpin joins the dynamics at the slice it starts at, at the slice it
/// ends at and at the slice after that, where its last note ends when
/// nothing else starts on the staff before. A slice at the bar's end is
/// the next bar's first. A hairpin that starts where another ends joins
/// that one. Every
/// hairpin and dynamic so joined, on one side of one staff, shares the line
/// of the one that lies farthest from it: a hairpin's middle, a dynamic's
/// [dynamicMiddle]. Nothing comes nearer the notes.
/// A dynamic joined to no hairpin stays where its bar put it, and so does a
/// whole group with a dynamic above under a chord symbol, which it would
/// otherwise move into.
///
/// [bars] are the system's units in order, null for a multi-measure rest,
/// which joins nothing across it. `dynamicShift` takes a bar's index in
/// them and one of its items.
({
  Map<SpannerOwner, double> hairpins,
  double Function(int, BarItem) dynamicShift,
})
alignDynamics(List<Framed<BarLayout>?> bars, {required EngravingStyle style}) {
  final middle = dynamicMiddle(style.font);
  final parent = <Object, Object>{};
  Object find(Object node) {
    var root = node;
    while (parent[root] != null && parent[root] != root) {
      root = parent[root]!;
    }
    return root;
  }

  void join(Object a, Object b) => parent[find(a)] = find(b);

  final chorded = <(int, int, int)>{
    for (final (index, bar) in bars.indexed)
      for (final item in bar?.of.items ?? const <BarItem>[])
        if (item.drawable.ink == InkRole.chordSymbol)
          (index, item.slice, item.staff),
  };
  // A dynamic has no owner, so equal ones differ only by their bar.
  final dynamicYs = <(int, BarItem), ({double y, Side side})>{};
  for (final (index, bar) in bars.indexed) {
    if (bar == null) {
      continue;
    }
    for (final item in bar.of.items) {
      if (item.drawable case GlyphDraw(:final origin, ink: InkRole.dynamics)) {
        final side = origin.y < staffHeight / 2 ? Side.above : Side.below;
        dynamicYs[(index, item)] = (
          y: origin.y + bar.frame.tops[item.staff] + middle,
          side: side,
        );
        join((index, item), (index, item.slice, item.staff, side));
      }
    }
  }
  final runs = _runs([
    for (final bar in bars.nonNulls) (of: bar.of.spanners, frame: bar.frame),
  ]).where((run) => run.first.piece.kind is Hairpin).toList();
  final indexOf = {
    for (final (index, bar) in bars.indexed)
      if (bar != null) bar.frame: index,
  };
  final centres = <SpannerOwner, ({double y, Side side})>{};
  for (final run in runs) {
    final first = run.first;
    final last = run.last;
    final owner = first.piece.owner;
    final staff = first.piece.from.staff;
    final side = first.piece.side;
    centres[owner] = (y: _hairpinCentre(run, style), side: side);
    if (first.piece.startsHere) {
      join(owner, (indexOf[first.frame]!, first.piece.from.slice, staff, side));
    }
    if (last.piece.endsHere) {
      final index = indexOf[last.frame]!;
      final end = last.frame.xs.length - 1;
      for (final slice in {
        last.piece.until.slice,
        last.piece.until.slice + 1,
      }) {
        join(
          owner,
          slice < end
              ? (index, slice, staff, side)
              : (index + 1, 0, staff, side),
        );
      }
    }
  }
  final lines = <Object, double>{};
  void outward(Object member, ({double y, Side side}) at) => lines.update(
    find(member),
    (line) =>
        at.side == Side.above ? math.min(line, at.y) : math.max(line, at.y),
    ifAbsent: () => at.y,
  );
  centres.forEach(outward);
  dynamicYs.forEach(outward);
  final blocked = {
    for (final MapEntry(:key, :value) in dynamicYs.entries)
      if (value.side == Side.above &&
          chorded.contains((key.$1, key.$2.slice, key.$2.staff)))
        find(key),
  };
  final held = {
    for (final owner in centres.keys) find(owner),
  }.difference(blocked);
  final shifts = {
    for (final MapEntry(:key, :value) in dynamicYs.entries)
      if (held.contains(find(key))) key: lines[find(key)]! - value.y,
  };
  // The words of a mark move with its signs, whose line they share.
  final ofMark = {
    for (final MapEntry(key: (bar, item), value: shift) in shifts.entries)
      (bar, item.staff, item.slice, item.mark): shift,
  };
  return (
    hairpins: {
      for (final MapEntry(key: owner, value: own) in centres.entries)
        owner: held.contains(find(owner)) ? lines[find(owner)]! : own.y,
    },
    // Assembly asks for every item, so only a dynamic is looked up.
    dynamicShift: (bar, item) => item.drawable.ink == InkRole.dynamics
        ? ofMark[(bar, item.staff, item.slice, item.mark)] ?? 0
        : 0,
  );
}

/// The middle of the hairpin of [run] as [_placeRun] draws it on its own,
/// at the outermost room its pieces reserved.
double _hairpinCentre(List<_Placed> run, EngravingStyle style) {
  final first = run.first.piece;
  final limit = run
      .map((placed) => placed.piece.limit)
      .reduce(first.side == Side.above ? math.min : math.max);
  final room = _roomOf(first.kind, style, null)!;
  final top = run.first.frame.tops[first.from.staff];
  return limit + top - _outward(room, first.side);
}

typedef _Placed = ({SpannerPiece piece, BarFrame frame});

/// Whether [first], a run's first piece, carries on a spanner that the bar
/// before it on the system does not, which only a line in play order makes.
bool _cutAfter(_Placed first, Framed<List<SpannerPiece>> systemFirst) =>
    !first.piece.startsHere && !identical(first.frame, systemFirst.frame);

/// Whether [last], a run's last piece, leaves for a bar that does not carry
/// it on before the system's end, which only a line in play order makes.
bool _cutBefore(_Placed last, Framed<List<SpannerPiece>> systemLast) =>
    !last.piece.endsHere && !identical(last.frame, systemLast.frame);

/// The pieces of [bars] grouped by spanner. A piece continues the run of
/// the same spanner in the bar before, unless it starts the spanner, and
/// starts one otherwise.
List<List<_Placed>> _runs(List<Framed<List<SpannerPiece>>> bars) {
  final runs = <List<_Placed>>[];
  var open = <SpannerOwner, List<_Placed>>{};
  for (final (:of, :frame) in bars) {
    final next = <SpannerOwner, List<_Placed>>{};
    for (final piece in of) {
      final run = piece.startsHere
          ? <_Placed>[]
          : open[piece.owner] ?? <_Placed>[];
      if (run.isEmpty) {
        runs.add(run);
      }
      run.add((piece: piece, frame: frame));
      next[piece.owner] = run;
    }
    open = next;
  }
  return runs;
}

List<Drawable> _placeRun(
  List<_Placed> run, {
  required double left,
  required double right,
  required EngravingStyle style,
  double? line,
}) {
  final first = run.first;
  final last = run.last;
  final piece = first.piece;
  final kind = piece.kind;
  final owner = piece.owner;
  final side = piece.side;
  final font = style.font;
  final defaults = font.defaults;
  final top = first.frame.tops[piece.from.staff];

  final inset = _inset(kind, defaults);
  final lo = left + inset;
  final hi = math.max(lo, right - inset);
  double within(double x) => math.max(lo, math.min(hi, x));
  final startX = within(
    piece.startsHere
        ? first.frame.hold(first.frame.at(piece.from).x, (
            start: 0,
            end: _startWidth(piece, font),
          ))
        : lo,
  );
  final endX = math.max(
    startX,
    within(last.piece.endsHere ? last.frame.at(last.piece.until).x : hi),
  );

  var limit = piece.limit;
  for (final (:piece, frame: _) in run) {
    limit = side == Side.above
        ? math.min(limit, piece.limit)
        : math.max(limit, piece.limit);
  }
  limit += top;

  switch (kind) {
    case Slur(:final dashed):
      return [
        slurOver(
          SpPoint(startX, first.frame.at(piece.from).y),
          SpPoint(endX, last.frame.at(last.piece.until).y),
          side: side,
          rise: slurRise,
          limit: limit,
          under: [
            for (final (:piece, :frame) in run)
              ..._obstacles(piece, frame, top),
          ],
          fromCut: !piece.startsHere,
          toCut: !last.piece.endsHere,
          endThickness: defaults.slurEndpointThickness,
          midThickness: defaults.slurMidpointThickness,
          owner: owner,
          dashed: dashed,
        ),
      ];
    case Glissando():
      return [
        LineDraw(
          SpPoint(startX, first.frame.at(piece.from).y),
          SpPoint(endX, last.frame.at(last.piece.until).y),
          thickness: defaults.stemThickness,
          ink: InkRole.glissando,
          owner: owner,
        ),
      ];
    case Hairpin(:final crescendo):
      final room = _roomOf(kind, style, null)!;
      final centre = line ?? limit - _outward(room, side);
      double half({required bool point, required bool cut}) => cut
          ? _hairpinOpening / 4
          : point
          ? 0.0
          : _hairpinOpening / 2;
      final startHalf = half(point: crescendo, cut: !piece.startsHere);
      final endHalf = half(point: !crescendo, cut: !last.piece.endsHere);
      return [
        for (final sign in const [-1, 1])
          LineDraw(
            SpPoint(startX, centre + sign * startHalf),
            SpPoint(endX, centre + sign * endHalf),
            thickness: defaults.hairpinThickness,
            ink: InkRole.hairpin,
            owner: owner,
          ),
      ];
    case OctaveLine():
      final room = _roomOf(kind, style, null)!;
      final baseline = _baselineOf(room, side, limit);
      final (glyphs, edge) = _glyphRow(
        piece.startsHere ? _startGlyphs(kind) : _restatedGlyphs(kind),
        x: startX,
        baseline: baseline,
        font: font,
        ink: InkRole.octaveLine,
        owner: owner,
      );
      final lineY = baseline + (room.top + room.bottom) / 2;
      final lineStart = edge + _startGap;
      return [
        ...glyphs,
        if (lineStart < endX)
          LineDraw(
            SpPoint(lineStart, lineY),
            SpPoint(endX, lineY),
            thickness: defaults.octaveLineThickness,
            ink: InkRole.octaveLine,
            dash: LineDash.dashed,
            owner: owner,
          ),
        if (last.piece.endsHere)
          LineDraw(
            SpPoint(endX, lineY),
            SpPoint(
              endX,
              baseline + (side == Side.above ? room.bottom : room.top),
            ),
            thickness: defaults.octaveLineThickness,
            ink: InkRole.octaveLine,
            owner: owner,
          ),
      ];
    case PedalLine():
      final room = _roomOf(kind, style, null)!;
      final baseline = _baselineOf(room, side, limit);
      var lineStart = startX;
      final glyphs = <GlyphDraw>[];
      if (piece.startsHere) {
        final (row, edge) = _glyphRow(
          _startGlyphs(kind),
          x: startX,
          baseline: baseline,
          font: font,
          ink: InkRole.pedal,
          owner: owner,
        );
        glyphs.addAll(row);
        lineStart = edge + _startGap;
      }
      return [
        ...glyphs,
        if (lineStart < endX)
          LineDraw(
            SpPoint(lineStart, baseline),
            SpPoint(endX, baseline),
            thickness: defaults.pedalLineThickness,
            ink: InkRole.pedal,
            owner: owner,
          ),
        if (last.piece.endsHere)
          LineDraw(
            SpPoint(endX, baseline),
            SpPoint(endX, baseline + room.top),
            thickness: defaults.pedalLineThickness,
            ink: InkRole.pedal,
            owner: owner,
          ),
      ];
    case TrillLine():
      final room = _roomOf(kind, style, null)!;
      final baseline = _baselineOf(room, side, limit);
      var runStart = startX;
      final glyphs = <GlyphDraw>[];
      if (piece.startsHere) {
        final (row, edge) = _glyphRow(
          _startGlyphs(kind),
          x: startX,
          baseline: baseline,
          font: font,
          ink: InkRole.ornament,
          owner: owner,
        );
        glyphs.addAll(row);
        runStart = edge + _startGap;
      }
      final wiggle = font[Glyph.wiggleTrill];
      runStart = math.max(runStart, left - wiggle.box.left);
      final count =
          ((endX - runStart - wiggle.box.right) / wiggle.advance).floor() + 1;
      return [
        ...glyphs,
        if (count >= 1)
          GlyphRunDraw(
            Glyph.wiggleTrill,
            from: SpPoint(runStart, baseline),
            to: SpPoint(runStart + count * wiggle.advance, baseline),
            count: count,
            bounds: Box(
              runStart + wiggle.box.left,
              baseline + wiggle.box.top,
              runStart + (count - 1) * wiggle.advance + wiggle.box.right,
              baseline + wiggle.box.bottom,
            ),
            ink: InkRole.ornament,
            owner: owner,
          ),
      ];
    case TempoLine(:final text):
      final extent = piece.textExtent!;
      final baseline = limit + extent.ascent;
      var lineStart = startX;
      TextDraw? label;
      if (piece.startsHere && text.isNotEmpty) {
        label = TextDraw(
          text,
          SpPoint(startX, baseline),
          spec: style.specOf(TextRole.expression),
          bounds: extent.boxAt(startX, baseline),
          ink: InkRole.tempo,
          owner: owner,
        );
        lineStart = startX + extent.width + _startGap;
      }
      final lineY = baseline - extent.ascent / 2;
      return [
        ?label,
        if (lineStart < endX)
          LineDraw(
            SpPoint(lineStart, lineY),
            SpPoint(endX, lineY),
            thickness: defaults.octaveLineThickness,
            ink: InkRole.tempo,
            dash: LineDash.dashed,
            owner: owner,
          ),
      ];
  }
}

/// What [piece]'s bar has under a slur, at the x [frame] gives its slices,
/// on the staff whose top line is at [top].
Iterable<SlurObstacle> _obstacles(
  SpannerPiece piece,
  BarFrame frame,
  double top,
) sync* {
  final ground = piece.ground;
  for (final (index, here) in ground.indexed) {
    final x = frame.xs[piece.from.slice + index];
    yield (left: x + here.left, right: x + here.right, edge: top + here.at);
    if (index + 1 < ground.length) {
      yield (
        left: x + here.right,
        right: frame.xs[piece.from.slice + index + 1] + ground[index + 1].left,
        edge: top + here.after,
      );
    }
  }
}

/// Half the thickness of a run's ink, which a cut end stays inside the
/// band by.
double _inset(SpannerKind kind, EngravingDefaults defaults) => switch (kind) {
  Slur() =>
    (defaults.slurMidpointThickness + defaults.slurEndpointThickness) / 2,
  Glissando() => defaults.stemThickness / 2,
  Hairpin() => defaults.hairpinThickness / 2,
  OctaveLine() || TempoLine() => defaults.octaveLineThickness / 2,
  PedalLine() => defaults.pedalLineThickness / 2,
  TrillLine() => 0,
};

/// The width of what the line of [piece] starts with, which a squeezed bar
/// holds inside it. 0 for a kind that starts with nothing.
double _startWidth(SpannerPiece piece, SmuflFont font) => switch (piece.kind) {
  TempoLine() => piece.textExtent!.width,
  OctaveLine() ||
  PedalLine() ||
  TrillLine() => _rowWidth(_startGlyphs(piece.kind), font),
  Slur() || Glissando() || Hairpin() => 0,
};

/// The baseline that puts [room]'s outer edge at [limit].
double _baselineOf(
  ({double top, double bottom}) room,
  Side side,
  double limit,
) => side == Side.above ? limit - room.top : limit - room.bottom;

/// The width of [glyphs] laid out by their advances, to the right edge of
/// the last one's ink.
double _rowWidth(List<Glyph> glyphs, SmuflFont font) {
  var width = 0.0;
  for (final (index, glyph) in glyphs.indexed) {
    final metrics = font[glyph];
    width += index == glyphs.length - 1 ? metrics.box.right : metrics.advance;
  }
  return width;
}

/// [glyphs] laid out by their advances from [x] on [baseline], and the
/// right edge of their ink. The bar made room for the row where it starts,
/// through [lineStartReach] or [arrivingRoom], so nothing moves it.
(List<GlyphDraw>, double) _glyphRow(
  List<Glyph> glyphs, {
  required double x,
  required double baseline,
  required SmuflFont font,
  required InkRole ink,
  required Owner owner,
}) {
  var at = x;
  final row = <GlyphDraw>[];
  for (final glyph in glyphs) {
    final metrics = font[glyph];
    final origin = SpPoint(at, baseline);
    row.add(glyphAt(font, glyph, origin, ink: ink, owner: owner));
    at += metrics.advance;
  }
  return (row, row.last.bounds.right);
}

/// A bar under a volta bracket.
typedef VoltaStub = ({
  /// "1.", "1, 2." and so on, from `Volta.endings`.
  String label,

  /// The label as the bar measured it.
  TextExtent extent,

  /// From `MeasureView.voltaStarts`. The bracket's left hook and label go
  /// here.
  bool starts,

  bool ends,

  /// From `Volta.open`. No right hook where the bracket ends.
  bool open,

  /// The y of the bracket's line from the top staff's top line, clear of
  /// everything else the bar has above that staff.
  double dy,

  /// How far the hooks reach down from the line. Enough for the label.
  double hook,
});

/// The label of a volta, "1.", "1, 2." and so on, as the bar measured it.
typedef VoltaLabel = ({String text, TextExtent extent});

/// The label of the volta [view] is under, or null when it is under none.
VoltaLabel? voltaLabel(
  MeasureView view,
  EngravingStyle style,
  TextMeasurer text,
) {
  final volta = view.column.volta;
  if (volta == null) {
    return null;
  }
  final label = '${volta.endings.join(', ')}.';
  return (
    text: label,
    extent: text.measure(label, style.specOf(TextRole.volta)),
  );
}

/// The least width of the bar a volta starts in that holds [label] between
/// the bracket's hooks, or 0 when no volta starts in [view]. The bracket of
/// a volta one bar long ends with the bar, so the label has no other room.
double voltaLabelRoom(MeasureView view, VoltaLabel? label) =>
    label == null || !view.voltaStarts ? 0 : label.extent.width + 2 * _voltaPad;

/// The bar's volta stub, or null when [label] is null, which is when the
/// bar is under no volta. Reserves the bracket and its label above [top],
/// outside everything placed before and outside the bar's heads, which
/// reach [headAbove] above the staff and are not in the skyline. [left] is
/// the bar's content start in bar space.
VoltaStub? voltaStub(
  MeasureView view,
  Skyline top, {
  required List<double> xs,
  required double left,
  required double headAbove,
  required VoltaLabel? label,
  required EngravingStyle style,
}) {
  if (label == null) {
    return null;
  }
  final extent = label.extent;
  final hook = math.max(
    _voltaHook,
    extent.ascent + extent.descent + 2 * _voltaPad,
  );
  final free = math.min(top.freeAbove(left, xs.last), -headAbove);
  final dy = free - _lineGap - hook;
  top.add(
    Box(
      left,
      dy - style.font.defaults.repeatEndingLineThickness / 2,
      xs.last,
      free,
    ),
  );
  return (
    label: label.text,
    extent: extent,
    starts: view.voltaStarts,
    ends: view.voltaEnds,
    open: view.column.volta!.open,
    dy: dy,
    hook: hook,
  );
}

/// The volta brackets of one system, above its top staff.
List<Drawable> placeVoltas(
  List<Framed<VoltaStub?>> bars, {
  required EngravingStyle style,
}) {
  final thickness = style.font.defaults.repeatEndingLineThickness;
  final drawables = <Drawable>[];
  var bracket = <Framed<VoltaStub>>[];

  void close() {
    if (bracket.isEmpty) {
      return;
    }
    final first = bracket.first;
    final last = bracket.last;
    final x0 = first.frame.left;
    final x1 = last.frame.barline;
    final staff = first.frame.staffAt(0);
    final dy =
        first.frame.tops.first +
        bracket.map((bar) => bar.of.dy).reduce(math.min);
    drawables.add(
      LineDraw(
        SpPoint(x0, dy),
        SpPoint(x1, dy),
        thickness: thickness,
        ink: InkRole.volta,
        staff: staff,
      ),
    );
    if (first.of.starts) {
      final hookX = x0 + thickness / 2;
      drawables.add(
        LineDraw(
          SpPoint(hookX, dy),
          SpPoint(hookX, dy + first.of.hook),
          thickness: thickness,
          ink: InkRole.volta,
          staff: staff,
        ),
      );
      final extent = first.of.extent;
      final x = x0 + _voltaPad;
      final baseline = dy + _voltaPad + extent.ascent;
      drawables.add(
        TextDraw(
          first.of.label,
          SpPoint(x, baseline),
          spec: style.specOf(TextRole.volta),
          bounds: extent.boxAt(x, baseline),
          ink: InkRole.volta,
          staff: staff,
        ),
      );
    }
    if (last.of.ends && !last.of.open) {
      final hookX = x1 - thickness / 2;
      drawables.add(
        LineDraw(
          SpPoint(hookX, dy),
          SpPoint(hookX, dy + last.of.hook),
          thickness: thickness,
          ink: InkRole.volta,
          staff: staff,
        ),
      );
    }
    bracket = [];
  }

  for (final (:of, :frame) in bars) {
    if (of == null) {
      close();
      continue;
    }
    if (of.starts) {
      close();
    }
    bracket.add((of: of, frame: frame));
  }
  close();
  return drawables;
}

/// The crescent from [from] to [to], bulging to [side].
///
/// The arc's rise grows with its length up to [rise]. It is then raised
/// until the middle half of the curve lies outside [clear], and clamped so
/// its outer edge never passes [limit]. Both are a y in the points' space.
/// [clear] is the inner edge of the room the bars under the curve reserved,
/// and [limit] its outer edge.
CurveDraw curveBetween(
  SpPoint from,
  SpPoint to, {
  required Side side,
  required double rise,
  required double clear,
  required double limit,
  required double endThickness,
  required double midThickness,
  required InkRole ink,
  required Owner owner,
  bool dashed = false,
}) {
  final s = side == Side.above ? -1.0 : 1.0;
  double o(double y) => s * y;
  final allowance = (midThickness + endThickness) / 2;
  final span = (to.x - from.x).abs();
  double base(double t) {
    final u = 1 - t;
    return (u * u * u + 3 * u * u * t) * from.y +
        (3 * u * t * t + t * t * t) * to.y;
  }

  final d0 = math.min(rise, span / 4) / _pull(0.5);
  final dClear = math.max(
    0,
    (o(clear) + allowance - math.min(o(base(0.25)), o(base(0.75)))) /
        _pull(0.25),
  );
  final dMax = math.max(
    0,
    (o(limit) - allowance - math.max(o(from.y), o(to.y))) / _pull(0.5),
  );
  final d = math.min(math.max(d0, dClear), dMax);
  return CurveDraw(
    start: from,
    control1: SpPoint(from.x + (to.x - from.x) / 4, from.y + s * d),
    control2: SpPoint(from.x + 3 * (to.x - from.x) / 4, to.y + s * d),
    end: to,
    endThickness: endThickness,
    midThickness: midThickness,
    ink: ink,
    dashed: dashed,
    owner: owner,
  );
}

/// How far the curve at [t] moves when both control points move one unit,
/// `3t(1 - t)`. It peaks at the middle and is least over the middle half at
/// its ends.
double _pull(double t) => 3 * t * (1 - t);
