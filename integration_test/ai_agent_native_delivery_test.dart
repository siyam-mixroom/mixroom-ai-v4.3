import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/ai_agent/ai_agent_render_metrics.dart';
import 'package:mixroom/config/llm_config.dart';
import 'package:mixroom/helpers/midi_performance_import.dart';
import 'package:mixroom/helpers/general_midi_bank.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
import 'package:mixroom/models/models.dart' show MidiNote;
import 'package:mixroom/screens/audio_editor.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final endpoint = Uri.tryParse(LlmConfig.aiAgentBaseUrl);
  final enabled = endpoint?.scheme == 'ws' && endpoint?.host == '127.0.0.1';
  const liveDirectMidi = bool.fromEnvironment('AI_AGENT_DIRECT_MIDI_LIVE');
  const directMidiCapture = String.fromEnvironment(
    'AI_AGENT_DIRECT_MIDI_CAPTURE',
  );

  testWidgets('local V4 Compose writes editable Direct MIDI through JUCE', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('mixroom-direct-midi-');
    ProjectManager.setRootDirectoryForTesting(root);
    addTearDown(() async {
      ProjectManager.setRootDirectoryForTesting(null);
      await root.delete(recursive: true);
    });
    final fixture = await createDevelopmentEvalFixture('empty_one_row');
    final editor = AudioEditorEvaluationController();
    try {
      await tester.pumpWidget(
        buildIntegrationTestApp(
          home: AudioEditorScreen(
            mode: 'edit',
            projectDir: fixture.directory,
            isProEntitled: true,
            evaluationController: editor,
          ),
        ),
      );
      final watch = Stopwatch()..start();
      while (!editor.isAttached || editor.snapshot()['project_ready'] != true) {
        if (watch.elapsed > const Duration(seconds: 30)) {
          fail('The Direct MIDI editor did not start.');
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      final before = editor.snapshot();
      final beforeRevision = editor.stateDigest;
      await tester.runAsync(
        () => editor
            .submit(
              'Use Compose to write one new editable two-bar Upright Piano melody '
              'at beat zero on a new track. Make it tender and expressive with '
              'a clear ending. Apply it to this project.',
            )
            .timeout(const Duration(minutes: 3)),
      );
      final after = editor.snapshot();
      expect(before['clips'], isEmpty);
      final clip = ((after['clips'] as List).single as Map);
      final notes = (clip['midi_notes'] as List).cast<Map>();
      expect(clip['instrument_id'], 'sfz.vsco.upright_piano');
      expect(notes.length, greaterThan(2));
      expect(
        notes.map((note) => note['velocity']).toSet().length,
        greaterThan(1),
      );
      expect(after['undo_depth'], (before['undo_depth'] as int) + 1);
      expect(editor.stateDigest, isNot(beforeRevision));
      await tester.runAsync(() async {
        final wave = File('${root.path}/direct-midi.wav');
        final output = await JuceAudioEngine.exportMix(
          wave.path,
          sampleRate: 48000,
          wavDithering: false,
          clipSnapshotJson: editor.audioExportClipSnapshot(),
        );
        expect(output, wave.path);
        expect(await wave.length(), greaterThan(4096));
        final measured = await aiAgentMeasurePcmWave(
          wave,
          durationSeconds: (clip['length_ms'] as num) / 1000,
        );
        expect(measured['sample_peak_dbfs'], greaterThan(-70));
        if (directMidiCapture.isNotEmpty) {
          final folder = Directory(directMidiCapture);
          expect(await folder.exists(), isTrue);
          final capture = File('${folder.path}/native-clip.json');
          expect(await capture.exists(), isFalse);
          await capture.writeAsString(
            jsonEncode({
              'revision': editor.stateDigest,
              'notes': notes,
              'instrument_id': clip['instrument_id'],
            }),
          );
          await wave.copy('${folder.path}/direct-midi.wav');
        }
      });
      await tester.runAsync(editor.undo);
      expect(editor.snapshot()['clips'], before['clips']);
      await tester.runAsync(editor.redo);
      expect(
        ((editor.snapshot()['clips'] as List).single as Map)['midi_notes'],
        notes,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () =>
            editor.waitForEditorShutdown().timeout(const Duration(seconds: 30)),
      );
    }
  }, skip: !enabled || !Platform.isMacOS || !liveDirectMidi);

  testWidgets('native assistant tempo edit is applied once across reconnect', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('mixroom-native-agent-');
    ProjectManager.setRootDirectoryForTesting(root);
    addTearDown(() async {
      ProjectManager.setRootDirectoryForTesting(null);
      await root.delete(recursive: true);
    });
    final directory = await createDevelopmentEvalFixture('empty_one_row');
    final controller = AudioEditorEvaluationController();
    final gateway = await _LoopbackGateway.start(endpoint!.port);
    try {
      await tester.pumpWidget(
        buildIntegrationTestApp(
          home: AudioEditorScreen(
            mode: 'edit',
            projectDir: directory.directory,
            isProEntitled: true,
            evaluationController: controller,
          ),
        ),
      );
      final deadline = DateTime.now().add(const Duration(minutes: 2));
      while (!controller.isAttached ||
          controller.snapshot()['project_ready'] != true) {
        if (DateTime.now().isAfter(deadline)) fail('The editor did not start.');
        await tester.pump(const Duration(milliseconds: 100));
      }
      final initial = controller.snapshot();
      final tempo = initial['tempo_bpm'];
      final undoDepth = initial['undo_depth'] as int;
      await tester.runAsync(
        () => controller
            .submit('Set the tempo to 111 BPM.')
            .timeout(const Duration(seconds: 30)),
      );
      expect(gateway.errors, isEmpty);
      expect(gateway.receipts, hasLength(2));
      expect(gateway.receipts.first['ok'], isTrue);
      expect(
        gateway.receipts.last['state_digest'],
        gateway.receipts.first['state_digest'],
      );
      expect(controller.snapshot()['tempo_bpm'], 111.0);
      expect(controller.snapshot()['undo_depth'], undoDepth + 1);
      await controller.undo();
      expect(controller.snapshot()['tempo_bpm'], tempo);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => controller.waitForEditorShutdown().timeout(
          const Duration(seconds: 30),
        ),
      );
      await gateway.close();
    }
  }, skip: !enabled || liveDirectMidi);

  const source = String.fromEnvironment('MIXROOM_MAC_MIDI_V4_FIXTURE');
  for (final scenario in ['create', 'edit', 'reference', 'reference-new-row', 'gm-glockenspiel', 'dense-drums']) {
    final reference = scenario == 'reference';
    final newReferenceRow = scenario == 'reference-new-row';
    final denseDrums = scenario == 'dense-drums';
    final editImported = scenario == 'edit' || reference || denseDrums;
    testWidgets(
      reference
          ? 'V4 rejects a mixed mutation batch for an imported reference'
          : newReferenceRow
          ? 'V4 creates a complementary part on a generated row for a MIDI reference'
          : denseDrums
          ? 'V4 rewrites 905 imported drum hits in place and restores them in one Undo'
          : editImported
          ? 'V4 edits imported MIDI notes while preserving the performance archive'
          : scenario == 'gm-glockenspiel'
          ? 'V4 writes a bank-bound glockenspiel beside an imported GM performance'
          : 'V4 MIDI keeps its instrument beside an imported GM performance',
      (tester) async {
        final root = await Directory.systemTemp.createTemp(
          'mixroom-mac-v4-midi-',
        );
        ProjectManager.setRootDirectoryForTesting(root);
        addTearDown(() async {
          ProjectManager.setRootDirectoryForTesting(null);
          await root.delete(recursive: true);
        });
        final fixture = await createDevelopmentEvalFixture('empty_one_row');
        final editor = AudioEditorEvaluationController();
        final instrument = scenario == 'gm-glockenspiel'
            ? ComposerGmPatch.palette.singleWhere((p) => p.program == 9).id
            : 'mixroom.basic_synth';
        final commands = <Map<String, dynamic>>[
          {
            'command_id': 'write-motif',
            'name': 'midi.create_clip',
            'args': {
              'destination': {
                'new_row': {'name': 'V4 motif', 'instrument_id': instrument},
              },
              'start_beat': 0,
              'length_beats': 4,
              'notes': [
                {
                  'pitch': 72,
                  'start_beat': 0,
                  'length_beats': .5,
                  'velocity': .8,
                },
                {
                  'pitch': 76,
                  'start_beat': 1,
                  'length_beats': .5,
                  'velocity': .6,
                },
              ],
            },
          },
        ];
        final gateway = await _LoopbackGateway.start(
          endpoint!.port,
          commands: commands,
        );
        try {
          await tester.pumpWidget(
            buildIntegrationTestApp(
              home: AudioEditorScreen(
                mode: 'edit',
                projectDir: fixture.directory,
                isProEntitled: true,
                evaluationController: editor,
              ),
            ),
          );
          final stopwatch = Stopwatch()..start();
          while (!editor.isAttached ||
              editor.snapshot()['project_ready'] != true) {
            if (stopwatch.elapsed > const Duration(minutes: 2)) {
              fail('The editor did not start.');
            }
            await tester.pump(const Duration(milliseconds: 100));
          }
          await tester.runAsync(() async {
            final midiPath = denseDrums ? await _denseDrumFile(root) : source;
            await editor.midiFixture(
              'import_midi_for_verification',
              path: midiPath,
            );
            await editor.midiFixture('save');
          });
          final before = editor.snapshot();
          final prepared = before['realtime_midi_clips'] as Map;
          final clips = (before['clips'] as List).cast<Map>();
          expect(prepared.length, greaterThan(0));
          final archive = (await ProjectManager.readProjectJson(
            fixture.directory,
          ))[MidiPerformanceImport.projectKey];
          expect(archive, isNotEmpty);

          List<Map<String, dynamic>>? replacement;
          if (editImported) {
            replacement = [
              for (final old in (clips.first['midi_notes'] as List).cast<Map>())
                Map<String, dynamic>.from(old),
            ];
            if (denseDrums) expect(replacement, hasLength(905));
            final note = denseDrums ? replacement.last : replacement.first;
            if (!denseDrums) note['pitch'] = (note['pitch'] as int) + 1;
            note['velocity'] = .62;
            commands.add({
              'command_id': 'edit-imported',
              'name': 'midi.replace_notes',
              'args': {'clip_id': clips.first['clip_id'], 'notes': replacement},
            });
          }
          if (newReferenceRow) {
            final note = (clips.first['midi_notes'] as List).first as Map;
            final start = note['start_beat'] as num;
            final length = note['length_beats'] as num;
            gateway.referenceWindow = {
              'clip_id': clips.first['clip_id'],
              'start_beat': start + length / 4,
              'end_beat': start + length / 2,
            };
            commands.single['args']['destination'] = {
              'row_ref': {'command_id': 'new-part', 'output': 'row'},
            };
            commands.insert(0, {
              'command_id': 'new-part',
              'name': 'row.create',
              'args': {
                'name': 'V4 motif',
                'lane': {'kind': 'midi', 'instrument_id': instrument},
                'position': {'kind': 'end'},
              },
            });
          }
          if (reference || newReferenceRow) {
            // Let the timeline reconcile the imported clips before staging the reference.
            await tester.pump();
            await editor.midiFixture(
              'stage_reference_for_verification',
              path: clips.first['clip_id'] as String,
            );
            await tester.pump();
            expect(editor.snapshot()['selected_clip_ids'], [
              clips.first['clip_id'],
            ]);
            await tester.runAsync(
              () => editor
                  .sendChatInput('Write a complementary motif on a new track.')
                  .timeout(const Duration(seconds: 45)),
            );
          } else {
            await tester.runAsync(
              () => editor
                  .submit(
                    editImported
                        ? 'Add the motif and adjust the first imported note.'
                        : 'Add the deterministic motif on a new synth track.',
                  )
                  .timeout(const Duration(seconds: 45)),
            );
          }
          if (reference) {
            expect(gateway.errors, isEmpty);
            expect(gateway.receipts, hasLength(2));
            for (final receipt in gateway.receipts) {
              expect(receipt['ok'], false);
              expect(receipt['rolled_back'], true);
              expect(receipt['error']['message'], contains('reference'));
            }
            expect(editor.snapshot()['clips'], before['clips']);
            expect(editor.snapshot()['undo_depth'], before['undo_depth']);
            return;
          }
          expect(gateway.errors, isEmpty);
          expect(gateway.receipts, hasLength(2));
          expect(
            gateway.receipts.first['ok'],
            isTrue,
            reason: 'Native receipt: ${gateway.receipts.first}',
          );
          expect(
            gateway.receipts.last['state_digest'],
            gateway.receipts.first['state_digest'],
          );
          final after = editor.snapshot();
          if (scenario == 'gm-glockenspiel') {
            final installed = after['realtime_midi_clips'] as Map;
            expect(installed.length, prepared.length + 1);
            for (final id in prepared.keys) { expect(installed[id], prepared[id]); }
          } else {
            expect(after['realtime_midi_clips'], prepared);
          }
          expect(after['undo_depth'], (before['undo_depth'] as int) + 1);
          final all = (after['clips'] as List).cast<Map>();
          final added = all
              .where((clip) => !prepared.containsKey(clip['clip_id']))
              .single;
          if (replacement == null) {
            expect(all.take(clips.length), clips);
          } else {
            expect(all.first['clip_id'], clips.first['clip_id']);
            expect(all.first['instrument_id'], clips.first['instrument_id']);
            expect(all.first['midi_notes'], replacement);
            expect(all.skip(1).take(clips.length - 1), clips.skip(1));
          }
          expect(added['instrument_id'], instrument);
          if (newReferenceRow) {
            expect(after['selected_row_id'], added['row_id']);
            expect(after['selected_clip_ids'], [clips.first['clip_id']]);
          }
          expect((added['midi_notes'] as List).map((note) => note['pitch']), [
            72,
            76,
          ]);
          if (scenario == 'gm-glockenspiel') {
            expect((after['realtime_midi_clips'] as Map).containsKey(added['clip_id']), isTrue);
            final proof = await tester.runAsync(() => editor.midiFixture('verify_generated_gm', path: added['clip_id'] as String));
            expect(proof, {'program': 9, 'notes': 2, 'audition': true});
          }
          final engine = (jsonDecode(editor.audioExportClipSnapshot()) as List)
              .cast<Map>()
              .singleWhere((clip) => clip['rowId'] == added['row_id']);
          expect(engine['midiInstrumentId'], instrument);
          await tester.runAsync(() async {
            final wav = File('${root.path}/generated-only.wav');
            expect(
              await JuceAudioEngine.exportMix(
                wav.path,
                sampleRate: 48000,
                wavBitDepth: 24,
                wavDithering: false,
                clipSnapshotJson: editor.audioExportClipSnapshot(),
                audibleClipIds: [engine['clipId'] as int],
              ),
              wav.path,
            );
            expect(_wavHasPcmSignal(await wav.readAsBytes()), isTrue);
            await editor.midiFixture('save');
            final saved = await ProjectManager.readProjectJson(
              fixture.directory,
            );
            expect(saved[MidiPerformanceImport.projectKey], archive);
          });
          await editor.undo();
          expect(editor.snapshot()['clips'], before['clips']);
          if (denseDrums) {
            await editor.redo();
            expect(editor.snapshot()['clips'], after['clips']);
          }
          if (scenario == 'gm-glockenspiel') {
            await editor.redo();
            expect(editor.snapshot()['clips'], after['clips']);
            await tester.runAsync(() => editor.midiFixture('save'));
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.runAsync(() => editor.waitForEditorShutdown());
            await tester.pumpWidget(buildIntegrationTestApp(home: AudioEditorScreen(
              mode: 'edit', projectDir: fixture.directory, isProEntitled: true, evaluationController: editor)));
            final timer = Stopwatch()..start();
            while (!editor.isAttached || editor.snapshot()['project_ready'] != true) {
              if (timer.elapsed > const Duration(minutes: 1)) fail('Could not reopen the saved GM project.');
              await tester.pump(const Duration(milliseconds: 50));
            }
            expect((editor.snapshot()['realtime_midi_clips'] as Map).containsKey(added['clip_id']), isTrue);
            final restored = await tester.runAsync(() => editor.midiFixture('verify_generated_gm', path: added['clip_id'] as String));
            expect(restored, {'program': 9, 'notes': 2, 'audition': true});
          }
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(
            () => editor.waitForEditorShutdown().timeout(
              const Duration(seconds: 30),
            ),
          );
          await gateway.close();
        }
      },
      skip: !enabled || liveDirectMidi || !Platform.isMacOS || (!denseDrums && source.isEmpty),
    );
  }
}

Future<String> _denseDrumFile(Directory root) async {
  final notes = List.generate(905, (i) => MidiNote(
    id: 'hit-$i', pitch: [36, 42, 38, 46][i % 4], startBeat: i * .25,
    lengthBeats: 1 / 32, velocity: .47 + (i % 4) * .1, midiChannel: 10,
  ));
  final file = File('${root.path}/dense-drums.mid');
  final bytes = await buildStandardMidiFile([
    MidiExportTrack(name: 'Drums', defaultChannel: 10, clips: [
      MidiExportClip(offsetBeat: 0, trimStartBeat: 0, trimEndBeat: 228, notes: notes),
    ]),
  ], bpm: 120, numerator: 4, denominator: 4);
  await file.writeAsBytes(bytes);
  return file.path;
}

bool _wavHasPcmSignal(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  for (var position = 12; position + 8 <= bytes.length;) {
    final size = data.getUint32(position + 4, Endian.little);
    final end = position + 8 + size;
    if (end > bytes.length) return false;
    if (data.getUint32(position) == 0x64617461) {
      return bytes.getRange(position + 8, end).any((byte) => byte != 0);
    }
    position = end + size % 2;
  }
  return false;
}

class _LoopbackGateway {
  _LoopbackGateway(this.server, this.commands);

  static Future<_LoopbackGateway> start(
    int port, {
    List<Map<String, dynamic>>? commands,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    final gateway = _LoopbackGateway(server, commands);
    server.listen(gateway._handle);
    return gateway;
  }

  final HttpServer server;
  final List<Map<String, dynamic>>? commands;
  final sockets = <WebSocket>[];
  final receipts = <Map<String, dynamic>>[];
  final errors = <Object>[];
  static const run = 'native-test-run';
  Map<String, dynamic>? _batch;
  Map<String, dynamic>? referenceWindow;
  String? _snapshotRevision;
  String? _project;

  Future<void> _handle(HttpRequest request) async {
    if (request.uri.path == '/v1/ai/dev/token') {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'access_token': 'native-fixture'}));
      await request.response.close();
      return;
    }
    if (request.uri.path == '/v1/ai/me/quota') {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'daily': {}, 'weekly': {}, 'can_submit': true}));
      await request.response.close();
      return;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    sockets.add(socket);
    void send(Map<String, dynamic> frame) =>
        socket.add(jsonEncode({'v': 1, ...frame}));
    socket.listen((raw) async {
      try {
        final frame = jsonDecode(raw as String) as Map<String, dynamic>;
        switch (frame['type']) {
          case 'hello':
            final resume = frame['resume'];
            _project ??= frame['project_id'] as String;
            expect(frame['project_id'], _project);
            if (resume != null) expect(resume['run_id'], run);
            send({
              'type': 'session.ready',
              'replay': true,
              if (resume != null) 'resumed_run': {'run_id': run},
            });
            if (resume != null) {
              send({..._batch!}..remove('cursor'));
            }
          case 'user.message':
            send({
              'type': 'run.status',
              'run_id': run,
              'request_id': frame['message_id'],
              'state': 'queued',
            });
            send({
              'type': 'query.exec',
              'run_id': run,
              'project_id': _project,
              'query_id': 'snapshot',
              'name': 'project.snapshot',
              'args': {'profile': 'essential'},
              'cursor': '1-0',
            });
          case 'query.result':
            expect(frame['ok'], isTrue);
            final result = frame['result'] as Map;
            if (frame['query_id'] == 'snapshot') {
              _snapshotRevision = result['state_digest'] as String;
              if (referenceWindow != null) {
                send({'type': 'query.exec', 'run_id': run, 'project_id': _project,
                  'query_id': 'held-reference', 'name': 'clip.reference_notes',
                  'args': {...referenceWindow!, 'revision': _snapshotRevision}, 'cursor': '1-1'});
                return;
              }
            } else {
              expect(frame['query_id'], 'held-reference');
              expect(result['revision'], _snapshotRevision);
              expect(result['clip_id'], referenceWindow!['clip_id']);
              expect(result['truncated'], false);
              final notes = (result['notes'] as List).cast<List>();
              expect(result['note_count'], notes.length);
              final left = referenceWindow!['start_beat'] as num;
              expect(notes.any((n) => (n[1] as num) < left && n[1] + n[2] > left), true);
            }
            final digest = _snapshotRevision;
            expect(
              digest,
              isA<String>().having(
                (value) => value.isNotEmpty,
                'nonempty',
                true,
              ),
            );
            _batch = {
              'type': 'command.exec_batch',
              'run_id': run,
              'project_id': _project,
              'batch_id': 'set-tempo',
              'transaction_id': run,
              'label': commands == null
                  ? 'Set tempo'
                  : 'Apply the requested MIDI edit',
              'requires_confirmation': false,
              'expected_state_digest': digest,
              'cursor': '2-0',
              'commands':
                  commands ??
                  [
                    {
                      'command_id': 'tempo',
                      'name': 'project.set_tempo',
                      'args': {
                        'bpm': 111.0,
                        'time_stretch_audio': false,
                        'preserve_pitch': true,
                      },
                    },
                  ],
            };
            send(_batch!);
          case 'command.result':
            receipts.add(frame);
            if (receipts.length == 1) {
              await socket.close(WebSocketStatus.goingAway);
            } else {
              send({
                'type': 'assistant.done',
                'run_id': run,
                'project_id': _project,
                'cursor': '3-0',
                'text': frame['ok'] != true
                    ? 'The edit was refused.'
                    : commands == null
                    ? 'The tempo is now 111 BPM.'
                    : 'The MIDI edit was verified.',
              });
            }
        }
      } catch (error) {
        errors.add(error);
        send({
          'type': 'error',
          'run_id': run,
          'error': {'code': 'internal', 'message': 'Fixture failed.'},
        });
      }
    });
  }

  Future<void> close() async {
    await Future.wait(sockets.map((socket) => socket.close()));
    await server.close(force: true);
  }
}
