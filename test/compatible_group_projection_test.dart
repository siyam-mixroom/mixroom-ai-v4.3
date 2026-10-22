import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';

Map<String, dynamic> source({bool externalGroup = false}) => {
  'projectId': 'group-render-test',
  'tempoBpm': 120,
  'rows': [{'rowId': 7, 'kind': 'instrument', 'groupId': 'band'}],
  'rowStates': <Map<String, dynamic>>[{'row': 0, 'gain': 1.5, 'pan': 0.25}],
  'rowEffects': <Object?>[],
  'trackGroups': [{
    'id': 'band', 'rowIds': [7], 'gain': 1.25, 'pan': 0.2,
    'effects': [{'effectId': externalGroup ? 'vst3:test-effect' : 'Reverb',
      'pluginOrigin': externalGroup ? 'third_party' : 'mixroom'}],
  }],
  'tracks': [{
    'clipId': 'synth-region', 'clipType': 'midi', 'rowIndex': 0,
    'instrumentId': 'vst3:test-synth', 'instrumentOrigin': 'third_party',
    'midiNotes': [{'pitch': 60, 'startBeat': 0, 'lengthBeats': 1}],
  }],
};

List<ProjectCompatibilityArtifact> artifacts(Map<String, dynamic> project) => [
  // Intentionally put the row first: coverage ties must prefer the group.
  for (final dependency in ProjectCompatibilityService.inspect(project).dependencies.toList()
    ..sort((a, b) => a.scope == ProjectCompatibilityScope.group ? 1 : -1))
    ProjectCompatibilityArtifact(
      dependencyKey: dependency.key,
      fileName: 'compatibility/audio/${dependency.scope == ProjectCompatibilityScope.group ? 'group' : 'row'}.wav',
      fingerprint: ProjectCompatibilityService.artifactFingerprint(project, dependency),
      replacementRows: [0],
      trackJson: {'rowIndex': 0, 'rowId': 7, 'clipType': 'audio', 'offset': 0.0},
    ),
];

ProjectCompatibilityManifest manifest(Map<String, dynamic> project) => ProjectCompatibilityManifest(
  sourceFingerprint: ProjectCompatibilityService.sourceFingerprint(project),
  dependencies: ProjectCompatibilityService.inspect(project).dependencies,
  artifacts: artifacts(project),
);

void main() {
  test('row-only render retains group processing which its audio bypassed', () {
    final original = source();
    final projection = ProjectCompatibilityService.buildCompatibleProjection(
      sourceProject: original, manifest: manifest(original));
    expect(projection['trackGroups'], original['trackGroups']);
    expect(projection['rowStates'][0]['gain'], 2.0);
    expect(projection['tracks'][0]['fileName'], 'compatibility/audio/row.wav');
  });

  test('a one-row group artifact outranks its narrower instrument artifact', () {
    final original = source(externalGroup: true);
    final projection = ProjectCompatibilityService.buildCompatibleProjection(
      sourceProject: original, manifest: manifest(original));
    expect(projection['tracks'], hasLength(1));
    expect(projection['tracks'][0]['fileName'], 'compatibility/audio/group.wav');
    expect(projection['trackGroups'][0]['gain'], 2.0);
    expect(projection['trackGroups'][0]['pan'], 0.5);
    expect(projection['trackGroups'][0]['effects'], isEmpty);
  });

  test('row and group freezes retain solo membership beside supported audio', () {
    for (final externalGroup in [false, true]) {
      final original = source(externalGroup: externalGroup);
      original['rows'].add({'rowId': 8, 'kind': 'audio'});
      original['rowStates'][0]['soloed'] = true;
      original['rowStates'].add({'row': 1, 'soloed': true});
      original['trackGroups'][0]['soloed'] = true;
      original['tracks'].add({'clipId': 'supported', 'clipType': 'audio',
        'rowIndex': 1, 'fileName': 'supported.wav'});
      final projection = ProjectCompatibilityService.buildCompatibleProjection(
        sourceProject: original, manifest: manifest(original));
      expect(projection['rowStates'][0]['soloed'], true);
      expect(projection['rowStates'][1]['soloed'], true);
      expect(projection['trackGroups'][0]['soloed'], true);
    }
  });

  test('group WAV destination inherits solo from a nonlead contributing member', () {
    final original = source(externalGroup: true);
    original['rows'].add({'rowId': 8, 'kind': 'audio', 'groupId': 'band'});
    original['rowStates'][0]['soloed'] = false;
    original['rowStates'].add({'row': 1, 'soloed': true});
    original['trackGroups'][0]['rowIds'] = [7, 8];
    original['trackGroups'][0]['soloed'] = false;
    original['tracks'].add({'clipId': 'supported', 'clipType': 'audio',
      'rowIndex': 1, 'fileName': 'supported.wav'});
    final inspected = ProjectCompatibilityService.inspect(original);
    final rendered = [for (final dependency in inspected.dependencies)
      ProjectCompatibilityArtifact(dependencyKey: dependency.key,
        fileName: 'compatibility/audio/${dependency.scope.name}.wav',
        fingerprint: ProjectCompatibilityService.artifactFingerprint(original, dependency),
        replacementRows: dependency.scope == ProjectCompatibilityScope.group ? [0, 1] : [0],
        trackJson: {'rowIndex': 0, 'rowId': 7, 'clipType': 'audio'})];
    final projection = ProjectCompatibilityService.buildCompatibleProjection(sourceProject: original,
      manifest: ProjectCompatibilityManifest(sourceFingerprint: inspected.sourceFingerprint,
        dependencies: inspected.dependencies, artifacts: rendered));
    expect(projection['tracks'], hasLength(1));
    expect(projection['tracks'][0]['rowIndex'], 0);
    expect(projection['rowStates'][0]['soloed'], true);
    expect(projection['rowStates'][1]['soloed'], true);
  });

  test('overlapping row and group WAVs form a current plugin-free projection', () async {
    final directory = await Directory.systemTemp.createTemp('compatible-overlap-');
    addTearDown(() => directory.delete(recursive: true));
    final original = source(externalGroup: true);
    await File('${directory.path}/project.json').writeAsString(jsonEncode(original));
    await ProjectCompatibilityService.audioDirectoryFor(directory).create(recursive: true);
    for (final artifact in artifacts(original)) {
      await File('${directory.path}/${artifact.fileName}').writeAsBytes(List.filled(64, 1));
    }
    await ProjectCompatibilityService.writeCompatibleCopy(projectDir: directory,
      sourceProject: original, artifacts: artifacts(original));
    expect(await ProjectCompatibilityService.isCurrent(directory), true);
    final opened = await ProjectCompatibilityService.resolveForOpen(projectDir: directory,
      sourceProject: original, canHostExternalPlugins: false, hasPlugin: (_) => false);
    expect(opened.usingCompatibleAudio, true);
    expect(opened.projectState['tracks'][0]['fileName'], 'compatibility/audio/group.wav');
    // The old equal-coverage selector could pick the narrower row WAV. It is
    // still repairable because the manifest's current group WAV is present.
    final stored = jsonDecode(await ProjectCompatibilityService.projectionFileFor(directory).readAsString()) as Map;
    stored['tracks'][0]['fileName'] = 'compatibility/audio/row.wav';
    await ProjectCompatibilityService.projectionFileFor(directory).writeAsString(jsonEncode(stored));
    expect(await ProjectCompatibilityService.isCurrent(directory), true);
    final repaired = await ProjectCompatibilityService.resolveForOpen(projectDir: directory,
      sourceProject: original, canHostExternalPlugins: false, hasPlugin: (_) => false);
    expect(repaired.projectState['tracks'][0]['fileName'], 'compatibility/audio/group.wav');
  });

  test('opening current v8 sidecar repairs old group projection without source writes', () async {
    final directory = await Directory.systemTemp.createTemp('compatible-group-');
    addTearDown(() => directory.delete(recursive: true));
    final original = source();
    final sourceFile = File('${directory.path}/project.json');
    await sourceFile.writeAsString(jsonEncode(original));
    await ProjectCompatibilityService.audioDirectoryFor(directory).create(recursive: true);
    await File('${directory.path}/compatibility/audio/row.wav').writeAsBytes(List.filled(64, 1));
    await ProjectCompatibilityService.writeCompatibleCopy(projectDir: directory,
      sourceProject: original, artifacts: artifacts(original));
    final projectionFile = ProjectCompatibilityService.projectionFileFor(directory);
    final oldProjection = jsonDecode(await projectionFile.readAsString()) as Map;
    oldProjection['trackGroups'][0]['gain'] = 2.0;
    oldProjection['trackGroups'][0]['pan'] = 0.5;
    oldProjection['trackGroups'][0]['effects'] = [];
    final oldBytes = jsonEncode(oldProjection);
    await projectionFile.writeAsString(oldBytes);
    expect(await ProjectCompatibilityService.isCurrent(directory), true);
    final opened = await ProjectCompatibilityService.resolveForOpen(projectDir: directory,
      sourceProject: original, canHostExternalPlugins: false, hasPlugin: (_) => false);
    expect(opened.usingCompatibleAudio, true);
    expect(opened.projectState['trackGroups'], original['trackGroups']);
    expect(await sourceFile.readAsString(), jsonEncode(original));
    expect(await projectionFile.readAsString(), oldBytes);
  });
}
