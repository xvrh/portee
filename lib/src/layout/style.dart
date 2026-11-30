import 'smufl_font.dart';
import 'text.dart';

/// Everything that changes where things go. A change of style lays the
/// whole score out again. Colours live in the Flutter shell's palette and
/// only repaint.
///
/// Each convention the library's owner has not settled is a field here with
/// the default the library ships.
final class EngravingStyle {
  /// A style with every convention at the library's default.
  const EngravingStyle({
    this.font = SmuflFont.bravura,
    this.spacing = const SpacingPolicy(),
    this.text = const {},
    this.graceScale = 0.66,
    this.staffGap = 4,
    this.staffClearance = 1,
    this.lyricGap = 0.5,
    this.systemGap = 6,
    this.multiMeasureRests = false,
    this.meterEverySystem = false,
    this.courtesySignatures = true,
    this.justify = true,
    this.justifyLastSystemFrom = 0.75,
    this.barNumbers = true,
    this.partNames = true,
    this.quarterTones = QuarterToneGlyphs.steinZimmermann,
    this.stringNumbers = StringNumbers.circled,
    this.chordSymbols = ChordSymbolSpelling.asStored,
    this.omit = const {},
  });

  /// The style with every default.
  static const standard = EngravingStyle();

  /// The music font whose glyphs and metrics the layout uses.
  final SmuflFont font;

  /// The horizontal spacing rules.
  final SpacingPolicy spacing;

  /// Overrides of [TextRole.standard]. A role not listed keeps its default.
  final Map<TextRole, TextSpec> text;

  /// Size of grace notes relative to normal notes.
  final double graceScale;

  /// Least room from one staff's bottom line to the next one's top line, in
  /// staff spaces.
  final double staffGap;

  /// Least clear space between what two neighbouring staves draw, where one
  /// stands over the other, in staff spaces.
  final double staffClearance;

  /// Clear space above each lyric row, in staff spaces.
  final double lyricGap;

  /// Clear space between the band of one system and the band of the next,
  /// and between the header and the first system, in staff spaces.
  final double systemGap;

  /// Draw a run of rest-only bars as one bar with a count. Off by default,
  /// so every bar shows.
  final bool multiMeasureRests;

  /// Restate the time signature at the start of every system, as some
  /// teaching material does. Off by default, as in engraving convention.
  final bool meterEverySystem;

  /// End a system with the key and time signature the next system changes
  /// to, unless the change itself says `noCourtesy`.
  final bool courtesySignatures;

  /// Stretch every system but the last to the full width, as printed music
  /// does. Off, every system keeps its natural width and stays ragged, and
  /// [justifyLastSystemFrom] has no effect. A system wider than the sheet is
  /// still compressed to fit either way.
  final bool justify;

  /// With [justify], the last system is stretched to the full width only
  /// when it fills at least this fraction of the width at its natural
  /// spacing, its indent and signatures counted. Otherwise it stays ragged.
  final double justifyLastSystemFrom;

  /// Number the first bar of every system.
  final bool barNumbers;

  /// Name each part before its staves, by its full name on the first system
  /// and its short name on later ones. Off, no system draws a name or keeps
  /// room for one, which suits a line read by scrolling under a fixed marker
  /// (`SheetLayout.oneLine`): its names would leave the view with the first
  /// bar.
  final bool partNames;

  /// Which glyph family spells quarter-tone accidentals.
  final QuarterToneGlyphs quarterTones;

  /// How string numbers print.
  final StringNumbers stringNumbers;

  /// How chord symbols on a transposing staff are spelled.
  final ChordSymbolSpelling chordSymbols;

  /// The kinds of marks left out of the layout. Each is laid out as if the
  /// score had none: it draws nothing and keeps no room, so the notes it
  /// pushed apart and the rows it took close up. The timeline does not
  /// change. Empty by default, so every mark is laid out.
  ///
  /// A whole-bar rest's fermata still keeps its bar from folding into a
  /// multi-measure rest, as `MeasureView.isRestOnly` is conservative.
  final Set<MarkKind> omit;

  /// Whether the marks of [kind] are laid out, which is unless [omit] holds
  /// it.
  bool laysOut(MarkKind kind) => !omit.contains(kind);

  /// The text spec for [role], from [text] when it overrides the role and
  /// from [TextRole.standard] otherwise.
  TextSpec specOf(TextRole role) => text[role] ?? role.standard;

  /// This style with the given parts replaced. A map of [text] replaces
  /// the whole map.
  EngravingStyle copyWith({
    SmuflFont? font,
    SpacingPolicy? spacing,
    Map<TextRole, TextSpec>? text,
    double? graceScale,
    double? staffGap,
    double? staffClearance,
    double? lyricGap,
    double? systemGap,
    bool? multiMeasureRests,
    bool? meterEverySystem,
    bool? courtesySignatures,
    bool? justify,
    double? justifyLastSystemFrom,
    bool? barNumbers,
    bool? partNames,
    QuarterToneGlyphs? quarterTones,
    StringNumbers? stringNumbers,
    ChordSymbolSpelling? chordSymbols,
    Set<MarkKind>? omit,
  }) => EngravingStyle(
    font: font ?? this.font,
    spacing: spacing ?? this.spacing,
    text: text ?? this.text,
    graceScale: graceScale ?? this.graceScale,
    staffGap: staffGap ?? this.staffGap,
    staffClearance: staffClearance ?? this.staffClearance,
    lyricGap: lyricGap ?? this.lyricGap,
    systemGap: systemGap ?? this.systemGap,
    multiMeasureRests: multiMeasureRests ?? this.multiMeasureRests,
    meterEverySystem: meterEverySystem ?? this.meterEverySystem,
    courtesySignatures: courtesySignatures ?? this.courtesySignatures,
    justify: justify ?? this.justify,
    justifyLastSystemFrom: justifyLastSystemFrom ?? this.justifyLastSystemFrom,
    barNumbers: barNumbers ?? this.barNumbers,
    partNames: partNames ?? this.partNames,
    quarterTones: quarterTones ?? this.quarterTones,
    stringNumbers: stringNumbers ?? this.stringNumbers,
    chordSymbols: chordSymbols ?? this.chordSymbols,
    omit: omit ?? this.omit,
  );

  @override
  bool operator ==(Object other) =>
      other is EngravingStyle &&
      other.font == font &&
      other.spacing == spacing &&
      _sameText(other.text, text) &&
      other.graceScale == graceScale &&
      other.staffGap == staffGap &&
      other.staffClearance == staffClearance &&
      other.lyricGap == lyricGap &&
      other.systemGap == systemGap &&
      other.multiMeasureRests == multiMeasureRests &&
      other.meterEverySystem == meterEverySystem &&
      other.courtesySignatures == courtesySignatures &&
      other.justify == justify &&
      other.justifyLastSystemFrom == justifyLastSystemFrom &&
      other.barNumbers == barNumbers &&
      other.partNames == partNames &&
      other.quarterTones == quarterTones &&
      other.stringNumbers == stringNumbers &&
      other.chordSymbols == chordSymbols &&
      _sameKinds(other.omit, omit);

  @override
  int get hashCode => Object.hash(
    font,
    spacing,
    Object.hashAllUnordered(
      text.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    graceScale,
    staffGap,
    staffClearance,
    lyricGap,
    systemGap,
    multiMeasureRests,
    meterEverySystem,
    courtesySignatures,
    justify,
    justifyLastSystemFrom,
    barNumbers,
    partNames,
    quarterTones,
    stringNumbers,
    chordSymbols,
    Object.hashAllUnordered(omit),
  );
}

bool _sameKinds(Set<MarkKind> a, Set<MarkKind> b) =>
    a.length == b.length && a.containsAll(b);

bool _sameText(Map<TextRole, TextSpec> a, Map<TextRole, TextSpec> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

/// Horizontal spacing, as springs between time slices with rods that keep
/// glyphs from touching.
///
/// The ideal space after a slice follows the shortest note sounding there, on
/// an absolute scale. A note twice as long gets [ratio] times the space. The
/// scale does not depend on other bars, which is what lets a bar be laid out
/// and cached alone.
final class SpacingPolicy {
  /// A policy with the library's default spacing.
  const SpacingPolicy({
    this.quarterSpace = 3.5,
    this.ratio = 1.5,
    this.minGap = 0.4,
    this.barPad = 1,
    this.restRunWidth = 12,
  });

  /// Ideal space after a quarter note, in staff spaces.
  final double quarterSpace;

  /// Space multiplier per doubling of duration.
  final double ratio;

  /// Least clear space between glyphs of neighbouring slices, in staff
  /// spaces.
  final double minGap;

  /// Clear space between a bar's head, or the barline before it, and what
  /// the bar's first slice reaches to the left, in staff spaces.
  final double barPad;

  /// Width of a folded run of rest-only bars before justification, in staff
  /// spaces.
  final double restRunWidth;

  @override
  bool operator ==(Object other) =>
      other is SpacingPolicy &&
      other.quarterSpace == quarterSpace &&
      other.ratio == ratio &&
      other.minGap == minGap &&
      other.barPad == barPad &&
      other.restRunWidth == restRunWidth;

  @override
  int get hashCode =>
      Object.hash(quarterSpace, ratio, minGap, barPad, restRunWidth);
}

/// A kind of mark a style can leave out of the layout
/// ([EngravingStyle.omit]).
enum MarkKind {
  /// Every `ChordSymbol`.
  chordSymbols,

  /// Every `Lyric`, with its hyphens and extenders.
  lyrics,

  /// Every `DynamicMark`, the words written with it included, and every
  /// `Hairpin`.
  dynamics,

  /// Every `TextMark`.
  textDirections,

  /// Every `TempoMark`, its words and its metronome mark, and every
  /// `TempoLine` with its dashed line. Playback still follows them.
  tempos,

  /// Every `PitchedNote.fingering`.
  fingerings,

  /// Every `Articulation`, fermatas and breath marks included.
  articulations,
}

/// Which SMuFL family spells quarter-tone accidentals.
enum QuarterToneGlyphs {
  /// E280 to E283, MusicXML's default mapping.
  steinZimmermann,

  /// E271 to E274, with the natural-based arrows for a quarter step.
  gouldArrows,
}

/// How string numbers print. Both count from the highest string, so the
/// number is `strings.length - string`.
enum StringNumbers {
  /// A digit in a circle. A number above 9 has no such glyph and prints as
  /// [roman].
  circled,

  /// A roman numeral, in the text of `TextRole.stringNumber`.
  roman,
}

/// Whether chord symbols on a transposing staff print as stored or as the
/// staff's written key spells them.
enum ChordSymbolSpelling {
  /// The root and bass print as the score stores them, in concert pitch.
  asStored,

  /// The root and bass print transposed by the staff's instrument and
  /// spelled in the staff's written key.
  written,
}
