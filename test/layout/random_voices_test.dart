import 'dart:math';

import 'package:portee/portee.dart';
import 'package:portee/src/layout/bar_layout.dart';
import 'package:test/test.dart';

import 'support/bars.dart';
import 'support/fake_measurer.dart';

const EngravingStyle style = EngravingStyle.standard;

const List<NoteValue> _values = [
  NoteValue.whole,
  NoteValue(DurationBase.half, dots: 1),
  NoteValue.half,
  NoteValue(DurationBase.quarter, dots: 2),
  NoteValue(DurationBase.quarter, dots: 1),
  NoteValue.quarter,
  NoteValue(DurationBase.eighth, dots: 1),
  NoteValue.eighth,
  NoteValue.sixteenth,
];

const List<String> _alterations = ['', '', '', '#', 'b'];

/// What one voice must not draw over another's.
const Set<InkRole> _kept = {
  InkRole.notehead,
  InkRole.accidental,
  InkRole.flag,
  InkRole.stem,
  InkRole.dot,
  InkRole.rest,
};

/// A chord of one to three notes, or now and then a rest, of [value] for
/// voice [voice] of a slice. Its notes are within a fourth of [around], a
/// step from C4 up, so that the voices meet in seconds and unisons.
VoiceItem _eventOf(Random random, int voice, int around, NoteValue value) {
  final id = (voice + 1) * 100;
  if (random.nextInt(8) == 0) {
    return restOf(id, value);
  }
  final notes = 1 + random.nextInt(3);
  final steps = {
    for (var i = 0; i < notes; i++) around + random.nextInt(9) - 4,
  }.toList()..sort();
  String name(int step) {
    final alteration = _alterations[random.nextInt(_alterations.length)];
    return '${'CDEFGAB'[step % 7]}$alteration${(step / 7).floor() + 4}';
  }

  return chordOf(id, steps.map(name).join(' '), value: value);
}

/// The voice that [drawable] of a slice of [_eventOf] events is of, or null
/// for the hidden rests that fill the bar.
int? _voiceOf(Drawable drawable) => switch (drawable.owner) {
  ElementOwner(:final ref) when ref.event.id.value < 900 =>
    ref.event.id.value ~/ 100,
  _ => null,
};

/// Whether [a] and [b] are one glyph in one place, as a head or a dot that
/// two voices write alike.
bool _alike(Drawable a, Drawable b) =>
    a is GlyphDraw &&
    b is GlyphDraw &&
    a.glyph == b.glyph &&
    a.bounds == b.bounds;

/// Whether [a] is drawn over [b] further than a stem's thickness, which two
/// heads a second apart share. Stems on one line are one stem.
bool _over(Drawable a, Drawable b, double stem) {
  if (a.ink == InkRole.stem &&
      b.ink == InkRole.stem &&
      (a.bounds.left - b.bounds.left).abs() < 1e-9) {
    return false;
  }
  final across =
      min(a.bounds.right, b.bounds.right) - max(a.bounds.left, b.bounds.left);
  final down =
      min(a.bounds.bottom, b.bounds.bottom) - max(a.bounds.top, b.bounds.top);
  return across > stem + 1e-6 && down > 1e-6;
}

String _named(VoiceItem item) => switch (item) {
  ChordEvent(:final notes, :final value) =>
    '${[for (final note in notes) (note as PitchedNote).pitch.toString()]} '
        '$value',
  RestEvent(:final value) => 'rest $value',
  _ => '$item',
};

void main() {
  test('over random slices of two and three voices, no head, accidental, '
      'flag, stem, dot or rest of one voice is drawn over another\'s', () {
    final stem = style.font.defaults.stemThickness;
    final clashes = <String>[];
    var slices = 0;
    for (var seed = 0; seed < 6000; seed++) {
      final random = Random(seed);
      final around = random.nextInt(13);
      final values = [
        for (var v = 0; v < 2 + seed % 2; v++)
          _values[random.nextInt(_values.length)],
      ];
      // Voices one and three, both upstem, often move together.
      if (values.length == 3 && random.nextBool()) {
        values[2] = values[0];
      }
      final voices = [
        for (final (v, value) in values.indexed)
          [_eventOf(random, v, around, value)],
      ];
      final layout = layoutBar(
        barOf(
          voices[0],
          two: voices[1],
          three: voices.elementAtOrNull(2) ?? [],
        ),
        style,
        const FakeMeasurer(),
      );
      slices++;
      final drawn = [
        for (final item in layout.items)
          if (item.slice == 0 &&
              _kept.contains(item.drawable.ink) &&
              _voiceOf(item.drawable) != null)
            item.drawable,
      ];
      bool writes(int? voice, Drawable drawable) => drawn.any(
        (own) => _voiceOf(own) == voice && _alike(own, drawable),
      );
      for (final (i, a) in drawn.indexed) {
        for (final b in drawn.skip(i + 1)) {
          if (_voiceOf(a) != _voiceOf(b) &&
              !writes(_voiceOf(a), b) &&
              !writes(_voiceOf(b), a) &&
              _over(a, b, stem)) {
            clashes.add(
              'seed $seed, ${a.ink.name} over ${b.ink.name}: '
              '${voices.map((v) => _named(v.single)).join(' / ')}',
            );
          }
        }
      }
    }

    expect(slices, 6000);
    expect(clashes, isEmpty, reason: clashes.take(10).join('\n'));
  });
}
