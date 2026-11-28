/// Immutable, measure-major score model.
///
/// Read `Score` first. It owns parts, a global list of `MeasureColumn`s, and
/// cross-bar `Spanner`s. Layout reads `Score.measureView`. Playback uses
/// `PlaybackCompiler`. MusicXML comes in through `scoreFromMusicXml`, and
/// `scoreFromMusicXmlBytes` adds the compressed `.mxl` file.
library;

export 'events.dart';
export 'io/json.dart';
export 'io/musicxml_import.dart';
export 'io/mxl.dart';
export 'measure.dart';
export 'pitch.dart';
export 'playback.dart'
    show
        ChannelSetup,
        Expression,
        ExpressionPoint,
        PlaybackCompiler,
        PlaybackNote,
        PlaybackOptions,
        PlaybackPoint,
        PlaybackScript,
        PlayedBar;
export 'refs.dart';
export 'score.dart' hide BarRuns;
export 'seq.dart' hide SeqRuns;
export 'time.dart';
export 'views.dart';
