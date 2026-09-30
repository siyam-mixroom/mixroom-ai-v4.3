Mixroom 808 Drum Kit
====================

This preset uses TR-808 samples recorded directly from a Roland TR-808 by
Michael Fischer and retains the near-General-MIDI core note assignment from
the Zynthian TR808-fischer SFZ instrument.

Sample source: https://github.com/tidalcycles/sounds-tr808-fischer
SFZ source: https://github.com/zynthian/TR808-fischer
SFZ source revision: eb1a3133d314a5b2cc21255b5d72bd990c418fec
License: CC0 1.0 Universal

The source library contains 116 recordings across 16 TR-808 voices. Bass drum,
snare, and cymbal each provide a 5-by-5 grid for two hardware controls. Toms,
congas, and open hi-hat each provide five settings for one control.

Mixroom bundles 68 distinct, unmodified FLAC samples. The 16 centered/default
voices remain on their familiar near-GM notes. Additional note banks expose the
minimum, 25%, 75%, and maximum positions for every tone, decay, snappy, and
tuning control while holding the other control at its centered setting. This
captures the complete range of each adjustable control without relying on the
upstream MIDI-CC region switching that Mixroom's sampler does not implement.

Every playable note has a machine-readable label in the SFZ preset.
SOURCE-MAP.tsv records the exact upstream file and hardware setting represented
by each bundled sample. All samples are copied without audio conversion.
