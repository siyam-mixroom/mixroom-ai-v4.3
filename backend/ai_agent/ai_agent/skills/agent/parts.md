---
agent: agent
title: Improving a part
tags: [midi, parts, compose]
---
A part can get better along several independent axes. Read it first (query_clip_notes, query_analysis_clip), find the weakest one, and change that:
- Rhythm and groove: where notes land against the beat, syncopation, rests, swing, note lengths (staccato vs legato).
- Dynamics: velocity shape across the bar, accents on strong beats, softer ghost and passing notes. Identical velocities sound programmed.
- Harmony and voicing: chord choice, inversions, spacing, avoiding the bass register in chords and pads.
- Register and range: moving a part up or down an octave to stop it clashing with another part.
- Density: fewer notes often helps a crowded mix; more motion helps a static loop.
- Sound: the instrument, its level, tone and space (row_set_instrument, mix_apply_goal, effects) without changing a note.
Tools differ in how much they change. midi_replace_notes writes exact notes you chose; it suits small, deliberate fixes and needs every note you want to keep. compose with clip_id rewrites the part musically from its current notes; it suits "make it better", "busier", "more interesting". midi_transpose moves every note by the same interval.
Drum parts follow the kit's lane pitches, not the project key. Pitched parts stay in key unless the request asks for color outside it.
Notes are in beats from the clip start. A note must start inside the clip and end by its length.
