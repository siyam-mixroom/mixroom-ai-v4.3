import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/ai_agent/ai_agent_render_metrics.dart';
import 'package:mixroom/config/llm_config.dart';
import 'package:mixroom/core/privacy/privacy_preferences.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

/// Opt-in native gateway, real planner, approval, render and save/reopen check.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final capture = Platform.environment['AI_AGENT_PRODUCE_LIVE_CAPTURE'];
  final endpoint = Uri.tryParse(LlmConfig.aiAgentBaseUrl);
  if (!Platform.isMacOS ||
      capture == null ||
      endpoint?.scheme != 'ws' ||
      endpoint?.host != '127.0.0.1') {
    stderr.writeln('Use an authorized loopback gateway and a capture folder.');
    exit(2);
  }
  final output = Directory(capture);
  final wave = File('${output.path}/vlog.wav');
  _require(await output.exists(), 'Create a fresh capture folder.');
  _require(!await wave.exists(), 'Use a fresh capture folder.');
  final root = await Directory.systemTemp.createTemp('mixroom-produce-live-');
  ProjectManager.setRootDirectoryForTesting(root);
  SharedPreferences.setMockInitialValues({
    PrivacyPreferences.analyticsAndCrashDiagnosticsKey: false,
    PrivacyPreferences.productEmailsKey: false,
  });
  await DawOnboardingPrefs.markSeen('integration-user');
  await DawOnboardingPrefs.markSeen(null);
  final fixture = await createDevelopmentEvalFixture('empty_one_row');
  final editor = AudioEditorEvaluationController();
  final reopened = AudioEditorEvaluationController();

  Future<void> load(AudioEditorEvaluationController instance) async {
    runApp(
      buildIntegrationTestApp(
        home: AudioEditorScreen(
          key: ObjectKey(instance),
          mode: 'edit',
          projectDir: fixture.directory,
          isProEntitled: true,
          evaluationController: instance,
        ),
      ),
    );
    await _until(
      () => instance.isAttached && instance.snapshot()['project_ready'] == true,
      const Duration(seconds: 35),
      'The native Produce editor failed to start.',
    );
  }

  Future<void> unload(AudioEditorEvaluationController instance) async {
    if (!instance.isAttached) return;
    runApp(const SizedBox.shrink());
    await WidgetsBinding.instance.endOfFrame.timeout(
      const Duration(seconds: 10),
    );
    await instance.waitForEditorShutdown().timeout(const Duration(seconds: 30));
  }

  var status = 0;
  try {
    await load(editor);
    _require(
      (editor.snapshot()['clips'] as List).isEmpty,
      'Expected an empty project.',
    );
    final before = editor.stateDigest;
    stdout.writeln('Submitting the 120-second vlog request to the V4 gateway.');
    final submission = editor.submit(
      'Use Produce to make 120 seconds of relaxed lo-fi background music '
      'for my spoken YouTube vlog, in C major and 4/4 at 96 BPM. '
      'Use warm piano chords, a quiet pocket drum kit, and a soft bass. '
      'Give it a short intro, a returning groove and a soft ending. '
      'Show the actual production plan for approval.',
    );
    await _until(
      () => editor.snapshot()['waiting_for_ai_choice'] == true,
      const Duration(seconds: 105),
      'No approval arrived.',
    );
    _require(
      (editor.snapshot()['clips'] as List).isEmpty &&
          editor.stateDigest == before,
      'Project changed before approval.',
    );
    stdout.writeln('Approved the production plan without prior project edits.');
    await editor.submit('Build it');
    var finished = false;
    final result = submission.whenComplete(() => finished = true);
    if (const bool.fromEnvironment('AI_AGENT_WHOLE_SONG_PEAK')) {
      await _until(() {
        final state = editor.snapshot();
        return finished || (state['waiting_for_ai_choice'] == true &&
            state['has_verified_master_trial'] == true);
      }, const Duration(minutes: 7), 'No master decision arrived.');
      if (!finished) {
        stdout.writeln('Approved the verified isolated master trial.');
        await editor.submit('Apply');
      }
    }
    await result.timeout(const Duration(minutes: 7));
    final clips = (editor.snapshot()['clips'] as List).cast<Map>();
    _require(
      clips.length >= 4 &&
          clips.map((clip) => clip['instrument_id']).toSet().length >= 2 &&
          clips.every((clip) => (clip['midi_notes'] as List).isNotEmpty),
      'Expected an editable multi-track arrangement.',
    );
    if (const bool.fromEnvironment('MIXROOM_TEST_GM_REALTIME')) {
      final installed = editor.snapshot()['realtime_midi_clips'] as Map;
      final gm = clips.where((clip) =>
          clip['instrument_id'].toString().startsWith('mixroom.gm.'));
      _require(
        gm.isNotEmpty && gm.every((clip) => installed.containsKey(clip['clip_id'])),
        'The approved GM instruments must use the native GM renderer.',
      );
    }
    final end = clips
        .map((clip) => (clip['start_ms'] as num) + (clip['length_ms'] as num))
        .reduce((a, b) => a > b ? a : b);
    _require(
      (end - 120000).abs() <= 2500,
      'Song did not meet the approved duration.',
    );
    await editor.midiFixture('save');
    final rendered = await JuceAudioEngine.exportMix(
      wave.path,
      sampleRate: 48000,
      wavDithering: false,
      clipSnapshotJson: editor.audioExportClipSnapshot(),
    );
    _require(rendered == wave.path, 'JUCE WAV export failed.');
    final measured = await aiAgentMeasurePcmWave(
      wave,
      durationSeconds: end / 1000,
    );
    _require(
      (measured['sample_peak_dbfs'] as num) > -70,
      'The exported song is silent.',
    );
    stdout.writeln('Saved and rendered ${clips.length} editable clips.');
    await unload(editor);
    await load(reopened);
    final saved = (reopened.snapshot()['clips'] as List).cast<Map>();
    String signature(List<Map> items) => jsonEncode(
      items
          .map(
            (clip) => [
              clip['instrument_id'],
              clip['start_ms'],
              clip['midi_notes'],
            ],
          )
          .toList(),
    );
    _require(
      signature(saved) == signature(clips),
      'MIDI changed after saving and reopening.',
    );
    await File('${output.path}/native-vlog.json').writeAsString(
      jsonEncode({
        'duration_seconds': end / 1000,
        'revision': reopened.stateDigest,
        'clips': saved.length,
        'presets': saved.map((clip) => clip['instrument_id']).toSet().toList(),
        'measurements': measured,
      }),
    );
  } catch (error, stack) {
    stderr.writeln('$error\n$stack');
    status = 1;
  } finally {
    editor.stopChat();
    await unload(editor);
    await unload(reopened);
    ProjectManager.setRootDirectoryForTesting(null);
    await root.delete(recursive: true);
  }
  exit(status);
}

Future<void> _until(
  bool Function() condition,
  Duration timeout,
  String message,
) async {
  final stopwatch = Stopwatch()..start();
  while (!condition()) {
    if (stopwatch.elapsed > timeout) throw StateError(message);
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }
}

void _require(bool condition, String message) {
  if (!condition) throw StateError(message);
}
