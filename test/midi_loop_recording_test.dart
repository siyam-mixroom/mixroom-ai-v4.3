import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/midi_loop_recording.dart';

void main() {
  test('audio recording still stops at the loop end', () {
    expect(recordingStopsAtLoopEnd(midiClipRecording: false), isTrue);
  });

  test('MIDI recording keeps going across the loop', () {
    expect(recordingStopsAtLoopEnd(midiClipRecording: true), isFalse);
  });

  test('native loop wrap stays off while audio is recording', () {
    expect(
      nativeTransportLoopWraps(
        isRecording: true,
        midiClipRecording: false,
        recordStartVisualPending: false,
        loopRegionValid: true,
      ),
      isFalse,
    );
  });

  test('native loop wrap stays on while MIDI is recording', () {
    expect(
      nativeTransportLoopWraps(
        isRecording: true,
        midiClipRecording: true,
        recordStartVisualPending: false,
        loopRegionValid: true,
      ),
      isTrue,
    );
  });

  test('arming a take does not wrap before the clock is ready', () {
    expect(
      nativeTransportLoopWraps(
        isRecording: false,
        midiClipRecording: false,
        recordStartVisualPending: true,
        loopRegionValid: true,
      ),
      isFalse,
    );
  });

  test('a backward jump across the loop counts as a wrap', () {
    expect(
      midiRecordTransportWrapped(
        previousSec: 5.9,
        nextSec: 0.05,
        loopEnabled: true,
        loopStartMs: 0,
        loopEndMs: 6000,
      ),
      isTrue,
    );
  });

  test('a small backward nudge is not a loop wrap', () {
    expect(
      midiRecordTransportWrapped(
        previousSec: 2.0,
        nextSec: 1.8,
        loopEnabled: true,
        loopStartMs: 0,
        loopEndMs: 6000,
      ),
      isFalse,
    );
  });

  test('MIDI record transport wraps into the loop', () {
    final wrapped = wrapTransportSecondsForMidiRecord(
      seconds: 6.25,
      loopEnabled: true,
      loopStartMs: 1000,
      loopEndMs: 6000,
    );
    expect(wrapped, closeTo(1.25, 0.001));
  });

  test('an earlier record position pulls the clip start backward', () {
    final extension = midiRecordStartExtension(
      offsetSec: 4.0,
      trimEnd: const Duration(milliseconds: 2000),
      transportSec: 1.0,
      sourceTempoBpm: 120.0,
      tempoPlaybackRatio: 1.0,
    );
    expect(extension, isNotNull);
    expect(extension!.offsetSec, 1.0);
    expect(extension.trimEnd, const Duration(milliseconds: 5000));
    expect(extension.beatShift, closeTo(6.0, 0.001));
  });

  test('recording inside a clip does not move its start', () {
    expect(
      midiRecordStartExtension(
        offsetSec: 1.0,
        trimEnd: const Duration(seconds: 2),
        transportSec: 1.5,
        sourceTempoBpm: 120.0,
        tempoPlaybackRatio: 1.0,
      ),
      isNull,
    );
  });
}
