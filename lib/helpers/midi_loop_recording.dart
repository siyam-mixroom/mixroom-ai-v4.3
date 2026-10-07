import 'dart:math' as math;

import 'package:mixroom/helpers/transport_loop.dart';

/// Audio takes stop when the playhead reaches the loop end.
/// MIDI cycle recording keeps the take and wraps, so a held performance
/// can continue on the next pass instead of being thrown away.
bool recordingStopsAtLoopEnd({required bool midiClipRecording}) {
  return !midiClipRecording;
}

/// Native wrap stays off for audio recording. MIDI recording uses it so the
/// engine and the on-screen clock reach the loop start together.
bool nativeTransportLoopWraps({
  required bool isRecording,
  required bool midiClipRecording,
  required bool recordStartVisualPending,
  required bool loopRegionValid,
}) {
  if (!loopRegionValid || recordStartVisualPending) return false;
  if (!isRecording) return true;
  return midiClipRecording;
}

/// The on-screen clock wraps during playback, and also during MIDI recording.
/// Audio recording is left unwrapped so the existing stop-at-loop-end path
/// can still see the playhead cross the end.
bool visualTransportLoopWraps({
  required bool isPlaying,
  required bool isRecording,
  required bool midiClipRecording,
}) {
  if (!isPlaying) return false;
  if (!isRecording) return true;
  return midiClipRecording;
}

double wrapTransportSecondsForMidiRecord({
  required double seconds,
  required bool loopEnabled,
  required int loopStartMs,
  required int loopEndMs,
}) {
  if (!seconds.isFinite) return 0.0;
  final wrapped = wrapTransportClockToLoop(
    clock: Duration(microseconds: (seconds * 1000000.0).round()),
    loopEnabled: loopEnabled,
    loopStartMs: loopStartMs,
    loopEndMs: loopEndMs,
  );
  return wrapped.inMicroseconds / 1000000.0;
}

/// True when the playhead jumped backward across a real loop, which is the
/// moment a held MIDI note has to close at the loop end and start again.
bool midiRecordTransportWrapped({
  required double previousSec,
  required double nextSec,
  required bool loopEnabled,
  required int loopStartMs,
  required int loopEndMs,
}) {
  return transportLoopedFromEndToStart(
    previousSec: previousSec,
    nextSec: nextSec,
    loopEnabled: loopEnabled,
    loopStartMs: loopStartMs,
    loopEndMs: loopEndMs,
  );
}

class MidiRecordStartExtension {
  const MidiRecordStartExtension({
    required this.offsetSec,
    required this.trimEnd,
    required this.beatShift,
  });

  final double offsetSec;
  final Duration trimEnd;
  final double beatShift;
}

/// Pull a MIDI clip's start back to an earlier record position without moving
/// the notes that are already in it. New notes can then land before the old
/// start instead of stacking on beat 0.
MidiRecordStartExtension? midiRecordStartExtension({
  required double offsetSec,
  required Duration trimEnd,
  required double transportSec,
  required double sourceTempoBpm,
  required double tempoPlaybackRatio,
}) {
  if (!offsetSec.isFinite || !transportSec.isFinite) return null;
  final targetSec = math.max(0.0, transportSec);
  if (targetSec >= offsetSec - 0.0005) return null;
  final deltaSec = offsetSec - targetSec;
  final ratio = tempoPlaybackRatio.isFinite && tempoPlaybackRatio > 0.0
      ? tempoPlaybackRatio
      : 1.0;
  final tempo = sourceTempoBpm.isFinite && sourceTempoBpm > 0.0
      ? sourceTempoBpm
      : 120.0;
  final extraMs = (deltaSec * ratio * 1000.0).ceil();
  return MidiRecordStartExtension(
    offsetSec: targetSec,
    trimEnd: trimEnd + Duration(milliseconds: extraMs),
    beatShift: deltaSec * ratio * tempo / 60.0,
  );
}
