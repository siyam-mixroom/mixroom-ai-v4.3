import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/recording_alignment.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/screens/audio_editor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('compensated takes retain an audible impulse at zero and mid-song', () {
    for (final startMs in <double>[-15, 0, 985, 1999.5]) {
      final placement = recordingPlacement(startMs);
      final sourceImpulseMs = startMs < 0 ? -startMs : 15.0;
      final playedImpulseMs =
          placement.timeMs +
          sourceImpulseMs -
          placement.trimStart.inMilliseconds;
      expect(playedImpulseMs, startMs < 0 ? 0 : startMs + 15);
      expect(placement.timeMs, greaterThanOrEqualTo(0));
    }
  });

  test(
    'recorded lead trim and position survive undo, redo, and serialization',
    () async {
      final tracks = <AudioTrack>[];
      final placement = recordingPlacement(-15);
      var initialAdds = 0;
      Map<String, dynamic>? restoredPayload;
      final action = AddAudioTrackAction(
        file: File('/tmp/recording.wav'),
        row: 0,
        timeMs: placement.timeMs,
        trimStart: placement.trimStart,
        tracks: tracks,
        addTrack:
            ({
              required File file,
              required int row,
              required double timeMs,
              Duration? trimStartRequested,
              Duration? trimEndRequested,
            }) async {
              initialAdds++;
              tracks.add(
                await AudioTrack.create(
                  file: file,
                  originalFile: file,
                  audioDuration: const Duration(seconds: 1),
                  trimStart: trimStartRequested!,
                  trimEnd: trimEndRequested ?? const Duration(seconds: 1),
                  offset: timeMs / 1000,
                  rowIndex: row,
                  rowId: 10,
                  engineClipId: -1,
                  clipId: 'recorded-take',
                  label: 'Recording',
                  recordingLatencyMs: 15,
                  alignmentOffsetMs: -15,
                ),
              );
            },
        restoreTrack: (payload) async {
          restoredPayload = payload;
          final saved = payload;
          tracks.add(
            await AudioTrack.create(
              file: File('/tmp/recording.wav'),
              originalFile: File('/tmp/recording.wav'),
              audioDuration: const Duration(seconds: 1),
              trimStart: clipTrimFromMilliseconds(
                saved['trimStartMs'] as num,
                isMidi: false,
              ),
              trimEnd: const Duration(seconds: 1),
              offset: (saved['offset'] as num).toDouble(),
              rowIndex: 0,
              rowId: 10,
              engineClipId: -1,
              clipId: 'recorded-take',
              label: 'Recording',
            ),
          );
        },
      );
      final undo = EditorUndoManager();
      await undo.execute(action);
      expect(tracks.single.trimStart, const Duration(milliseconds: 15));
      expect(tracks.single.offset, 0);
      final saved = tracks.single.toJson('recording.wav');
      expect(saved['trimStartMs'], 15);
      expect(saved['recordingLatencyMs'], 15);
      expect(saved['alignmentOffsetMs'], -15);
      expect(
        clipTrimFromMilliseconds(saved['trimStartMs'] as num, isMidi: false),
        const Duration(milliseconds: 15),
      );
      await undo.undo();
      expect(tracks, isEmpty);
      await undo.redo();
      expect(initialAdds, 1);
      expect(restoredPayload, isNotNull);
      expect(tracks.single.trimStart, const Duration(milliseconds: 15));
      expect(tracks.single.offset, 0);
    },
  );
}
