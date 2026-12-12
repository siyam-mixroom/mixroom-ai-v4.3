import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';

void main() {
  final data = Platform.environment['MIXROOM_MIDI_PROJECT_RACE'];
  final worker = Platform.environment['MIXROOM_MIDI_PROJECT_RACE_WORKER'];
  test('two application processes compare MIDI revisions on commit', () async {
    final fixture = Directory(data!);
    final project = Directory(
      '${fixture.path}/${worker == 'first' ? 'project' : 'alias'}',
    );
    final primary = File('${project.path}/project.json');
    final snapshot = (jsonDecode(await primary.readAsString()) as Map)
        .cast<String, dynamic>();
    expect(snapshot['midiPerformanceRevision'], 1);
    snapshot['name'] = worker;
    await File('${fixture.path}/$worker.ready')
        .writeAsString('$pid', flush: true);
    final go = File('${fixture.path}/go');
    final wait = Stopwatch()..start();
    while (!await go.exists()) {
      expect(wait.elapsed, lessThan(const Duration(seconds: 90)));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    var checks = 0;
    final persistence = JsonAudioProjectPersistence(
      requireWrite: () {
        // Delay the first write after the revision comparison so the stale
        // writer would enter the same window without a process lock.
        if (++checks == 2) sleep(const Duration(milliseconds: 350));
      },
    );
    var outcome = 'committed';
    try {
      await persistence.saveProjectState(
        projectDir: project,
        projectState: snapshot,
        mode: AudioProjectSaveMode.autosave,
      );
      expect(snapshot['midiPerformanceRevision'], 2);
    } on StateError catch (error) {
      expect(error.message, contains('MIDI project changed'));
      outcome = 'stale';
    }
    await File('${fixture.path}/$worker.outcome')
        .writeAsString(outcome, flush: true);
  }, skip: data == null || worker == null);
}
