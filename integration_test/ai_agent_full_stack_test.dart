import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mixroom/config/llm_config.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final endpoint = Uri.tryParse(LlmConfig.aiAgentBaseUrl);
  final enabled =
      const bool.fromEnvironment('AI_AGENT_NATIVE_E2E') &&
      endpoint?.scheme == 'ws' &&
      endpoint?.host == '127.0.0.1';
  const restartStage = String.fromEnvironment('AI_AGENT_RESTART_STAGE');
  const restartRoot = String.fromEnvironment('AI_AGENT_RESTART_ROOT');
  const scenario = String.fromEnvironment('AI_AGENT_NATIVE_SCENARIO');
  const hostedCase = String.fromEnvironment('AI_AGENT_HOSTED_CASE');
  const hostedRequest = String.fromEnvironment('AI_AGENT_HOSTED_REQUEST');
  const hostedArm = String.fromEnvironment('AI_AGENT_NATIVE_HOSTED_ARM');
  const midiCapture = String.fromEnvironment('AI_AGENT_NATIVE_MIDI_CAPTURE');
  const hostedArtifacts = String.fromEnvironment('AI_AGENT_NATIVE_HOSTED_ARTIFACTS');
  const wholeSongFixture = String.fromEnvironment('AI_AGENT_WHOLE_SONG_FIXTURE');
  final wholeSongFault = scenario == 'whole_song_fault';
  final wholeSong = scenario == 'whole_song_peak' || wholeSongFault;
  final wholeSongProductionTrim = scenario == 'whole_song_production_trim';
  final wholeSongProduction = scenario == 'whole_song_production' || wholeSongProductionTrim;
  final harmonicProduction = scenario == 'harmonic_production';
  final shortProduction = switch (scenario) {
    'harmonic_production' => 'Create a 30-second cinematic piano cue with a gentle ending and check its harmony.',
    'cinematic_native' || 'whole_song_production_trim' =>
        'Create a 30-second cinematic piano and soft pad cue with a gentle ending.',
    'house_native' => 'Create a 30-second house loop with an audible bassline and drums.',
    _ => null,
  };

  final objectiveFixture = const {'midi_phrase_v21', 'midi_bass_v21', 'midi_chord_v21', 'midi_register_v4', 'midi_register_late_v4'}.contains(scenario);
  final regressionFixture = scenario == 'midi_stale_v21';
  const pilot = bool.fromEnvironment('AI_AGENT_NATIVE_MIDI_PILOT');
  for (var number = 0; number < (objectiveFixture && pilot ? 4 : 1); number++) {
    final variant = number;
    testWidgets('native editor uses the real assistant gateway and worker, variant $variant', (
    tester,
  ) async {
    final root = restartStage.isEmpty
        ? await Directory.systemTemp.createTemp('mixroom-full-stack-')
        : Directory(restartRoot);
    ProjectManager.setRootDirectoryForTesting(root);
    final location = File('${root.path}/fixture-path');
    final directory = restartStage == 'reopen'
        ? Directory(await location.readAsString())
        : wholeSong && wholeSongFixture.isNotEmpty
        ? await _copyWholeSongFixture(Directory(wholeSongFixture), Directory('${root.path}/whole-song'))
        : (await createDevelopmentEvalFixture(
            switch (scenario) {
              'peak' || 'mix_scopes' || 'whole_song_peak' => 'peak_refinement',
              'phrase_refinement' => 'phrase_refinement',
              'hosted_acceptance' when const {'preserve', 'accompany'}.contains(hostedCase) => 'midi_phrase_v21',
              'hosted_acceptance' when hostedCase == 'bass_kick' => 'midi_bass_v21',
              'hosted_acceptance' when hostedCase == 'chord_voicing' => 'midi_chord_v21',
              _ when objectiveFixture || regressionFixture => scenario,
              _ => 'empty_one_row',
            },
            refinementVariant: variant,
          )).directory;
    if (restartStage == 'terminate') {
      await location.writeAsString(directory.path);
    }
    final projectFile = File('${directory.path}/project.json');
    if (wholeSongProduction || shortProduction != null) {
      // The calibrated faders exercise safe headroom and a small overshoot.
      final fixture = await ProjectManager.readProjectJson(directory);
      (fixture['master'] as Map)['gain'] = wholeSongProductionTrim ? 2 + 5.6 / 6 : 1.8;
      await ProjectManager.writeProjectJson(directory, fixture);
    }
    final cancelBeforeVerification = Completer<void>();
    final verificationPaused = Completer<void>();
    final approvalValidated = Completer<void>();
    final releaseApproval = Completer<void>();
    var pauseApproval = false;
    var failCandidateMeasurement = false;
    List<Map>? generatedNotes;
    String? calibratedDigest;
    Map<String, Object?>? savedCalibration;
    Map<String, dynamic>? beforePhrase;
    Map<String, Object?>? savedBeforePhrase;
    var phraseBatchCount = 0;
    var capturedRenders = 0;
    late final AudioEditorEvaluationController editor;
    editor = AudioEditorEvaluationController(
      waveformTemporaryDirectory: root,
      duringMidiApprovalValidation: !regressionFixture ? null : () async {
        if (!pauseApproval) return;
        approvalValidated.complete();
        await releaseApproval.future;
      },
      onWaveformCapture: hostedArtifacts.isEmpty ? null : (wav, measurements) async {
        final prefix = '$hostedArtifacts/render-${capturedRenders++}';
        await wav.copy('$prefix.wav');
        await File('$prefix.json').writeAsString(jsonEncode(measurements));
      },
      onIsolatedMidiRender: regressionFixture ? (_, report) async {
        if (failCandidateMeasurement && report['source_fingerprint'] != report['render_fingerprint']) {
          throw StateError('fixture_candidate_meter_unavailable');
        }
      } : (scenario != 'phrase_refinement' && !objectiveFixture) || midiCapture.isEmpty
          ? null
          : (wav, measurements) async {
              final stem = objectiveFixture
                  ? '$midiCapture/variant-$variant-render-${capturedRenders++}'
                  : '$midiCapture/phrase-${capturedRenders++}';
              await wav.copy('$stem.wav');
              await File('$stem.json').writeAsString(jsonEncode(measurements));
            },
      beforeVerifyAiBatch: () async {
        if (editor.snapshot()['tempo_bpm'] != 99.0) return;
        verificationPaused.complete();
        await cancelBeforeVerification.future;
      },
      beforeApplyAiBatch: (frame) {
        final commands = (frame['commands'] as List).whereType<Map>();
        if (scenario == 'peak' && frame['label'] == 'Reduce verified true peak') {
          expect(commands.single['name'], 'row.set_gain_db');
          expect(frame['expected_state_digest'], calibratedDigest);
          expect(editor.stateDigest, calibratedDigest);
          expect(_savedAudioState(projectFile), savedCalibration);
        }
        if (scenario == 'phrase_refinement' &&
            frame['label'] == 'Develop the phrase') {
          phraseBatchCount++;
          expect(commands.single['name'], 'midi.replace_notes');
          expect(frame['expected_state_digest'], editor.stateDigest);
          for (final key in ['clips', 'rows', 'transport', 'undo_depth']) {
            expect(editor.snapshot()[key], beforePhrase![key]);
          }
          expect(_savedAudioState(projectFile), savedBeforePhrase);
        }
        if (scenario == 'midi_llm') {
          final command = commands.single;
          expect(command['name'], 'midi.create_clip');
          generatedNotes = ((command['args'] as Map)['notes'] as List)
              .cast<Map>();
        }
        if (commands.any((command) => (command['args'] as Map)['bpm'] == 103)) {
          editor.freezeSourceWrites();
        }
      },
      beforePresentAiCompletion: (text) {
        if (restartStage != 'terminate' ||
            text != 'Recovered restart marker.') {
          return;
        }
        expect(
          _chatMessages(projectFile).where((item) => item['text'] == text),
          isEmpty,
        );
        File('${root.path}/terminated-before-chat-save')
            .writeAsStringSync('inbox written', flush: true);
        exit(86);
      },
    );
    try {
      await tester.pumpWidget(
        buildIntegrationTestApp(
          home: AudioEditorScreen(
            mode: 'edit',
            projectDir: directory,
            isProEntitled: true,
            evaluationController: editor,
          ),
        ),
      );
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(minutes: 2));
        while (!editor.isAttached ||
            editor.snapshot()['project_ready'] != true) {
          if (DateTime.now().isAfter(deadline)) {
            fail('The editor did not start.');
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      });
      final start = editor.snapshot();
      if (restartStage == 'reopen') {
        expect(start['tempo_bpm'], 115.0);
        expect(start['clips'], hasLength(1));
        await tester.runAsync(
          () => _waitFor(
            () =>
                _chatMessages(projectFile)
                    .where(
                      (message) =>
                          message['text'] == 'Recovered restart marker.',
                    )
                    .length ==
                1,
          ),
        );
        return;
      }
      final undoDepth = start['undo_depth'] as int;
      if (objectiveFixture || regressionFixture) {
        final sourceClips = (start['clips'] as List).cast<Map>();
        final source = sourceClips.singleWhere((clip) => clip['clip_id'] == 'midi_target');
        final sourceNotes = (source['midi_notes'] as List).cast<Map>();
        await tester.runAsync(() => editor.midiFixture('save'));
        final originalAudio = _savedAudioState(projectFile);
        final applied = <Map>[];
        await tester.runAsync(() async {
          if (objectiveFixture) {
            final request = switch (scenario) {
              'midi_phrase_v21' => 'Develop the repeated melody with accents, keeping all pitches and attacks.',
              'midi_bass_v21' => 'Bring the selected bass attacks closer to the kick without changing the pitches or the kick.',
              'midi_register_late_v4' => 'Separate the piano chord register from the sustained pad in the later section. Keep the pad and bass voice fixed.',
              'midi_register_v4' => 'Separate the piano chord register from the sustained pad. Keep the pad and bass voice fixed.',
              _ => 'Open up the crowded low chords with octave voicing while locking the bass voice.',
            };
            var terminal = false;
            final editing = editor.submit('$request Fixture $variant.')
                .whenComplete(() => terminal = true);
            await _waitFor(() => terminal || editor.snapshot()['waiting_for_ai_choice'] == true);
            expect(editor.snapshot()['waiting_for_ai_choice'], true,
                reason: _chatMessages(projectFile).map((message) => message['text']).join(' | '));
            final audition = await editor.midiFixture('audition');
            expect(audition?['valid'], true);
            expect(audition?['original'], isNot(audition?['candidate']));
            expect(editor.snapshot()['clips'], sourceClips);
            expect(editor.snapshot()['transport'], start['transport']);
            expect(editor.snapshot()['selected_row_id'], start['selected_row_id']);
            expect(editor.snapshot()['selected_clip_ids'], start['selected_clip_ids']);
            expect(editor.snapshot()['undo_depth'], undoDepth);
            expect(_savedAudioState(projectFile), originalAudio);
            await editor.submit('Apply');
            await editing.timeout(const Duration(minutes: 2));
            await _waitFor(() => _chatMessages(projectFile).any(
              (message) => message['text'] == 'Verified the approved MIDI variation.',
            ));
            applied.addAll((editor.snapshot()['clips'] as List).cast<Map>());
            final revised = applied.singleWhere((clip) => clip['clip_id'] == 'midi_target');
            final notes = (revised['midi_notes'] as List).cast<Map>();
            expect(notes, hasLength(sourceNotes.length));
            expect(notes, isNot(sourceNotes));
            if (scenario == 'midi_phrase_v21') {
              expect(notes.take(4), sourceNotes.take(4));
              for (var i = 0; i < notes.length; i++) {
                expect(notes[i]['pitch'], sourceNotes[i]['pitch']);
                expect(notes[i]['start_beat'], sourceNotes[i]['start_beat']);
                expect(notes[i]['length_beats'], sourceNotes[i]['length_beats']);
              }
            } else if (scenario == 'midi_bass_v21') {
              expect(notes.map((note) => note['pitch']), sourceNotes.map((note) => note['pitch']));
              expect(applied.singleWhere((clip) => clip['clip_id'] == 'kick_reference'),
                  sourceClips.singleWhere((clip) => clip['clip_id'] == 'kick_reference'));
            } else {
              List<String> harmony(List<Map> values) => [
                for (final note in values)
                  '${note['start_beat']}:${(note['pitch'] as int) % 12}:${note['length_beats']}:${note['velocity']}',
              ]..sort();
              expect(harmony(notes), harmony(sourceNotes));
            }
            expect(applied.where((clip) => clip['clip_id'] != 'midi_target'),
                sourceClips.where((clip) => clip['clip_id'] != 'midi_target'));
            expect(editor.snapshot()['rows'], start['rows']);
            expect(editor.snapshot()['groups'], start['groups']);
            expect(editor.snapshot()['master_effects'], start['master_effects']);
            expect(editor.snapshot()['transport'], start['transport']);
            expect(editor.snapshot()['undo_depth'], undoDepth + 1);
            await editor.undo();
            expect(editor.snapshot()['clips'], sourceClips);
            expect(editor.snapshot()['undo_depth'], undoDepth);
            if (midiCapture.isNotEmpty) {
              await File('$midiCapture/variant-$variant-midi.json').writeAsString(jsonEncode({
                'before': sourceNotes, 'committed': notes,
                'undo': (editor.snapshot()['clips'] as List).cast<Map>()
                    .singleWhere((clip) => clip['clip_id'] == 'midi_target')['midi_notes'],
                'audition': audition,
              }));
            }
          } else {
            final processors = (editor.snapshot()['master_effects'] as List).cast<Map>();
            final gain = processors.singleWhere((effect) => effect['effect_id'] == 'Gain');
            expect(gain['bypassed'], false);
            expect((gain['params'] as Map)['volume'], closeTo(.57, .001));
            expect(processors.any((effect) => effect['effect_id'] == 'EQ 3-Band' && effect['bypassed'] == false), true);
            final audio = sourceClips.singleWhere((clip) => clip['clip_id'] == 'unrelated_reference');
            Future<Map?> rowWaveform() async {
              final rows = (await editor.midiFixture('row_evidence'))?['rows'] as List;
              final row = rows.cast<Map>().singleWhere((row) => row['row_id'] == audio['row_id']);
              return (row['analysis'] as Map?)?['waveform'] as Map?;
            }
            final measured = await rowWaveform();
            expect(measured?['sha256'], isNotNull);
            expect((await rowWaveform())?['sha256'], measured?['sha256']);
            final assetFile = File(audio['file'] as String);
            final mtime = await assetFile.lastModified();
            final original = await assetFile.readAsBytes();
            final bytes = await assetFile.readAsBytes();
            bytes.fillRange(44, bytes.length, 0);
            await assetFile.writeAsBytes(bytes, flush: true);
            await assetFile.setLastModified(mtime);
            final changed = await rowWaveform();
            expect(changed?['sha256'], isNot(measured?['sha256']));
            await assetFile.writeAsBytes(original, flush: true);
            await assetFile.setLastModified(mtime);
            final beforeCurve = await rowWaveform();
            expect(beforeCurve?['sha256'], isNotNull);
            final revision = editor.stateDigest;
            await editor.midiFixture('row_curve');
            expect(editor.stateDigest, revision);
            final afterCurve = await rowWaveform();
            expect(afterCurve?['sha256'], isNotNull);
            expect(afterCurve?['sha256'], isNot(beforeCurve?['sha256']));
            if (midiCapture.isNotEmpty) {
              await File('$midiCapture/row-evidence.json').writeAsString(jsonEncode({
                'initial': measured, 'after_asset_replacement': changed,
                'before_curve': beforeCurve, 'after_curve': afterCurve,
                'curve_project_revision_preserved': editor.stateDigest == revision,
                'active_master_processors': processors,
              }));
            }
            print('V2.1 row evidence refreshed after same-path replacement and resolved-curve edit');
            for (final action in ['normalize', 'crossfade', 'asset', 'expire', 'decline', 'race']) {
              final editing = editor.submit('Prepare a MIDI variation for the $action regression.');
              await _waitFor(() => editor.snapshot()['waiting_for_ai_choice'] == true);
              final withheld = action == 'decline';
              if (action == 'asset') {
                final asset = File(sourceClips.singleWhere(
                  (clip) => clip['clip_id'] == 'unrelated_reference',
                )['file'] as String);
                final mtime = await asset.lastModified();
                final bytes = await asset.readAsBytes();
                bytes[64] ^= 0x11;
                await asset.writeAsBytes(bytes, flush: true);
                await asset.setLastModified(mtime);
              } else if (!withheld && action != 'race') {
                await editor.midiFixture(action);
              }
              final afterUserEdit = editor.snapshot();
              if (action == 'normalize') {
                expect((afterUserEdit['clips'] as List).cast<Map>()
                    .singleWhere((clip) => clip['clip_id'] == 'unrelated_reference')['normalization_gain'], 1.0);
              }
              if (action == 'crossfade') expect(afterUserEdit['crossfade_mode'], 'linear');
              if (action == 'race') {
                pauseApproval = true;
                final sent = editor.submit('Apply');
                await approvalValidated.future.timeout(const Duration(seconds: 15));
                await editor.midiFixture('expire');
                releaseApproval.complete();
                await sent;
              } else {
                await editor.submit(withheld ? 'Keep original' : 'Apply');
              }
              await editing.timeout(const Duration(seconds: 45));
              expect(editor.snapshot()['clips'], afterUserEdit['clips']);
              expect(editor.snapshot()['undo_depth'], afterUserEdit['undo_depth']);
              expect(editor.snapshot()['crossfade_mode'], afterUserEdit['crossfade_mode']);
            }
            for (final action in ['fault', 'silent_target', 'late']) {
              failCandidateMeasurement = action == 'fault';
              if (!failCandidateMeasurement) await editor.midiFixture(action);
              final before = editor.snapshot();
              await editor.submit('Prepare a MIDI variation for the $action regression.');
              expect(editor.snapshot()['waiting_for_ai_choice'], false);
              expect(editor.snapshot()['clips'], before['clips']);
              expect(editor.snapshot()['undo_depth'], before['undo_depth']);
            }
          }
        });
        return;
      }
      if (scenario == 'hosted_acceptance') {
        expect(hostedRequest, isNotEmpty);
        final refinementCase = const {'preserve', 'bass_kick', 'chord_voicing'}.contains(hostedCase);
        Future<void> recordHosted(String name, Map<String, dynamic> snapshot) async {
          if (hostedArtifacts.isEmpty) return;
          final clips = (snapshot['clips'] as List).cast<Map>();
          final assets = <String, String>{};
          for (final clip in clips.where((item) => item['kind'] == 'audio')) {
            final file = File(clip['file'] as String);
            if (await file.exists()) {
              assets[clip['clip_id'] as String] = (await sha256.bind(file.openRead()).single).toString();
            }
          }
          await File('$hostedArtifacts/$name.json').writeAsString(jsonEncode({
            'tempo_bpm': snapshot['tempo_bpm'],
            'rows': snapshot['rows'],
            'clips': [for (final clip in clips) Map.of(clip)..remove('file')],
            'asset_sha256_by_clip': assets,
          }));
        }

        await tester.runAsync(() async {
          await recordHosted('start', start);
          var finished = false;
          final submission = editor.submit(hostedRequest).whenComplete(() => finished = true);
          final approve = () async {
            var buildApproved = false;
            while (!finished) {
              final waiting = editor.snapshot()['waiting_for_ai_choice'] == true;
              if (waiting && !refinementCase && hostedCase != 'accompany' && !buildApproved) {
                await editor.submit('Build it');
                buildApproved = true;
                if (hostedArm != 'v4_whole_song') return;
              } else if (waiting && hostedArm == 'v4_whole_song' &&
                  _chatMessages(projectFile).any((message) => (message['text'] as String?)
                      ?.startsWith('I rendered the whole song twice.') == true ||
                      (message['text'] as String?)?.startsWith('Apply the compared MIDI variation?') == true)) {
                await editor.submit('Apply');
                return;
              }
              if (waiting && refinementCase &&
                  _chatMessages(projectFile).any((message) => (message['text'] as String?)
                      ?.startsWith('Apply the compared MIDI variation?') == true)) {
                await editor.submit('Apply');
                return;
              }
              await Future<void>.delayed(const Duration(milliseconds: 200));
            }
          }();
          await Future.wait([submission, approve]).timeout(const Duration(minutes: 7));
        });
        await tester.runAsync(() => recordHosted('after', editor.snapshot()));
        if (hostedArm.isNotEmpty) {
          await tester.runAsync(() => editor.captureComposerEvidence(
            Directory('$hostedArtifacts/listening-evidence'),
            cancelled: () => false,
          ));
        }
        if (hostedCase == 'accompany') {
          final after = editor.snapshot();
          final before = (start['clips'] as List).cast<Map>();
          final newClips = (after['clips'] as List).cast<Map>();
          final ids = before.map((clip) => clip['clip_id']).toSet();
          expect(newClips.where((clip) => ids.contains(clip['clip_id'])), before);
          final generated = newClips.where((clip) => !ids.contains(clip['clip_id'])).single;
          expect(generated['kind'], 'midi');
          expect(generated['midi_notes'], isNotEmpty);
          expect(after['tempo_bpm'], start['tempo_bpm']);
          final existingRows = (start['rows'] as List).cast<Map>();
          final rowIds = existingRows.map((row) => row['row_id']).toSet();
          expect((after['rows'] as List).cast<Map>().where((row) => rowIds.contains(row['row_id'])), existingRows);
          expect(rowIds, isNot(contains(generated['row_id'])));
          await tester.runAsync(editor.undo);
          expect(editor.snapshot()['clips'], before);
          await tester.runAsync(() => recordHosted('undo', editor.snapshot()));
        }
        if (refinementCase) {
          final before = (start['clips'] as List).cast<Map>();
          final after = (editor.snapshot()['clips'] as List).cast<Map>();
          final melody = before.singleWhere((clip) => clip['clip_id'] == 'midi_target');
          final current = after.singleWhere((clip) => clip['clip_id'] == melody['clip_id']);
          final original = (melody['midi_notes'] as List).cast<Map>();
          final revised = (current['midi_notes'] as List).cast<Map>();
          List<Object?> attacks(List<Map> notes) =>
              [for (final note in notes) (note['pitch'], note['start_beat'])];
          if (hostedCase == 'preserve') expect(attacks(revised), attacks(original));
          expect(after.where((clip) => clip['clip_id'] != 'midi_target'),
              before.where((clip) => clip['clip_id'] != 'midi_target'));
          expect(revised, isNot(original));
          expect(editor.snapshot()['undo_depth'], undoDepth + 1);
          await tester.runAsync(editor.undo);
          expect(editor.snapshot()['clips'], before);
          expect(editor.snapshot()['undo_depth'], undoDepth);
          await tester.runAsync(() => recordHosted('undo', editor.snapshot()));
        }
        return;
      }
      if (scenario == 'phrase_refinement') {
        await tester.runAsync(
          () => editor.submit('Configure the melody EQ.').timeout(const Duration(seconds: 40)),
        );
        final effects = await tester.runAsync(() => editor.effectChain(0));
        expect(effects, hasLength(1));
        beforePhrase = editor.snapshot();
        await tester.runAsync(() async {
          await _waitFor(() => _chatMessages(projectFile).any(
            (message) => message['text'] == 'Configured the melody EQ.',
          ));
          savedBeforePhrase = _savedAudioState(projectFile);
          final amendment = editor.submit(
            'Vary the repeated melody while preserving its pitches and the other track.',
          );
          await _waitFor(() => editor.snapshot()['waiting_for_ai_choice'] == true);
          expect(editor.snapshot()['clips'], beforePhrase!['clips']);
          expect(editor.snapshot()['undo_depth'], beforePhrase['undo_depth']);
          expect(_savedAudioState(projectFile), savedBeforePhrase);
          await editor.submit('Apply');
          await amendment.timeout(const Duration(minutes: 2));
          await _waitFor(() => _chatMessages(projectFile).any(
            (message) => message['text'] == 'Verified the varied phrase ending.',
          ));
        });
        final refined = editor.snapshot();
        expect(phraseBatchCount, 1);
        expect(refined['undo_depth'], beforePhrase['undo_depth'] + 1);
        final beforeClips = (beforePhrase['clips'] as List).cast<Map>();
        final afterClips = (refined['clips'] as List).cast<Map>();
        expect(afterClips, hasLength(2));
        final before = beforeClips.singleWhere((clip) => clip['kind'] == 'midi');
        final after = afterClips.singleWhere((clip) => clip['kind'] == 'midi');
        final originalNotes = (before['midi_notes'] as List).cast<Map>();
        final revisedNotes = (after['midi_notes'] as List).cast<Map>();
        expect(originalNotes, hasLength(8));
        expect(revisedNotes, hasLength(originalNotes.length));
        expect(revisedNotes.take(4), originalNotes.take(4));
        final changedAccents = <int>[];
        for (var index = 0; index < originalNotes.length; index++) {
          if (revisedNotes[index]['velocity'] != originalNotes[index]['velocity']) {
            changedAccents.add(index);
          }
          expect({...revisedNotes[index], 'velocity': originalNotes[index]['velocity']}, originalNotes[index]);
        }
        expect(changedAccents, hasLength(2));
        expect({...after, 'midi_notes': originalNotes}, before);
        expect(afterClips.singleWhere((clip) => clip['kind'] == 'audio'),
            beforeClips.singleWhere((clip) => clip['kind'] == 'audio'));
        expect(refined['rows'], beforePhrase['rows']);
        expect(refined['transport'], beforePhrase['transport']);
        expect(await tester.runAsync(() => editor.effectChain(0)), effects);
        await tester.runAsync(editor.undo);
        expect(editor.snapshot()['clips'], beforeClips);
        expect(editor.snapshot()['undo_depth'], beforePhrase['undo_depth']);
        expect(await tester.runAsync(() => editor.effectChain(0)), effects);
        return;
      }
      if (scenario == 'mix_scopes') {
        await tester.runAsync(() async {
          for (final request in [
            'Build the mixed fixture group.',
            'Adjust the MIDI instrument balance.',
            'Adjust the mixed group balance.',
            'Process the mixed master.',
            'Mute the MIDI fixture instrument.',
          ]) {
            await editor.submit(request).timeout(const Duration(seconds: 40));
          }
        });
        final modified = editor.snapshot();
        expect(modified['undo_depth'], undoDepth + 6);
        expect(modified['clips'], hasLength(3));
        await tester.runAsync(() async {
          for (final request in [
            'Try mixing the muted MIDI instrument.',
            'Try mixing the silent reference.',
          ]) {
            await editor.submit(request).timeout(const Duration(seconds: 40));
          }
          expect(editor.snapshot()['undo_depth'], undoDepth + 6);
          expect(editor.snapshot()['rows'], modified['rows']);
          while ((editor.snapshot()['undo_depth'] as int) > undoDepth) {
            await editor.undo();
          }
        });
        expect(editor.snapshot()['clips'], start['clips']);
        expect(editor.snapshot()['rows'], start['rows']);
        return;
      }
      if (scenario == 'two_minutes' || scenario == 'vlog_pitch_range' || wholeSongProduction || shortProduction != null) {
        String? reviewedMasterRevision;
        int? reviewedUndoDepth;
        Map<String, dynamic>? beforeRepair;
        await tester.runAsync(() async {
          var productionEnded = false;
          final production = editor.submit(
            shortProduction ?? (scenario == 'vlog_pitch_range'
                ? 'make a nice 2m bg music for my youtube vlog video'
                : 'make a 2minit long bg music for my youtube video'),
          ).whenComplete(() => productionEnded = true);
          await _waitFor(() => editor.snapshot()['waiting_for_ai_choice'] == true);
          await editor.submit('Build it');
          if (wholeSongProductionTrim || harmonicProduction) {
            bool reviewingMaster() => editor.snapshot()['waiting_for_ai_choice'] == true &&
                _chatMessages(projectFile).any((message) => (message['text'] as String?)
                    ?.startsWith(harmonicProduction ? 'Apply the compared MIDI variation?' : 'I rendered the whole song twice.') == true);
            await _waitFor(() => productionEnded || reviewingMaster(), timeout: const Duration(minutes: 3));
            expect(reviewingMaster(), isTrue,
                reason: _chatMessages(projectFile).map((message) => message['text']).join(' | '));
            reviewedMasterRevision = editor.stateDigest;
            reviewedUndoDepth = editor.snapshot()['undo_depth'] as int;
            beforeRepair = editor.snapshot();
            await editor.submit('Apply');
          }
          await production.timeout(const Duration(minutes: 3));
        });
        final finished = editor.snapshot();
        final clips = (finished['clips'] as List).cast<Map>();
        if (shortProduction == null) {
          expect(clips, hasLength(24));
        } else if (harmonicProduction) {
          expect(clips, hasLength(8));
        } else {
          expect(clips.length, greaterThanOrEqualTo(10));
        }
        expect(clips.every((clip) => clip['kind'] == 'midi' && (clip['midi_notes'] as List).isNotEmpty), isTrue);
        if (scenario == 'vlog_pitch_range') {
          final arp = clips.singleWhere(
            (clip) =>
                clip['instrument_id'] == 'sfz.vsco_2_ce_1_1_0_tubularbells',
          );
          final pitches = (arp['midi_notes'] as List).cast<Map>().map(
            (note) => note['pitch'] as int,
          );
          expect(pitches.length, 60);
          expect(pitches.every((pitch) => pitch >= 60 && pitch <= 79), isTrue);
        }
        final end = clips.map((clip) => (clip['start_ms'] as num) + (clip['length_ms'] as num)).reduce((a, b) => a > b ? a : b);
        expect(end, closeTo(shortProduction == null ? 120000 : 30000, 3));
        expect(clips.map((clip) => (clip['row_id'], clip['start_ms'])).toSet(), hasLength(clips.length));
        expect(finished['undo_depth'], greaterThan(undoDepth));
        await tester.runAsync(() async {
          if (wholeSongProductionTrim || harmonicProduction) {
            expect(finished['undo_depth'], reviewedUndoDepth! + 1);
            if (harmonicProduction) {
              final before = (beforeRepair!['clips'] as List).cast<Map>();
              final pairs = [
                for (final previous in before)
                  (previous, clips.singleWhere((clip) => clip['clip_id'] == previous['clip_id'])),
              ];
              final changed = pairs.where((pair) =>
                  jsonEncode(pair.$1['midi_notes']) != jsonEncode(pair.$2['midi_notes'])).single;
              final oldNotes = (changed.$1['midi_notes'] as List).cast<Map>();
              final newNotes = (changed.$2['midi_notes'] as List).cast<Map>();
              expect(oldNotes.length, newNotes.length);
              expect([
                for (var index = 0; index < oldNotes.length; index++)
                  if (oldNotes[index]['pitch'] != newNotes[index]['pitch']) index,
              ], hasLength(1));
              for (var index = 0; index < oldNotes.length; index++) {
                expect(Map.of(oldNotes[index])..remove('pitch'), Map.of(newNotes[index])..remove('pitch'));
              }
            }
            expect(editor.stateDigest, isNot(reviewedMasterRevision));
            await editor.undo();
            expect(editor.stateDigest, reviewedMasterRevision);
          }
          while ((editor.snapshot()['undo_depth'] as int) > undoDepth) {
            await editor.undo();
          }
        });
        expect(editor.snapshot()['clips'], isEmpty);
        return;
      }
      if (wholeSong) {
        await tester.runAsync(() async {
          if (wholeSongFixture.isEmpty) {
            await editor.submit('Calibrate the reference tone.').timeout(const Duration(seconds: 60));
          }
          final original = editor.stateDigest;
          final before = editor.snapshot();
          final depth = before['undo_depth'] as int;
          if (wholeSongFault) {
            await editor.submit('Check the master with the candidate deadline shortened.')
                .timeout(const Duration(seconds: 120));
            expect(editor.stateDigest, original);
            expect(editor.snapshot()['undo_depth'], depth);
            expect(editor.snapshot()['waiting_for_ai_choice'], false);
            final artifacts = Directory('${root.path}/ai-agent-waveforms-v1');
            expect(await artifacts.list().toList(), isEmpty);
            return;
          }
          final approval = editor.submit('Refine the whole-song true peak.');
          await _waitFor(() => editor.snapshot()['waiting_for_ai_choice'] == true,
              timeout: const Duration(seconds: 120));
          expect(editor.stateDigest, original);
          expect(editor.snapshot()['undo_depth'], depth);
          await editor.submit('Apply');
          await approval.timeout(const Duration(seconds: 100));
          final committed = editor.snapshot();
          expect(committed['undo_depth'], depth + 1);
          expect(committed['clips'], before['clips']);
          expect(committed['rows'], before['rows']);
          expect(committed['groups'], before['groups']);
          expect(editor.stateDigest, isNot(original));
          await editor.undo();
          expect(editor.stateDigest, original);
          expect(editor.snapshot()['undo_depth'], depth);
          final artifacts = Directory('${root.path}/ai-agent-waveforms-v1');
          expect(await artifacts.list().toList(), isEmpty);

          final stale = editor.submit('Refine the same whole-song true peak after Undo.');
          await _waitFor(() => editor.snapshot()['waiting_for_ai_choice'] == true,
              timeout: const Duration(seconds: 120));
          final clip = (editor.snapshot()['clips'] as List).first as Map;
          await editor.deleteClip(clip['clip_id'] as String);
          final userRevision = editor.stateDigest;
          final userDepth = editor.snapshot()['undo_depth'];
          expect(userRevision, isNot(original));
          await editor.submit('Apply');
          await stale.timeout(const Duration(seconds: 75));
          expect(editor.stateDigest, userRevision);
          expect(editor.snapshot()['undo_depth'], userDepth);
          expect(await artifacts.list().toList(), isEmpty);
        });
        return;
      }
      if (scenario == 'peak') {
        await tester.runAsync(
          () => editor.submit('Configure the reference tone EQ.').timeout(const Duration(seconds: 90)),
        );
        await tester.runAsync(
          () => editor.submit('Calibrate the reference tone.').timeout(const Duration(seconds: 90)),
        );
        final calibrated = editor.snapshot();
        calibratedDigest = editor.stateDigest;
        expect(calibrated['undo_depth'], undoDepth + 2);
        final effectsBefore = await tester.runAsync(() => editor.effectChain(0));
        expect(effectsBefore, hasLength(1));
        await tester.runAsync(() async {
          await _waitFor(() => _chatMessages(projectFile).any(
            (message) => message['text'] == 'Calibrated the reference tone.',
          ));
          savedCalibration = _savedAudioState(projectFile);
        });
        await tester.runAsync(() async {
          await editor.submit('Try to reduce excessive true peak using the silent row.').timeout(const Duration(seconds: 90));
          await _waitFor(() => _chatMessages(projectFile).any(
            (message) => message['text'] == 'Kept the original mix because the silent fader made no audible change.',
          ));
          final artifacts = Directory('${root.path}/ai-agent-waveforms-v1');
          expect(await artifacts.list().toList(), isEmpty);
        });
        expect(editor.stateDigest, calibratedDigest);
        expect(editor.snapshot()['undo_depth'], undoDepth + 2);
        await tester.runAsync(
          () => editor.submit('Reduce excessive true peak in the reference tone.').timeout(const Duration(seconds: 90)),
        );
        final trimmed = editor.snapshot();
        expect(trimmed['undo_depth'], undoDepth + 3);
        expect(trimmed['clips'], calibrated['clips']);
        expect(trimmed['transport'], calibrated['transport']);
        expect(await tester.runAsync(() => editor.effectChain(0)), effectsBefore);
        final acceptedDigest = editor.stateDigest;
        await tester.runAsync(() async {
          await editor.submit('Check the reference tone headroom again.').timeout(const Duration(seconds: 90));
          await _waitFor(() => _chatMessages(projectFile).any(
            (message) => message['text'] == 'The measured headroom already meets the ceiling.',
          ));
          final artifacts = Directory('${root.path}/ai-agent-waveforms-v1');
          expect(await artifacts.list().toList(), isEmpty);
        });
        expect(editor.stateDigest, acceptedDigest);
        expect(editor.snapshot()['undo_depth'], undoDepth + 3);
        await tester.runAsync(editor.undo);
        expect(editor.snapshot()['undo_depth'], undoDepth + 2);
        expect(editor.snapshot()['rows'], calibrated['rows']);
        expect(await tester.runAsync(() => editor.effectChain(0)), effectsBefore);
        return;
      }
      if (scenario == 'waveform') {
        await tester.runAsync(
          () => editor.submit('Measure the native piano mix.').timeout(
            const Duration(seconds: 90),
          ),
        );
        expect(editor.snapshot()['clips'], hasLength(1));
        expect(editor.snapshot()['undo_depth'], undoDepth + 1);
        await tester.runAsync(editor.undo);
        expect(editor.snapshot()['clips'], isEmpty);
        expect(editor.snapshot()['undo_depth'], undoDepth);
        return;
      }
      if (scenario == 'segmented') {
        await tester.runAsync(
          () => editor
              .submit('Compose sixteen bars of dense piano.')
              .timeout(const Duration(seconds: 90)),
        );
        final clips = (editor.snapshot()['clips'] as List).cast<Map>()
          ..sort(
            (left, right) =>
                (left['start_ms'] as num).compareTo(right['start_ms'] as num),
          );
        expect(clips, hasLength(2));
        expect(clips.map((clip) => clip['row_id']).toSet(), hasLength(1));
        expect(clips[0]['start_ms'], closeTo(0, 1));
        expect(clips[1]['start_ms'], closeTo(clips[0]['length_ms'] as num, 1));
        final beatMs = 60000 / (start['tempo_bpm'] as num);
        expect(
          (clips[1]['start_ms'] as num) + (clips[1]['length_ms'] as num),
          closeTo(64 * beatMs, 2),
        );
        expect(
          clips.fold<int>(
            0,
            (count, clip) => count + (clip['midi_notes'] as List).length,
          ),
          320,
        );
        expect(editor.snapshot()['undo_depth'], undoDepth + 1);
        await tester.runAsync(editor.undo);
        expect(editor.snapshot()['clips'], isEmpty);
        expect(editor.snapshot()['undo_depth'], undoDepth);
        return;
      }
      if (scenario == 'midi_llm') {
        await tester.runAsync(
          () => editor
              .submit(
                'Compose a short original piano motif using local MIDI-LLM.',
              )
              .timeout(const Duration(seconds: 90)),
        );
        final expected = generatedNotes!;
        expect(expected, isNotEmpty);
        final clip = (editor.snapshot()['clips'] as List).cast<Map>().single;
        final actual = (clip['midi_notes'] as List).cast<Map>();
        expect(actual, hasLength(expected.length));
        for (var index = 0; index < expected.length; index++) {
          expect(actual[index]['pitch'], expected[index]['pitch']);
          for (final key in ['start_beat', 'length_beats', 'velocity']) {
            expect(
              actual[index][key],
              closeTo(expected[index][key] as num, .002),
            );
          }
        }
        expect(editor.snapshot()['undo_depth'], undoDepth + 1);
        await tester.runAsync(editor.undo);
        expect(editor.snapshot()['clips'], isEmpty);
        expect(editor.snapshot()['undo_depth'], undoDepth);
        return;
      }
      await tester.runAsync(
        () => editor
            .submit('What does tempo mean?')
            .timeout(const Duration(seconds: 30)),
      );
      expect(editor.snapshot()['tempo_bpm'], start['tempo_bpm']);
      expect(editor.snapshot()['undo_depth'], undoDepth);

      await tester.runAsync(() async {
        final action = editor.submit(
          'Set the tempo to 115 BPM and create a four-beat MIDI clip.',
        );
        if (Platform.isIOS || Platform.isAndroid) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          await Future<void>.delayed(const Duration(milliseconds: 300));
          binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }
        await action.timeout(const Duration(seconds: 45));
      });
      expect(editor.snapshot()['tempo_bpm'], 115.0);
      if (scenario == 'uncertain') {
        expect(editor.snapshot()['undo_depth'], undoDepth + 1);
        expect(editor.snapshot()['clips'], isEmpty);
        await tester.runAsync(
          () => _waitFor(
            () => _chatMessages(projectFile).any(
              (message) => message['text'].toString().contains(
                'assistant was interrupted',
              ),
            ),
          ),
        );
        return;
      }
      expect(editor.snapshot()['undo_depth'], undoDepth + 2);
      final midi = (editor.snapshot()['clips'] as List).cast<Map>().single;
      expect(midi['kind'], 'midi');
      final notes = (midi['midi_notes'] as List).cast<Map>();
      expect(notes.map((note) => note['pitch']), [60, 64]);
      expect(notes.map((note) => note['velocity']), [0.75, 0.7]);
      await tester.runAsync(() async {
        final saveDeadline = DateTime.now().add(const Duration(seconds: 10));
        while (DateTime.now().isBefore(saveDeadline)) {
          final project = jsonDecode(await projectFile.readAsString()) as Map;
          final chat = project['assistantChat'] as Map?;
          final messages = (chat?['messages'] as List?)?.whereType<Map>() ?? [];
          if (messages
                      .where(
                        (message) =>
                            message['text'] == 'Verified tempo and MIDI.',
                      )
                      .length ==
                  1 &&
              messages.any(
                (message) =>
                    message['text'] == 'Tempo is the speed of the beat.',
              )) {
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        fail('The completed assistant replies did not reach the project file.');
      });
      if (restartStage == 'terminate') {
        await tester.runAsync(
          () => editor.submit('Confirm the restart marker.'),
        );
        fail('The native process should have terminated before chat autosave.');
      }
      await editor.undo();
      expect(editor.snapshot()['clips'], isEmpty);
      expect(editor.snapshot()['tempo_bpm'], 115.0);
      await editor.undo();
      expect(editor.snapshot()['tempo_bpm'], start['tempo_bpm']);

      await tester.runAsync(() async {
        final production = editor.submit('Build the acceptance loop.');
        await _waitFor(
          () => editor.snapshot()['waiting_for_ai_choice'] == true,
        );
        expect(editor.snapshot()['tempo_bpm'], start['tempo_bpm']);
        await editor.submit('Build it');
        await _waitFor(() => editor.snapshot()['tempo_bpm'] == 86.0);
        await editor.sendChatInput('Use 94 BPM for this build instead.');
        await production.timeout(const Duration(seconds: 45));
        expect(editor.snapshot()['tempo_bpm'], 94.0);
        expect(editor.snapshot()['clips'], isEmpty);
      });

      await tester.runAsync(() async {
        final undo = editor.snapshot()['undo_depth'];
        final edit = editor.submit('Set the tempo to 99 BPM.');
        await verificationPaused.future.timeout(const Duration(seconds: 15));
        expect(editor.snapshot()['tempo_bpm'], 99.0);
        editor.stopChat();
        cancelBeforeVerification.complete();
        await edit.timeout(const Duration(seconds: 15));
        await _waitFor(() {
          final snapshot = editor.snapshot();
          return snapshot['tempo_bpm'] == 94.0 &&
              snapshot['applying_ai_batch'] == false;
        });
        expect(editor.snapshot()['undo_depth'], undo);
        expect(editor.snapshot()['clips'], isEmpty);
      });
      await tester.runAsync(() async {
        final undo = editor.snapshot()['undo_depth'];
        await editor
            .submit('Set the tempo to 103 BPM.')
            .timeout(const Duration(seconds: 15));
        await editor.submit('This write must be blocked.');
        expect(editor.snapshot()['tempo_bpm'], 94.0);
        expect(editor.snapshot()['undo_depth'], undo);
      });
    } finally {
      if (!releaseApproval.isCompleted) releaseApproval.complete();
      if (!cancelBeforeVerification.isCompleted) {
        cancelBeforeVerification.complete();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      ProjectManager.setRootDirectoryForTesting(null);
      if (restartStage.isEmpty) await root.delete(recursive: true);
    }
    }, skip: !enabled);
  }
}

Map<String, Object?> _savedAudioState(File projectFile) {
  final project = jsonDecode(projectFile.readAsStringSync()) as Map;
  return {
    for (final key in ['rows', 'rowStates', 'rowEffects', 'tracks', 'trackGroups', 'master'])
      key: project[key],
  };
}

List<Map> _chatMessages(File file) {
  final project = jsonDecode(file.readAsStringSync()) as Map;
  final chat = project['assistantChat'] as Map?;
  return (chat?['messages'] as List? ?? []).whereType<Map>().toList();
}

Future<Directory> _copyWholeSongFixture(Directory source, Directory output) async {
  await output.create(recursive: true);
  await for (final entry in source.list(recursive: true, followLinks: false)) {
    final target = '${output.path}/${entry.path.substring(source.path.length + 1)}';
    if (entry is Directory) {
      await Directory(target).create(recursive: true);
    } else if (entry is File) {
      await File(target).parent.create(recursive: true);
      await entry.copy(target);
    }
  }
  final project = File('${output.path}/project.json');
  final state = (jsonDecode(await project.readAsString()) as Map).cast<String, dynamic>();
  state['projectId'] = 'whole-song-fixture-${DateTime.now().microsecondsSinceEpoch}';
  await project.writeAsString(jsonEncode(state));
  return output;
}

Future<void> _waitFor(bool Function() check, {Duration timeout = const Duration(seconds: 30)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!check()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Expected editor state did not arrive.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}
