import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_undo_history_store.dart';
import 'package:mixroom/helpers/project_version_store.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';

class _Action extends EditorUndoAction {
  @override
  String get description => 'Change tempo';
  int value = 0;
  @override
  Future<void> redo() async => value++;
  @override
  Future<void> undo() async => value--;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late AuthService auth;
  late Map<String, dynamic> source;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('daw_permission_');
    auth = downloadAuth();
    source = {
      'projectId': 'local',
      'tempoBpm': 120,
      'cloudAccountId': 'owner',
      'cloudGroupId': 'group',
      'cloudProjectId': 'project',
      'cloudDocumentRevision': 1,
    };
    await File('${directory.path}/project.json')
        .writeAsString(jsonEncode(source));
  });
  tearDown(() async {
    auth.dispose();
    await directory.delete(recursive: true);
  });
  DawProjectAccessPolicy policy(String role) => DawProjectAccessPolicy.shared(
    DawProjectAccessContext.fromAuthorization(
      auth: auth,
      authorization: {
        'role': role,
        'owner_user_id': role == 'owner' ? 'owner' : 'another-owner',
        'group_id': 'group',
        'project_id': 'project',
        'revision': 1,
      },
      ownerDisplayName: 'Samuel',
    ),
    auth,
  );

  test('ordinary local policy remains editable; Viewer entry is available', () {
    final local = DawProjectAccessPolicy.local();
    expect(local.canEdit, isTrue);
    expect(local.canReadHistory, isTrue);
    expect(local.canManageAccess, isFalse);
    expect(cloudProjectViewModeEnabled, isTrue);
  });
  test('workspace lifecycle caps the actual owner without changing ownership', () async {
    source.addAll({'cloudWorkspaceId': 'class', 'cloudOrganizationId': 'school'});
    await File('${directory.path}/project.json').writeAsString(jsonEncode(source));
    final access = DawProjectAccessPolicy.shared(
      DawProjectAccessContext.fromAuthorization(auth: auth, authorization: {
        'owner_user_id': 'owner', 'role': 'owner', 'group_id': 'group', 'project_id': 'project',
        'revision': 1, 'workspace_id': 'class', 'organization_id': 'school', 'workspace_can_write': false,
      }, ownerDisplayName: 'Owner'), auth);
    addTearDown(access.dispose);
    await access.validateProject(directory);
    expect(access.context!.role, DawProjectRole.owner);
    expect(access.isViewer, isTrue);
    expect(access.canEdit, isFalse);
    expect(access.canManageAccess, isFalse);
    expect(access.requireSourceWrite, throwsA(isA<ProjectAccessDenied>()));
    expect(await File('${directory.path}/project.json').readAsString(), jsonEncode(source));
  });
  test('confirmed workspace reduction freezes a retained owner working base', () async {
    source.addAll({'cloudWorkspaceId': 'class', 'cloudOrganizationId': 'school'});
    await File('${directory.path}/project.json').writeAsString(jsonEncode(source));
    final access = DawProjectAccessPolicy.shared(
      DawProjectAccessContext.fromAuthorization(auth: auth, authorization: {
        'owner_user_id': 'owner', 'role': 'owner', 'group_id': 'group', 'project_id': 'project',
        'revision': 1, 'workspace_id': 'class', 'organization_id': 'school', 'workspace_can_write': true,
      }, ownerDisplayName: 'Owner'), auth);
    addTearDown(access.dispose);
    await access.validateProject(directory);
    expect(access.canEdit, isTrue);
    access.restrictWorkspaceWrites();
    expect(access.isViewer, isTrue);
    expect(access.canEdit, isFalse);
    expect(access.context!.revision, 1);
    expect(access.requireSourceWrite, throwsA(isA<ProjectAccessDenied>()));
  });
  test('first sharing binds an open owner editor to workspace lifecycle and session', () async {
    source.addAll({'cloudWorkspaceId': 'class', 'cloudOrganizationId': 'school'});
    await File('${directory.path}/project.json').writeAsString(jsonEncode(source));
    final access = DawProjectAccessPolicy.local();
    addTearDown(access.dispose);
    await access.bindWorkspaceOwner(DawProjectAccessContext.fromAuthorization(auth: auth, authorization: {
      'owner_user_id': 'owner', 'role': 'owner', 'group_id': 'group', 'project_id': 'project',
      'revision': 1, 'workspace_id': 'class', 'organization_id': 'school', 'workspace_can_write': false,
    }, ownerDisplayName: 'Owner'), auth, directory);
    expect(access.context!.revision, 1);
    expect(access.isViewer, isTrue);
    expect(access.canEdit, isFalse);
    auth.debugPrimeSession(user: downloadUser('other'), tokens: downloadTokens(session: 'other'));
    expect(access.isValid, isFalse);
    expect(access.requireSourceWrite, throwsA(isA<ProjectAccessDenied>()));
  });
  for (final role in ['owner', 'editor', 'viewer']) {
    test(
      '$role requires association validation and has the correct capabilities',
      () async {
        final access = policy(role);
        addTearDown(access.dispose);
        expect(access.canEdit, isFalse);
        await access.validateProject(directory);
        expect(access.canEdit, role != 'viewer');
        expect(access.canReadHistory, role == 'owner');
        expect(access.canManageAccess, role == 'owner');
        if (role == 'viewer') {
          expect(
            access.requireSourceWrite,
            throwsA(isA<ProjectAccessDenied>()),
          );
        }
      },
    );
  }
  test('receipt acknowledgement advances only the same Editor binding without resetting undo', () async {
    final access = policy('editor');
    addTearDown(access.dispose);
    await access.validateProject(directory);
    final undo = EditorUndoManager();
    final action = _Action();
    await undo.execute(action);
    access.freezeSourceWrites();
    expect(access.canEdit, false);
    DawProjectAccessContext next(
      String role,
      int revision, {
      String project = 'project',
    }) => DawProjectAccessContext.fromAuthorization(
      auth: auth,
      authorization: {
        'role': role,
        'owner_user_id': 'another-owner',
        'group_id': 'group',
        'project_id': project,
        'revision': revision,
      },
      ownerDisplayName: 'Samuel',
    );
    access.acknowledgeRetainedContext(next('editor', 2));
    access.resumeSourceWritesAfterAcknowledgement();
    expect(access.canEdit, true);
    expect(access.context!.revision, 2);
    expect(undo.undoDepth, 1);
    expect(action.value, 1);
    expect(
      () => access.acknowledgeRetainedContext(next('editor', 1)),
      throwsA(isA<ProjectAccessDenied>()),
    );
    expect(
      () => access.acknowledgeRetainedContext(
        next('editor', 3, project: 'other'),
      ),
      throwsA(isA<ProjectAccessDenied>()),
    );
    access.freezeSourceWrites();
    access.acknowledgeRetainedContext(next('viewer', 3));
    expect(access.canEdit, false);
    expect(
      access.resumeSourceWritesAfterAcknowledgement,
      throwsA(isA<ProjectAccessDenied>()),
    );
    expect(
      () => access.acknowledgeRetainedContext(next('editor', 4)),
      throwsA(isA<ProjectAccessDenied>()),
    );
    expect(access.context!.revision, 3);
  });
  test('live reduction blocks queued persistence and preserves the working base', () async {
    final access = DawProjectAccessPolicy.shared(DawProjectAccessContext.fromRetainedSharedAccess(
      auth: auth, ownerId: 'another-owner', groupId: 'group', projectId: 'project', revision: 1,
      ownerDisplayName: 'Owner', directory: directory, localProjectId: 'local', role: 'editor'), auth);
    addTearDown(access.dispose);
    await access.validateProject(directory);
    final entered = Completer<void>(), release = Completer<void>();
    final lock = ProjectFileOperations.exclusive(directory, () async { entered.complete(); await release.future; });
    await entered.future;
    final pending = JsonAudioProjectPersistence(requireWrite: access.requireSourceWrite).saveProjectState(
      projectDir: directory, projectState: {...source, 'tempoBpm': 126}, mode: AudioProjectSaveMode.autosave);
    final assertion = expectLater(pending, throwsA(isA<ProjectAccessDenied>()));
    access.reduceToViewer();
    expect(access.context!.revision, 1);
    expect(access.canEdit, false);
    release.complete(); await lock; await assertion;
    expect((await ProjectManager.readProjectJson(directory))['tempoBpm'], 120);
    expect(access.resumeSourceWritesAfterAcknowledgement, throwsA(isA<ProjectAccessDenied>()));
  });
  for (final kind in ['original', 'frozen']) {
    for (final initialRole in ['editor', 'viewer']) {
      test('$kind $initialRole reduction preserves binding and acknowledges without upgrading', () async {
        source['cloudMemberKind'] = kind;
        await File('${directory.path}/project.json').writeAsString(jsonEncode(source));
        final bytes = await File('${directory.path}/project.json').readAsBytes();
        DawProjectAccessContext retained(String role, int revision) =>
            DawProjectAccessContext.fromRetainedSharedAccess(
              auth: auth, ownerId: 'another-owner', groupId: 'group',
              projectId: 'project', revision: revision, ownerDisplayName: 'Owner',
              directory: directory, localProjectId: 'local', role: role, memberKind: kind,
            );
        final access = DawProjectAccessPolicy.shared(retained(initialRole, 1), auth);
        addTearDown(access.dispose);
        await access.validateProject(directory);
        final before = access.context!;
        access.reduceToViewer();
        final reduced = access.context!;
        expect(reduced.memberKind, kind);
        expect(reduced.accountId, before.accountId);
        expect(reduced.sessionGeneration, before.sessionGeneration);
        expect(reduced.ownerId, before.ownerId);
        expect(reduced.groupId, before.groupId);
        expect(reduced.projectId, before.projectId);
        expect(reduced.cacheDirectory, before.cacheDirectory);
        expect(reduced.localProjectId, before.localProjectId);
        expect(reduced.revision, before.revision);
        expect(reduced.role, DawProjectRole.viewer);
        access.acknowledgeRetainedContext(retained('viewer', 2));
        expect(access.context!.revision, 2);
        expect(access.context!.memberKind, kind);
        expect(access.canEdit, false);
        expect(access.canReadHistory, false);
        expect(access.requireSourceWrite, throwsA(isA<ProjectAccessDenied>()));
        expect(access.resumeSourceWritesAfterAcknowledgement, throwsA(isA<ProjectAccessDenied>()));
        expect(() => access.acknowledgeRetainedContext(retained('editor', 3)),
            throwsA(isA<ProjectAccessDenied>()));
        expect(await File('${directory.path}/project.json').readAsBytes(), bytes);
      });
    }
  }
  test('a completed receipt cannot revive an invalidated session', () async {
    final access = policy('editor');
    addTearDown(access.dispose);
    await access.validateProject(directory);
    final receiptContext = DawProjectAccessContext.fromAuthorization(
      auth: auth,
      authorization: {
        'role': 'editor',
        'owner_user_id': 'another-owner',
        'group_id': 'group',
        'project_id': 'project',
        'revision': 2,
      },
      ownerDisplayName: 'Samuel',
    );
    auth.debugPrimeSession(
      user: downloadUser('other'),
      tokens: downloadTokens(),
    );
    expect(
      () => access.acknowledgeRetainedContext(receiptContext),
      throwsA(isA<ProjectAccessDenied>()),
    );
    expect(access.canEdit, false);
    expect(access.context!.revision, 1);
  });
  test('missing and forged role/identity fail closed', () async {
    expect(
      () => DawProjectAccessPolicy.shared(null, auth),
      throwsA(isA<ProjectAccessDenied>()),
    );
    final access = policy('owner');
    addTearDown(access.dispose);
    source['cloudGroupId'] = 'other';
    await File('${directory.path}/project.json')
        .writeAsString(jsonEncode(source));
    await expectLater(
      access.validateProject(directory),
      throwsA(isA<ProjectAccessDenied>()),
    );
    expect(access.canEdit, isFalse);
  });
  test('malformed authorization never supplies editable permissions', () {
    for (final changes in [
      {'role': 'admin'},
      {'owner_user_id': 7},
      {'group_id': ''},
      {'project_id': null},
      {'revision': '1'},
      {'revision': 0},
      {'role': 'owner', 'owner_user_id': 'another-account'},
    ]) {
      expect(
        () => DawProjectAccessContext.fromAuthorization(
          auth: auth,
          authorization: {
            'role': 'viewer',
            'owner_user_id': 'another-owner',
            'group_id': 'group',
            'project_id': 'project',
            'revision': 1,
            ...changes,
          },
          ownerDisplayName: 'Samuel',
        ),
        throwsA(isA<ProjectAccessDenied>()),
      );
    }
  });
  test(
    'session replacement irreversibly invalidates a shared editor',
    () async {
      final access = policy('editor');
      addTearDown(access.dispose);
      await access.validateProject(directory);
      var invalidations = 0;
      access.onInvalidated = () {
        invalidations++;
      };
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(),
      );
      expect(access.canEdit, isFalse);
      auth.debugPrimeSession(
        user: downloadUser('owner'),
        tokens: downloadTokens(),
      );
      expect(access.canEdit, isFalse);
      expect(invalidations, 1);
    },
  );
  test(
    'permission denial blocks execution, capture, traversal and replay',
    () async {
      final undo = EditorUndoManager();
      final action = _Action();
      await undo.execute(action);
      final history = undo.undoSnapshotRecords;
      undo.canMutate = () => false;
      await undo.execute(_Action());
      await undo.executeWithoutAdd(_Action());
      await undo.addWithoutExecute(action);
      var ran = false;
      expect(
        await undo.captureActions(() async {
          ran = true;
        }),
        isEmpty,
      );
      expect(ran, isFalse);
      await undo.undoSteps(3);
      await undo.undoToRecord(history.single);
      expect(await undo.undo(), isNull);
      expect(await undo.redo(), isNull);
      expect(undo.undoDepth, 1);
      expect(action.value, 1);
      expect(undo.takePendingGatedActions(), isEmpty);
      undo.canMutate = () => true;
      await undo.undo();
      expect(action.value, 0);
      undo.canMutate = () => false;
      await undo.redoSteps(3);
      expect(action.value, 0);
    },
  );
  test('Viewer persistence rejects before creating source artifacts', () async {
    final access = policy('viewer');
    addTearDown(access.dispose);
    await access.validateProject(directory);
    final persistence = JsonAudioProjectPersistence(
      requireWrite: access.requireSourceWrite,
    );
    await expectLater(
      persistence.saveProjectState(
        projectDir: directory,
        projectState: {'tempoBpm': 126},
        mode: AudioProjectSaveMode.checkpoint,
      ),
      throwsA(isA<ProjectAccessDenied>()),
    );
    await expectLater(
      const ProjectUndoHistoryStore().save(
        projectDir: directory,
        undo: [],
        redo: [],
        requireWrite: access.requireSourceWrite,
      ),
      throwsA(isA<ProjectAccessDenied>()),
    );
    await expectLater(
      const ProjectVersionStore().maybeCreateSnapshot(
        projectDir: directory,
        reason: ProjectVersionReason.manualSave,
        requireWrite: access.requireSourceWrite,
      ),
      throwsA(isA<ProjectAccessDenied>()),
    );
    expect((await directory.list().toList()).length, 1);
    expect(
      jsonDecode(await File('${directory.path}/project.json').readAsString()),
      source,
    );
  });
  test(
    'source write rechecks permission after waiting for project lock',
    () async {
      final access = policy('editor');
      addTearDown(access.dispose);
      await access.validateProject(directory);
      final entered = Completer<void>(), release = Completer<void>();
      final blocker = ProjectFileOperations.exclusive(directory, () async {
        entered.complete();
        await release.future;
      });
      await entered.future;
      final write =
          JsonAudioProjectPersistence(requireWrite: access.requireSourceWrite)
              .saveProjectState(
                projectDir: directory,
                projectState: {...source, 'tempoBpm': 126},
                mode: AudioProjectSaveMode.checkpoint,
              );
      final denied = expectLater(write, throwsA(isA<ProjectAccessDenied>()));
      auth.debugPrimeSession();
      release.complete();
      await blocker;
      await denied;
      expect(
        jsonDecode(await File('${directory.path}/project.json').readAsString()),
        source,
      );
    },
  );
  test(
    'JSON, rename and compatibility boundaries reject Viewer source writes',
    () async {
      final access = policy('viewer');
      addTearDown(access.dispose);
      await access.validateProject(directory);
      await expectLater(
        ProjectManager.writeProjectJson(directory, {
          'tempoBpm': 140,
        }, requireWrite: access.requireSourceWrite),
        throwsA(isA<ProjectAccessDenied>()),
      );
      await expectLater(
        ProjectManager.renameProject(
          directory,
          'Forbidden',
          requireWrite: access.requireSourceWrite,
        ),
        throwsA(isA<ProjectAccessDenied>()),
      );
      await expectLater(
        ProjectCompatibilityService.writeCompatibleCopy(
          projectDir: directory,
          sourceProject: source,
          artifacts: [],
          requireWrite: access.requireSourceWrite,
        ),
        throwsA(isA<ProjectAccessDenied>()),
      );
      expect(await directory.exists(), true);
      expect((await directory.list().toList()).length, 1);
      expect(
        jsonDecode(await File('${directory.path}/project.json').readAsString()),
        source,
      );
    },
  );
  test(
    'Viewer reads recovery without repairing the primary or generating history',
    () async {
      final persistence = JsonAudioProjectPersistence();
      await persistence.saveProjectState(
        projectDir: directory,
        projectState: source,
        mode: AudioProjectSaveMode.checkpoint,
      );
      final primary = File('${directory.path}/project.json');
      // Persistence stamps account provenance before creating its recovery
      // snapshot. Compare recovery with those saved bytes, not the input map.
      final saved = jsonDecode(await primary.readAsString());
      await primary.writeAsString('damaged');
      final before = await primary.stat();
      final access = policy('viewer');
      addTearDown(access.dispose);
      final recovered = await JsonAudioProjectPersistence(
        requireWrite: access.requireSourceWrite,
      ).loadProjectState(directory);
      expect(recovered.usedRecoveryBackup, true);
      expect(recovered.projectState, saved);
      expect(await primary.readAsString(), 'damaged');
      expect((await primary.stat()).modified, before.modified);
    },
  );
  test(
    'disabled autosave never queues work or repeatedly retries denial',
    () async {
      var allowed = true, saves = 0;
      final autosave = AutosaveCoordinator(
        canSave: () => allowed,
        performSave: () async {
          saves++;
        },
      );
      addTearDown(autosave.dispose);
      autosave.markDirty();
      allowed = false;
      await autosave.flush();
      autosave.schedule(debounce: Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(autosave.isDirty, isFalse);
      expect(saves, 0);
    },
  );
}
