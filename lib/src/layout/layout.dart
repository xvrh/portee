/// Score layout. Turns a `Score` into systems of positioned drawables and
/// hit-tests taps on them.
///
/// Read `SheetLayout` first. All geometry is in staff spaces with y down.
/// Nothing here knows about pixels, Flutter or a platform. Text extents come
/// in through `TextMeasurer`.
library;

export 'drawable.dart';
export 'geometry.dart';
export 'glyphs.dart';
export 'hit.dart' show SheetHit, SignatureHit, SignatureKind;
export 'line_track.dart' show LineTrack, TrackKnot;
export 'pinned_head.dart' show PinnedHead;
export 'sheet_layout.dart';
export 'signatures.dart' show keySignatureSteps, timeSignatureRows;
export 'smufl_font.dart';
export 'style.dart';
export 'system_layout.dart';
export 'text.dart';
export 'value_glyphs.dart';
