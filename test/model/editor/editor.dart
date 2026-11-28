/// The editing layer and the MusicXML writer, kept only to build the
/// tests' scores and files.
library;

export 'edit/edits.dart';
export 'edit/session.dart'
    show
        Applied,
        CursorMove,
        EditOutcome,
        EditSession,
        ItemSelection,
        NoSelection,
        RangeSelection,
        Refused,
        ScoreClip,
        Selection;
export 'io/musicxml.dart';
export 'io/mxl_write.dart';
