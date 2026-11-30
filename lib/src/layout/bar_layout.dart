/// One bar laid out alone, the unit of the layout cache. Not exported.
library;

import 'dart:math' as math;

import '../model/model.dart';

import 'bar_space.dart';
import 'beams.dart';
import 'chords.dart';
import 'curve_side.dart';
import 'drawable.dart';
import 'geometry.dart';
import 'lyrics.dart';
import 'marks.dart';
import 'signatures.dart';
import 'spacing.dart';
import 'spanners.dart';
import 'style.dart';
import 'text.dart';

/// A bar laid out without knowing which system it lands in.
///
/// Invariant: a BarLayout is a function of its bar's `MeasureView`, the
/// style and the text measurer, and of nothing else. [layoutBar] takes no
/// score. It holds no bar number, no x on a line and nothing about its
/// neighbours.
///
/// It also keeps no view. Everything a system needs from the bar is here in
/// resolved form, with the head for each place the bar can land. Planning
/// reads [widths], [staves], [lyrics], [breakBefore] and [holdsNext]. Assembly reads the
/// rest.
final class BarLayout {
  /// Holds a bar laid out by [layoutBar].
  const BarLayout({
    required this.measure,
    required this.number,
    required this.length,
    required this.breakBefore,
    required this.restOnly,
    required this.holdsNext,
    required this.widths,
    required this.lead,
    required this.slices,
    required this.staves,
    required this.items,
    this.markRoom = 0,
    required this.heads,
    required this.edges,
    required this.beams,
    required this.tuplets,
    required this.ties,
    required this.spanners,
    required this.volta,
    required this.lyrics,
  });

  /// The bar this lays out.
  final MeasureId measure;

  /// The bar's printed number.
  final String number;

  /// The bar's length, `MeasureColumn.length`.
  final Length length;

  /// `MeasureColumn.breakBefore`. A change of it makes a new column, so
  /// the bar is laid out again and line breaking sees a new object.
  final LayoutBreak? breakBefore;

  /// Whether the bar can fold into a multi-measure rest, which is
  /// `MeasureView.isRestOnly`.
  final bool restOnly;

  /// Whether a staff of the bar is the first half of a two-bar repeat sign,
  /// which is drawn across the barline into the next bar. Line breaking
  /// keeps the two bars on one system.
  final bool holdsNext;

  /// The bar's widths for line breaking. See [BarWidths].
  final BarWidths widths;

  /// Clear space from the end of the bar's head to its first slice. It is what
  /// the first slice reaches to the left, plus `SpacingPolicy.barPad`.
  final double lead;

  /// The bar's time slices, one per distinct moment of [sliceTimes], ending
  /// with the bar's end.
  final List<Slice> slices;

  /// The visible staves, top to bottom, with how far the bar's content reaches
  /// outside each. The reach covers the inline and the system head. The
  /// courtesy head is drawn on the system before, so planning counts it there.
  /// Lyric rows are not in it. Planning adds them from [lyrics], because a
  /// row's height belongs to the system.
  final List<BarStaff> staves;

  /// Everything placed against one slice, in bar space.
  final List<BarItem> items;

  /// The width of the bar's widest mark, among [items] and what its lines
  /// start with. A squeezed system keeps the bar at least this wide after
  /// its [lead], so the mark still fits in it.
  final double markRoom;

  /// The three heads the bar can print. The system picks by where the bar
  /// lands.
  final BarHeads heads;

  /// The bar's repeats and end barline, which the system draws with its
  /// barlines.
  final BarEdges edges;

  /// The bar's beams, planned in bar space and drawn by the system.
  final List<BeamPlan> beams;

  /// The bar's tuplet numbers and brackets, drawn by the system.
  final List<TupletStub> tuplets;

  /// The tie ends the bar holds, with the ties that leave for the next bar
  /// or arrive from the one before.
  final List<TieEnd> ties;

  /// The piece of each spanner that crosses this bar.
  final List<SpannerPiece> spanners;

  /// The volta bracket over the bar, or null when the bar is under none.
  final VoltaStub? volta;

  /// The bar's syllables and each lyric lane's flow through it.
  final BarLyrics lyrics;

  @override
  bool operator ==(Object other) =>
      other is BarLayout &&
      other.measure == measure &&
      other.number == number &&
      other.length == length &&
      other.breakBefore == breakBefore &&
      other.restOnly == restOnly &&
      other.holdsNext == holdsNext &&
      other.widths == widths &&
      other.lead == lead &&
      _same(other.slices, slices) &&
      _same(other.staves, staves) &&
      _same(other.items, items) &&
      other.markRoom == markRoom &&
      other.heads == heads &&
      other.edges == edges &&
      _same(other.beams, beams) &&
      _same(other.tuplets, tuplets) &&
      _same(other.ties, ties) &&
      _same(other.spanners, spanners) &&
      other.volta == volta &&
      other.lyrics == lyrics;

  @override
  int get hashCode =>
      Object.hash(measure, length, breakBefore, restOnly, widths, lead, edges);
}

bool _same<T>(List<T> a, List<T> b) =>
    a.length == b.length && a.indexed.every((item) => b[item.$1] == item.$2);

/// One visible staff of a bar, with how far content reaches above its top line
/// and below its bottom line, in staff spaces.
///
/// `meetsNext` is the room the staff under it needs to clear what both draw
/// in this bar, see [Skyline.meets], 0 for the last. `hung` is how far below
/// the bottom line the bar's dynamics and hairpins reach, and `raised` how
/// far above the top line they and its chord symbols do, 0 without one.
typedef BarStaff = ({
  StaffId staff,
  int lines,
  double above,
  double below,
  double meetsNext,
  double hung,
  double raised,
});

/// A bar's widths in staff spaces, known before its system is.
///
/// A system from bar i to bar j is
/// `heads(i).system + sum(body) + sum(heads(i+1..j).inline) + courtesy(j+1)`
/// wide at its natural spacing. Line breaking reads nothing else, which is
/// why it can run without building a system. A head's room before a
/// barline is drawn at the end of the bar before, and counted here once, as
/// the width of the bar whose head it is.
final class BarWidths {
  /// Makes a bar's widths.
  const BarWidths({
    required this.inlineHead,
    required this.systemHead,
    required this.courtesy,
    required this.body,
    required this.minBody,
  });

  /// Clef, key and meter changes printed when the bar is not first on its
  /// system, the clef before the barline and the rest after it.
  final double inlineHead;

  /// Clef, key and meter printed when the bar starts a system.
  final double systemHead;

  /// What the previous system ends with when this bar starts a system,
  /// which is a clef change before its last barline and a key and meter
  /// courtesy after it. 0 when nothing changes, or when only a key or a
  /// meter changes and says noCourtesy.
  final double courtesy;

  /// The lead and the slices at their ideal spacing, never below
  /// [minBody].
  final double body;

  /// The lead and the slices compressed to their rods.
  final double minBody;

  @override
  bool operator ==(Object other) =>
      other is BarWidths &&
      other.inlineHead == inlineHead &&
      other.systemHead == systemHead &&
      other.courtesy == courtesy &&
      other.body == body &&
      other.minBody == minBody;

  @override
  int get hashCode =>
      Object.hash(inlineHead, systemHead, courtesy, body, minBody);
}

/// Lays out [stored] alone, for the cache.
///
/// The order is fixed by what each step reads. Chords are planned before
/// spacing, because spacing needs their reach. They are placed after it,
/// because marks stack against placed notes. A clef change inside the bar is
/// placed before spacing, left of what its slice reaches, and then widens
/// that reach. The marks widen the reach last, since what they need depends
/// on the rods the notes already give.
///
/// Ties reserve their room first. A tie keeps to its heads and reads nothing
/// from the skyline, so every mark after it stands clear of it. Each mark
/// then takes the next free room in its staff's skyline, in this order. Per
/// staff, every event's articulations, ornament, string marks and fermata,
/// voice by voice. Then the tuplets of each voice, then the staff's
/// directions. Slurs and lines reserve their room after these. The system
/// marks then stack over the top staff, outside what a slur or a line needs
/// there, and the volta goes outermost.
///
/// The marks of the kinds `style.omit` holds are left out before any of
/// this, so the bar is laid out as if [stored] had none of them.
///
/// [curveSideOf] gives the side of each slur and trill line. Without it the
/// bar decides from what it sees itself ([curveSide]), which is right for a
/// spanner that does not leave it.
BarLayout layoutBar(
  MeasureView stored,
  EngravingStyle style,
  TextMeasurer text, {
  Side Function(Spanner)? curveSideOf,
}) {
  final view = _shownView(stored, style);
  final times = sliceTimes(view);
  final reach = List<SliceReach>.filled(times.length, noReach);
  final chords = _planEvents(view, times, reach, style);
  holdTieRoom(view, chords, reach);
  final lyrics = lyricsOf(view, chords, style, text);
  for (final syllable in lyrics.syllables) {
    reach[syllable.slice] = widest(reach[syllable.slice], syllable.reach);
  }

  final items = [
    for (final (staff, staffView) in view.staves.indexed)
      ...clefChangeItems(
        staffView,
        staff: staff,
        times: times,
        reach: reach,
        style: style,
      ),
  ];
  for (final clef in items) {
    reach[clef.slice] = widest(reach[clef.slice], (
      left: -clef.drawable.bounds.left,
      right: 0,
    ));
  }
  final firm = [...reach];
  var markRoom = 0.0;
  for (final (:slice, :right) in lineStartReach(
    view,
    chords,
    times: times,
    style: style,
    text: text,
  )) {
    reach[slice] = widest(reach[slice], (left: 0, right: right));
    markRoom = math.max(markRoom, right);
  }
  final marks = eventMarks(
    view,
    chords,
    times: times,
    trills: trillLineStarts(view),
    style: style,
    text: text,
  );
  final directions = BarDirections(
    view,
    times: times,
    style: style,
    text: text,
  );
  reach.setAll(
    0,
    markReach(
      view,
      chords,
      marks,
      directions,
      reach,
      times: times,
      style: style,
      spans: hairpinRoom(view, times: times, style: style, text: text),
    ),
  );

  final column = view.column;
  final heads = barHeads(view, style);
  final edges = (
    repeatStart: column.repeatStart,
    startJoins: heads.inline.after.items.isEmpty,
    end: column.barline,
    repeatEnd: column.repeatEnd,
  );
  final lead = reach.first.left + style.spacing.barPad;
  final label = voltaLabel(view, style, text);
  final slices = widenedTo(
    spaceSlices(
      view,
      times,
      reach,
      style.spacing,
      end: endBarlineWidth(edges, style),
      firm: firm,
    ),
    voltaLabelRoom(view, label) - lead,
  );
  final xs = sliceXs(slices, 1, 0);
  final rods = sliceXs(slices, 0, 0);

  final beams = _placeEvents(
    view,
    chords,
    items,
    times: times,
    xs: xs,
    rods: rods,
    style: style,
  );

  final skylines = _skylines(view.staves.length, items, beams, xs);
  final ties = barTieEnds(
    view,
    chords,
    skylines,
    xs: xs,
    left: -lead,
    style: style,
  );
  final tuplets = <TupletStub>[];
  for (final (staff, staffView) in view.staves.indexed) {
    final skyline = skylines[staff];
    items.addAll(
      eventMarkItems(
        marks.values.where((event) => event.staff == staff),
        skyline,
        xs: xs,
        style: style,
      ),
    );
    for (final voice in staffView.voices) {
      tuplets.addAll(
        tupletStubs(
          voice,
          chords,
          skyline,
          staff: staff,
          times: times,
          xs: xs,
          style: style,
        ),
      );
    }
    items.addAll(
      directionItems(directions, skyline, staff: staff, xs: xs),
    );
  }
  final spanners = spannerPieces(
    view,
    skylines,
    chords,
    times: times,
    xs: xs,
    reach: reach,
    style: style,
    text: text,
    curveSideOf: curveSideOf ?? (spanner) => curveSide(spanner, [view]),
  );
  if (skylines.isNotEmpty) {
    items.addAll(
      systemMarkItems(directions, skylines.first, xs: xs, left: -lead),
    );
  }
  final volta = skylines.isEmpty
      ? null
      : voltaStub(
          view,
          skylines.first,
          xs: xs,
          left: -lead,
          headAbove: headReach(_drawnHeads(heads), 0).above,
          label: label,
          style: style,
        );
  return BarLayout(
    measure: column.id,
    number: view.number,
    length: column.length,
    breakBefore: column.breakBefore,
    restOnly: view.isRestOnly,
    holdsNext: view.staves.any(
      (staff) => staff.source.measureRepeat == MeasureRepeat.twoBarsFirst,
    ),
    widths: BarWidths(
      inlineHead: heads.inline.width,
      systemHead:
          heads.system.width +
          arrivingRoom(ties, spanners, xs: xs, lead: lead, style: style),
      courtesy: heads.courtesy.width,
      body: lead + naturalWidth(slices),
      minBody: lead + rodWidth(slices),
    ),
    lead: lead,
    slices: holding(slices, _tieReach(ties, slices.length)),
    markRoom: math.max(markRoom, _markRoom(items)),
    staves: _staves(view, skylines, heads, items, spanners, style, text),
    items: items,
    heads: heads,
    edges: edges,
    beams: beams,
    tuplets: tuplets,
    ties: ties,
    spanners: spanners,
    volta: volta,
    lyrics: lyrics,
  );
}

/// [view] without the tempo marks, the directions and the spanners of the
/// kinds `style.omit` holds, and [view] itself when it holds no kind. The
/// marks an event carries are left out where they are read.
MeasureView _shownView(MeasureView view, EngravingStyle style) {
  if (style.omit.isEmpty) {
    return view;
  }
  bool shown(MarkKind? kind) => kind == null || style.laysOut(kind);
  return MeasureView(
    column: shown(MarkKind.tempos) || view.column.tempos.isEmpty
        ? view.column
        : view.column.copyWith(tempos: const Seq.empty()),
    index: view.index,
    number: view.number,
    meterChanged: view.meterChanged,
    keyChanged: view.keyChanged,
    previousKey: view.previousKey,
    voltaStarts: view.voltaStarts,
    voltaEnds: view.voltaEnds,
    staves: [
      for (final staff in view.staves)
        _withDirections(staff, [
          for (final direction in staff.source.directions)
            if (shown(_directionKind(direction))) direction,
        ]),
    ],
    spanners: [
      for (final segment in view.spanners)
        if (shown(_spannerMarkKind(segment.spanner.kind))) segment,
    ],
  );
}

/// [staff] with [directions] in place of its own, or [staff] itself when it
/// keeps them all.
StaffView _withDirections(StaffView staff, List<StaffDirection> directions) =>
    directions.length == staff.source.directions.length
    ? staff
    : StaffView(
        source: staff.source.copyWith(directions: Seq(directions)),
        part: staff.part,
        clefChanged: staff.clefChanged,
        writtenKey: staff.writtenKey,
        voices: staff.voices,
        accidentals: staff.accidentals,
        ties: staff.ties,
        tiedIn: staff.tiedIn,
        respelledIn: staff.respelledIn,
        writtenPitches: staff.writtenPitches,
      );

MarkKind _directionKind(StaffDirection direction) => switch (direction) {
  DynamicMark() => MarkKind.dynamics,
  TextMark() => MarkKind.textDirections,
  ChordSymbol() => MarkKind.chordSymbols,
};

/// The kind of mark a spanner of [kind] is, null for one that no style
/// leaves out.
MarkKind? _spannerMarkKind(SpannerKind kind) => switch (kind) {
  Hairpin() => MarkKind.dynamics,
  TempoLine() => MarkKind.tempos,
  Slur() || OctaveLine() || TrillLine() || PedalLine() || Glissando() => null,
};

/// Adds the items of every chord, rest and measure-repeat sign of [view] to
/// [items], and gives the beams of its voices, planned at [xs].
List<BeamPlan> _placeEvents(
  MeasureView view,
  Map<EventId, PlacedChord> chords,
  List<BarItem> items, {
  required List<Moment> times,
  required List<double> xs,
  required List<double> rods,
  required EngravingStyle style,
}) {
  final beams = <BeamPlan>[];
  final rests = _placeRests(view, times, chords, style);
  for (final (staff, staffView) in view.staves.indexed) {
    for (final voice in staffView.voices) {
      for (final timed in voice.events) {
        _addEventItems(
          items,
          timed,
          staffView,
          staff,
          chords,
          rests,
          times,
          style,
        );
      }
      for (final group in voice.beams) {
        beams.add(
          planBeam(
            group,
            [for (final id in group.events) chords[id]!],
            xs: xs,
            rods: rods,
            style: style,
          ),
        );
      }
    }
  }
  return beams;
}

void _addEventItems(
  List<BarItem> items,
  TimedEvent timed,
  StaffView staffView,
  int staff,
  Map<EventId, PlacedChord> chords,
  Map<EventId, List<BarItem>> rests,
  List<Moment> times,
  EngravingStyle style,
) {
  final placed = chords[timed.event.id];
  if (staffView.source.measureRepeat case final sign?) {
    items.addAll(
      placeMeasureRepeat(
        sign: sign,
        timed: timed,
        slice: times.indexOf(timed.onset),
        end: times.length - 1,
        staff: staff,
        style: style,
      ),
    );
  } else if (placed == null) {
    items.addAll(rests[timed.event.id]!);
  } else {
    items
      ..addAll(placeChord(placed.plan, slice: placed.slice, staff: staff))
      ..addAll(
        graceItems(
          placed.plan,
          slice: placed.slice,
          staff: staff,
          ties: staffView.ties,
          style: style,
        ),
      );
  }
}

/// Plans the chords of [view], those the voices of a staff start together
/// as one, and widens [reach] to hold them and the rests.
Map<EventId, PlacedChord> _planEvents(
  MeasureView view,
  List<Moment> times,
  List<SliceReach> reach,
  EngravingStyle style,
) {
  final chords = <EventId, PlacedChord>{};
  for (final (staff, staffView) in view.staves.indexed) {
    _planStaff(staffView, staff, times, reach, chords, style);
  }
  return chords;
}

/// Plans the chords of [staffView], staff [staff] of its bar, into [chords],
/// and widens [reach] to hold them and the rests. A voice alone starts one
/// chord at a time, so it plans each as it comes.
void _planStaff(
  StaffView staffView,
  int staff,
  List<Moment> times,
  List<SliceReach> reach,
  Map<EventId, PlacedChord> chords,
  EngravingStyle style,
) {
  void widen(int slice, SliceReach by) =>
      reach[slice] = widest(reach[slice], by);
  void add(ChordPlan plan, int slice) {
    chords[plan.chord.id] = (plan: plan, slice: slice, staff: staff);
    widen(slice, plan.reach);
  }

  final lines = _linesOf(staffView);
  final together = staffView.voices.length < 2
      ? null
      : <int, List<ChordStart>>{};
  for (final voice in staffView.voices) {
    final sides = beamStemSides(voice, staffView);
    for (final timed in voice.events) {
      final slice = times.indexOf(timed.onset);
      final event = timed.event;
      if (event is ChordEvent) {
        final start = (
          timed: timed,
          chord: event,
          stem: drawnStemSide(timed, staffView, sides),
          beamed: sides.containsKey(event.id),
        );
        if (together == null) {
          add(
            planChord(start, staff: staffView, lines: lines, style: style),
            slice,
          );
        } else {
          (together[slice] ??= []).add(start);
        }
      } else if (staffView.source.measureRepeat case final sign?) {
        final end = times.length - 1;
        for (final at in [slice, end]) {
          widen(at, measureRepeatReach(sign, at, end, style));
        }
      } else {
        widen(slice, restReach(event, style));
      }
    }
  }
  if (together == null) {
    return;
  }
  for (final MapEntry(key: slice, value: starts) in together.entries) {
    for (final plan in planChords(
      starts,
      staff: staffView,
      lines: lines,
      style: style,
    )) {
      add(plan, slice);
    }
  }
}

/// The items of every rest of [view], by event, each clear of what the other
/// voices of its staff draw beside it. A rest with a slice of its own has the
/// chords of that slice beside it. A whole-bar rest stands anywhere along the
/// bar, so it is placed last, clear of every chord and rest of its staff at
/// any x.
Map<EventId, List<BarItem>> _placeRests(
  MeasureView view,
  List<Moment> times,
  Map<EventId, PlacedChord> chords,
  EngravingStyle style,
) {
  final rests = <EventId, List<BarItem>>{};
  for (final (staff, staffView) in view.staves.indexed) {
    final others = <TimedEvent>[];
    final wholeBar = <TimedEvent>[];
    for (final voice in staffView.voices) {
      for (final timed in voice.events) {
        if (timed.event is MeasureRest) {
          wholeBar.add(timed);
        } else if (timed.event is! ChordEvent) {
          others.add(timed);
        }
      }
    }
    if (others.isNotEmpty || wholeBar.isNotEmpty) {
      _placeStaffRests(
        rests,
        staffView,
        staff: staff,
        others: others,
        wholeBar: wholeBar,
        // A voice alone has nothing beside its rests.
        chords: staffView.voices.length < 2
            ? const []
            : [
                for (final placed in chords.values)
                  if (placed.staff == staff) placed,
              ],
        times: times,
        style: style,
      );
    }
  }
  return rests;
}

/// Adds to [rests] the items of the rests of [staffView], staff [staff] of
/// its bar: [others], each clear of the [chords] of its slice, then
/// [wholeBar], clear of every chord and of [others]. A voice alone starts one
/// rest at a time.
void _placeStaffRests(
  Map<EventId, List<BarItem>> rests,
  StaffView staffView, {
  required int staff,
  required List<TimedEvent> others,
  required List<TimedEvent> wholeBar,
  required List<PlacedChord> chords,
  required List<Moment> times,
  required EngravingStyle style,
}) {
  final lines = _linesOf(staffView);
  void place(List<TimedEvent> starts, int slice, List<Box> beside) =>
      rests.addAll(
        placeRests(
          starts,
          slice: slice,
          staff: staff,
          voiceCount: staffView.voices.length,
          lines: lines,
          clef: staffView.source.clefAt(starts.first.onset),
          beside: beside,
          style: style,
        ),
      );
  if (staffView.voices.length < 2) {
    for (final timed in others) {
      rests[timed.event.id] = placeRest(
        timed,
        slice: times.indexOf(timed.onset),
        staff: staff,
        voiceCount: staffView.voices.length,
        lines: lines,
        clef: staffView.source.clefAt(timed.onset),
        style: style,
      );
    }
  } else {
    final together = <int, List<TimedEvent>>{};
    for (final timed in others) {
      (together[times.indexOf(timed.onset)] ??= []).add(timed);
    }
    for (final MapEntry(key: slice, value: starts) in together.entries) {
      place(starts, slice, [
        for (final placed in chords)
          if (placed.slice == slice) ...placed.plan.boxes,
      ]);
    }
  }
  if (wholeBar.isNotEmpty) {
    place(wholeBar, 0, [
      for (final placed in chords) ...placed.plan.boxes,
      for (final timed in others)
        for (final item in rests[timed.event.id]!) item.drawable.bounds,
    ]);
  }
}

/// The outline of each of [count] staves as its chords and beams draw it.
List<Skyline> _skylines(
  int count,
  List<BarItem> items,
  List<BeamPlan> beams,
  List<double> xs,
) {
  final skylines = [for (var staff = 0; staff < count; staff++) Skyline()];
  for (final item in items) {
    final x = item.centred ? (xs[item.slice] + xs.last) / 2 : xs[item.slice];
    skylines[item.staff].add(item.drawable.bounds.shift(x, 0));
  }
  for (final beam in beams) {
    beam.boxes.forEach(skylines[beam.first.staff].add);
  }
  return skylines;
}

List<BarStaff> _staves(
  MeasureView view,
  List<Skyline> skylines,
  BarHeads heads,
  List<BarItem> items,
  List<SpannerPiece> spanners,
  EngravingStyle style,
  TextMeasurer text,
) => [
  for (final (staff, staffView) in view.staves.indexed)
    _staffOf(
      staffView,
      staff,
      skylines,
      heads,
      moved: _movedReach(staff, items, spanners, style, text),
    ),
];

BarStaff _staffOf(
  StaffView view,
  int staff,
  List<Skyline> skylines,
  BarHeads heads, {
  required ({double above, double below}) moved,
}) {
  final skyline = skylines[staff];
  final reach = headReach(_drawnHeads(heads), staff);
  return (
    staff: view.source.staff,
    lines: _linesOf(view),
    above: [skyline.above, reach.above, moved.above].reduce(math.max),
    below: [skyline.below, reach.below, moved.below].reduce(math.max),
    meetsNext: staff + 1 < skylines.length
        ? _meetsNext(staff, skylines, heads)
        : 0,
    hung: moved.below,
    raised: moved.above,
  );
}

/// [Skyline.meets] for [staff] and the one under it, with the clefs, keys and
/// meters that change inside the system. The system's own head is drawn only
/// on a system's first bar, which planning takes care of.
double _meetsNext(int staff, List<Skyline> skylines, BarHeads heads) {
  final upper = skylines[staff];
  final lower = skylines[staff + 1];
  var room = upper.meets(lower);
  final changes = [heads.inline.before, heads.inline.after];
  if (changes.every((head) => head.items.isEmpty)) {
    return room;
  }
  final over = headReach(changes, staff).below;
  final under = headReach(changes, staff + 1).above;
  if (over > 0) {
    room = math.max(room, over + lower.above);
  }
  if (under > 0) {
    room = math.max(room, upper.below + under);
  }
  return room;
}

/// How far the marks of [staff] that a system may move away from it, the
/// dynamics, hairpins and chord symbols, reach past it on each side. A
/// dynamic counts with all it may need on the line of another one.
({double above, double below}) _movedReach(
  int staff,
  List<BarItem> items,
  List<SpannerPiece> spanners,
  EngravingStyle style,
  TextMeasurer text,
) {
  late final line = dynamicLineRoom(style, text);
  var top = 0.0;
  var bottom = staffHeight;
  for (final item in items) {
    final drawable = item.drawable;
    if (item.staff != staff) {
      continue;
    }
    if (drawable is GlyphDraw && drawable.ink == InkRole.dynamics) {
      final middle = drawable.origin.y + dynamicMiddle(style.font);
      if (middle < 0) {
        top = math.min(top, middle - line.rise);
      } else {
        bottom = math.max(bottom, middle + line.depth);
      }
    } else if (drawable.ink == InkRole.chordSymbol) {
      top = math.min(top, drawable.bounds.top);
    }
  }
  for (final piece in spanners) {
    if (piece.kind is Hairpin && piece.from.staff == staff) {
      top = math.min(top, piece.limit);
      bottom = math.max(bottom, piece.limit);
    }
  }
  return (above: -top, below: bottom - staffHeight);
}

/// The heads the bar draws on its own system, wherever it lands there. A
/// clef before the barline stands over the bar before, which is on the same
/// system.
List<BarHead> _drawnHeads(BarHeads heads) => [
  heads.inline.before,
  heads.inline.after,
  heads.system,
];

int _linesOf(StaffView view) =>
    view.part.staves.firstWhere((s) => s.id == view.source.staff).lines;

/// The width of the widest of [items]' marks. A centred mark stands
/// halfway to the bar's end, so it needs twice its wider half.
double _markRoom(List<BarItem> items) => items.fold(0, (room, item) {
  final mark = item.mark;
  return math.max(
    room,
    item.centred ? 2 * math.max(-mark.start, mark.end) : mark.end - mark.start,
  );
});

/// How far the ends of [ties] reach from the line of each of [count]
/// slices. A tie starts and ends clear of its heads, past what the heads
/// themselves reach.
List<SliceReach> _tieReach(List<TieEnd> ties, int count) {
  final reach = List.filled(count, noReach);
  void hold(BarAnchor anchor) => reach[anchor.slice] = widest(
    reach[anchor.slice],
    (left: -anchor.dx, right: anchor.dx),
  );
  for (final tie in ties) {
    switch (tie) {
      case TieWithin(:final from, :final to):
        hold(from);
        hold(to);
      case TieLeaving(:final from) || TieOpen(:final from):
        hold(from);
      case TieArriving(:final to) || TieInto(:final to):
        hold(to);
    }
  }
  return reach;
}
