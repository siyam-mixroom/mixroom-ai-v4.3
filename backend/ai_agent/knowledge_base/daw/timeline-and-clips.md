# Timeline and clip editing

## Select, move, copy, and delete clips

Select a clip to open its actions: Copy, Place clone, Clip settings, Split at playhead when valid, and Delete. Drag a clip to change its time or row. Trim its edges to change the audible range. Copy and clone to repeat a passage. Review the selected clips before deleting, and use Undo if a supported edit was unintended.

On phones and tablets, long-press a clip to start multi-selection, then tap more clips. Drag a selected clip to move the group. On desktop, drag empty lane space to box-select; Command-click on Mac or Control-click on Windows adjusts the selection. Tap or click empty space to clear the group.

## Choose a timeline tool

Select handles normal selection, movement, and trimming. Cut splits a clip at a point. Paint places repeated copies. Stretch resizes an audio clip's duration. Delete removes clips you touch or drag across. Choose Select again when you finish a specialized edit.

## Snapping and the musical grid

The magnet turns snapping on or off. With snapping on, moves and cuts follow the selected musical grid. With snapping off, fine edits can fall between grid positions. Use the quantize menu to choose Auto or a fixed grid. On phones, hold the magnet to open that menu.

Auto adapts the grid to zoom; fixed values stay fixed as you zoom. Arrangement and piano roll have their own zoom-aware grids. A finer grid helps detailed timing edits but does not automatically improve a performance. Foreground grid displays timing lines above clip regions when enabled.

## Clip settings and inspector

Clip settings opens an inspector on desktop and tablet and a compact overlay on phones. Audio options include rename, gain, normalization, pitch shift, reverse, tempo detection, and tempo mode. Available analysis or stem actions depend on the clip and device. MIDI clips show appropriate note/instrument properties and follow project BPM.

## Make audio follow project tempo

Off leaves a clip independent of tempo-follow changes. Resample changes playback speed and can change pitch. Stretch follows tempo while preserving pitch, subject to audible processing artifacts.

1. Open the project tempo controls and choose Stretch if pitch should stay steady.
2. Open the audio clip's settings.
3. Check its source tempo and set its own tempo mode to Stretch.
4. Change the project BPM and listen to the result.

Existing clips set to Off do not automatically follow merely because the project is set to Stretch. The timeline Stretch tool is a separate way to resize duration by dragging an edge. Large stretches can sound less natural.

## Loop a passage

A loop repeats a chosen timeline range during playback. On mobile, tap or drag the ruler and adjust the loop handles. On desktop, use the ruler's right-click or right-drag loop controls. Enable looping and press Play; Restart returns to the loop start. Clear or disable the loop to play beyond the passage. Recording has its own stop behavior; do not assume playback looping provides overdub recording.

## Smooth joins with crossfades

Project Settings offers Off, Cut, Linear Crossfade, Equal Power Crossfade, and S-Curve Crossfade. Crossfades can smooth adjoining or overlapping audio and reduce clicks. Listen around each join; a long crossfade can soften an intended transient.
