import 'package:portee/portee.dart';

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

/// portee: MusicXML → Score → one system
/// (breaks cleared, no justification), read back from its drawables, which
/// carry a role ([InkRole]) and an owner.
class PorteeEngine implements Engine {
  PorteeEngine(this.assets, this.faces);

  final String assets;
  final TextFaces faces;

  @override
  String get name => 'portee';

  @override
  String get version => '0.1.0';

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
    late SheetLayout layout;
    late SystemLayout system;
    final text = _Measurer(faces);
    try {
      final t = timed(() {
        layout = SheetLayout.oneLine(score, text: text);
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
    final signs = _signMarks(system.drawables);
    final across = _tiesAcrossStaves(score);
    for (final d in system.drawables) {
      _draw(
        out,
        svg,
        d,
        top0,
        staffIndex,
        heads,
        graceHeads,
        system,
        signs,
        across,
      );
    }
    final f = svg.finish();
    out
      ..svg = f.svg
      ..origin = f.origin
      ..size = f.size;
    _notes(
      out,
      score,
      heads,
      graceHeads,
      system: system,
      staffIndex: staffIndex,
    );
    _slurs(out, score);
    return out;
  }

  /// The head each tie to another staff lands on, with the head it starts
  /// from: such a tie is a curve at each of the two, and one marking.
  static Map<NoteId, NoteId> _tiesAcrossStaves(Score score) => {
    for (final column in score.measures)
      for (final staff in score.measureView(column.id).staves)
        for (final tie in staff.ties)
          if (tie.to case final to? when to.event.staff != staff.source.staff)
            to.note: tie.from,
  };

  static void _slurs(EngineResult out, Score score) {
    for (final spanner in score.spanners) {
      if (spanner.kind is! Slur) continue;
      final from = score.anchorOf(spanner, last: false)?.event;
      final to = score.anchorOf(spanner, last: true)?.event;
      if (from is! ChordEvent || to is! ChordEvent) continue;
      out.slurs.add({
        'id': 'sp${spanner.id.value}',
        'from': [for (final note in from.notes) '${note.id.value}'],
        'to': [for (final note in to.notes) '${note.id.value}'],
      });
    }
  }

  /// A mark for each sign of the dynamics. A sign set by the advance of the
  /// one before shares its mark, since the font joins the two.
  static Map<Drawable, String> _signMarks(List<Drawable> drawables) {
    final marks = <Drawable, String>{};
    GlyphDraw? last;
    var count = 0;
    for (final sign in drawables.whereType<GlyphDraw>()) {
      if (sign.ink != InkRole.dynamics) continue;
      final joined =
          last != null &&
          sign.origin.y == last.origin.y &&
          (sign.origin.x -
                      last.origin.x -
                      EngravingStyle.standard.font[last.glyph].advance)
                  .abs() <
              1e-6;
      if (!joined) count++;
      marks[sign] = 'd$count';
      last = sign;
    }
    return marks;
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
        // The words written with a dynamic are checked as words.
        return d is TextDraw ? 'text' : 'dynamics';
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
    Map<Drawable, String> signs,
    Map<NoteId, NoteId> across,
  ) {
    final kind = _kind(d);
    final owner = _owner(d.owner);
    final staffId = _staffOf(d.owner);
    final staff = staffId == null ? null : staffIndex[staffId];
    final mark = switch (d.owner) {
      SpannerOwner() => owner,
      ElementOwner(ref: final NoteRef ref) when kind == 'tie' =>
        'tie${(across[ref.note] ?? ref.note).value}',
      _ => signs[d],
    };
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
            note: switch (d.owner) {
              ElementOwner(:final NoteRef ref) when kind == 'notehead' =>
                '${ref.note.value}',
              _ => null,
            },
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
        :final outline,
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
        String p(SpPoint a) => '${SvgOut.n(a.x)} ${SvgOut.n(a.y - top0)}';
        if (dashed) {
          svg.add(
            '<path class="$kind" d="M${p(start)} C${p(control1)} ${p(control2)} ${p(end)}" stroke-width="${SvgOut.n(midThickness)}" stroke-dasharray="0.3 0.2"/>',
          );
        } else {
          final [a, b, c, d, e, f] = [for (final at in outline) p(at)];
          svg.add(
            '<path class="fill $kind" d="M$a C$b $c $d C$e $f ${a}Z" stroke="#000" stroke-width="${SvgOut.n(endThickness)}"/>',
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
    final graceNotes = <NoteId>{};
    final indexOf = <MeasureId, int>{};
    for (final (i, column) in score.measures.indexed) {
      indexOf[column.id] = i;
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
              for (final note in g.notes) {
                graceNotes.add(note.id);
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
      final timeline = Timeline(score);
      final attacks = <List<Object>>[];
      final inBar = <List<Object>>[];
      for (final n in timeline.attacks) {
        if (graceNotes.contains(n.note.note)) continue;
        final onset = n.onset;
        attacks.add([q(onset.numerator, onset.denominator), n.key]);
        final within = onset - n.bar.onset;
        inBar.add([
          n.bar.index,
          q(within.numerator, within.denominator),
          n.key,
        ]);
      }
      out.played = {
        'bars': [for (final b in timeline.bars) indexOf[b.measure]],
        'attacks': attacks,
        'inBar': inBar,
      };
    } catch (e, st) {
      out.warnings.add('playback failed: $e ${_top(st)}');
    }
  }
}

String _top(StackTrace st) => st.toString().split('\n').take(5).join('\n');
