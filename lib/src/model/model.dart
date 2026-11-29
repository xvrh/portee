/// Immutable, measure-major score model.
///
/// Read `Score` first. It owns parts, a global list of `MeasureColumn`s, and
/// cross-bar `Spanner`s. Layout reads `Score.measureView`. Playback uses
/// `PlaybackCompiler`. MusicXML comes in through `scoreFromMusicXml`, and
/// `scoreFromMusicXmlBytes` adds the compressed `.mxl` file.
library;

export 'events.dart';
export 'io/import_messages.dart';
export 'io/musicxml_import.dart';
export 'io/mxl.dart';
export 'measure.dart';
export 'pitch.dart';
export 'playback.dart'
    show
        ChannelSetup,
        PlaybackCompiler,
        PlaybackNote,
        PlaybackOptions,
        PlaybackPoint,
        PlaybackScript,
        PlayedBar;
export 'refs.dart';
export 'score.dart';
export 'seq.dart';
export 'time.dart';
export 'views.dart';
