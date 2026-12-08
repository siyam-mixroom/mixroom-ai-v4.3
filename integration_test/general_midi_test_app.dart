import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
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
    saved['name'] = 'MIDI Playback Test';
    saved['ui'] = {
      ...(saved['ui'] as Map? ?? const {}),
      'aiCompanion': {'enabled': false},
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openProject());
    });
  }

  Future<void> _openProject() async {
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
      final route = Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AudioEditorScreen(
            mode: 'edit',
            projectDir: widget.project,
            isProEntitled: true,
            evaluationController: editor,
          ),
        ),
      );
      final soakMidi = Platform.environment['MIXROOM_MIDI_SOAK_INPUT'];
      if (soakMidi != null) unawaited(_runSoak(editor, soakMidi));
      await route;
    } finally {
      observer.cancel();
    }
    final saved = await ProjectManager.readProjectJson(widget.project);
    if (mounted) setState(() => _saved = saved);
  }

  Future<void> _runSoak(
    AudioEditorEvaluationController editor,
    String midiPath,
  ) async {
    final evidence = File('${widget.project.parent.path}/midi-soak.jsonl')
        .openWrite();
    try {
      await runGeneralMidiForegroundSoak(
        editor,
        midiPath: midiPath,
        evidence: evidence,
        duration: Duration(
          seconds:
              int.tryParse(
                Platform.environment['MIXROOM_MIDI_SOAK_SECONDS'] ?? '',
              ) ??
              1800,
        ),
      );
    } catch (error, stack) {
      evidence.writeln('FAILED: $error');
      debugPrintStack(label: 'MIDI soak failed: $error', stackTrace: stack);
    } finally {
      await evidence.close();
    }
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
