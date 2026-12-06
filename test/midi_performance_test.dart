import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/midi_performance.dart';
import 'package:mixroom/helpers/midi_performance_import.dart';
import 'package:mixroom/helpers/midi_performance_timeline.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
import 'package:mixroom/models/models.dart';

void main() {
  Map<String, Object?> fixture() => {
    'version': 1,
    'limited': false,
    'format': 1,
    'ppq': 480,
    'endTick': 1920,
    'events': [
      [0, 1, 0, 0xc0, 9, 0],
      [480, 2, 0, 0x90, 76, 90],
      [480, 2, 0, 0xb0, 64, 127],
      [720, 2, 0, 0xe0, 0, 80],
      [1440, 2, 0, 0x80, 76, 0],
      [1920, 2, 0, 0xb0, 64, 0],
    ],
    'tempos': [
      [0, 500000],
      [960, 1000000],
    ],
    'meters': [
      [0, 4, 4],
      [960, 3, 4],
    ],
    'markers': [
      [960, 0, 'Variation'],
    ],
    'unsupportedDeviceMessages': 0,
    'conflictingMetadata': false,
    'unmatchedNotes': 0,
  };

  test('preserves source timing and supports project-grid timing', () {
    final data = fixture();
    final performance = MidiPerformance.tryRead(data)!;
    expect(performance.secondsAtTick(480), .5);
    expect(performance.secondsAtTick(960), 1);
    expect(performance.secondsAtTick(1440), 2);
    expect(performance.secondsAtTick(1920), 3);
    expect(performance.secondsAtTick(1920, projectBpm: 120), 2);
    expect(performance.toJson(), data);
  });

  test(
    'projects source-clock notes into an editable lane without changing BPM',
    () {
      final performance = MidiPerformance.tryRead(fixture())!;
      final part = MidiFilePart.fromJson({
        'name': 'Bell lead',
        'track': 2,
        'channel': 1,
        'program': 9,
        'end': 1920,
        'notes': [
          [76, 480, 960, 90],
        ],
      }, 480);
      final placed = part.preserveTiming(performance, 120);
      expect(part.endBeat, 4);
      expect(placed.endBeat, 6);
      expect(placed.notes.single.startBeat, 1);
      expect(placed.notes.single.lengthBeats, 3);
      expect(placed.notes.single.midiProgram, 9);
      expect(placed.notes.single.velocity, 90 / 127);
    },
  );

  test(
    'stores shared channel events once with two editable clip identities',
    () {
      final record = MidiPerformanceImport(
        id: 'test-import',
        bankSha256: 'a' * 64,
        keepFileTiming: true,
        projectionBpm: 128,
        performance: MidiPerformance.tryRead(fixture())!,
        clips: [
          (
            clipId: 'bell',
            track: 1,
            channel: 1,
            program: 9,
            originalNoteIds: ['a'],
            fallbackInstrumentId: null,
            rowOwnsVolume: false,
            rowOwnsPan: false,
          ),
          (
            clipId: 'harmony',
            track: 2,
            channel: 1,
            program: 9,
            originalNoteIds: ['b'],
            fallbackInstrumentId: null,
            rowOwnsVolume: false,
            rowOwnsPan: false,
          ),
        ],
      );
      final data = record.toJson();
      final decoded = MidiPerformanceImport.tryRead(data)!;
      expect(decoded.toJson(), data);
      expect(decoded.performance.toJson(), fixture());
      expect(decoded.clips.map((clip) => clip.originalNoteIds.single), [
        'a',
        'b',
      ]);
      expect(MidiPerformanceImport.tryRead({...data, 'version': 2}), isNull);
      expect(
        MidiPerformanceImport.tryRead({...data, 'bankSha256': 'garbage'}),
        isNull,
      );
      expect(
        MidiPerformanceImport.tryRead({...data, 'projectionBpm': double.nan}),
        isNull,
      );

      final clips = (data['clips'] as List).cast<Map<String, Object?>>();
      expect(
        MidiPerformanceImport.tryRead({
          ...data,
          'clips': [
            clips.first,
            {
              ...clips.last,
              'originalNoteIds': ['a'],
            },
          ],
        }),
        isNull,
      );
      expect(
        MidiPerformanceImport.tryRead({
          ...data,
          'performance': {
            ...fixture(),
            'events': [
              [0, 1, 1, 0xc0, 9, 0],
            ],
          },
        }),
        isNull,
      );
    },
  );

  test(
    'permission loss before replacement keeps the previous MIDI revision',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'midi-project-recovery',
      );
      addTearDown(() => directory.delete(recursive: true));
      final record = MidiPerformanceImport(
        id: 'source',
        bankSha256: 'a' * 64,
        keepFileTiming: false,
        projectionBpm: 120,
        performance: MidiPerformance.tryRead(fixture())!,
        clips: [
          (
            clipId: 'bell',
            track: 2,
            channel: 1,
            program: 9,
            originalNoteIds: ['a'],
            fallbackInstrumentId: null,
            rowOwnsVolume: false,
            rowOwnsPan: false,
          ),
        ],
      );
      final ordinary = <String, Object?>{'tracks': <Object?>[]};
      final withPerformance = <String, Object?>{
        'tracks': [
          {
            'clipId': 'bell',
            'midiNotes': [
              {'id': 'a', 'pitch': 76},
            ],
          },
        ],
        MidiPerformanceImport.projectKey: [record.toJson()],
      };

      final persistence = JsonAudioProjectPersistence();
      await persistence.saveProjectState(
        projectDir: directory,
        projectState: ordinary,
        mode: AudioProjectSaveMode.checkpoint,
      );
      final temporary = File('${directory.path}/project.json.tmp');
      final permissionLost = JsonAudioProjectPersistence(
        requireWrite: () {
          if (temporary.existsSync()) throw StateError('write access revoked');
        },
      );
      await expectLater(
        permissionLost.saveProjectState(
          projectDir: directory,
          projectState: withPerformance,
          mode: AudioProjectSaveMode.checkpoint,
        ),
        throwsStateError,
      );
      expect(await temporary.exists(), isTrue);
      expect(
        (await persistence.loadProjectState(directory)).projectState,
        ordinary,
      );

      await persistence.saveProjectState(
        projectDir: directory,
        projectState: withPerformance,
        mode: AudioProjectSaveMode.checkpoint,
      );
      expect(
        (await persistence.loadProjectState(directory)).projectState,
        withPerformance,
      );
      await File('${directory.path}/project.json').writeAsString('{damaged');
      final recovered = await persistence.loadProjectState(directory);
      expect(recovered.source, AudioProjectLoadSource.checkpointBackup);
      expect(recovered.projectState, withPerformance);
    },
  );

  test(
    'builds edited notes with the source controls at render-frame timing',
    () {
      const binding = (
        clipId: 'bells',
        track: 2,
        channel: 1,
        program: 9,
        originalNoteIds: ['original'],
        fallbackInstrumentId: 'glockenspiel',
        rowOwnsVolume: true,
        rowOwnsPan: true,
      );
      final archive = MidiPerformanceImport(
        id: 'fixture',
        bankSha256: 'a' * 64,
        keepFileTiming: true,
        projectionBpm: 120,
        performance: MidiPerformance.tryRead({
          ...fixture(),
          'events': [
            [0, 1, 0, 0xb0, 7, 90],
            [0, 1, 0, 0xb0, 10, 52],
            [0, 1, 0, 0xc0, 9, 0],
            [480, 2, 0, 0x90, 76, 90],
            [720, 1, 0, 0xb0, 64, 127],
            [1440, 2, 0, 0x80, 76, 0],
          ],
        })!,
        clips: [binding],
      );
      final note = MidiNote(
        id: 'original',
        pitch: 84,
        startBeat: 1,
        lengthBeats: 1,
        velocity: 1,
      );
      final edited = buildMidiPerformanceTimelineSource(
        archive: archive,
        binding: binding,
        notes: [note],
        sourceTempoBpm: 120,
      )!;
      expect(edited.sublist(8, 14), [0, 0, 0, 1, 0x5d, 0xc0]);
      expect(edited.sublist(22), [
        0, 0xff, 0x51, 3, 0x07, 0xa1, 0x20,
        0, 0xb0, 7, 127, // Row gain owns the static MIDI volume.
        0, 0xb0, 10, 64, // Row pan owns the static MIDI pan.
        0, 0xc0, 9, // Program change came from a separate SMF track.
        0x81, 0xbb, 0x40, 0x90, 84, 127, // Edited onset at frame 24,000.
        0xdd, 0x60, 0xb0, 64, 127, // Sustain 12,000 frames later.
        0xdd, 0x60, 0x80, 84, 0, // Note release at frame 48,000.
        0x85, 0xee, 0x00, 0xff, 0x2f, 0, // Source end at frame 144,000.
      ]);
      final exported = buildMidiPerformanceTimelineSource(
        archive: archive,
        binding: binding,
        notes: [note],
        sourceTempoBpm: 120,
        clipExportDuration: const Duration(milliseconds: 875),
      )!;
      expect(exported.sublist(22), [
        0, 0xff, 0x51, 3, 0x07, 0xa1, 0x20,
        0, 0xb0, 7, 90, // Standalone export retains the source mix.
        0, 0xb0, 10, 52,
        0, 0xc0, 9,
        0x81, 0xbb, 0x40, 0x90, 84, 127,
        0xdd, 0x60, 0xb0, 64, 127,
        0xae, 0x70, 0x80, 84, 0, // Trimmed to the visible end.
        0, 0xb0, 120, 0, // Stop any voices held by the sustain pedal.
        0, 0xff, 0x2f, 0,
      ]);
      expect(
        buildMidiPerformanceTimelineSource(
          archive: archive,
          binding: binding,
          notes: [
            note,
            note.copy(newId: 'overlap'),
          ],
          sourceTempoBpm: 120,
        ),
        isNull,
      );
    },
  );

  test('invalid or future performance data leaves the fallback available', () {
    expect(MidiPerformance.tryRead({...fixture(), 'version': 999}), isNull);
    expect(MidiPerformance.tryRead({...fixture(), 'limited': true}), isNull);
    expect(MidiPerformance.tryRead({...fixture(), 'endTick': 700}), isNull);
    expect(
      MidiPerformance.tryRead({
        ...fixture(),
        'events': [
          [-1, 0, 0, 0xc0, 9, 0],
        ],
      }),
      isNull,
    );
    expect(
      MidiPerformance.tryRead({
        ...fixture(),
        'tempos': [
          [960, 500000],
          [480, 1000000],
        ],
      }),
      isNull,
    );
  });
}
