import 'dart:convert';

import 'package:portee/portee.dart';

import 'layout/support/fake_measurer.dart';

/// What a piece engraves to and plays, as JSON with one item on each line, so
/// that a change reads as a diff. Lengths are staff spaces and times seconds.
String snapshotOf(String xml) {
  final (:score, :warnings) = importMusicXml(xml);
  final system = _oneLine(score).systemAt(0);
  final timeline = Timeline(score);
  final sections = <String, List<Object>>{
    'warnings': [for (final warning in warnings) '$warning'],
    'size': [1, _n(system.width), _n(system.height)],
    'staves': [
      for (final s in system.staves) [s.staff.value, _n(s.top), s.lines],
    ],
    'bars': [for (final bar in system.bars) _bar(bar)],
    'signatures': [for (final placed in system.signatures) _signature(placed)],
    'items': [for (final drawable in system.drawables) _item(drawable)],
    'playedBars': [
      for (final bar in timeline.bars)
        [
          bar.measure.value,
          bar.pass,
          '${bar.onset}',
          '${bar.length}',
          _t(bar.start),
          _t(bar.end),
        ],
    ],
    'attacks': [for (final attack in timeline.attacks) _attack(attack)],
  };
  return '{\n${sections.entries.map(_section).join(',\n')}\n}\n';
}

/// The piece of [xml] and its layout as a reader draws it, on one line with
/// no header.
({Score score, SheetLayout layout}) oneLineOf(String xml) {
  final score = scoreFromMusicXml(xml);
  return (score: score, layout: _oneLine(score));
}

SheetLayout _oneLine(Score score) => SheetLayout(
  score.copyWith(
    meta: const ScoreMeta(),
    measures: Seq([
      for (final column in score.measures)
        column.copyWith(breakBefore: () => null),
    ]),
  ),
  width: 1000000,
  text: const FakeMeasurer(),
  style: const EngravingStyle(justify: false),
);

String _section(MapEntry<String, List<Object>> section) {
  final rows = section.value.map(jsonEncode).join(',\n');
  return '"${section.key}": [${rows.isEmpty ? '' : '\n$rows\n'}]';
}

num _rounded(double value, int scale) {
  final units = (value * scale).round();
  return units % scale == 0 ? units ~/ scale : units / scale;
}

num _n(double value) => _rounded(value, 1000);

num _t(double seconds) => _rounded(seconds, 10000);

/// Onset and duration in quarters, start and end in seconds, the played
/// bar, key, cents, staff, event and note, then the notes tied on.
List<Object> _attack(Attack attack) => [
  '${attack.onset}',
  '${attack.duration}',
  _t(attack.start),
  _t(attack.end),
  attack.bar.index,
  attack.key,
  attack.cents,
  attack.note.event.staff.value,
  attack.note.event.id.value,
  attack.note.note.value,
  for (final ref in attack.tied) ref.note.value,
];

List<num> _p(SpPoint point) => [_n(point.x), _n(point.y)];

List<num> _box(Box box) => [
  _n(box.left),
  _n(box.top),
  _n(box.right),
  _n(box.bottom),
];

List<Object?> _bar(PlacedBar bar) => [
  bar.measure.value,
  bar.number,
  bar.barline.name,
  bar.repeatStart,
  bar.repeatEnd?.times,
  _n(bar.left),
  _n(bar.right),
  '${bar.length}',
  [
    for (final (moment, x) in bar.time.stops) ['$moment', _n(x)],
  ],
];

List<Object> _signature(PlacedSignature placed) => [
  placed.signature.kind.name,
  placed.signature.staff.value,
  '${placed.signature.at}',
  _box(placed.bounds),
];

String? _owner(Owner? owner) => switch (owner) {
  ElementOwner(ref: NoteRef(:final event, :final note)) =>
    'note ${event.measure.value}.${event.staff.value}.${event.id.value}'
        '.${note.value}',
  ElementOwner(ref: EventRef(:final measure, :final staff, :final id)) =>
    'event ${measure.value}.${staff.value}.${id.value}',
  SpannerOwner(:final id) => 'spanner ${id.value}',
  null => null,
};

List<Object?> _item(Drawable d) => [
  d.ink.name,
  d.staff?.value,
  _owner(d.owner),
  ...switch (d) {
    GlyphDraw() => [
      'glyph',
      d.glyph.name,
      _p(d.origin),
      _n(d.scale),
      _n(d.stretch),
    ],
    LineDraw() => [
      'line',
      _p(d.from),
      _p(d.to),
      _n(d.thickness),
      d.dash.name,
    ],
    PolygonDraw() => ['polygon', d.points.map(_p).toList()],
    TextDraw() => [
      'text',
      d.text,
      _p(d.origin),
      _n(d.spec.size),
      d.spec.bold,
      d.spec.italic,
      d.spec.family,
      d.enclosed,
      _box(d.bounds),
    ],
    CurveDraw() => [
      'curve',
      [d.start, d.control1, d.control2, d.end].map(_p).toList(),
      _n(d.endThickness),
      _n(d.midThickness),
      d.dashed,
    ],
    GlyphRunDraw() => ['run', d.glyph.name, _p(d.from), _p(d.to), d.count],
  },
];
