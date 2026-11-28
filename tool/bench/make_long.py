"""Writes a 200-bar beginner flute piece: make_long.py OUT.musicxml.

4/4 in G major, stepwise quarters, halves and eighth pairs between D4 and G5,
a slur every few bars, a dynamic every eight bars with hairpins between, bars
9-24 repeated, a final barline. Deterministic (seeded)."""

import random
import sys

from music21 import bar, dynamics, instrument, key, metadata, meter, note, spanner, stream, tempo

random.seed(1729)
SCALE = ["D4", "E4", "F#4", "G4", "A4", "B4", "C5", "D5", "E5", "F#5", "G5"]
RHYTHMS = [
    [1, 1, 1, 1],
    [2, 1, 1],
    [1, 1, 2],
    [0.5, 0.5, 1, 1, 1],
    [1, 0.5, 0.5, 2],
    [3, 1],
    [2, 2],
    [1.5, 0.5, 1, 1],
    [0.5, 0.5, 0.5, 0.5, 2],
    [4],
]
BARS = 200

part = stream.Part()
part.partName = "Flûte"
part.insert(0, instrument.Flute())
pos = 3
notes = []
for i in range(1, BARS + 1):
    m = stream.Measure(number=i)
    if i == 1:
        m.insert(0, key.KeySignature(1))
        m.insert(0, meter.TimeSignature("4/4"))
        m.insert(0, tempo.MetronomeMark(text="Andante", number=80))
    rhythm = [4] if i == BARS else random.choice(RHYTHMS[:-1] if i % 8 else RHYTHMS)
    if i % 8 == 1:
        m.insert(0, dynamics.Dynamic(["p", "mf", "f", "mp"][(i // 8) % 4]))
    bar_notes = []
    for d in rhythm:
        pos = max(0, min(len(SCALE) - 1, pos + random.choice([-2, -1, -1, 0, 1, 1, 2])))
        if i == BARS:
            pos = 3
        n = note.Note(SCALE[pos], quarterLength=d)
        m.append(n)
        bar_notes.append(n)
    notes.extend(bar_notes)
    if i == 9:
        m.leftBarline = bar.Repeat(direction="start")
    if i == 24:
        m.rightBarline = bar.Repeat(direction="end")
    if i == BARS:
        m.rightBarline = bar.Barline("final")
    part.append(m)
    if len(bar_notes) >= 2 and i % 3 == 0:
        part.insert(0, spanner.Slur(bar_notes[0], bar_notes[-1]))
    if i % 8 == 4 and i + 3 <= BARS:
        part.insert(0, spanner.Slur(bar_notes[-1], bar_notes[-1]))

for i in range(5, BARS - 4, 16):
    first = [n for n in notes if n.measureNumber == i][0]
    last = [n for n in notes if n.measureNumber == i + 2][-1]
    part.insert(0, (dynamics.Crescendo if (i // 16) % 2 == 0 else dynamics.Diminuendo)(first, last))

for sp in list(part.getElementsByClass(spanner.Slur)):
    if sp.getFirst() is sp.getLast():
        part.remove(sp)

s = stream.Score()
s.metadata = metadata.Metadata(title="Longue promenade", composer="Exercice")
s.insert(0, part)
s.write("musicxml", fp=sys.argv[1])
print(f"{BARS} bars, {len(notes)} notes -> {sys.argv[1]}")
