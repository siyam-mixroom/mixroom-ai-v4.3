import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';

void main() {
  group('JsonAudioProjectPersistence', () {
    late Directory sandbox;
    late Directory projectDir;
    late JsonAudioProjectPersistence persistence;

    setUp(() async {
      sandbox = await Directory.systemTemp.createTemp(
        'mixroom_audio_project_persistence_test_',
      );
      projectDir = Directory('${sandbox.path}/Project')
        ..createSync(recursive: true);
      persistence = JsonAudioProjectPersistence();
    });

    tearDown(() async {
      if (await sandbox.exists()) {
        await sandbox.delete(recursive: true);
      }
    });

    test('writes and loads project state through project.json', () async {
      await persistence.saveProjectState(
        projectDir: projectDir,
        projectState: <String, dynamic>{
          'name': 'First Save',
          'tracks': <Map<String, dynamic>>[],
        },
        mode: AudioProjectSaveMode.autosave,
      );

      await persistence.saveProjectState(
        projectDir: projectDir,
        projectState: <String, dynamic>{
          'name': 'Second Save',
          'tracks': <Map<String, dynamic>>[
            <String, dynamic>{'fileName': 'tone.wav'},
          ],
        },
        mode: AudioProjectSaveMode.checkpoint,
      );

      final loaded = await persistence.loadProjectState(projectDir);
      expect(loaded.projectState['name'], 'Second Save');
      expect((loaded.projectState['tracks'] as List), hasLength(1));

      final rawFile = File('${projectDir.path}/project.json');
      expect(await rawFile.exists(), isTrue);
      final decoded =
          jsonDecode(await rawFile.readAsString()) as Map<String, dynamic>;
      expect(decoded['name'], 'Second Save');
    });

    test('temporary write failure preserves the primary and permits retry',
        () async {
      final primary = File('${projectDir.path}/project.json');
      final original = utf8.encode(
        '{"name":"Existing checkpoint","tempoBpm":137}\n',
      );
      await primary.writeAsBytes(original, flush: true);
      // An actual directory makes the real temporary-file write fail.
      final blocker = await Directory('${primary.path}.tmp').create();
      final recovery = JsonAudioProjectPersistence.recoveryDirectoryFor(
        projectDir,
      );
      final replacement = <String, dynamic>{
        'name': 'Replacement checkpoint',
        'tempoBpm': 143,
      };

      await expectLater(
        persistence.saveProjectState(
          projectDir: projectDir,
          projectState: replacement,
          mode: AudioProjectSaveMode.checkpoint,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(await primary.exists(), isTrue,
          reason: 'PRO-178: failed temporary write must preserve the primary.');
      expect(await primary.readAsBytes(), orderedEquals(original));
      expect(await recovery.exists(), isFalse);
      expect(await blocker.exists(), isTrue);

      await blocker.delete();
      await persistence.saveProjectState(
        projectDir: projectDir,
        projectState: replacement,
        mode: AudioProjectSaveMode.checkpoint,
      );
      expect(jsonDecode(await primary.readAsString()), replacement);
      expect(
        await FileSystemEntity.type('${primary.path}.tmp'),
        FileSystemEntityType.notFound,
      );
      final snapshots = await Directory('${recovery.path}/checkpoint')
          .list()
          .where((entity) => entity is File)
          .cast<File>()
          .toList();
      expect(snapshots, hasLength(1));
      expect(jsonDecode(await snapshots.single.readAsString()), replacement);
    });
    for (final mode in AudioProjectSaveMode.values) {
      test(
        'a failed temporary write keeps the saved project: ${mode.name}',
        () async {
          final source = <String, dynamic>{
            'projectId': 'saved-project',
            'name': 'Saved song',
            'libraryAccountId': 'account-a',
            'cloudWorkspaceId': 'education',
            'cloudOrganizationId': 'school',
            'tracks': [],
          };
          await persistence.saveProjectState(
            projectDir: projectDir,
            projectState: source,
            mode: mode,
          );
          final primary = File('${projectDir.path}/project.json');
          final before = await primary.readAsBytes();
          final blocked = await Directory('${primary.path}.tmp').create();
          Object? failure;
          try {
            await persistence.saveProjectState(
              projectDir: projectDir,
              projectState: {...source, 'tempoBpm': 142},
              mode: mode,
            );
          } catch (error) {
            failure = error;
          }
          expect(
            await primary.exists(),
            true,
            reason: 'A failed temporary write must leave the primary intact.',
          );
          expect(await primary.readAsBytes(), before);
          expect(failure, isA<FileSystemException>());
          expect(
            (await persistence.loadProjectState(projectDir)).source,
            AudioProjectLoadSource.primary,
          );
          await blocked.delete();
          await persistence.saveProjectState(
            projectDir: projectDir,
            projectState: {...source, 'tempoBpm': 142},
            mode: mode,
          );
          final saved = (await persistence.loadProjectState(projectDir))
              .projectState;
          expect(saved['tempoBpm'], 142);
          expect(saved['libraryAccountId'], 'account-a');
          expect(saved['cloudWorkspaceId'], 'education');
        },
      );
    }

    for (final workspace in ['', 'education']) {
      test(
        'editor saves retain account ownership and destination before cloud upload: $workspace',
        () async {
          final source = <String, dynamic>{
            'projectId': 'new-project',
            'name': 'New song',
            'libraryAccountId': 'account-a',
            'cloudWorkspaceId': workspace,
            'cloudOrganizationId': workspace.isEmpty ? '' : 'academy',
            'tracks': [],
          };
          final file = File('${projectDir.path}/project.json');
          await file.writeAsString(jsonEncode(source));
          final snapshot = {...source}..remove('libraryAccountId');
          snapshot['tempoBpm'] = 145;
          for (final mode in AudioProjectSaveMode.values) {
            if (mode == AudioProjectSaveMode.checkpoint)
              snapshot['libraryAccountId'] = 'account-b';
            await persistence.saveProjectState(
              projectDir: projectDir,
              projectState: snapshot,
              mode: mode,
            );
            final saved =
                jsonDecode(await file.readAsString()) as Map<String, dynamic>;
            expect(saved['libraryAccountId'], 'account-a');
            expect(saved['cloudWorkspaceId'], workspace);
            expect(
              saved['cloudOrganizationId'],
              workspace.isEmpty ? '' : 'academy',
            );
            expect(saved['tempoBpm'], 145);
          }
          await file.writeAsString('{broken');
          final recovered = await persistence.loadProjectState(projectDir);
          expect(recovered.usedRecoveryBackup, true);
          expect(recovered.projectState['libraryAccountId'], 'account-a');
        },
      );
    }

    test('falls back to newest recovery snapshot when project.json is corrupt',
        () async {
      await persistence.saveProjectState(
        projectDir: projectDir,
        projectState: <String, dynamic>{
          'name': 'Recovery Save',
          'tracks': <Map<String, dynamic>>[],
        },
        mode: AudioProjectSaveMode.autosave,
      );

      final rawFile = File('${projectDir.path}/project.json');
      await rawFile.writeAsString('{broken json');

      final loaded = await persistence.loadProjectState(projectDir);
      expect(loaded.projectState['name'], 'Recovery Save');
      expect(loaded.usedRecoveryBackup, isTrue);
      expect(loaded.warningMessage, isNotNull);
      expect(loaded.availableSnapshots, isNotEmpty);
    });
  });

  group('AutosaveCoordinator', () {
    test('coalesces overlapping saves', () async {
      final firstSaveCompleter = Completer<void>();
      var saveCount = 0;

      final coordinator = AutosaveCoordinator(
        performSave: () async {
          saveCount += 1;
          if (saveCount == 1) {
            await firstSaveCompleter.future;
          }
        },
      );

      coordinator.schedule(debounce: const Duration(milliseconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      coordinator.schedule(debounce: const Duration(milliseconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      firstSaveCompleter.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(saveCount, 2);
      coordinator.dispose();
    });

    test('flush waits for an in-flight save to finish', () async {
      final firstSaveCompleter = Completer<void>();
      var saveCount = 0;

      final coordinator = AutosaveCoordinator(
        performSave: () async {
          saveCount += 1;
          if (saveCount == 1) {
            await firstSaveCompleter.future;
          }
        },
      );

      coordinator.schedule(debounce: Duration.zero);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final flushFuture = coordinator.flush();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(saveCount, 1);

      firstSaveCompleter.complete();
      await flushFuture;

      expect(saveCount, 1);
      coordinator.dispose();
    });
  });
}
