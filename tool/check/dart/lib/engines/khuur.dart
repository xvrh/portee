import 'package:khuur_score_layout/khuur_score_layout.dart';
import 'package:khuur_score_model/khuur_score_model.dart';

import '../src/engine.dart';
import '../src/out.dart';
import '../src/ttf.dart';

final class _Measurer implements TextMeasurer {
  const _Measurer(this.faces);
  final TextFaces faces;

  @override
  TextExtent measure(String text, TextSpec spec) {
    final m = faces.of(bold: spec.bold, italic: spec.italic);
    return TextExtent(
      width: m.width(text, spec.size),
      ascent: m.ascent * spec.size,
      descent: m.descent * spec.size,
    );
  }
}

/// khuur_score_model + khuur_score_layout: MusicXML → Score → one system
/// (breaks cleared, no justification), read back from its drawables, which
/// carry a role ([InkRole]) and an owner.
class KhuurEngine implements Engine {
  KhuurEngine(this.assets, this.faces);

  final String assets;
  final TextFaces faces;

  @override
  String get name => 'khuur';

  @override
  String get version => '0.7.0+vendored';

  @override
  EngineResult run(String xml) {
    final out = EngineResult(name, version);
    late Score score;
    try {
      late List<ImportWarning> warnings;
      final t = timed(() => (:score, :warnings) = importMusicXml(xml));
      out.import = {
        'ok': true,
        'ms': t.first,
        'warmMs': t.warm,
        'warnings': [for (final w in warnings) '$w'],
      };
    } catch (e, st) {
      out.import = {'ok': false, 'error': '$e', 'stack': _top(st)};
      return out;
    }
    late Score ribbon;
    late SheetLayout layout;
    late SystemLayout system;
    final text = _Measurer(faces);
    try {
      final t = timed(() {
        ribbon = score.copyWith(
          meta: const ScoreMeta(),
          measures: Seq([
            for (final column in score.measures)
              column.copyWith(breakBefore: () => null),
          ]),
        );
        layout = SheetLayout(
          ribbon,
          width: 1e6,
          text: text,
          style: const EngravingStyle(justify: false),
        );
        system = layout.systemAt(0);
      });
      out.layout = {
        'ok': true,
        'ms': t.first,
        'warmMs': t.warm,
        'systems': layout.systemCount,
      };
      if (layout.systemCount > 1) {
        out.warnings.add(
          '${layout.systemCount} systems, only the first is checked',
        );
      }
    } catch (e, st) {
      out.layout = {'ok': false, 'error': '$e', 'stack': _top(st)};
      _notes(out, score, null, null);
      return out;
    }
    out.staves = system.staves.length;
    final staffIndex = {
      for (final (i, s) in system.staves.indexed) s.staff: i,
    };
    final top0 = system.staves.first.top;
    final svg = SvgOut('file://$assets/Bravura.otf');
    final heads = <NoteId, (double, double)>{};
    final graceHeads = <EventId, int>{};
    for (final d in system.drawables) {
      _draw(out, svg, d, top0, staffIndex, heads, graceHeads, system);
    }
    final f = svg.finish();
    out
      ..svg = f.svg
      ..origin = f.origin
      ..size = f.size;
    _notes(
      out,
      ribbon,
      heads,
      graceHeads,
      system: system,
      staffIndex: staffIndex,
    );
    return out;
  }

  static String? _owner(Owner? o) => switch (o) {
    ElementOwner(:final ref) =>
      'e${ref.event.measure.value}.${ref.event.staff.value}.${ref.event.id.value}',
    SpannerOwner(:final id) => 'sp${id.value}',
    null => null,
  };

  static StaffId? _staffOf(Owner? o) => switch (o) {
    ElementOwner(:final ref) => ref.event.staff,
    _ => null,
  };

  String _kind(Drawable d) {
    final glyph = switch (d) {
      GlyphDraw(:final glyph) => glyph.name,
      GlyphRunDraw(:final glyph) => glyph.name,
      _ => null,
    };
    switch (d.ink) {
      case InkRole.staffLine:
        return 'staffLine';
      case InkRole.barline:
        return glyph != null && glyph.startsWith('repeatDot')
            ? 'repeat'
            : 'barline';
      case InkRole.brace:
        return 'brace';
      case InkRole.clef:
        return 'clef';
      case InkRole.keySignature:
        return 'keySig';
      case InkRole.timeSignature:
        return 'timeSig';
      case InkRole.notehead || InkRole.outOfRange:
        return 'notehead';
      case InkRole.stem:
        return 'stem';
      case InkRole.flag:
        return 'flag';
      case InkRole.beam:
        return 'beam';
      case InkRole.ledgerLine:
        return 'ledger';
      case InkRole.accidental:
        return 'accidental';
      case InkRole.dot:
        return 'dot';
      case InkRole.rest:
        return 'rest';
      case InkRole.tuplet:
        return d is GlyphDraw || d is TextDraw ? 'tuplet' : 'tupletBracket';
      case InkRole.articulation || InkRole.ornament || InkRole.bowing:
        if (glyph == null)
          return d.ink == InkRole.ornament ? 'ornamentLine' : 'articulation';
        if (glyph.startsWith('fermata')) return 'fermata';
        if (glyph.startsWith('breathMark') || glyph.startsWith('caesura'))
          return 'breath';
        if (glyph.startsWith('ornament')) return 'ornament';
        if (glyph.startsWith('wiggle')) return 'ornamentLine';
        if (glyph.startsWith('artic')) return 'articulation';
        return d.ink == InkRole.ornament ? 'ornament' : 'articulation';
      case InkRole.fingering || InkRole.stringNumber:
        return 'other';
      case InkRole.dynamics:
        return 'dynamics';
      case InkRole.expression:
        return 'text';
      case InkRole.tempo:
        return 'tempo';
      case InkRole.rehearsal || InkRole.navigation:
        return 'navigation';
      case InkRole.chordSymbol:
        return 'chordSymbol';
      case InkRole.tie:
        return 'tie';
      case InkRole.slur:
        return 'slur';
      case InkRole.hairpin:
        return 'hairpin';
      case InkRole.octaveLine || InkRole.pedal || InkRole.glissando:
        return 'other';
      case InkRole.volta:
        return 'volta';
      case InkRole.lyric:
        if (d is TextDraw) {
          final t = d.text.trim();
          if (t == '-' || t == '–' || t == '‐') return 'lyricLine';
          if (RegExp(r'^\d+\.$').hasMatch(t)) return 'lyricLabel';
          return 'lyric';
        }
        return 'lyricLine';
      case InkRole.barNumber ||
          InkRole.partName ||
          InkRole.title ||
          InkRole.subtitle ||
          InkRole.credit:
        return 'label';
    }
  }

  void _draw(
    EngineResult out,
    SvgOut svg,
    Drawable d,
    double top0,
    Map<StaffId, int> staffIndex,
    Map<NoteId, (double, double)> heads,
    Map<EventId, int> graceHeads,
    SystemLayout system,
  ) {
    final kind = _kind(d);
    final owner = _owner(d.owner);
    final staffId = _staffOf(d.owner);
    final staff = staffId == null ? null : staffIndex[staffId];
    final mark = d.owner is SpannerOwner ? owner : null;
    final b = d.bounds;
    final box = [b.left, b.top - top0, b.right, b.bottom - top0];
    switch (d) {
      case GlyphDraw(:final glyph, :final origin, :final scale, :final stretch):
        final grace = kind == 'notehead' && scale < 1;
        if (kind == 'notehead') {
          if (d.owner case ElementOwner(:final NoteRef ref) when !grace) {
            heads[ref.note] = (
              origin.x,
              origin.y - _staffTop(system, ref.event.staff),
            );
          } else if (d.owner case ElementOwner(:final ref) when grace) {
            graceHeads[ref.event.id] = (graceHeads[ref.event.id] ?? 0) + 1;
          }
        }
        out.ink.add(
          Ink(
            kind,
            box,
            glyph: glyph.name,
            owner: owner,
            staff: staff,
            mark: mark,
            grace: grace,
          ),
        );
        svg.glyph(
          glyph.codepoint,
          origin.x,
          origin.y - top0,
          scale,
          kind,
          stretch: stretch,
        );
      case LineDraw(:final from, :final to, :final thickness, :final dash):
        if (thickness <= 0) return;
        out.ink.add(
          Ink(
            kind,
            box,
            owner: owner,
            staff: staff,
            mark: mark,
            points: [
              [from.x, from.y - top0],
              [to.x, to.y - top0],
            ],
            width: thickness,
          ),
        );
        svg.line(
          from.x,
          from.y - top0,
          to.x,
          to.y - top0,
          thickness,
          kind,
          dash: switch (dash) {
            LineDash.solid => null,
            LineDash.dashed => '0.5 0.25',
            LineDash.dotted => '0.1 0.25',
          },
        );
      case PolygonDraw(:final points):
        final pts = [
          for (final p in points) [p.x, p.y - top0],
        ];
        out.ink.add(
          Ink(kind, box, owner: owner, staff: staff, mark: mark, points: pts),
        );
        svg.polygon(pts, kind);
      case TextDraw(:final text, :final origin, :final spec, :final enclosed):
        final y = origin.y - top0;
        final w = faces
            .of(bold: spec.bold, italic: spec.italic)
            .width(text, spec.size);
        final tbox = [
          origin.x,
          y - capHeight * spec.size,
          origin.x + w,
          y + shortDescender * spec.size,
        ];
        out.ink.add(
          Ink(kind, tbox, owner: owner, staff: staff, mark: mark, text: text),
        );
        svg.text(
          text,
          origin.x,
          y,
          spec.size,
          kind,
          bold: spec.bold,
          italic: spec.italic,
        );
        if (enclosed) {
          svg.add(
            '<rect x="${SvgOut.n(b.left)}" y="${SvgOut.n(b.top - top0)}" width="${SvgOut.n(b.right - b.left)}" height="${SvgOut.n(b.bottom - b.top)}" fill="none" stroke="#000" stroke-width="0.12"/>',
          );
        }
      case CurveDraw(
        :final start,
        :final control1,
        :final control2,
        :final end,
        :final midThickness,
        :final endThickness,
        :final dashed,
      ):
        final pts = cubic(
          [start.x, start.y - top0],
          [control1.x, control1.y - top0],
          [control2.x, control2.y - top0],
          [end.x, end.y - top0],
        );
        out.ink.add(
          Ink(
            kind,
            box,
            owner: owner,
            staff: staff,
            mark: mark ?? 'c${out.ink.length}',
            points: pts,
            width: endThickness + midThickness * 0.75,
          ),
        );
        String p(SpPoint a, double off) =>
            '${SvgOut.n(a.x)} ${SvgOut.n(a.y - top0 + off)}';
        if (dashed) {
          svg.add(
            '<path class="$kind" d="M${p(start, 0)} C${p(control1, 0)} ${p(control2, 0)} ${p(end, 0)}" stroke-width="${SvgOut.n(midThickness)}" stroke-dasharray="0.3 0.2"/>',
          );
        } else {
          final up = (control1.y + control2.y) / 2 < (start.y + end.y) / 2;
          final s = midThickness * (up ? 1 : -1) * 1.33;
          svg.add(
            '<path class="fill $kind" d="M${p(start, 0)} C${p(control1, 0)} ${p(control2, 0)} ${p(end, 0)} '
            'C${p(control2, s)} ${p(control1, s)} ${p(start, 0)}Z" stroke="#000" stroke-width="${SvgOut.n(endThickness)}"/>',
          );
        }
      case GlyphRunDraw(:final glyph, :final from, :final to, :final count):
        out.ink.add(
          Ink(
            kind,
            box,
            glyph: glyph.name,
            owner: owner,
            staff: staff,
            mark: mark,
          ),
        );
        for (var i = 0; i < count; i++) {
          svg.glyph(
            glyph.codepoint,
            from.x + i * (to.x - from.x) / count,
            from.y - top0,
            1,
            kind,
          );
        }
    }
    svg.extend(box);
  }

  static double _staffTop(SystemLayout system, StaffId staff) =>
      system.staffOf(staff)?.top ?? system.staves.first.top;

  void _notes(
    EngineResult out,
    Score score,
    Map<NoteId, (double, double)>? heads,
    Map<EventId, int>? graceHeads, {
    SystemLayout? system,
    Map<StaffId, int>? staffIndex,
  }) {
    final graceIds = <EventId>{};
    final indexOf = <MeasureId, int>{};
    final lengthOf = <MeasureId, Fraction>{};
    for (final (i, column) in score.measures.indexed) {
      indexOf[column.id] = i;
      lengthOf[column.id] =
          (column.irregularLength ?? column.meter.length).wholeNotes;
      final MeasureView view;
      try {
        view = score.measureView(column.id);
      } catch (e) {
        out.warnings.add('bar $i: $e');
        continue;
      }
      for (final (si, sv) in view.staves.indexed) {
        final staff = staffIndex?[sv.source.staff] ?? si;
        for (final vv in sv.voices) {
          for (final te in vv.events) {
            final event = te.event;
            if (event is! ChordEvent) continue;
            final on = te.onset.wholeNotes;
            final dur = te.duration.wholeNotes;
            for (final note in event.notes) {
              final pitch = switch (note) {
                PitchedNote(:final pitch) => pitch,
                DrumNote() => sv.writtenPitches[note.id],
              };
              if (pitch == null) continue;
              out.notes.add({
                'bar': i,
                'on': q(on.numerator * 4, on.denominator),
                'dur': q(dur.numerator * 4, dur.denominator),
                'midi': pitch.midiKey,
                'grace': false,
                'tie': note.tie,
                'staff': staff,
                'voice': vv.slot.toString(),
                'id': '${note.id.value}',
                'drawn': heads == null ? null : heads.containsKey(note.id),
                if (heads?[note.id] case (_, final y)) 'y': y,
                if (heads?[note.id] case (final x, _)) 'x': x,
              });
            }
            var drawnGraces = graceHeads?[event.id] ?? 0;
            for (final g in event.graces) {
              graceIds.add(g.id);
              for (final note in g.notes) {
                final pitch = switch (note) {
                  PitchedNote(:final pitch) => pitch,
                  DrumNote() => sv.writtenPitches[note.id],
                };
                if (pitch == null) continue;
                out.notes.add({
                  'bar': i,
                  'on': q(on.numerator * 4, on.denominator),
                  'dur': '0/1',
                  'midi': pitch.midiKey,
                  'grace': true,
                  'tie': note.tie,
                  'staff': staff,
                  'voice': vv.slot.toString(),
                  'id': '${note.id.value}',
                  'drawn': graceHeads == null ? null : drawnGraces-- > 0,
                });
              }
            }
          }
        }
      }
    }
    try {
      final script = PlaybackCompiler().compile(score);
      String keyOf(PlayedBar b) => '${b.measure.value}:${b.pass}:${b.start}';
      final starts = <String, Fraction>{};
      var at = Fraction.zero;
      for (final bar in script.bars) {
        starts[keyOf(bar)] = at;
        at = at + (lengthOf[bar.measure] ?? Fraction.zero);
      }
      final attacks = <List<Object>>[];
      final inBar = <List<Object>>[];
      final ordinalOf = {
        for (final (i, b) in script.bars.indexed) keyOf(b): i,
      };
      for (final n in script.notesBetween(-1, script.totalSeconds + 1)) {
        if (graceIds.contains(n.source.id)) continue;
        final point = script.pointAt(n.start + 1e-9);
        if (point == null) continue;
        final start = starts[keyOf(point.bar)];
        if (start == null) continue;
        final (on, od) = rational(point.offset);
        final onset = start + Fraction(on, od);
        attacks.add([q(onset.numerator * 4, onset.denominator), n.key]);
        inBar.add([ordinalOf[keyOf(point.bar)]!, q(on * 4, od), n.key]);
      }
      out.played = {
        'bars': [for (final b in script.bars) indexOf[b.measure]],
        'attacks': attacks,
        'inBar': inBar,
      };
    } catch (e, st) {
      out.warnings.add('playback failed: $e ${_top(st)}');
    }
  }
}

String _top(StackTrace st) => st.toString().split('\n').take(5).join('\n');
