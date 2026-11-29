/// Building one system from its plan. Not exported.
library;

import '../model/model.dart';

import 'bar_layout.dart';
import 'bar_space.dart';
import 'beams.dart';
import 'breaking.dart';
import 'chords.dart';
import 'drawable.dart';
import 'geometry.dart';
import 'hit.dart';
import 'lyrics.dart';
import 'marks.dart';
import 'signatures.dart';
import 'spacing.dart';
import 'spanners.dart';
import 'style.dart';
import 'system_layout.dart';
import 'text.dart';

/// Assembles the system of [plan].
///
/// The plan already fixed the stretch, the staff tops and the height, so this
/// only places. A pure function of the plan, the style and the text
/// measurer, which measures the lyric hyphen.
SystemLayout assembleSystem(
  SystemPlan plan,
  EngravingStyle style,
  TextMeasurer text,
) {
  final spec = plan.spec;
  final units = spec.units;
  final tops = plan.staffTops;
  final frames = frameUnits(plan);
  final last = frames.last;
  final courtesy = spec.next?.heads.courtesy ?? SplitHead.none;
  final courtesyLeft = last.barline + units.last.slices.last.rod;
  final right = courtesyLeft + courtesy.after.width;
  // A stub arriving from an earlier system starts where the head glyphs end,
  // in the room `arrivingRoom` put in the system head, and so does a lyric
  // hyphen. One leaving for the next system stops before the courtesy, and
  // so do a lyric hyphen and extender. On a staff with a clef before the
  // last barline that is the content's end, and on any other staff the end
  // of that barline.
  final headEnd = frames.first.left + units.first.first.heads.system.width;
  final clefStaves = {for (final item in courtesy.before.items) item.staff};
  final leaveBy = [
    for (var staff = 0; staff < tops.length; staff++)
      clefStaves.contains(staff) ? last.right : courtesyLeft,
  ];

  final staffIds = frames.first.staves;
  final drawables = <Drawable>[
    ...placeLead(
      spec.lead,
      first: spec.first,
      tops: tops,
      staves: staffIds,
      style: style,
    ),
    ..._staffLines(plan, right: right, style: style),
  ];
  final edges = <Framed<PlacedEdges>>[];
  final singles = <({BarLayout bar, BarFrame frame})>[];
  final signatures = _Signatures(staffIds);
  void drawHead(BarHead head, double x, MeasureId measure) {
    for (final item in head.items) {
      final drawable = item.drawable
          .shift(x, tops[item.staff])
          .onStaff(staffIds[item.staff]);
      drawables.add(drawable);
      signatures.add(drawable, item.staff, measure, Moment.zero);
    }
  }

  final aligned = _alignMarks([
    for (final (index, unit) in units.indexed)
      if (unit case SingleBar(:final bar))
        (of: bar, frame: frames[index])
      else
        null,
  ], style: style);

  for (final (index, unit) in units.indexed) {
    final frame = frames[index];
    final heads = unit.first.heads;
    final head = index == 0 ? heads.system : heads.inline.after;
    edges.add((of: (edges: unit.edges, head: head.width), frame: frame));
    final measure = unit.first.measure;
    drawHead(head, frame.left, measure);
    if (index > 0) {
      drawHead(heads.inline.before, frames[index - 1].right, measure);
    }
    switch (unit) {
      case SingleBar(:final bar):
        singles.add((bar: bar, frame: frame));
        for (final item in bar.items) {
          final placed = frame.place(item);
          final down = aligned.shift(index, item);
          final drawable = down == 0 ? placed : placed.shift(0, down);
          drawables.add(drawable);
          final at = bar.slices[item.slice].at;
          signatures.add(drawable, item.staff, measure, at);
        }
        for (final beam in bar.beams) {
          final staff = frame.staffAt(beam.first.staff);
          drawables.addAll(_on(staff, placeBeam(beam, frame, style)));
        }
        for (final tuplet in bar.tuplets) {
          final staff = frame.staffAt(tuplet.first.staff);
          drawables.addAll(_on(staff, placeTuplet(tuplet, frame, style)));
        }
      case RestRun(:final bars):
        drawables.addAll(
          placeRestRun(
            bars.length,
            left: frame.xs.first,
            right: frame.right,
            tops: tops,
            staves: staffIds,
            style: style,
          ),
        );
    }
  }
  if (spec.next case final next?) {
    drawHead(courtesy.before, last.right, next.measure);
    drawHead(courtesy.after, courtesyLeft, next.measure);
  }
  drawables
    ..addAll(
      placeBarlines(edges, groups: spec.lead.groups, tops: tops, style: style),
    )
    ..addAll(
      placeTies(
        [for (final (:bar, :frame) in singles) (of: bar.ties, frame: frame)],
        left: headEnd,
        right: leaveBy,
        style: style,
      ),
    )
    ..addAll(
      placeSpanners(
        [
          for (final (:bar, :frame) in singles)
            (of: bar.spanners, frame: frame),
        ],
        left: headEnd,
        right: leaveBy,
        style: style,
        lines: aligned.hairpins,
      ),
    )
    ..addAll(
      placeVoltas(
        [for (final (:bar, :frame) in singles) (of: bar.volta, frame: frame)],
        style: style,
      ),
    )
    ..addAll(
      _lyrics(
        plan,
        frames,
        left: headEnd,
        right: leaveBy,
        style: style,
        text: text,
      ),
    );

  assert(
    drawables.every((drawable) => _inside(drawable.bounds, plan)),
    'assembly draws inside the band its plan reserved',
  );
  return SystemLayout(
    drawables: drawables,
    bars: [
      for (final (index, unit) in units.indexed)
        ..._placedBars(unit, frames[index]),
    ],
    staves: [
      for (final (index, staff) in units.first.staves.indexed)
        PlacedStaff(staff: staff.staff, top: tops[index], lines: staff.lines),
    ],
    width: plan.width,
    height: plan.height,
    signatures: signatures.placed,
  );
}

/// The line of each hairpin of a system, and how far each of its dynamics
/// and chord symbols moves down to stand on its line.
({
  Map<SpannerOwner, double> hairpins,
  double Function(int, BarItem) shift,
})
_alignMarks(List<Framed<BarLayout>?> bars, {required EngravingStyle style}) {
  final dynamics = alignDynamics(bars, style: style);
  final chords = alignChordSymbols([for (final bar in bars) bar?.of.items]);
  return (
    hairpins: dynamics.hairpins,
    shift: (bar, item) => item.drawable.ink == InkRole.chordSymbol
        ? chords(bar, item)
        : dynamics.dynamicShift(bar, item),
  );
}

/// The clefs, keys, meters and tempo marks of a system as it is assembled,
/// with one box for each staff, kind and point.
final class _Signatures {
  _Signatures(this._staves);

  final List<StaffId> _staves;
  final Map<SignatureHit, Box> _boxes = {};

  void add(Drawable drawable, int staff, MeasureId measure, Moment offset) {
    final kind = switch (drawable.ink) {
      InkRole.clef => SignatureKind.clef,
      InkRole.keySignature => SignatureKind.key,
      InkRole.timeSignature => SignatureKind.meter,
      // A tempo line's text shares the ink but is a spanner's, placed with
      // the spanners and never here.
      InkRole.tempo => SignatureKind.tempo,
      _ => null,
    };
    if (kind == null) {
      return;
    }
    _boxes.update(
      SignatureHit(
        staff: _staves[staff],
        kind: kind,
        at: ScorePoint(measure, offset),
      ),
      (box) => box.union(drawable.bounds),
      ifAbsent: () => drawable.bounds,
    );
  }

  List<PlacedSignature> get placed => [
    for (final MapEntry(key: signature, value: bounds) in _boxes.entries)
      PlacedSignature(signature: signature, bounds: bounds),
  ];
}

Iterable<Drawable> _on(StaffId? staff, List<Drawable> drawables) =>
    drawables.map((drawable) => drawable.onStaff(staff));

List<Drawable> _staffLines(
  SystemPlan plan, {
  required double right,
  required EngravingStyle style,
}) => [
  for (final (index, staff) in plan.spec.units.first.staves.indexed)
    for (final step in staff.lines == 1 ? const [4] : const [0, 2, 4, 6, 8])
      LineDraw(
        SpPoint(plan.indent, plan.staffTops[index] + yOfStep(step)),
        SpPoint(right, plan.staffTops[index] + yOfStep(step)),
        thickness: style.font.defaults.staffLineThickness,
        ink: InkRole.staffLine,
        staff: staff.staff,
      ),
];

/// The lyrics of every staff, each cut at the [right] of its staff.
Iterable<Drawable> _lyrics(
  SystemPlan plan,
  List<BarFrame> frames, {
  required double left,
  required List<double> right,
  required EngravingStyle style,
  required TextMeasurer text,
}) sync* {
  final spec = plan.spec;
  final bars = [
    for (final (index, unit) in spec.units.indexed)
      (of: unit.first.lyrics, frame: frames[index]),
  ];
  for (final (index, staff) in plan.staves.indexed) {
    yield* _on(
      frames.first.staffAt(index),
      placeLyrics(
        bars,
        rows: staff.rows,
        baselines: lyricBaselines(staff.rows, staff.lyricsFrom, style),
        carry: spec.carry,
        carryOut: spec.carryOut,
        next: spec.next?.lyrics,
        left: left,
        right: right[index],
        style: style,
        text: text,
      ),
    );
  }
}

/// The frame of each unit of [plan], left to right. This is where each
/// barline's x is decided. A barline stands after its bar's content and the
/// room for any clef that the bar after it changes to.
List<BarFrame> frameUnits(SystemPlan plan) {
  final units = plan.spec.units;
  final tops = plan.staffTops;
  final staves = [for (final staff in units.first.staves) staff.staff];
  final frames = <BarFrame>[];
  var x = plan.indent;
  for (final (index, unit) in units.indexed) {
    final head = index == 0
        ? unit.widths.systemHead
        : unit.first.heads.inline.after.width;
    final next = index + 1 < units.length
        ? units[index + 1].first.heads.inline
        : plan.spec.next?.heads.courtesy;
    final frame = BarFrame(
      left: x,
      xs: fitXs(
        unit.slices,
        plan.fit,
        x + head,
        lead: unit.lead,
        markRoom: unit.markRoom,
      ),
      tops: tops,
      staves: staves,
      beforeBarline: next?.before.width ?? 0,
      holdFrom: plan.fit.squeezed ? x + head : null,
    );
    frames.add(frame);
    x = frame.barline + unit.slices.last.rod;
  }
  return frames;
}

/// The bars of [unit] as the overlays see them. The bars of a rest run
/// share the run's content evenly, so each still has a place to tap and a
/// place for the caret, and the first keeps the head.
List<PlacedBar> _placedBars(BreakUnit unit, BarFrame frame) {
  switch (unit) {
    case SingleBar(:final bar):
      return [
        _placedBar(
          bar,
          left: frame.left,
          right: frame.right,
          time: TimeAxis([
            for (final (index, slice) in bar.slices.indexed)
              (slice.at, frame.xs[index]),
          ]),
        ),
      ];
    case RestRun(:final bars):
      final from = frame.xs.first;
      final each = (frame.right - from) / bars.length;
      double at(int share) =>
          share == bars.length ? frame.right : from + each * share;
      return [
        for (final (index, bar) in bars.indexed)
          _placedBar(
            bar,
            left: index == 0 ? frame.left : at(index),
            right: at(index + 1),
            time: TimeAxis([
              (bar.slices.first.at, at(index)),
              (bar.slices.last.at, at(index + 1)),
            ]),
          ),
      ];
  }
}

PlacedBar _placedBar(
  BarLayout bar, {
  required double left,
  required double right,
  required TimeAxis time,
}) => PlacedBar(
  measure: bar.measure,
  number: bar.number,
  left: left,
  right: right,
  time: time,
  length: bar.length,
  barline: bar.edges.end,
  repeatStart: bar.edges.repeatStart,
  repeatEnd: bar.edges.repeatEnd,
);

/// How far a drawable may pass its band and still count as inside, in
/// staff spaces. A slice's x is a sum of stretched springs, so the last
/// barline's right edge equals the plan's width only to rounding.
const double bandTolerance = 1e-6;

bool _inside(Box bounds, SystemPlan plan) =>
    -bandTolerance <= bounds.left &&
    bounds.right <= plan.width + bandTolerance &&
    -bandTolerance <= bounds.top &&
    bounds.bottom <= plan.height + bandTolerance;
