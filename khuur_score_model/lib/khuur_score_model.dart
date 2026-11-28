/// Immutable, measure-major score model.
///
/// Read `Score` first. It owns parts, a global list of `MeasureColumn`s, and
/// cross-bar `Spanner`s. Layout reads `Score.measureView`. Playback uses
/// `PlaybackCompiler`. MusicXML comes in through `scoreFromMusicXml`, and
/// `scoreFromMusicXmlBytes` adds the compressed `.mxl` file.
library;

export 'src/events.dart';
export 'src/io/json.dart';
export 'src/io/musicxml_import.dart';
export 'src/io/mxl.dart';
export 'src/measure.dart';
export 'src/pitch.dart';
export 'src/playback.dart'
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
export 'src/refs.dart';
export 'src/score.dart' hide BarRuns;
export 'src/seq.dart' hide SeqRuns;
export 'src/time.dart';
export 'src/views.dart';
