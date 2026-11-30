import 'dart:math' as math;

import '../model/model.dart';

import 'assembly.dart';
import 'bar_layout.dart';
import 'breaking.dart';
import 'curve_side.dart';
import 'drawable.dart';
import 'geometry.dart';
import 'hit.dart';
import 'ink.dart';
import 'pinned_head.dart';
import 'played_axis.dart';
import 'played_line.dart';
import 'signatures.dart';
import 'style.dart';
import 'system_layout.dart';
import 'text.dart';

/// Clear space between the lines of the header, in staff spaces.
const double _headerLineGap = 1;

const Set<InkRole> _chordInk = {
  InkRole.notehead,
  InkRole.outOfRange,
  InkRole.accidental,
  InkRole.dot,
  InkRole.rest,
};

/// The box of what an event draws on the beat, of its [drawn] ink: its
/// chord's heads, accidentals and dots, or its rest. A grace note's glyphs
/// are the ones drawn below full size.
Box? _onTheBeat(Iterable<Drawable> drawn) => _union(
  drawn.where(
    (d) => _chordInk.contains(d.ink) && !(d is GlyphDraw && d.scale != 1),
  ),
);

Box? _union(Iterable<Drawable> drawn) =>
    drawn.map((d) => d.bounds).fold<Box?>(null, (a, b) => a?.union(b) ?? b);

/// The copy of [measure] on [system] nearest [x], the later of two as near,
/// or null when the bar is not drawn there.
PlacedBar? _copyNear(SystemLayout system, MeasureId measure, double x) {
  double gap(PlacedBar bar) =>
      x < bar.left ? bar.left - x : (x > bar.right ? x - bar.right : 0);
  PlacedBar? nearest;
  for (final bar in system.bars) {
    if (bar.measure == measure &&
        (nearest == null || gap(bar) <= gap(nearest))) {
      nearest = bar;
    }
  }
  return nearest;
}

/// A score laid out as a vertical stack of systems at one width, in staff
/// spaces. The engine's only entry point.
///
/// A layout is a value. For another score, width or style, build another:
/// laying out a whole piece takes a few milliseconds. A setting change takes
/// less when the same `Score` object is laid out again, because the score
/// keeps each bar's view.
///
/// Building a layout assembles no system. It gives every system's place
/// through [systemCount], [tops] and [heightOf]. A system's drawables are
/// assembled the first time [systemAt] is asked for it and kept, so a view
/// that shows five systems of a hundred assembles five. [hitTest],
/// [signatureAt], [drawablesOf], [boundsOf] and [playheadAt] assemble the
/// systems they read.
///
/// Sheet space has its origin at the top-left of the header block, y down.
final class SheetLayout {
  /// Lays out [score] at [width], in staff spaces, measuring text with
  /// [text]. [style] defaults to [EngravingStyle.standard].
  factory SheetLayout(
    Score score, {
    required double width,
    required TextMeasurer text,
    EngravingStyle style = EngravingStyle.standard,
  }) {
    final breaks = _broken(score, width, style, text);
    final header = _header(score.meta, width, style, text);
    return SheetLayout._(
      score: score,
      width: width,
      style: style,
      header: header,
      tops: _stack(header, breaks.plans, style),
      text: text,
      breaks: breaks,
    );
  }

  /// [score] as one system at its natural width, the line a reader scrolls.
  /// The file's system and page breaks are ignored and there is no header.
  factory SheetLayout.oneLine(
    Score score, {
    required TextMeasurer text,
    EngravingStyle style = EngravingStyle.standard,
  }) => SheetLayout._line(score, _bars(score, style, text), style, text);

  /// [score] as one line of the bars [timeline] plays, in the order it plays
  /// them: repeats, endings, D.C., D.S., coda and Fine followed, so that the
  /// playhead only moves right and the bar the music reaches next is the bar
  /// drawn next. Like [SheetLayout.oneLine], the file's breaks are ignored
  /// and there is no header.
  ///
  /// The line's bars are `timeline.bars`, in order, each drawn once and
  /// carrying its pass as [PlacedBar.pass]. Each is laid out between the bars
  /// played before and after it, so clef, key and meter are restated where
  /// the play order meets a change the page does not, and a tie crosses into
  /// the bar played next. Nothing repeats on the line: repeat barlines are
  /// plain, endings have no bracket, the navigation marks and their words are
  /// left out, and a spanner written across a barline the line does not
  /// follow is cut at that barline. A bar played twice between the same two
  /// bars is laid out once.
  ///
  /// [timeline] is `Timeline(score)`. Throws an [ArgumentError] when it
  /// plays a bar [score] does not have.
  factory SheetLayout.unrolled(
    Score score,
    Timeline timeline, {
    required TextMeasurer text,
    EngravingStyle style = EngravingStyle.standard,
  }) {
    final line = layOutPlayed(score, timeline.bars, style, text);
    return SheetLayout._line(score, line.bars, style, text, line);
  }

  /// [bars] of [score] as one system at its natural width, with no header.
  factory SheetLayout._line(
    Score score,
    List<BarLayout> bars,
    EngravingStyle style,
    TextMeasurer text, [
    PlayedLine? line,
  ]) {
    final breaks = _broken(score, double.infinity, style, text, bars);
    return SheetLayout._(
      score: score,
      width: breaks.plans.single.width,
      style: style,
      header: const [],
      tops: _stack(const [], breaks.plans, style),
      text: text,
      breaks: breaks,
      line: line,
    );
  }

  SheetLayout._({
    required this.score,
    required this.width,
    required this.style,
    required this.header,
    required this.tops,
    required this._text,
    required this._breaks,
    this._line,
  });

  static List<BarLayout> _bars(
    Score score,
    EngravingStyle style,
    TextMeasurer text,
  ) {
    final curveSideOf = curveSidesOf(score);
    return [
      for (final column in score.measures)
        layoutBar(
          score.measureView(column.id),
          style,
          text,
          curveSideOf: curveSideOf,
        ),
    ];
  }

  static Breaks _broken(
    Score score,
    double width,
    EngravingStyle style,
    TextMeasurer text, [
    List<BarLayout>? bars,
  ]) => breakSystems(
    bars: bars ?? _bars(score, style, text),
    width: width,
    lead: systemLead(score, style, text),
    style: style,
    text: text,
  );

  /// The score this layout shows.
  final Score score;

  /// The sheet's width in staff spaces, which is the view's width in pixels
  /// over the pixels per staff space.
  final double width;

  /// The style every bar was laid out under.
  final EngravingStyle style;

  /// Title, subtitle and credits from `score.meta`, in sheet space.
  final List<Drawable> header;

  /// The sheet y of each system's top.
  final List<double> tops;

  final TextMeasurer _text;
  final Breaks _breaks;

  /// The bars in play order, on a line laid out by [SheetLayout.unrolled].
  final PlayedLine? _line;

  final Map<int, SystemLayout> _memo = {};
  final Map<int, TextDraw> _labels = {};
  final Map<int, List<PinnedHead>> _pinned = {};

  late final Map<MeasureId, int> _systemOfBar = {
    for (final (index, plan) in _breaks.plans.indexed)
      for (final measure in plan.bars) measure: index,
  };

  /// How many systems the sheet has. Known without assembling any.
  int get systemCount => _breaks.plans.length;

  /// The planned height of system [index]. Known without assembling it.
  double heightOf(int index) => _breaks.plans[index].height;

  /// The sheet's height in staff spaces, from the top of the header block
  /// to the bottom of the last system.
  double get height => tops.last + heightOf(systemCount - 1);

  /// System [index], assembled on first use. The same object on every ask.
  SystemLayout systemAt(int index) => _memo.putIfAbsent(
    index,
    () => assembleSystem(
      _breaks.plans[index],
      style,
      _text,
      passes: _line?.passes,
    ),
  );

  /// The bar number printed at the start of system [index], in system
  /// space, or null when `style.barNumbers` is off.
  ///
  /// The number is `Score.barNumberOf`. Its room
  /// above the top staff is part of the system's plan.
  TextDraw? labelOf(int index) {
    if (!style.barNumbers) {
      return null;
    }
    return _labels.putIfAbsent(index, () {
      final plan = _breaks.plans[index];
      final number = score.barNumberOf(plan.bars.first);
      final spec = style.specOf(TextRole.barNumber);
      final extent = _text.measure(number, spec);
      final at = plan.labelAt;
      return TextDraw(
        number,
        at,
        spec: spec,
        bounds: extent.boxAt(at.x, at.y),
        ink: InkRole.barNumber,
      );
    });
  }

  /// The clef and key on each visible staff of system [index] that a view
  /// whose left edge is at [x], in system space, pins over that edge as the
  /// line scrolls: those the music right of the head reads in, laid out as
  /// at a system start from x 0. See [PinnedHead].
  ///
  /// [x] changes every frame. The first ask assembles the system and lays
  /// out a head for each change, and every later ask is a binary search
  /// that gives the same object from its [PinnedHead.from] to its
  /// [PinnedHead.to]. Left of 0 gives the first head, and past the
  /// system's width the last.
  PinnedHead pinnedHeadIn(int index, double x) {
    final heads = _pinned.putIfAbsent(index, () {
      final system = systemAt(index);
      return pinnedHeads(
        system,
        _line?.views ??
            [for (final bar in system.bars) score.measureView(bar.measure)],
        style,
      );
    });
    var low = 1;
    var high = heads.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (heads[mid].from <= x) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return heads[low - 1];
  }

  /// The system showing bar [measure], or null when the bar is not in the
  /// score.
  int? systemOf(MeasureId measure) => _systemOfBar[measure];

  /// The first bar of system [index]. Known without assembling it, so a
  /// view can name the bar it keeps in place across a new layout.
  MeasureId firstBarOf(int index) => _breaks.plans[index].bars.first;

  /// What a tap at [point] in sheet space means. Null more than half a
  /// system gap above the first system or below the last, and on a sheet
  /// without a visible staff.
  ///
  /// 1. The system, by binary search of [tops]. A point in the gap between
  ///    two systems belongs to the nearer one. A system's band ends where
  ///    its content does, so a ledger position over a staff with nothing
  ///    above it lies outside the band and is still that system's.
  /// 2. The target, which is what is drawn nearest the point within
  ///    [reach]. Between things as near as each other, a notehead comes
  ///    first, then any other part of an event, then a spanner.
  /// 3. When the target is a note or an event, the staff, voice and time
  ///    of its event. A head beside its stem, a grace head and a rest in the
  ///    middle of its bar lie away from their event's onset, and still give
  ///    it.
  /// 4. Otherwise the bar whose x range holds the point, the staff whose
  ///    middle is nearest, [voice], and the time by [snapTime] for entry in
  ///    [voice] on [grid]. The grid's type keeps it from being finer than a
  ///    128th.
  /// 5. The staff step nearest the point's y, on the staff of step 3 or 4.
  /// 6. On a line laid out in play order, the pass: that of the copy of the
  ///    target's bar nearest the point, or of the bar of step 4.
  ///
  /// [reach] is a finger's reach in staff spaces. The view passes its touch
  /// slop over its pixels per staff space.
  SheetHit? hitTest(
    SpPoint point, {
    VoiceSlot voice = VoiceSlot.one,
    DurationBase grid = DurationBase.sixteenth,
    double reach = 0,
  }) {
    final under = _systemUnder(point);
    if (under == null) {
      return null;
    }
    final (system, local) = under;
    final target = system.targetAt(local, reach: reach);
    if (target case ElementOwner(ref: ElementRef(:final event))) {
      final timed = score.lookup(event)!;
      return SheetHit(
        staff: timed.ref.staff,
        voice: timed.voice,
        at: ScorePoint(timed.ref.measure, timed.onset),
        staffStep: system.staffOf(timed.ref.staff)!.stepAt(local.y),
        target: target,
        pass: _copyNear(system, timed.ref.measure, local.x)?.pass,
      );
    }
    return _entryIn(system, local, voice, grid, target);
  }

  /// The clef, key signature, time signature or tempo mark a tap at [point]
  /// in sheet space is on, or null when it is on none. Null also where
  /// [hitTest] is null.
  ///
  /// The system is the one [hitTest] takes. On it the sign drawn nearest the
  /// point within [reach] wins, unless a note, an event or a spanner is
  /// drawn at least as near, so an app asks this before [hitTest] and a tap
  /// on a note next to a clef still takes the note. A C major key and a
  /// meter the bar does not print draw nothing here to tap.
  ///
  /// [reach] is a finger's reach in staff spaces, as for [hitTest].
  SignatureHit? signatureAt(SpPoint point, {double reach = 0}) =>
      switch (_systemUnder(point)) {
        (final system, final local) => system.signatureAt(local, reach: reach),
        null => null,
      };

  /// The system a tap at [point] belongs to, with the point in that
  /// system's space. Null where no system is and on a system without a
  /// staff.
  (SystemLayout, SpPoint)? _systemUnder(SpPoint point) {
    final index = _systemAtY(point.y);
    if (index == null) {
      return null;
    }
    final system = systemAt(index);
    return system.staves.isEmpty
        ? null
        : (system, point.shift(0, -tops[index]));
  }

  SheetHit _entryIn(
    SystemLayout system,
    SpPoint local,
    VoiceSlot voice,
    DurationBase grid,
    Owner? target,
  ) {
    final bar = system.barAt(local.x);
    final staff = system.staffNear(local.y);
    final times = voiceTimes(
      score.measureView(bar.measure),
      staff.staff,
      voice,
    );
    return SheetHit(
      staff: staff.staff,
      voice: voice,
      at: ScorePoint(bar.measure, snapTime(bar, times, local.x, grid)),
      staffStep: staff.stepAt(local.y),
      target: target,
      pass: bar.pass,
    );
  }

  /// The system a tap at sheet y [y] belongs to. That is the system whose
  /// planned band holds it, or the nearer of the two systems around the gap
  /// it lies in. Null more than half a system gap above the first system,
  /// where the header is, or below the last.
  int? _systemAtY(double y) {
    var low = 0;
    var high = tops.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (tops[mid] <= y) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    final index = low - 1;
    if (index < 0) {
      return tops.first - y <= style.systemGap / 2 ? 0 : null;
    }
    final under = y - (tops[index] + heightOf(index));
    if (under <= 0) {
      return index;
    }
    if (index + 1 == tops.length) {
      return under <= style.systemGap / 2 ? index : null;
    }
    return under <= tops[index + 1] - y ? index : index + 1;
  }

  /// The system that draws [ref], or null when its event is gone.
  ///
  /// A ref's measure is a hint. A change of meter moves an event to another
  /// bar and leaves the refs an app holds naming the old one. So the score
  /// says which bar holds the event now (`Score.lookup`, which tries the
  /// hinted bar first).
  int? systemOfRef(ElementRef ref) => switch (score.lookup(ref.event)) {
    final found? => systemOf(found.ref.measure),
    null => null,
  };

  /// The box around [drawablesOf] [ref] on [pass], in sheet space, or null
  /// when that is nothing: a hidden staff, an event no longer in the score,
  /// or a pass its bar does not play.
  Box? boundsOf(ElementRef ref, {int pass = 1}) =>
      _union(drawablesOf(ref, pass: pass));

  /// What [ref] draws, as `SystemLayout.drawablesOf` gives it, but in sheet
  /// space: each drawable moved down by its system's top, so it lies in
  /// [boundsOf]'s box. None when [ref] is drawn nowhere (a hidden staff, or
  /// an event no longer in the score).
  ///
  /// On a line laid out in play order, where a bar is drawn once per pass,
  /// only the drawables whose left edge is nearest the bar drawn for [pass]
  /// of all the copies of the bar, so a tie running on into the next bar
  /// stays with the pass it starts on. None when the bar plays fewer times.
  /// On a page and on [SheetLayout.oneLine], where a bar stands for all its
  /// passes, all of them whatever [pass].
  Iterable<Drawable> drawablesOf(ElementRef ref, {int pass = 1}) {
    final index = systemOfRef(ref);
    if (index == null) {
      return const [];
    }
    final measure = score.lookup(ref.event)!.ref.measure;
    final top = tops[index];
    return _drawnIn(
      systemAt(index),
      ElementOwner(ref),
      measure,
      pass,
    ).map((drawable) => drawable.shift(0, top));
  }

  /// The drawables of [owner] on [system], in [measure]. On a line laid out
  /// in play order, where the bar is drawn once per pass, only those of the
  /// bar drawn for [pass], and none when the bar plays fewer times: those
  /// that start nearer that copy of the bar than any other. So ink that
  /// hangs left over the barline, as a tie into the bar may, counts as the
  /// bar's, unless the bar before is another copy of it.
  Iterable<Drawable> _drawnIn(
    SystemLayout system,
    Owner owner,
    MeasureId measure,
    int pass,
  ) {
    final drawn = system.drawablesOf(owner);
    return _line == null
        ? drawn
        : drawn.where(
            (d) => _copyNear(system, measure, d.bounds.left)?.pass == pass,
          );
  }

  /// The column over the playing [events] in the space of system [index],
  /// or null when none of them is drawn here.
  ///
  /// [events] are of one bar, as `Timeline.playingAt` gives them, so
  /// their onsets compare. The column reaches across the chords and rests
  /// of the events that started last, on every staff, and down the whole
  /// system as the playhead does. So it keeps one height from note to rest
  /// to note, and an event held from earlier does not stretch it back. A
  /// chord is its heads, accidentals and dots, and not its grace notes,
  /// which sound off the beat, or its ties and marks, which may reach into
  /// the next bar. A `MeasureRest` is centred in its bar, not drawn at its
  /// onset, so it gives the column its width only when nothing else started
  /// with it. The rest of a staff under a measure-repeat sign stands for
  /// the whole bar the sign repeats, and gives the bar's width, on both bars
  /// of a two-bar sign. Events on another system or a hidden staff have no
  /// part in it. On a line laid out in play order it is in the bar drawn for
  /// [pass], `PlaybackPoint.bar`'s.
  Box? playingIn(int index, Iterable<EventRef> events, {int pass = 1}) {
    final system = systemAt(index);
    final drawn = [
      for (final ref in events)
        if (score.lookup(ref) case final timed?
            when systemOf(timed.ref.measure) == index)
          if (_underSign(system, ref, pass) ??
                  _onTheBeat(
                    _drawnIn(
                      system,
                      ElementOwner(ref),
                      timed.ref.measure,
                      pass,
                    ),
                  )
              case final bounds?)
            (timed: timed, bounds: bounds),
    ];
    if (drawn.isEmpty) {
      return null;
    }
    assert(
      drawn.map((d) => d.timed.ref.measure).toSet().length == 1,
      'the playing events are of one bar',
    );
    final latest = drawn
        .map((d) => d.timed.onset)
        .reduce((a, b) => a > b ? a : b);
    final started = drawn.where((d) => d.timed.onset == latest);
    final timed = started.where((d) => d.timed.event is! MeasureRest);
    final across = (timed.isEmpty ? started : timed)
        .map((d) => d.bounds)
        .reduce((a, b) => a.union(b));
    return Box(across.left, 0, across.right, heightOf(index));
  }

  /// The width of the bar of [ref] on [system] drawn for [pass], when
  /// [ref]'s staff there is drawn and under a measure-repeat sign.
  Box? _underSign(SystemLayout system, EventRef ref, int pass) {
    final EventRef(:measure, :staff) = ref;
    final sign = score.measures[score.indexOf(measure)]
        .staff(staff)
        .measureRepeat;
    final bar = system.bars
        .where((bar) => bar.drawnFor(measure, pass))
        .firstOrNull;
    return switch ((sign, bar, system.staffOf(staff))) {
      (_?, final bar?, _?) => Box(bar.left, 0, bar.right, 0),
      _ => null,
    };
  }

  /// The playhead for [point] in sheet space. It is a box of no width
  /// across its system. Null when the bar is not in the score.
  Box? playheadAt(PlaybackPoint point) {
    final index = systemOf(point.bar.measure);
    final x = index == null ? null : playheadIn(index, point);
    return index == null || x == null
        ? null
        : Box(x, tops[index], x, tops[index] + heightOf(index));
  }

  /// The playhead's x in the space of system [index], or null when [point]
  /// is on another system. When the bar that plays next is the one drawn
  /// next on this system, the playhead runs on from the bar's last onset to
  /// that bar's downbeat instead of to the barline, so it meets each
  /// downbeat as it sounds rather than jumping across the barline. On a
  /// line laid out in play order it is in the bar drawn for the point's
  /// pass. On a one-line layout, `LineTrack` gives it for every moment and
  /// back.
  double? playheadIn(int index, PlaybackPoint point) {
    if (systemOf(point.bar.measure) != index) {
      return null;
    }
    final bars = systemAt(index).bars;
    final at = bars.indexWhere(
      (bar) => bar.drawnFor(point.bar.measure, point.bar.pass),
    );
    if (at < 0) {
      return null;
    }
    return playedAxis(
      bars,
      at,
      point.next?.measure,
    ).xAtWholeNotes(point.offset);
  }

  static List<Drawable> _header(
    ScoreMeta meta,
    double width,
    EngravingStyle style,
    TextMeasurer text,
  ) {
    final lines = [
      [(meta.title, TextRole.title, InkRole.title, _Align.centre)],
      [(meta.subtitle, TextRole.subtitle, InkRole.subtitle, _Align.centre)],
      [
        (meta.lyricist, TextRole.credit, InkRole.credit, _Align.left),
        (meta.composer, TextRole.credit, InkRole.credit, _Align.right),
      ],
    ];
    final drawables = <Drawable>[];
    var bottom = 0.0;
    for (final line in lines) {
      final texts = [
        for (final (string, role, ink, align) in line)
          if (string.isNotEmpty)
            (
              string,
              style.specOf(role),
              ink,
              align,
              text.measure(string, style.specOf(role)),
            ),
      ];
      if (texts.isEmpty) {
        continue;
      }
      final y =
          bottom +
          (drawables.isEmpty ? 0 : _headerLineGap) +
          texts.map((entry) => entry.$5.ascent).reduce(math.max);
      for (final (string, spec, ink, align, extent) in texts) {
        final x = switch (align) {
          _Align.left => 0.0,
          _Align.centre => math.max<double>(0, (width - extent.width) / 2),
          _Align.right => math.max<double>(0, width - extent.width),
        };
        drawables.add(
          TextDraw(
            string,
            SpPoint(x, y),
            spec: spec,
            bounds: extent.boxAt(x, y),
            ink: ink,
          ),
        );
        bottom = math.max(bottom, y + extent.descent);
      }
    }
    return drawables;
  }

  static List<double> _stack(
    List<Drawable> header,
    List<SystemPlan> plans,
    EngravingStyle style,
  ) {
    var y = 0.0;
    for (final drawable in header) {
      y = math.max(y, drawable.bounds.bottom + style.systemGap);
    }
    final tops = <double>[];
    for (final plan in plans) {
      tops.add(y);
      y += plan.height + style.systemGap;
    }
    return tops;
  }
}

enum _Align { left, centre, right }
