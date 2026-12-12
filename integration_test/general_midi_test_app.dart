import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mixroom/config/llm_config.dart';
import 'package:mixroom/core/privacy/privacy_preferences.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:mixroom/helpers/desktop_file_ingress_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_v3_eval_fixture.dart';
import 'general_midi_foreground_soak.dart';
import 'test_harness.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final rootPath =
      Platform.environment['MIXROOM_MANUAL_MIDI_LIBRARY'] ??
      const String.fromEnvironment('MIXROOM_MANUAL_MIDI_LIBRARY');
  if (rootPath.isEmpty || !Platform.isMacOS) {
    throw StateError('The MIDI playback test needs a dedicated Mac library.');
  }
  final root = Directory(rootPath);
  if (!await File('${root.path}/.mixroom-midi-test').exists()) {
    throw StateError('Use an isolated library created for the MIDI test app.');
  }
  ProjectManager.setRootDirectoryForTesting(root);
  SharedPreferences.setMockInitialValues({
    PrivacyPreferences.analyticsAndCrashDiagnosticsKey: false,
    PrivacyPreferences.productEmailsKey: false,
  });
  await DawOnboardingPrefs.markSeen('integration-user');
  await DawOnboardingPrefs.markSeen(null);
  unawaited(DesktopFileIngressService.init());

  final existing = await ProjectManager.listProjects();
  final Directory project;
  if (existing.isEmpty) {
    project = (await createDevelopmentEvalFixture('empty_one_row')).directory;
    final saved = await ProjectManager.readProjectJson(project);
    saved['name'] = LlmConfig.aiAgentEnabled
        ? 'Mixroom V4 MIDI Test'
        : 'MIDI Playback Test';
    saved['ui'] = {
      ...(saved['ui'] as Map? ?? const {}),
      'aiCompanion': {'enabled': LlmConfig.aiAgentEnabled},
    };
    await ProjectManager.writeProjectJson(project, saved);
  } else {
    project = existing.first.dir;
  }

  runApp(
    buildIntegrationTestApp(
      theme: ThemeData.dark(),
      home: _MidiTestHome(project: project),
    ),
  );
}

class _MidiTestHome extends StatefulWidget {
  const _MidiTestHome({required this.project});

  final Directory project;

  @override
  State<_MidiTestHome> createState() => _MidiTestHomeState();
}

class _MidiTestHomeState extends State<_MidiTestHome> {
  Map<String, dynamic>? _saved;
  var _soakStarted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openProject());
    });
  }

  Future<void> _openProject({
    void Function(AudioEditorEvaluationController, Route<void>)? onOpen,
  }) async {
    final editor = AudioEditorEvaluationController();
    Set<String> lastPrepared = {};
    var openMidi = Platform.environment['MIXROOM_MIDI_FOREGROUND_INPUT'];
    final observer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!editor.isAttached) return;
      final state = editor.snapshot();
      if (openMidi case final String input
          when state['project_ready'] == true) {
        openMidi = null;
        unawaited(
          editor.midiFixture('show_midi_import_for_verification', path: input),
        );
      }
      final clips = state['realtime_midi_clips'] as Map?;
      final prepared = clips?.keys.cast<String>().toSet() ?? {};
      if (prepared.length != lastPrepared.length ||
          !prepared.containsAll(lastPrepared)) {
        debugPrint(
          'MIDI playback test has ${prepared.length} real-time clips.',
        );
        lastPrepared = prepared;
      }
    });
    try {
      final route = MaterialPageRoute<void>(
        builder: (_) => AudioEditorScreen(
          mode: 'edit',
          projectDir: widget.project,
          isProEntitled: true,
          evaluationController: editor,
        ),
      );
      final closed = Navigator.of(context).push(route);
      onOpen?.call(editor, route);
      final soakMidi = Platform.environment['MIXROOM_MIDI_SOAK_INPUT'];
      if (soakMidi != null && !_soakStarted) {
        _soakStarted = true;
        unawaited(_runSoak(editor, soakMidi, route));
      }
      await closed;
    } finally {
      observer.cancel();
    }
    final saved = await ProjectManager.readProjectJson(widget.project);
    if (mounted) setState(() => _saved = saved);
  }

  Future<void> _runSoak(
    AudioEditorEvaluationController editor,
    String midiPath,
    Route<void> route,
  ) async {
    final evidence = File('${widget.project.parent.path}/midi-soak.jsonl')
        .openWrite();
    try {
      await runGeneralMidiForegroundSoak(
        editor,
        midiPath: midiPath,
        evidence: evidence,
        ordinaryOnly: Platform.environment['MIXROOM_MIDI_SOAK_ORDINARY'] == '1',
        expectedGmLanes: int.tryParse(
          Platform.environment['MIXROOM_MIDI_SOAK_EXPECT_GM'] ?? '',
        ),
        requestedBufferFrames: int.tryParse(
          Platform.environment['MIXROOM_MIDI_SOAK_BUFFER'] ?? '',
        ),
        duration: Duration(
          seconds:
              int.tryParse(
                Platform.environment['MIXROOM_MIDI_SOAK_SECONDS'] ?? '',
              ) ??
              1800,
        ),
      );
      if (Platform.environment['MIXROOM_MIDI_SOAK_REOPEN'] == '1' && mounted) {
        await editor.midiFixture('save');
        final before = editor.snapshot();
        final expected = (before['realtime_midi_clips'] as Map).length;
        final expectedClips = (before['clips'] as List).length;
        final openRss = ProcessInfo.currentRss;
        if (!mounted) {
          throw StateError('The test editor closed before reopening');
        }
        await _closeSoakProject(editor, route);
        await Future<void>.delayed(const Duration(seconds: 1));
        evidence.writeln(
          jsonEncode({
            'event': 'closed',
            'rssBeforeBytes': openRss,
            'rssAfterBytes': ProcessInfo.currentRss,
          }),
        );
        for (var attempt = 1; attempt <= 2; attempt++) {
          final opened =
              Completer<(AudioEditorEvaluationController, Route<void>)>();
          final elapsed = Stopwatch()..start();
          final reopened = _openProject(
            onOpen: (controller, route) => opened.complete((controller, route)),
          );
          final (reloaded, loadedRoute) = await opened.future.timeout(
            const Duration(seconds: 5),
          );
          while (!reloaded.isAttached ||
              reloaded.snapshot()['project_ready'] != true) {
            if (elapsed.elapsed > const Duration(minutes: 2)) {
              throw StateError('Project reopening timed out');
            }
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          final current = reloaded.snapshot();
          if ((current['clips'] as List).length != expectedClips ||
              (current['realtime_midi_clips'] as Map).length != expected) {
            throw StateError('Project reopening changed its playback paths');
          }
          evidence.writeln(
            jsonEncode({
              'event': 'reopened',
              'attempt': attempt,
              'elapsedMs': elapsed.elapsedMicroseconds / 1000,
              'rssBytes': ProcessInfo.currentRss,
            }),
          );
          if (!mounted) {
            throw StateError('The reopened editor closed unexpectedly');
          }
          await _closeSoakProject(reloaded, loadedRoute);
          await reopened;
        }
      }
      evidence.writeln('{"event":"passed"}');
    } catch (error, stack) {
      evidence.writeln('FAILED: $error');
      debugPrintStack(label: 'MIDI soak failed: $error', stackTrace: stack);
    } finally {
      await evidence.close();
    }
  }

  Future<void> _closeSoakProject(
    AudioEditorEvaluationController editor,
    Route<void> route,
  ) async {
    // This test needs teardown even when AppKit pauses window animations.
    Navigator.of(context).removeRoute(route);
    await route.popped;
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (editor.isAttached) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('The editor route did not dispose.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await editor.waitForEditorShutdown().timeout(const Duration(seconds: 30));
  }

  @override
  Widget build(BuildContext context) {
    final tracks = ((_saved?['tracks'] as List?) ?? []).whereType<Map>();
    final notes = tracks.fold(0, (count, track) {
      final notes = track['midiNotes'] as List?;
      return count + (notes?.length ?? 0);
    });
    final archives = (_saved?['midiPerformanceImports'] as List?)?.length ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('MIDI Playback Test')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_saved != null)
              Text(
                '$notes saved MIDI notes · $archives saved performance imports',
              ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _openProject,
              child: const Text('Open test project'),
            ),
          ],
        ),
      ),
    );
  }
}
