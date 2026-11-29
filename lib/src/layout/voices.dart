/// Where the chords that the voices of one staff start together stand beside
/// each other. Not exported.
library;

import 'dart:math' as math;

import 'chords.dart';
import 'geometry.dart';

/// Where a chord of [voiceOffsets] stands: how far right of its place alone,
/// and whether its accidentals go right of the chords before it, against its
/// own heads, and not left of them all.
typedef VoiceOffset = ({double x, bool ownAccidentals});

/// The accidentals of a chord of [voiceOffsets] stacked against its own
/// heads alone: the room they take after another chord's head, and their
/// boxes where the chord stands alone.
typedef OwnAccidentals = ({double room, List<Box> boxes});

const double _epsilon = 1e-9;

const List<VoiceOffset> _alone = [(x: 0, ownAccidentals: false)];

/// How far above and below its head an accidental reaches, at most.
const double _accidentalReach = 2;

/// The places of [chords], given in voice order, which keep the heads, the
/// stems and the flags of each clear of the others' and of the accidentals
/// one takes against its own heads. [accidentals] are those of the chord at
/// an index.
///
/// A chord stays on the slice line where nothing of it meets a chord already
/// there. So chords whose stems point apart share it while every head of the
/// upstem one is a third or more above every head of the other, and a unison
/// between them is one head when both write it alike. Otherwise the later one
/// moves right: a downstem chord a second below, until its stem meets the
/// upstem one's, and any other past every head before it, and past a flag
/// level with it. A note of another alteration than one on its step takes its
/// accidental there with it.
///
/// They take their places from the left in voice order, except that where an
/// upstem chord reaches below a downstem one the downstem chord stands left.
/// Of two chords that meet in a unison, the one with fewer dots stands left,
/// and one without a stem on the side the other's stem points away from. A
/// chord that would stand over the accidentals one before it takes against
/// its own heads takes its place first, and that one moves on past it.
List<VoiceOffset> voiceOffsets(
  List<ChordShape> chords, {
  required OwnAccidentals Function(int index) accidentals,
}) {
  if (chords.length < 2) {
    return _alone;
  }
  final offsets = List<VoiceOffset>.filled(chords.length, _alone.first);
  final queue = _leftToRight(chords);
  final placed = <int>[];
  final moved = <(int, int)>{};
  while (queue.isNotEmpty) {
    final i = queue.removeAt(0);
    final offset = _offsetOf(
      chords[i],
      [for (final j in placed) chords[j].shift(offsets[j].x)],
      room: () => accidentals(i).room,
    );
    final standing = chords[i].shift(offset.x);
    final movers = [
      for (final j in placed)
        if (offsets[j].ownAccidentals &&
            !moved.contains((i, j)) &&
            _over(standing, accidentals(j).boxes, offsets[j].x))
          j,
    ];
    if (movers.isEmpty) {
      offsets[i] = offset;
      placed.add(i);
    } else {
      for (final j in movers) {
        moved.add((i, j));
        placed.remove(j);
      }
      queue.insertAll(0, [i, ...movers]);
    }
  }
  return offsets;
}

/// Where [chord] stands beside [before], the chords already placed: the
/// first place where it meets none of them, or past them all. [room] is
/// what its accidentals take after another chord's head.
VoiceOffset _offsetOf(
  ChordShape chord,
  List<ChordShape> before, {
  required double Function() room,
}) {
  final stemsMeet = [
    for (final other in before)
      if (other.stem == StemSide.up && chord.stem == StemSide.down)
        other.stemLeft - chord.stemLeft,
  ]..sort();
  final x = [0.0, ...stemsMeet]
      .where((x) => before.every((other) => !_meet(other, chord.shift(x))))
      .firstOrNull;
  if (x != null) {
    return (x: x, ownAccidentals: false);
  }
  final inner = before.any((other) => _altersUnison(other, chord))
      ? room()
      : 0.0;
  final past = _pastAll(
    before,
    chord,
    reach: inner > 0 ? _accidentalReach : 0,
  );
  return (x: past - chord.left + inner, ownAccidentals: inner > 0);
}

/// Whether a head, the stem or the flag of [chord] is drawn over one of
/// [signs] moved [dx] to the right.
bool _over(ChordShape chord, List<Box> signs, double dx) {
  final ink = [...chord.boxes, ?chord.stemRun, ?chord.flag];
  for (final sign in signs) {
    final at = sign.shift(dx, 0);
    for (final box in ink) {
      if (_across(box.left, box.right, at.left, at.right) > _epsilon &&
          _across(box.top, box.bottom, at.top, at.bottom) > _epsilon) {
        return true;
      }
    }
  }
  return false;
}

/// The right edge of the heads of [before], and of a flag among theirs that
/// is level with [chord] or within [reach] of it.
double _pastAll(
  List<ChordShape> before,
  ChordShape chord, {
  required double reach,
}) {
  final (:top, :bottom) = (
    top: chord.headsBox.top - reach,
    bottom: chord.headsBox.bottom + reach,
  );
  var past = double.negativeInfinity;
  for (final other in before) {
    past = math.max(past, other.right);
    if (other.flag case final flag?
        when _across(flag.top, flag.bottom, top, bottom) > _epsilon) {
      past = math.max(past, flag.right);
    }
  }
  return past;
}

/// Whether [a] and [b] write a head of one as a head of the other.
bool sharesHead(ChordShape a, ChordShape b) => [
  for (var i = 0; i < a.heads.length; i++)
    for (var j = 0; j < b.heads.length; j++) _oneHead(a, i, b, j),
].contains(true);

/// The order [chords] take their places in from the left.
List<int> _leftToRight(List<ChordShape> chords) {
  final order = <int>[];
  for (var i = 0; i < chords.length; i++) {
    final at = order.indexWhere((j) => _standsLeft(chords[i], chords[j]));
    order.insert(at < 0 ? order.length : at, i);
  }
  return order;
}

/// Whether [later] stands left of [earlier], a chord before it in voice order.
bool _standsLeft(ChordShape later, ChordShape earlier) {
  if (later.stem != earlier.stem) {
    final up = later.stem == StemSide.up ? later : earlier;
    final down = later.stem == StemSide.up ? earlier : later;
    if (down.heads.last.step > up.heads.first.step) {
      return later.stem == StemSide.down;
    }
  }
  if (!later.heads.any((h) => earlier.heads.any((k) => h.step == k.step))) {
    return false;
  }
  if (later.stemmed != earlier.stemmed) {
    // The stem of the one that has it then stands outside the two.
    return later.stemmed
        ? later.stem == StemSide.down
        : earlier.stem == StemSide.up;
  }
  return later.value.dots < earlier.value.dots;
}

/// Whether [a] and [b], each where it stands, draw a head over a head or a
/// stem through one, or join stems that write two values.
bool _meet(ChordShape a, ChordShape b) {
  if (a.stemmed &&
      b.stemmed &&
      a.stem == b.stem &&
      !_stemsAlike(a, b) &&
      _across(a.left, a.right, b.left, b.right) > _epsilon) {
    return true;
  }
  for (final (i, h) in a.heads.indexed) {
    for (final (j, k) in b.heads.indexed) {
      final steps = (h.step - k.step).abs();
      if (steps > 1 || _oneHead(a, i, b, j)) {
        continue;
      }
      // Heads a second apart may meet over a stem.
      final allowed = steps == 1 && a.stemmed && b.stemmed
          ? a.stemThickness
          : 0;
      final (box, other) = (a.boxes[i], b.boxes[j]);
      if (_across(box.left, box.right, other.left, other.right) >
          allowed + _epsilon) {
        return true;
      }
    }
  }
  return _stemThrough(a, b) ||
      _stemThrough(b, a) ||
      _flagOver(a, b) ||
      _flagOver(b, a);
}

/// Whether the flag of [a] is drawn over a head of [b] that it does not
/// write with [a], further than over a stem.
bool _flagOver(ChordShape a, ChordShape b) {
  final flag = a.flag;
  if (flag == null) {
    return false;
  }
  for (final (j, box) in b.boxes.indexed) {
    if (_across(flag.left, flag.right, box.left, box.right) >
            a.stemThickness + _epsilon &&
        _across(flag.top, flag.bottom, box.top, box.bottom) > _epsilon &&
        !_writes(a, b, j)) {
      return true;
    }
  }
  return false;
}

/// Whether a head of [a] is also head [j] of [b].
bool _writes(ChordShape a, ChordShape b, int j) {
  for (var i = 0; i < a.heads.length; i++) {
    if (_oneHead(a, i, b, j)) {
      return true;
    }
  }
  return false;
}

/// Whether [a] and [b] can hang from one stem and read as one chord.
bool _stemsAlike(ChordShape a, ChordShape b) =>
    a.value == b.value && !a.beamed && !b.beamed;

/// Whether the stem of [a] runs through a head of [b], past the head it
/// leaves and short of its tip.
bool _stemThrough(ChordShape a, ChordShape b) {
  if (!a.stemmed || (a.stem == b.stem && _stemsAlike(a, b))) {
    return false;
  }
  final toward = a.stem == StemSide.up ? 1 : -1;
  final foot = a.stem == StemSide.up ? a.heads.first : a.heads.last;
  final far = a.stem == StemSide.up ? a.heads.last : a.heads.first;
  final reach = (far.step - foot.step) * toward + stemLength * 2;
  for (final (j, head) in b.heads.indexed) {
    final past = (head.step - foot.step) * toward;
    if (past <= 0 || past > reach || _writes(a, b, j)) {
      continue;
    }
    final box = b.boxes[j];
    final through = _across(
      a.stemLeft,
      a.stemLeft + a.stemThickness,
      box.left,
      box.right,
    );
    if (through > a.stemThickness / 2) {
      return true;
    }
  }
  return false;
}

/// Whether head [i] of [a] and head [j] of [b] are one head that both voices
/// write: one place, glyph and alteration, the same dots, and not a head
/// without a stem.
bool _oneHead(ChordShape a, int i, ChordShape b, int j) {
  final (h, k) = (a.heads[i], b.heads[j]);
  return a.stemmed &&
      b.stemmed &&
      h.glyph == k.glyph &&
      h.alter == k.alter &&
      a.value.dots == b.value.dots &&
      a.boxes[i] == b.boxes[j];
}

/// Whether [a] and [b] write one step with two alterations.
bool _altersUnison(ChordShape a, ChordShape b) => a.heads.any(
  (h) => b.heads.any((k) => h.step == k.step && h.alter != k.alter),
);

/// How far the spans from [left] to [right] and from [from] to [to] overlap,
/// negative by the room between them.
double _across(double left, double right, double from, double to) =>
    math.min(right, to) - math.max(left, from);
