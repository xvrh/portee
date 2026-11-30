/// The head a reader pins at the left edge of a line that scrolls. Only
/// [PinnedHead] is exported.
library;

import 'dart:math' as math;

import '../model/model.dart';

import 'drawable.dart';
import 'hit.dart';
import 'signatures.dart';
import 'style.dart';
import 'system_layout.dart';

/// The clef and key in force on each staff of a system, laid out as a
/// system starts, for a reader to pin over the left edge of a view while
/// the line scrolls under it. `SheetLayout.pinnedHeadIn` gives the head for
/// the view's left edge.
///
/// Each change of clef, key or meter is followed by a head, which a view
/// pins once its left edge is near enough for that head, or the head before
/// it when that one is wider, to reach the change's sign: a small clef, or
/// a key signature with its naturals. So no pinned head covers the sign of
/// a change after it, and the music right of a pinned head reads in the
/// clef and key it prints, but where a head narrower than the one before
/// takes over: there the music up to the sign it follows still reads in the
/// one before. A change that prints no sign is reached at its bar's left
/// edge, or at its time inside the bar.
final class PinnedHead {
  /// Makes a head pinned from [from] to [to].
  const PinnedHead({
    required this.from,
    required this.to,
    required this.drawables,
    required this.width,
  });

  /// The view's left edge from which this head is pinned, in system space:
  /// 0 for the first, else where this head, or the one before it when that
  /// one is wider, pinned there, reaches the sign of the change this head
  /// follows.
  final double from;

  /// Where the next head is pinned from, or the system's width for the
  /// last.
  final double to;

  /// The glyphs of the head, each on its staff, with x from the head's left
  /// edge at 0 and y in system space. They are each visible staff's clef at
  /// full size and its key as the staff writes it, with no natural for a
  /// key it left. The meter the system starts with comes after them until
  /// the first change of meter, and the meter in force everywhere under
  /// `EngravingStyle.meterEverySystem`. The clefs and keys stand where a
  /// system starting at the same point draws them from its own left edge,
  /// unless that system starts on a key change and prints naturals for it.
  final List<Drawable> drawables;

  /// From the head's left edge to the end of its last sign with the gap a
  /// system's head leaves after it.
  final double width;
}

/// The heads a view pins over [system], left to right, from a left edge at
/// 0 to the system's width. [views], one for each of the system's bars as it
/// was laid out, give the clefs and keys of its bars, and the system's drawn
/// signs where each change starts.
List<PinnedHead> pinnedHeads(
  SystemLayout system,
  List<MeasureView> views,
  EngravingStyle style,
) {
  final starts = _signStarts(system);
  final heads = _Heads(views.first, style);
  for (final (index, bar) in system.bars.indexed) {
    final view = views[index];
    double sign(SignatureKind kind, Moment offset) =>
        starts[(kind, ScorePoint(bar.measure, offset), bar.pass)] ??
        (offset.isZero ? bar.left : bar.time.xAt(offset));
    if (index > 0) {
      if (view.staves.any((staff) => staff.clefChanged)) {
        heads
          ..clefs = [for (final staff in view.staves) staff.clef]
          ..enter(sign(SignatureKind.clef, Moment.zero));
      }
      if (view.keyChanged) {
        heads
          ..keys = [for (final staff in view.staves) staff.writtenKey]
          ..enter(sign(SignatureKind.key, Moment.zero));
      }
      if (view.meterChanged) {
        heads
          ..meter = style.meterEverySystem ? view.column.meter : null
          ..enter(sign(SignatureKind.meter, Moment.zero));
      }
    }
    for (final offset in _clefChangeOffsets(view)) {
      heads
        ..clefs = [
          for (final staff in view.staves) staff.source.clefAt(offset),
        ]
        ..enter(sign(SignatureKind.clef, offset));
    }
  }
  return heads.placed(system);
}

/// Where the signs of each kind drawn at each point of [system] for each
/// pass start, the leftmost over its staves.
Map<(SignatureKind, ScorePoint, int?), double> _signStarts(
  SystemLayout system,
) {
  final starts = <(SignatureKind, ScorePoint, int?), double>{};
  for (final PlacedSignature(:signature, :bounds) in system.signatures) {
    starts.update(
      (signature.kind, signature.at, signature.pass),
      (left) => math.min(left, bounds.left),
      ifAbsent: () => bounds.left,
    );
  }
  return starts;
}

/// The offsets inside [view]'s bar where a clef changes on any staff, in
/// time order.
List<Moment> _clefChangeOffsets(MeasureView view) => {
  for (final staff in view.staves)
    for (final change in staff.source.clefChanges) change.offset,
}.toList()..sort((a, b) => a.compareTo(b));

/// The heads of a system as its changes are walked, left to right, each
/// with where the sign of the change it follows starts. Set what changes,
/// then [enter] where its sign starts.
final class _Heads {
  _Heads(MeasureView opening, this._style)
    : clefs = [for (final staff in opening.staves) staff.clef],
      keys = [for (final staff in opening.staves) staff.writtenKey],
      meter = opening.printsMeter || _style.meterEverySystem
          ? opening.column.meter
          : null {
    enter(0);
  }

  final EngravingStyle _style;
  final List<({double sign, BarHead head})> _heads = [];

  List<Clef> clefs;
  List<KeySignature> keys;
  Meter? meter;

  /// Adds the head of what is in force now, after a change whose sign
  /// starts at [x]. A head the same as the one before it adds nothing, and
  /// of changes whose signs start at one x the last one's head stands.
  void enter(double x) {
    final head = systemHead(
      [
        for (final (staff, clef) in clefs.indexed)
          (clef: clef, key: keys[staff], cancels: null),
      ],
      meter: meter,
      style: _style,
    );
    final sign = _heads.isEmpty ? 0.0 : math.max(x, _heads.last.sign);
    if (_heads.isNotEmpty && _heads.last.sign == sign) {
      _heads.removeLast();
    }
    if (_heads.isEmpty || _heads.last.head != head) {
      _heads.add((sign: sign, head: head));
    }
  }

  /// Each head with the left edge it is pinned from, which is where it, or
  /// the head before it when wider, reaches its sign, or further left where
  /// a later head is pinned from. A head that a later one overtakes so is
  /// never pinned.
  List<PinnedHead> placed(SystemLayout system) {
    final froms = List<double>.filled(_heads.length, 0);
    var from = double.infinity;
    for (var i = _heads.length - 1; i > 0; i--) {
      final reach = math.max(_heads[i].head.width, _heads[i - 1].head.width);
      from = math.min(from, math.max(0, _heads[i].sign - reach));
      froms[i] = from;
    }
    final pinned = <int>[];
    for (var i = 0; i < _heads.length; i++) {
      if (i + 1 < _heads.length && froms[i + 1] <= froms[i]) {
        continue;
      }
      if (pinned.isEmpty || _heads[pinned.last].head != _heads[i].head) {
        pinned.add(i);
      }
    }
    return [
      for (final (index, i) in pinned.indexed)
        PinnedHead(
          from: froms[i],
          to: index + 1 < pinned.length
              ? froms[pinned[index + 1]]
              : system.width,
          drawables: [
            for (final item in _heads[i].head.items)
              item.drawable
                  .shift(0, system.staves[item.staff].top)
                  .onStaff(system.staves[item.staff].staff),
          ],
          width: _heads[i].head.width,
        ),
    ];
  }
}
