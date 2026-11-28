---
agent: agent
title: Mixing
tags: [mixer, mix, units]
---
Subjective tone words (warmer, muddy, harsh, punchier, more room, wider) describe a result, not a setting; mix_apply_goal turns them into concrete processing. A genre or style word applies to the whole mix through style_tags.
An exact value the user gave (up 2 dB, pan 30% left, tempo 100) is a direct setting on the matching row or project tool.
"A little" is a small move: about 1 to 2 dB of gain, or a low intensity goal.
Before calling a part too loud, too dull or masking another, read query_analysis_rows or query_analysis_overlap; an estimate is a hint, a rendered measurement is evidence.
Hand-setting effect parameters is for a specific effect the user asked for, not a way to fake a subjective mix.
Gain and pan are per row; master loudness is the master target of mix_apply_goal.
Draw automation only for a change over time (a fade, a sweep, a ride). A static change is a gain or pan setting.
Tempo changes the project tempo; audio clips are only stretched when the user asked.
Bars and beats follow the project meter.
