import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
import 'package:mixroom/models/models.dart';
import 'package:path/path.dart' as p;

const _native = MethodChannel('juce_audio_engine');

Map<String, dynamic> midiPreviewFixture({bool hasMapChanges = false}) => {
  'ppq': 997,
  'parts': [
    {
      'name': 'Piano',
      'track': 1,
      'channel': 1,
      'program': 0,
      'end': 1994,
      'notes': [
        [60, 11, 713, 61],
      ],
    },
    {
      'name': 'Drums',
      'track': 2,
      'channel': 10,
      'program': -1,
      'end': 1994,
      'notes': [
        [36, 37, 891, 79],
      ],
    },
  ],
  'tempo': 123,
  'numerator': 7,
  'denominator': 8,
  'duration': 2.0,
  'mapChanges': hasMapChanges,
  'unmatched': 0,
  'ignored': 0,
};

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('smf-test');
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(_native, null);
    await directory.delete(recursive: true);
  });

  test(
    'selects the bundled bell and plucked strings within their sample ranges',
    () {
      MidiFilePart part(int program, int pitch, {int channel = 1}) =>
          MidiFilePart.fromJson({
            'name': 'Part',
            'track': 0,
            'channel': channel,
            'program': program,
            'end': 480,
            'initialMix': {'volume': 68, 'pan': 38, 'events': 2},
            'notes': [
              [pitch, 0, 120, 100],
            ],
          }, 480);

      expect(part(9, 76).exactBundledInstrument, 'sfz.vsco.glockenspiel');
      expect(part(45, 79).exactBundledInstrument, 'sfz.vsco.violin_ens_pizz');
      expect(part(9, 46).exactBundledInstrument, isNull);
      expect(part(45, 79, channel: 10).exactBundledInstrument, isNull);
      expect(part(45, 79).initialMix?.gainUi, closeTo(1.638, .002));
      expect(part(45, 79).initialMix?.panUi, .296875);
      const muted = MidiInitialMix(volume: 0, pan: 127, events: 2);
      expect(muted.gainUi, 0);
      expect(muted.panUi, 1);
      const left = MidiInitialMix(volume: 127, pan: 0, events: 2);
      expect(left.gainUi, 2);
      expect(left.panUi, 0);
    },
  );

  test(
    'reads a selected MIDI file and preserves source metadata in project JSON',
    () async {
      final input = Uint8List.fromList([77, 84, 104, 100]);
      final file = await File(p.join(directory.path, 'input.MIDI'))
          .writeAsBytes(input);
      messenger.setMockMethodCallHandler(_native, (call) async {
        expect(call.method, 'processStandardMidiFile');
        expect(call.arguments, {'bytes': input, 'importing': true});
        return Uint8List.fromList(
          utf8.encode(jsonEncode(midiPreviewFixture())),
        );
      });
      final preview = await readStandardMidiFile(file.path);
      expect(preview.musicalTrackCount, 2);
      expect(preview.parts.last.notes.single.midiChannel, 10);
      final original = preview.parts.first.notes.single;
      final copy = MidiNote.fromJson(original.copy(newId: 'edit').toJson());
      expect(copy.id, 'edit');
      expect(copy.pitch, 60);
      expect(copy.velocity, 61 / 127);
      expect(copy.midiFilePpq, 997);
      expect(copy.midiChannel, 1);
      expect(copy.midiProgram, 0);
      expect(copy.startBeat, 11 / 997);
      expect(copy.lengthBeats, 713 / 997);
    },
  );

  test('rejects incorrect extensions, missing files, and oversized input before native call', () async {
    final incorrect = p.join(directory.path, 'audio.wav');
    final missing = p.join(directory.path, 'missing.mid');
    final large = File(p.join(directory.path, 'large.mid'));
    final descriptor = await large.open(mode: FileMode.write);
    await descriptor.truncate(8 * 1024 * 1024 + 1);
    await descriptor.close();
    messenger.setMockMethodCallHandler(_native, (call) async {
      fail('Native codec should not receive invalid input.');
    });
    for (final path in [incorrect, missing, large.path]) {
      await expectLater(
        readStandardMidiFile(path),
        throwsA(isA<MidiFileException>()),
      );
    }
  });

  test('formats native import and export errors for user feedback', () async {
    final file = await File(p.join(directory.path, 'bad.mid'))
        .writeAsBytes([0]);
    messenger.setMockMethodCallHandler(_native, (call) async {
      return Uint8List.fromList(utf8.encode('{"error":"Invalid test file"}'));
    });
    final error = isA<MidiFileException>().having(
      (e) => e.message,
      'message',
      'Invalid test file',
    );
    await expectLater(readStandardMidiFile(file.path), throwsA(error));
    final preview = MidiFilePreview.fromJson(midiPreviewFixture());
    await expectLater(
      buildStandardMidiFile(
        [
          MidiExportTrack(
            name: 'Piano',
            defaultChannel: 1,
            clips: [
              MidiExportClip(
                offsetBeat: 0,
                trimStartBeat: 0,
                trimEndBeat: 2,
                notes: preview.parts.first.notes,
              ),
            ],
          ),
        ],
        bpm: 120,
        numerator: 4,
        denominator: 4,
      ),
      throwsA(error),
    );
  });

  test('export retains arrangement offset, trims, velocities, and channel without mutating notes', () {
    final original = MidiFilePreview.fromJson(midiPreviewFixture())
        .parts
        .first
        .notes
        .single;
    final notes = [
      original,
      MidiNote(
        id: 'outside',
        pitch: 61,
        startBeat: 2,
        lengthBeats: 1,
        velocity: .9,
      ),
    ];
    final before = notes.map((note) => note.toJson()).toList();
    final result = prepareMidiExport(
      [
        MidiExportTrack(
          name: 'Piano',
          defaultChannel: 2,
          clips: [
            MidiExportClip(
              offsetBeat: 3,
              trimStartBeat: 17 / 997,
              trimEndBeat: 1,
              notes: notes,
            ),
          ],
        ),
        const MidiExportTrack(name: 'Empty', defaultChannel: 3, clips: []),
      ],
      bpm: 120,
      numerator: 7,
      denominator: 8,
    );
    final ppq = result['ppq'] as int;
    expect(ppq % 997, 0);
    final track = (result['tracks'] as List).single as Map;
    expect(track['name'], 'Piano');
    expect(track['notes'], [
      [60, 3 * ppq, (3 * ppq + (11 + 713 - 17) * ppq / 997).round(), 61, 1, 0],
    ]);
    expect(notes.map((note) => note.toJson()), before);
    expect(result['tempo'], 500000);
    expect(result['numerator'], 7);
    expect(result['denominator'], 8);
  });

  test('source-clock notes export at their real duration after project tempo changes', () {
    final result = prepareMidiExport(
      [
        MidiExportTrack(
          name: 'Piano',
          defaultChannel: 1,
          clips: [
            MidiExportClip(
              offsetBeat: 2,
              trimStartBeat: 1,
              trimEndBeat: 4,
              projectBeatsPerSourceBeat: 90 / 120,
              notes: [
                MidiNote(
                  id: 'source',
                  pitch: 60,
                  startBeat: 2,
                  lengthBeats: 1,
                  velocity: 1,
                ),
              ],
            ),
          ],
        ),
      ],
      bpm: 90,
      numerator: 4,
      denominator: 4,
    );
    final ppq = result['ppq'] as int;
    final track = (result['tracks'] as List).single as Map;
    expect(track['end'], (4.25 * ppq).round());
    expect(track['notes'], [
      [60, (2.75 * ppq).round(), (3.5 * ppq).round(), 127, 1, -1],
    ]);
  });

  test('empty export fails before the picker or native writer is needed', () {
    expect(
      () => prepareMidiExport([], bpm: 120, numerator: 4, denominator: 4),
      throwsA(isA<MidiFileException>()),
    );
  });

  test('export writes a new file, protects existing files and allows confirmed replacement', () async {
    final file = File(p.join(directory.path, 'output.mid'));
    final initial = Uint8List.fromList([1, 2]);
    final replacement = Uint8List.fromList([3, 4]);
    await writeStandardMidiFile(file.path, initial, overwrite: false);
    await expectLater(
      writeStandardMidiFile(file.path, replacement, overwrite: false),
      throwsA(isA<FileSystemException>()),
    );
    expect(await file.readAsBytes(), initial);
    await writeStandardMidiFile(file.path, replacement, overwrite: true);
    expect(await file.readAsBytes(), replacement);
    expect(await directory.list().toList(), hasLength(1));
    await expectLater(
      writeStandardMidiFile(
        p.join(directory.path, 'missing', 'output.mid'),
        initial,
        overwrite: false,
      ),
      throwsA(isA<FileSystemException>()),
    );
  });
}
