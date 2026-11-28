/// Engraves music for reading: MusicXML in, and out a laid-out score as a
/// display list and the playback of every note. Pure Dart.
///
/// `importMusicXml` reads a file into a `Score`; `SheetLayout` lays it out in
/// staff spaces, taking text extents from a `TextMeasurer` the caller passes;
/// `PlaybackCompiler` times it.
library;

export 'src/layout/layout.dart';
export 'src/model/model.dart';
