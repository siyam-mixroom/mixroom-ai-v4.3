import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mixroom/core/privacy/privacy_preferences.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

/// Renders one disposable song per macOS process. The caller can reuse the
/// executable for a complete matrix without sharing any editor state.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final output = Platform.environment['COMPOSER_SONG_ARTIFACTS'];
  final identifier = Platform.environment['COMPOSER_SONG_TAKE'];
  if (!Platform.isMacOS ||
      output == null ||
      identifier == null ||
      !RegExp(r'^[a-z0-9-]+$').hasMatch(identifier)) {
    stderr.writeln('Set the disposable render directory and take identifier.');
    exit(2);
  }
  final root = await Directory.systemTemp.createTemp('composer-render-');
  ProjectManager.setRootDirectoryForTesting(root);
  SharedPreferences.setMockInitialValues({
    PrivacyPreferences.analyticsAndCrashDiagnosticsKey: false,
    PrivacyPreferences.productEmailsKey: false,
  });
  await DawOnboardingPrefs.markSeen('integration-user');
  await DawOnboardingPrefs.markSeen(null);
  final editor = AudioEditorEvaluationController();
  var status = 0;
  try {
    final trials = (jsonDecode(
      await File('$output/native-render-projects.json').readAsString(),
    ) as List).cast<Map>();
    final trial = trials.singleWhere((item) => item['id'] == identifier);
    if (!RegExp(r'^[a-z0-9-]+$').hasMatch(trial['project'] as String)) {
      throw StateError('Invalid project directory in render manifest.');
    }
    final project = await Directory('${root.path}/$identifier').create();
    await File('$output/${trial['project']}/project.json')
        .copy('${project.path}/project.json');
    runApp(
      buildIntegrationTestApp(
        home: AudioEditorScreen(
          mode: 'edit',
          projectDir: project,
          isProEntitled: true,
          evaluationController: editor,
        ),
      ),
    );
    final cutoff = DateTime.now().add(const Duration(seconds: 35));
    while (!editor.isAttached || editor.snapshot()['project_ready'] != true) {
      if (DateTime.now().isAfter(cutoff)) {
        throw StateError('Editor did not open $identifier.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    _verifySong(editor.snapshot(), trial);
    final revision = editor.stateDigest;
    final target = Directory('$output/$identifier-evidence');
    await editor.captureComposerEvidence(target, cancelled: () => false);
    final manifest = jsonDecode(
      await File('${target.path}/manifest.json').readAsString(),
    ) as Map;
    final artifacts = (manifest['takes'] as List).cast<Map>();
    final stems = artifacts.where((item) => item['kind'] == 'track').length;
    if (editor.stateDigest != revision ||
        manifest['project_revision'] != revision ||
        artifacts.where((item) => item['kind'] == 'master').length != 1 ||
        stems != (trial['rows'] as Map).length ||
        ((manifest['timeline_seconds'] as num) - (trial['seconds'] as num))
                .abs() >
            .004) {
      throw StateError('Native render differs from the verified project.');
    }
    stdout.writeln('Rendered $identifier and $stems stems.');
  } catch (error, stack) {
    stderr.writeln('$error\n$stack');
    status = 1;
  } finally {
    if (editor.isAttached) {
      runApp(const SizedBox.shrink());
      await WidgetsBinding.instance.endOfFrame;
      await editor.waitForEditorShutdown().timeout(const Duration(seconds: 20));
    }
    ProjectManager.setRootDirectoryForTesting(null);
    await root.delete(recursive: true);
  }
  exit(status);
}

void _verifySong(Map<String, dynamic> snapshot, Map trial) {
  final clips = (snapshot['clips'] as List).cast<Map>();
  final instruments = clips.map((clip) => clip['instrument_id']).toSet();
  if (clips.length != trial['clips'] ||
      !instruments.containsAll(trial['instruments'] as List) ||
      instruments.length != (trial['instruments'] as List).length) {
    throw StateError('Native clip or instrument roster differs.');
  }
  final installed = snapshot['realtime_midi_clips'] as Map;
  for (final clip in clips) {
    if (clip['instrument_id'].toString().startsWith('mixroom.gm.') && !installed.containsKey(clip['clip_id'])) {
      throw StateError('Native GM schedule was not installed for ${clip["clip_id"]}.');
    }
  }
  for (final source in (trial['clip_evidence'] as List).cast<Map>()) {
    final clip = clips.singleWhere(
      (clip) =>
          clip['row_id'] == source['row_id'] &&
          ((clip['start_ms'] as num) - (source['start_ms'] as num)).abs() < 2,
    );
    final original = (source['notes'] as List).cast<Map>();
    final notes = (clip['midi_notes'] as List).cast<Map>()..sort(_compareNotes);
    if (notes.isEmpty || notes.length != original.length) {
      throw StateError('Native clip note count differs.');
    }
    for (var i = 0; i < notes.length; i++) {
      if (notes[i]['pitch'] != original[i]['pitch'] ||
          ['start_beat', 'length_beats', 'velocity'].any(
            (field) =>
                ((notes[i][field] as num) - (original[i][field] as num)).abs() >
                .000001,
          )) {
        throw StateError('Native note events differ.');
      }
    }
  }
}

int _compareNotes(Map a, Map b) {
  for (final key in ['start_beat', 'pitch', 'length_beats', 'velocity']) {
    final order = (a[key] as num).compareTo(b[key] as num);
    if (order != 0) return order;
  }
  return 0;
}
