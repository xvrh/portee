# Why this engine: the evaluation of November 2026

The question: what should engrave music for a reader that shows a piece as one
long line scrolling under a fixed marker, drawn by its own painter with heavy
lines and large notes, offline on a tablet, the same on a server and the web.
Four rounds, all measured; the workspace stayed on the machine that ran it
(`spike/`, gitignored), and what the work needs from it is here and in
`tool/bench/README.md`.

## What the reader needs

1. Engraving good enough to read from all day.
2. A whole piece laid out as one system, no line breaks.
3. Every note's id, place and time: the marker, the highlight and the sound
   follow them.
4. Running on the device, offline, in the app's own code.

## Eight engines on the same pieces

| Engine | Verdict |
|---|---|
| Verovio 6.4.1 (C++, LGPL) | Does all four. A native build per platform behind `dart:ffi`, WebAssembly on the web (1.74 MB). |
| LilyPond 2.26 | The finest engraving; server only (GPL), lossy MusicXML conversion. |
| MuseScore 4.7 | Good; a desktop app on a server, a 5 m page as a hack for one line. |
| OpenSheetMusicDisplay 3.0 | Plainer; needs a browser DOM. |
| abcjs, webmscore | ABC only; MuseScore 4.0 in Wasm, broken. |
| crisp_notation 0.14 (Dart, MIT) | Does all four; close to Verovio. |
| khuur 0.7 (Dart, MIT) | Does all four; close to Verovio. |
| flutter_notemus 2.8 (Dart) | Far behind: stems all up, 6/8 beamed 4+2, a piano hand lost on import. |

None of the eight drew a one-line rhythm staff right from MuseScore's MusicXML
except khuur.

## Why not Verovio in the app

Every spacing or line-width change reloads the whole piece (`redoLayout` does
not apply with `breaks: "none"`): measured on an M4 Max, a tablet estimated at
1.3× slower.

| Re-layout after a setting change | khuur | crisp_notation | Verovio |
|---|---|---|---|
| Short pieces (a 200-bar flute piece included), tablet est. | 0.2–2.4 ms | 0.1–2.5 ms | 6–80 ms |
| Schubert, *Erlkönig* (148 bars, voice and piano) | 9 ms | 40 ms | 410 ms |

| Other costs | khuur | crisp_notation | Verovio |
|---|---|---|---|
| Opening *Erlkönig* (Mac, AOT) | 115 ms | 70 ms | 311 ms |
| Web download (brotli) | 148 KB | 150 KB | 1.74 MB |
| Peak memory over an empty program | +70 MB | +66 MB | +153 MB |

Fixing Verovio means patching C++ (five patches in its Dart package already:
an `exit(1)` on bad input, fonts read from disk, a log buffer shared across
threads, id state, slow zip lookups). Fixing a Dart engine is ordinary code.

## khuur against crisp_notation

Both were copied in, cut down and given three fixes each (about 30 minutes of
an agent's time per engine), then each one's main weakness was fixed:

| | khuur | crisp_notation |
|---|---|---|
| Cut down to a reader | 29k library lines (+ 10.6k of editor kept by the tests) | 23k library lines |
| Main weakness | Refused 7 of 95 files (3 of 6 real songs) | Timeline wrong for extra piano voices, underfull bars, repeat counts |
| Fixing it | 35 min, about 380 lines, at the import | 41 min, about 500 lines, reached model and reader |
| After | All 95 open; no wrong note or timing on short pieces, beginner pieces, recognition output | The same |
| Collision spots on six songs | 42 | 36 (Verovio 91) |
| Code | Precise names, short functions, exhaustive switches | A 1,038-line measure reader, the spacing formula in three places |
| Drawables | Each tagged with its role | Roles must be guessed from glyph names |

khuur won on what stays: the code, the roles, re-layout five times faster on a
long piece, the rhythm staff and the timings right from the start.

## Where the references are wrong

The check counts an error only where music21 and Verovio agree. They don't
always: both mis-play the second repeat of a jig whose sections each end in
`:|`; Verovio draws "pp con sordine" over beams and runs long slurs through
chords (most of its 91 collision spots on the songs).

## Drawing it

A 475-line Flutter painter drew the check's display list of
either engine within 0.06 staff space of the engine's own SVG, with the marker,
a lit note and syllable, a fading past, pinned clef and key and a bar-number
lane. Scrolling at 120 Hz on the Mac stays near 2 ms a frame only when the
ribbon is recorded once into screen-wide tiles; repainting every item each
frame misses most frames at 20,000 items. What the display list lacked is the
contract in `specs/2026-11-28-reader.md`.
