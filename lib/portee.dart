/// Engraves music for reading: MusicXML in, and out a laid-out score as a
/// display list and the timeline of every note. Pure Dart.
///
/// `importMusicXml` (or `importMusicXmlBytes`) reads a file into a `Score`;
/// `SheetLayout.oneLine` lays it out as the line a reader scrolls, in staff
/// spaces, taking text extents from a `TextMeasurer` the caller passes;
/// `Timeline` times it, and `LineTrack` maps its time to the line's x and
/// back. `SheetLayout.unrolled` lays the line out in the order the timeline
/// plays it, repeats and jumps unrolled.
library;

export 'src/layout/layout.dart';
export 'src/model/model.dart';
