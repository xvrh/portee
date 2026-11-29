import 'dart:convert';
import 'dart:math' as math;

/// Pixels per staff space in every SVG and PNG the harness writes.
const pxPerSp = 10.0;

/// A fraction in quarter notes, written "n/d" so Python reads it exactly.
String q(int numerator, int denominator) {
  var n = numerator, d = denominator;
  if (d < 0) {
    n = -n;
    d = -d;
  }
  final g = _gcd(n.abs(), d);
  return '${n ~/ g}/${d ~/ g}';
}

/// The simplest fraction within 1e-6 of [x], denominator at most 5000.
(int, int) rational(double x) {
  var h0 = 0, h1 = 1, k0 = 1, k1 = 0;
  var v = x;
  for (var i = 0; i < 30; i++) {
    final a = v.floor();
    final h2 = a * h1 + h0, k2 = a * k1 + k0;
    if (k2 > 5000) break;
    h0 = h1;
    h1 = h2;
    k0 = k1;
    k1 = k2;
    if ((x - h1 / k1).abs() < 1e-6) break;
    final f = v - a;
    if (f.abs() < 1e-12) break;
    v = 1 / f;
  }
  return (h1, k1);
}

int _gcd(int a, int b) => b == 0 ? (a == 0 ? 1 : a) : _gcd(b, a % b);

/// One thing an engine drew, in staff spaces: x from the layout's origin,
/// y down from the top line of the first staff.
///
/// [kind] is the shared vocabulary every check reads (notehead, stem, beam,
/// accidental, dot, flag, rest, ledger, staffLine, barline, clef, keySig,
/// timeSig, articulation, fermata, breath, ornament, dynamics, hairpin, slur,
/// tie, lyric, lyricLine, lyricLabel, chordSymbol, tempo, text, volta,
/// repeat, tuplet, tupletBracket, navigation, brace, other). [owner] groups
/// the parts of one note or chord; [mark] groups the parts of one marking.
class Ink {
  Ink(
    this.kind,
    this.box, {
    this.glyph,
    this.owner,
    this.staff,
    this.mark,
    this.points,
    this.width,
    this.text,
    this.note,
    this.grace = false,
  });

  final String kind;
  final List<double> box;
  final String? glyph;
  final String? owner;
  final int? staff;
  final String? mark;

  /// A polygon (beams) when [width] is null, else a polyline stroked
  /// [width] thick (lines, slurs, ties).
  final List<List<double>>? points;
  final double? width;
  final String? text;

  /// The note a notehead is, by the id in [EngineResult.notes].
  final String? note;
  final bool grace;

  Map<String, Object?> toJson() => {
    'k': kind,
    'b': [for (final v in box) _r(v)],
    if (glyph != null) 'g': glyph,
    if (owner != null) 'o': owner,
    if (staff != null) 's': staff,
    if (mark != null) 'm': mark,
    if (points != null)
      'p': [
        for (final p in points!) [_r(p[0]), _r(p[1])],
      ],
    if (width != null) 'w': _r(width!),
    if (text != null) 't': text,
    if (note != null) 'nid': note,
    if (grace) 'grace': true,
  };
}

double _r(double v) => (v * 1000).roundToDouble() / 1000;

List<double> lineBox(double x1, double y1, double x2, double y2, double t) => [
  math.min(x1, x2) - t / 2,
  math.min(y1, y2) - t / 2,
  math.max(x1, x2) + t / 2,
  math.max(y1, y2) + t / 2,
];

List<double> polyBox(List<List<double>> pts, [double pad = 0]) {
  var l = double.infinity, t = double.infinity;
  var r = -double.infinity, b = -double.infinity;
  for (final p in pts) {
    l = math.min(l, p[0]);
    t = math.min(t, p[1]);
    r = math.max(r, p[0]);
    b = math.max(b, p[1]);
  }
  return [l - pad, t - pad, r + pad, b + pad];
}

List<List<double>> cubic(
  List<double> p0,
  List<double> p1,
  List<double> p2,
  List<double> p3, {
  int segments = 16,
}) {
  final out = <List<double>>[];
  for (var i = 0; i <= segments; i++) {
    final t = i / segments, u = 1 - t;
    out.add([
      u * u * u * p0[0] +
          3 * u * u * t * p1[0] +
          3 * u * t * t * p2[0] +
          t * t * t * p3[0],
      u * u * u * p0[1] +
          3 * u * u * t * p1[1] +
          3 * u * t * t * p2[1] +
          t * t * t * p3[1],
    ]);
  }
  return out;
}

/// The SVG an adapter writes while it walks its engine's primitives, in
/// staff-space user units, with an empty `lint` group the contact sheet
/// fills with outlines later.
class SvgOut {
  SvgOut(this.bravuraUrl);

  final String bravuraUrl;
  final _body = StringBuffer();
  var _l = double.infinity, _t = double.infinity;
  var _r = -double.infinity, _b = -double.infinity;

  void extend(List<double> box) {
    if (box.any((v) => !v.isFinite)) return;
    _l = math.min(_l, box[0]);
    _t = math.min(_t, box[1]);
    _r = math.max(_r, box[2]);
    _b = math.max(_b, box[3]);
  }

  void add(String element) => _body.writeln(element);

  static String n(double v) => v.toStringAsFixed(3);

  static String esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  void glyph(
    int codepoint,
    double x,
    double y,
    double scale,
    String cls, {
    double stretch = 1,
  }) => add(
    stretch == 1
        ? '<text class="m $cls" x="${n(x)}" y="${n(y)}" font-size="${n(4 * scale)}">&#x${codepoint.toRadixString(16)};</text>'
        : '<text class="m $cls" font-size="${n(4 * scale)}" transform="translate(${n(x)} ${n(y)}) scale(1 ${n(stretch)})">&#x${codepoint.toRadixString(16)};</text>',
  );

  void line(
    double x1,
    double y1,
    double x2,
    double y2,
    double t,
    String cls, {
    String? dash,
    bool round = false,
  }) => add(
    '<line class="$cls" x1="${n(x1)}" y1="${n(y1)}" x2="${n(x2)}" y2="${n(y2)}" stroke-width="${n(t)}"'
    '${dash == null ? '' : ' stroke-dasharray="$dash"'}${round ? ' stroke-linecap="round"' : ''}/>',
  );

  void polygon(List<List<double>> pts, String cls) => add(
    '<polygon class="$cls" points="${pts.map((p) => '${n(p[0])},${n(p[1])}').join(' ')}"/>',
  );

  void path(String d, String cls, {double? stroke}) => add(
    '<path class="$cls" d="$d"${stroke == null ? '' : ' stroke="#000" stroke-width="${n(stroke)}"'}/>',
  );

  void text(
    String s,
    double x,
    double y,
    double size,
    String cls, {
    bool bold = false,
    bool italic = false,
    String anchor = 'start',
  }) => add(
    '<text class="t $cls" x="${n(x)}" y="${n(y)}" font-size="${n(size)}"'
    '${anchor == 'start' ? '' : ' text-anchor="$anchor"'}'
    '${bold ? ' font-weight="bold"' : ''}${italic ? ' font-style="italic"' : ''}>${esc(s)}</text>',
  );

  /// The finished SVG with a one-space margin, and its viewBox origin and
  /// size in staff spaces.
  ({String svg, List<double> origin, List<double> size}) finish() {
    if (!_l.isFinite) {
      _l = 0;
      _t = 0;
      _r = 1;
      _b = 1;
    }
    final x0 = _l - 1, y0 = _t - 1;
    final w = _r - _l + 2, h = _b - _t + 2;
    final svg =
        '''
<svg xmlns="http://www.w3.org/2000/svg" width="${(w * pxPerSp).ceil()}" height="${(h * pxPerSp).ceil()}" viewBox="${n(x0)} ${n(y0)} ${n(w)} ${n(h)}">
<style>@font-face{font-family:GoldenBravura;src:url("$bravuraUrl")} .m{font-family:GoldenBravura} .t{font-family:"Times New Roman",Times,serif} line,path{stroke:#000;fill:none} polygon{fill:#000} path.fill{fill:#000;stroke:none}</style>
<rect x="${n(x0)}" y="${n(y0)}" width="${n(w)}" height="${n(h)}" fill="#fff"/>
$_body<g id="lint"></g>
</svg>
''';
    return (svg: svg, origin: [x0, y0], size: [w, h]);
  }
}

/// What one engine made of one piece.
class EngineResult {
  EngineResult(this.engine, this.version);

  final String engine;
  final String version;
  Map<String, Object?> import = {'ok': false};
  Map<String, Object?> layout = {'ok': false};
  int staves = 0;
  final notes = <Map<String, Object?>>[];
  Map<String, Object?>? played;
  final ink = <Ink>[];

  /// Each slur with the notes of the chords it starts and ends on, by their
  /// ids in [notes]; its ink's mark is its id.
  final slurs = <Map<String, Object?>>[];
  final warnings = <String>[];
  String? svg;
  List<double>? origin, size;

  Map<String, Object?> toJson() => {
    'engine': engine,
    'version': version,
    'import': import,
    'layout': layout,
    'staves': staves,
    'notes': notes,
    'slurs': slurs,
    'played': played,
    'warnings': warnings,
    'origin': origin,
    'size': size,
    'ink': [for (final i in ink) i.toJson()],
  };

  String encode() => jsonEncode(toJson());
}

/// Times a call: the first run, then the median of [warm] more.
({double first, double warm}) timed(void Function() f, {int warm = 3}) {
  final sw = Stopwatch()..start();
  f();
  final first = sw.elapsedMicroseconds / 1000;
  final runs = <double>[];
  for (var i = 0; i < warm; i++) {
    sw
      ..reset()
      ..start();
    f();
    runs.add(sw.elapsedMicroseconds / 1000);
  }
  runs.sort();
  return (first: first, warm: runs.isEmpty ? first : runs[runs.length ~/ 2]);
}
