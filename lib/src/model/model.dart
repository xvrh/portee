/// Immutable, measure-major score model.
///
/// Read `Score` first. It owns parts, a global list of `MeasureColumn`s, and
/// cross-bar `Spanner`s. Layout reads `Score.measureView`, and `Timeline`
/// says when every note sounds. MusicXML comes in through
/// `scoreFromMusicXml`, and `scoreFromMusicXmlBytes` adds the compressed
/// `.mxl` file.
library;

export 'events.dart';
export 'io/import_messages.dart';
export 'io/musicxml_import.dart';
export 'io/mxl.dart';
export 'measure.dart';
export 'pitch.dart';
export 'refs.dart';
export 'score.dart';
export 'seq.dart';
export 'time.dart';
export 'timeline.dart' show Attack, PlaybackPoint, PlayedBar, Timeline;
export 'views.dart';
