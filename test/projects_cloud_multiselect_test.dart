import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/app_user_service.dart';
import 'package:mixroom/screens/signed_in_shell.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/helpers/cloud_project_locations.dart';
import 'package:mixroom/helpers/cloud_sync_preferences.dart';
import 'package:mixroom/widgets/cloud_project_location_picker.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cognito_auth_client.dart';
import 'package:mixroom/helpers/entitlement_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/cloud_project_asset_index.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_device_storage.dart';
import 'package:mixroom/screens/project_storage.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/providers/locale_provider.dart';
import 'package:mixroom/screens/projects.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/editor_window_drag_exclusion.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory projectRoot;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    projectRoot = await Directory.systemTemp.createTemp(
      'mixroom_cloud_multiselect_',
    );
    ProjectManager.setRootDirectoryForTesting(projectRoot);
    ProjectManager.cloudProjectSyncInFlight.value = const <String>{};
  });

  tearDown(() {
    ProjectManager.setRootDirectoryForTesting(null);
    ProjectManager.cloudProjectSyncInFlight.value = const <String>{};
    if (projectRoot.existsSync()) {
      projectRoot.deleteSync(recursive: true);
    }
  });

  for (final size in [const Size(390, 844), const Size(1280, 900)]) {
    testWidgets('main tabs retain Browse and skip redundant checks at $size', (tester) async {
      const updates = MethodChannel('dev.leanflutter.plugins/auto_updater_event');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(updates, (_) async => null);
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(updates, null));
      PackageInfo.setMockInitialValues(appName: 'Mixroom', packageName: 'mixroom',
        version: '', buildNumber: '1', buildSignature: '');
      final auth = _signedInAuth();
      ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
      final service = _FakeCloudProjectService(List.generate(24,
        (i) => _cloudProject('Song ${i.toString().padLeft(2, '0')}', ownerUserId: 'user-1')));
      addTearDown(service.close);
      final appUser = AppUserService();
      addTearDown(appUser.dispose);
      await _pumpProjects(tester, service, auth: auth, size: size,
        home: MultiProvider(providers: [
          Provider<CloudProjectService>.value(value: service),
          ChangeNotifierProvider<AppUserService>.value(value: appUser),
        ], child: const SignedInShell()));
      for (var i = 0; i < 100 && service.listProjectsCalls == 0; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await _pumpFrames(tester, frames: 2);
      }
      expect(service.listProjectsCalls, 1);
      final library = find.byWidgetPredicate((w) => w is ProjectsScreen && !w.demoOnly,
        skipOffstage: false);
      final state = tester.state(library);
      final scroll = Scrollable.of(tester.element(_cloudCard('Song 00'))).position;
      scroll.jumpTo(200);
      await _pumpFrames(tester);
      final offset = scroll.pixels;
      final calls = service.listProjectsCalls;
      void select(MixroomMainTab tab) {
        if (find.byType(MixroomMainBottomDock).evaluate().isNotEmpty) {
          tester.widget<MixroomMainBottomDock>(find.byType(MixroomMainBottomDock)).onTabSelected(tab);
        } else {
          tester.widget<MixroomMainSideRail>(find.byType(MixroomMainSideRail)).onTabSelected(tab);
        }
      }
      select(MixroomMainTab.platform);
      await _pumpFrames(tester);
      expect(tester.state(library), same(state));
      expect(service.listProjectsCalls, calls);
      select(MixroomMainTab.projects);
      await _pumpFrames(tester);
      expect(tester.state(library), same(state));
      expect(scroll.pixels, offset);
      expect(service.listProjectsCalls, calls);
      await tester.tap(find.text('Recent'));
      await _pumpFrames(tester);
      await tester.tap(find.text('Browse'));
      await _pumpFrames(tester);
      expect(service.listProjectsCalls, calls);
      // Polling stays paused while the library is hidden, then checks once on return.
      select(MixroomMainTab.platform);
      await _pumpFrames(tester);
      await tester.pump(const Duration(minutes: 3));
      expect(service.listProjectsCalls, calls);
      select(MixroomMainTab.projects);
      await _pumpFrames(tester);
      expect(service.listProjectsCalls, calls + 1);
      expect(service.legacyUploads, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('local updates retain live cloud rows and sync timestamps do not reorder downloads', (tester) async {
    final older = (await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Live title')))!;
    final newer = (await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Newer local')))!;
    final oldSource = await ProjectManager.readProjectJson(older);
    oldSource['lastOpenedAt'] = DateTime.utc(2020).millisecondsSinceEpoch;
    oldSource['cloudProjectId'] = 'Live title';
    await ProjectManager.writeProjectJson(older, oldSource);
    final newSource = await ProjectManager.readProjectJson(newer);
    newSource['lastOpenedAt'] = DateTime.utc(2021).millisecondsSinceEpoch;
    await ProjectManager.writeProjectJson(newer, newSource);
    final cached = _FakeCloudProjectService([
      _cloudProject('Cached title', ownerUserId: 'user-1', localProjectId: oldSource['projectId']),
    ]);
    addTearDown(cached.close);
    final service = _FakeCloudProjectService([
      _cloudProject('Live title', ownerUserId: 'user-1', localProjectId: oldSource['projectId']),
    ]);
    addTearDown(service.close);
    await _pumpProjects(tester, service, navigation: true,
      entitlement: _FakeEntitlementService(cached.snapshot));
    for (var i = 0; i < 100 && find.text('Cached title').evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(find.text('Cached title'), findsNothing);
    expect(tester.getTopLeft(find.text('Newer local')).dy,
      lessThan(tester.getTopLeft(find.text('Live title')).dy));
    final calls = service.listProjectsCalls;
    final pending = Completer<CloudProjectAccessSnapshot>();
    service.listing = (_) => pending.future;
    await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Added locally'));
    ProjectManager.notifyProjectLibraryChanged();
    for (var i = 0; i < 100 && service.listProjectsCalls == calls; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(service.listProjectsCalls, calls + 1);
    expect(find.text('Added locally'), findsOneWidget);
    expect(find.text('Live title'), findsOneWidget);
    expect(find.text('Cached title'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.getTopLeft(find.text('Newer local')).dy,
      lessThan(tester.getTopLeft(find.text('Live title')).dy));
    pending.complete(service.snapshot);
    await _pumpFrames(tester);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Browse merges storage copies and switches accounts without leaking cached rows', (tester) async {
    final auth = _signedInAuth();
    ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
    final local = (await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'My Song')))!;
    final source = await ProjectManager.readProjectJson(local);
    source['cloudProjectId'] = 'My Song';
    await ProjectManager.writeProjectJson(local, source);
    final service = _FakeCloudProjectService([
      _cloudProject('My Song', ownerUserId: 'user-1', localProjectId: source['projectId']),
      _cloudProject('Cloud only', ownerUserId: 'user-1'),
      _cloudProject('Someone else’s project', ownerUserId: 'user-2'),
    ]);
    addTearDown(service.close);
    await _pumpProjects(tester, service, auth: auth, navigation: true, size: const Size(390, 844));
    await tester.tap(find.text('Browse'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await _pumpFrames(tester, frames: 30);
    expect(find.text('My Song'), findsOneWidget);
    expect(find.text('Cloud only'), findsOneWidget);
    expect(find.text('Someone else’s project'), findsNothing);
    expect(find.text('Browse'), findsOneWidget);
    expect(find.byKey(const ValueKey('browse_source_menu')), findsNothing);
    _primeSignedInAuth(auth, userId: 'user-2');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await _pumpFrames(tester, frames: 30);
    expect(find.text('My Song'), findsNothing);
    expect(local.existsSync(), isTrue);
    _primeSignedInAuth(auth, userId: 'user-1');
    for (var i = 0; i < 100 && find.text('My Song').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(find.text('My Song'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(390, 844), const Size(1280, 900)]) {
    testWidgets('Browse filters personal, education and read-only studio access at $size', (tester) async {
      final auth = _signedInAuth();
      ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
      final local = (await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Local song')))!;
      ProjectManager.cloudProjectSyncInFlight.value = {await ProjectManager.ensureProjectId(local)};
      await CloudSyncPreferences.saveDefaultWorkspaceId('studio');
      final service = _FakeCloudProjectService([
        _cloudProject('Personal song', ownerUserId: 'user-1'),
        _cloudProject('Class song', ownerUserId: 'teacher', workspaceId: 'education'),
        _cloudProject('Studio song', ownerUserId: 'producer', workspaceId: 'studio', canWrite: false),
        _cloudProject('Private to another user', ownerUserId: 'user-2'),
      ])..storageLocations = [_workspaceLocation('education', 'Education', usedBytes: 256),
        _workspaceLocation('studio', 'Studio', canWrite: false, usedBytes: 1024)];
      addTearDown(service.close);
      final libraryKey = GlobalKey<ProjectsScreenState>();
      await _pumpProjects(tester, service, auth: auth, navigation: true, size: size,
        libraryKey: libraryKey);
      await tester.tap(find.text('Browse'));
      await _pumpFrames(tester);
      expect(find.text('All locations'), findsOneWidget);
      expect(find.byKey(const ValueKey('library_storage_usage')), findsNothing);
      expect(find.text('Local song'), findsOneWidget);
      expect(find.text('Class song'), findsOneWidget);
      expect(find.text('Studio song'), findsOneWidget);
      expect(find.text('Private to another user'), findsNothing);
      expect(find.descendant(of: _cloudCard('Class song'), matching: find.text('Education')), findsOneWidget);
      expect(find.descendant(of: _cloudCard('Studio song'), matching: find.text('Studio')), findsOneWidget);
      final selector = find.byWidgetPredicate((widget) => widget.key is GlobalObjectKey &&
        (widget.key! as GlobalObjectKey).value == 'library_location_selector');
      await tester.tap(selector);
      await _pumpFrames(tester);
      expect(find.text('256 B of 1.0 KB used'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('project_location_education')));
      await _pumpFrames(tester);
      expect(find.text('Class song'), findsOneWidget);
      expect(find.text('Personal song'), findsNothing);
      expect(find.text('Local song'), findsNothing);
      expect(find.text('Studio song'), findsNothing);
      expect(await CloudSyncPreferences.loadDefaultWorkspaceId(), 'studio');
      expect((await libraryKey.currentState!.chooseCreationLocation())?.workspaceId, 'education');
      expect(find.text('256 B of 1.0 KB used'), findsOneWidget);
      expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.25);
      await tester.tap(selector);
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const ValueKey('project_location_studio')));
      await _pumpFrames(tester);
      expect(find.text('Studio song'), findsOneWidget);
      expect(libraryKey.currentState!.canCreateInLocation(const CloudProjectLocation.workspace(
        workspaceId: 'studio', organizationId: 'org-studio', label: 'Studio', subtitle: '',
        canWrite: true, status: 'active')), isFalse);
      expect(find.text('Read-only • Storage full • 1.0 KB of 1.0 KB used'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('location_access_help_studio')));
      await _pumpFrames(tester);
      expect(find.text(CloudProjectLocation.pausedAccessMessage), findsOneWidget);
      expect(find.byKey(const ValueKey('project_location_studio')), findsNothing);
      Tooltip.dismissAllToolTips();
      await _pumpFrames(tester);
      expect(find.text('Class song'), findsNothing);
      await tester.tap(selector);
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const ValueKey('project_location_')));
      await _pumpFrames(tester);
      expect(find.text('Personal song'), findsOneWidget);
      expect(find.text('Local song'), findsOneWidget);
      expect(find.text('Studio song'), findsNothing);
      expect((await libraryKey.currentState!.chooseCreationLocation())?.workspaceId, '');
      await tester.tap(find.text('Recent'));
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final plan in ['free', 'studio', 'education']) {
    testWidgets('Personal local usage follows the effective $plan entitlement', (tester) async {
      final auth = _signedInAuth();
      ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
      await tester.runAsync(() async {
        for (final name in ['Cloud copy', 'Local draft']) {
          final dir = await ProjectManager.createNewProjectDir(name: name);
          final source = await ProjectManager.readProjectJson(dir);
          if (name == 'Cloud copy') {
            source['cloudProjectId'] = name;
            await ProjectManager.writeProjectJson(dir, source);
          }
          ProjectManager.cloudProjectSyncInFlight.value = {
            ...ProjectManager.cloudProjectSyncInFlight.value,
            await ProjectManager.ensureProjectId(dir),
          };
        }
      });
      final service = _FakeCloudProjectService([
        _cloudProject('Cloud copy', ownerUserId: 'user-1'),
      ])..storageLocations = [CloudProjectStorageLocation.fromJson({
        'storage_scope': 'personal', 'workspace_id': '', 'label': 'Personal',
        'plan_code': 'free', 'project_count': 1, 'project_limit': 1,
        'limit_bytes': 1024 * 1024, 'can_write': true,
      })];
      addTearDown(service.close);
      final entitlement = _FakeEntitlementService(service.snapshot,
        localPlan: EntitlementSnapshot.fromJson({'plan_code': plan}, fallbackUserId: 'user-1'));
      await _pumpProjects(tester, service, auth: auth, entitlement: entitlement,
        navigation: true, size: const Size(390, 844), textScale: 1.6);
      expect(find.textContaining('Free Cloud Projects: 1 of 1 used'), findsOneWidget);
      expect(find.textContaining('Free Local Projects: 2 of 10 used'),
        plan == 'free' ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'an already-open location picker updates when startup discovery completes',
    (tester) async {
      final service = _FakeCloudProjectService([]);
      addTearDown(service.close);
      final entitlement = _FakeEntitlementService(service.snapshot)
        ..locationsLoading = true;
      await _pumpProjects(
        tester,
        service,
        entitlement: entitlement,
        navigation: true,
        size: const Size(390, 844),
      );
      expect(find.text('Loading locations…'), findsOneWidget);
      await tester.tap(
        find.byWidgetPredicate(
          (w) =>
              w.key is GlobalObjectKey &&
              (w.key! as GlobalObjectKey).value == 'library_location_selector',
        ),
      );
      await _pumpFrames(tester);
      expect(
        find.byKey(const ValueKey('project_location_school')),
        findsNothing,
      );
      entitlement.finishLocationDiscovery();
      await _pumpFrames(tester);
      expect(find.text('Loading locations…'), findsNothing);
      expect(
        find.byKey(const ValueKey('project_location_school')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('project_location_school')));
      await _pumpFrames(tester);
      expect(find.text('Northside School'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'creation waits for location discovery instead of silently choosing Personal',
    (tester) async {
      final service = _FakeCloudProjectService([]);
      addTearDown(service.close);
      final entitlement = _FakeEntitlementService(service.snapshot)
        ..locationsLoading = true;
      CloudProjectLocation? selected;
      await _pumpProjects(
        tester,
        service,
        entitlement: entitlement,
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async {
                selected = await chooseNewProjectLocation(context, entitlement);
              },
              child: const Text('New Project'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('New Project'));
      await _pumpFrames(tester);
      expect(find.text('Loading locations…'), findsOneWidget);
      expect(selected, isNull);
      entitlement.finishLocationDiscovery();
      await _pumpFrames(tester);
      expect(
        find.byKey(const ValueKey('new_project_location_school')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('new_project_location_school')),
      );
      await _pumpFrames(tester);
      expect(selected?.workspaceId, 'school');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('unlimited workspace storage never borrows the Personal quota', (tester) async {
    final service = _FakeCloudProjectService([])..storageLocations = [
      _workspaceLocation('education', 'Education', usedBytes: 2 * 1024 * 1024, limitBytes: null)];
    addTearDown(service.close);
    await _pumpProjects(tester, service, navigation: true);
    await tester.tap(find.text('Browse'));
    await _pumpFrames(tester);
    await tester.tap(find.byWidgetPredicate((widget) => widget.key is GlobalObjectKey &&
      (widget.key! as GlobalObjectKey).value == 'library_location_selector'));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('project_location_education')));
    await _pumpFrames(tester);
    expect(find.text('2.0 MB used'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining('Storage full'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final knownFull in [true, false]) {
    testWidgets('Personal creation quota spares existing autosaves and resumes after capacity improves; known=$knownFull', (tester) async {
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => projectRoot.path);
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
      final auth = _signedInAuth();
      _primeSignedInAuth(auth, userId: 'creation-quota-$knownFull');
      ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
      await tester.runAsync(() async {
        for (var i = 0; i < 3; i++) {
          await ProjectManager.createNewProjectDir(name: 'New Personal $i');
        }
        final existing = await ProjectManager.createNewProjectDir(name: 'Existing autosave');
        final source = await ProjectManager.readProjectJson(existing);
        source.addAll({'cloudProjectId': 'existing', 'cloudAccountId': auth.signedInUser!.userId,
          'cloudDocumentRevision': 7, 'cloudChangeFingerprint': 'older-content'});
        await ProjectManager.writeProjectJson(existing, source);
        await ProjectManager.createNewProjectDir(name: 'Education autosave',
          cloudWorkspaceId: 'education', cloudOrganizationId: 'org-education');
      });
      CloudProjectStorageLocation personal(int limit) => CloudProjectStorageLocation.fromJson({
        'storage_scope': 'personal', 'workspace_id': '', 'plan_code': 'free',
        'project_count': knownFull ? 2 : 0, 'project_limit': limit, 'can_write': true,
      });
      final service = _FakeCloudProjectService([
        _cloudProject('existing', ownerUserId: auth.signedInUser!.userId, name: 'Existing autosave'),
      ])..uploadsSucceed = true
        ..personalCloudFull = true
        ..storageLocations = [personal(2), _workspaceLocation('education', 'Education')];
      addTearDown(service.close);
      await _pumpProjects(tester, service, auth: auth, navigation: true);
      final firstAttempts = knownFull ? 2 : 3;
      for (var i = 0; i < 1000; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
        await tester.pump(const Duration(milliseconds: 20));
        if (service.legacyUploads == firstAttempts && ProjectManager.cloudProjectSyncInFlight.value.isEmpty &&
            find.text('Saved on this device · Cloud project limit reached').evaluate().length == 3) break;
      }
      expect(service.uploadNames.where((n) => n.startsWith('New Personal')), hasLength(knownFull ? 0 : 1));
      expect(service.uploadNames.where((n) => n == 'Existing autosave'), hasLength(1));
      expect(service.uploadNames.where((n) => n == 'Education autosave'), hasLength(1));
      await tester.pump(const Duration(minutes: 4));
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(service.legacyUploads, firstAttempts);
      service.personalCloudFull = false;
      service.storageLocations = [personal(10), _workspaceLocation('education', 'Education')];
      ProjectManager.notifyProjectLibraryChanged();
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump(const Duration(minutes: 2));
      for (var i = 0; i < 1000; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
        await tester.pump(const Duration(milliseconds: 20));
        if (service.legacyUploads == firstAttempts + 3 && ProjectManager.cloudProjectSyncInFlight.value.isEmpty) break;
      }
      expect(service.legacyUploads, firstAttempts + 3);
      expect(service.uploadNames.where((n) => n == 'Existing autosave'), hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('studio quota changes resume a paused save without changing personal storage', (tester) async {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (call) async => projectRoot.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    final auth = _signedInAuth();
    _primeSignedInAuth(auth, userId: 'studio-quota-user');
    ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
    await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Studio draft',
      cloudWorkspaceId: 'studio', cloudOrganizationId: 'org-studio'));
    final service = _FakeCloudProjectService([])
      ..storageLocations = [_workspaceLocation('studio', 'Studio', usedBytes: 1024, limitBytes: 4096)]
      ..uploadError = const CloudProjectApiException(path: '/upload', statusCode: 403,
        body: 'quota exceeded', message: 'Full');
    addTearDown(service.close);
    await _pumpProjects(tester, service, auth: auth, navigation: true);
    await tester.tap(find.text('Browse'));
    for (var attempt = 0; attempt < 1000; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 20));
      if (service.legacyUploads == 1 && ProjectManager.cloudProjectSyncInFlight.value.isEmpty &&
          find.text('Saved on this device · Cloud storage full').evaluate().isNotEmpty) break;
    }
    expect(service.legacyUploads, 1);
    // More usage cannot repair a quota failure and must not rebuild the bundle.
    service.storageLocations = [_workspaceLocation('studio', 'Studio', usedBytes: 2048, limitBytes: 4096)];
    await tester.pump(const Duration(minutes: 2));
    ProjectManager.notifyProjectLibraryChanged();
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(service.legacyUploads, 1);
    service.storageLocations = [_workspaceLocation('studio', 'Studio', usedBytes: 0, limitBytes: 4096)];
    ProjectManager.notifyProjectLibraryChanged();
    // Finish the asynchronous listing before advancing its next retry timer.
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(minutes: 2));
    for (var attempt = 0; attempt < 1000; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 20));
      if (service.legacyUploads == 2 && ProjectManager.cloudProjectSyncInFlight.value.isEmpty) break;
    }
    expect(service.legacyUploads, 2);
    expect(ProjectManager.cloudProjectSyncInFlight.value, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final conflict in [false, true]) {
    testWidgets(
      'storage refresh does not retry a paused ${conflict ? 'conflict' : 'read-only save'}',
      (tester) async {
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          paths,
          (call) async => projectRoot.path,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            paths,
            null,
          ),
        );
        final auth = _signedInAuth();
        _primeSignedInAuth(auth, userId: 'paused-storage-$conflict');
        ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
        await tester.runAsync(() async {
          final directory = await ProjectManager.createNewProjectDir(
            name: 'Paused song',
            cloudWorkspaceId: 'studio',
            cloudOrganizationId: 'org-studio',
          );
          final source = await ProjectManager.readProjectJson(directory);
          source.addAll({
            'cloudProjectId': 'paused',
            'cloudAccountId': auth.signedInUser!.userId,
            'cloudDocumentRevision': conflict ? 6 : 7,
            'cloudChangeFingerprint': 'older-content',
          });
          await ProjectManager.writeProjectJson(directory, source);
        });
        final service =
            _FakeCloudProjectService([
                _cloudProject(
                  'paused',
                  ownerUserId: auth.signedInUser!.userId,
                  workspaceId: 'studio',
                  organizationId: 'org-studio',
                  canWrite: conflict,
                ),
              ])
              ..storageLocations = [
                _workspaceLocation(
                  'studio',
                  'Studio',
                  usedBytes: 1024,
                  limitBytes: 4096,
                ),
              ];
        addTearDown(service.close);
        final failures = <String>[];
        final previousPrint = debugPrint;
        debugPrint = (message, {wrapWidth}) {
          if (message?.startsWith('Library cloud save failed') == true) {
            failures.add(message!);
          }
        };
        addTearDown(() => debugPrint = previousPrint);
        await _pumpProjects(tester, service, auth: auth, navigation: true);
        for (var attempt = 0; attempt < 100 && failures.isEmpty; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(failures, hasLength(1));
        await tester.pump(const Duration(minutes: 2));
        service.storageLocations = [
          _workspaceLocation(
            'studio',
            'Studio',
            usedBytes: 2048,
            limitBytes: 4096,
          ),
        ];
        final listings = service.listProjectsCalls;
        ProjectManager.notifyProjectLibraryChanged();
        for (var attempt = 0; attempt < 80; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(service.listProjectsCalls, greaterThan(listings));
        expect(failures, hasLength(1));
        expect(service.legacyUploads, 0);
        if (!conflict) {
          service._projects[0] = _cloudProject(
            'paused',
            ownerUserId: auth.signedInUser!.userId,
            workspaceId: 'studio',
            organizationId: 'org-studio',
            canWrite: true,
          );
          service.uploadsSucceed = true;
          ProjectManager.notifyProjectLibraryChanged();
          for (var attempt = 0; attempt < 40; attempt++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2)),
            );
            await tester.pump(const Duration(milliseconds: 20));
          }
          await tester.pump(const Duration(minutes: 2));
          for (var attempt = 0; attempt < 200; attempt++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2)),
            );
            await tester.pump(const Duration(milliseconds: 20));
            if (service.legacyUploads == 1 &&
                ProjectManager.cloudProjectSyncInFlight.value.isEmpty) {
              break;
            }
          }
          expect(service.legacyUploads, 1);
          expect(failures, hasLength(1));
        }
        debugPrint = previousPrint;
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final preferred in ['', 'education', 'studio', 'removed', null]) {
    testWidgets('creation uses selected writable location or asks: $preferred', (tester) async {
      final service = _FakeCloudProjectService([])..storageLocations = [
        _workspaceLocation('education', 'Education'),
        _workspaceLocation('studio', 'Studio', canWrite: false)];
      addTearDown(service.close);
      final entitlement = _FakeEntitlementService(service.snapshot);
      CloudProjectLocation? selected;
      await _pumpProjects(tester, service, entitlement: entitlement,
        home: Builder(builder: (context) => TextButton(
          onPressed: () async { selected = await chooseNewProjectLocation(context, entitlement,
            preferredWorkspaceId: preferred); }, child: const Text('New'))));
      await tester.tap(find.text('New'));
      await _pumpFrames(tester);
      if (preferred == '' || preferred == 'education') {
        expect(find.text('Create project in'), findsNothing);
        expect(selected?.workspaceId, preferred);
      } else {
        expect(find.text('Create project in'), findsOneWidget);
        expect(selected, isNull);
        await tester.tap(find.byKey(const ValueKey('new_project_location_education')));
        await _pumpFrames(tester);
        expect(selected?.workspaceId, 'education');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('new project location choice includes writable workspaces and disables read-only locations', (tester) async {
    final service = _FakeCloudProjectService([])..storageLocations = [
      _workspaceLocation('education', 'Education'),
      _workspaceLocation('studio', 'Studio', canWrite: false)];
    addTearDown(service.close);
    final entitlement = _FakeEntitlementService(service.snapshot);
    CloudProjectLocation? selected;
    await _pumpProjects(tester, service, entitlement: entitlement, size: const Size(390, 700),
      textScale: 1.6, home: Builder(builder: (context) => Center(child: TextButton(
        onPressed: () async { selected = await chooseNewProjectLocation(context, entitlement); },
        child: const Text('New Project')))));
    await tester.tap(find.text('New Project'));
    await _pumpFrames(tester);
    expect(find.text('Create project in'), findsOneWidget);
    expect(tester.widget<ListTile>(find.byKey(const ValueKey('new_project_location_studio'))).enabled, false);
    await tester.tap(find.byKey(const ValueKey('location_access_help_studio')));
    await _pumpFrames(tester);
    expect(find.text(CloudProjectLocation.pausedAccessMessage), findsOneWidget);
    expect(find.text('Create project in'), findsOneWidget);
    expect(selected, isNull);
    Tooltip.dismissAllToolTips();
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('new_project_location_education')));
    await _pumpFrames(tester);
    expect(selected?.workspaceId, 'education');
    expect(selected?.organizationId, 'org-education');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final link in ['before selection', 'during confirmation', 'none']) {
    testWidgets('bulk device deletion respects cloud binding: $link', (tester) async {
      final directory = (await tester.runAsync(() async {
        final dir = await ProjectManager.createNewProjectDir(name: 'Device song');
        if (link == 'before selection') {
          final source = await ProjectManager.readProjectJson(dir);
          source['cloudProjectId'] = 'unavailable-cloud';
          await ProjectManager.writeProjectJson(dir, source);
        }
        return dir;
      }))!;
      final service = _FakeCloudProjectService([]);
      addTearDown(service.close);
      await _pumpProjects(tester, service, navigation: true);
      await tester.tap(find.text('Browse'));
      await _pumpFrames(tester);
      await tester.longPress(find.text('Device song'));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const ValueKey('projects_selection_delete')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await _pumpFrames(tester);
      if (link == 'before selection') {
        expect(find.text('Connect to the cloud before deleting this project.'), findsOneWidget);
        expect(find.byType(Dialog), findsNothing);
      } else {
        expect(find.byType(Dialog), findsOneWidget);
        if (link == 'during confirmation') {
          await tester.runAsync(() async {
            final source = await ProjectManager.readProjectJson(directory);
            source['cloudProjectId'] = 'just-synced';
            await ProjectManager.writeProjectJson(directory, source);
          });
        }
        await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('Delete')).last);
        for (var attempt = 0; attempt < 30; attempt++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await _pumpFrames(tester, frames: 2);
          if (link == 'none' && !directory.existsSync()) break;
          if (find.text('Cloud project access changed. Review your selection and try again.').evaluate().isNotEmpty) break;
        }
      }
      expect(directory.existsSync(), link != 'none');
      expect(service.deletedProjectIds, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Storage lists from metadata, but removal still verifies content', (tester) async {
    final directory = (await tester.runAsync(() async {
      final dir = await ProjectManager.createNewProjectDir(name: 'Device copy');
      await File('${dir.path}/audio/take.flac').writeAsBytes([1, 2, 3]);
      final source = await ProjectManager.readProjectJson(dir);
      final expected = sha256.convert([9, 8, 7]).toString();
      source.addAll({'libraryAccountId': 'user-1', 'cloudAccountId': 'user-1',
        'cloudProjectId': 'cloud', 'cloudPublishedName': source['name'],
        'cloudPublishedAssetsFingerprint': expected});
      source['cloudChangeFingerprint'] = ProjectCompatibilityService.cloudChangeFingerprint(source);
      await ProjectManager.writeProjectJson(dir, source);
      // A matching metadata receipt enables the list action. It cannot
      // authorize deletion when actual bytes differ from the cloud baseline.
      await (await CloudProjectAssetIndex.read(dir)).saveBaseline(expected);
      return dir;
    }))!;
    final service = _FakeCloudProjectService([_cloudProject('cloud', ownerUserId: 'user-1')]);
    final auth = _signedInAuth();
    addTearDown(service.close);
    await _pumpProjects(tester, service, auth: auth, home: const ProjectStorageScreen());
    expect(find.text('Remove from Device'), findsOneWidget);
    expect(find.text('Sync before removing from this device.'), findsNothing);
    await tester.runAsync(() async {
      final project = (await ProjectManager.listProjects()).single;
      await expectLater(removeProjectFromDevice(auth: auth, service: service,
          project: project), throwsStateError);
    });
    expect(directory.existsSync(), true);
    expect(service.deletedProjectIds, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('project menus remain available during device and cloud sync', (
    tester,
  ) async {
    final local = (await tester.runAsync(
      () => ProjectManager.createNewProjectDir(name: 'Syncing project'),
    ))!;
    final json = await ProjectManager.readProjectJson(local);
    json['cloudProjectId'] = 'syncing-cloud';
    await ProjectManager.writeProjectJson(local, json);
    final service = _FakeCloudProjectService([
      _cloudProject(
        'syncing-cloud',
        ownerUserId: 'user-1',
        localProjectId: json['projectId'] as String,
      ),
    ]);
    addTearDown(service.close);
    await _pumpProjects(tester, service);
    ProjectManager.cloudProjectSyncInFlight.value = {'syncing-cloud'};
    await _pumpFrames(tester, frames: 5);
    final deviceMenu = find.byWidgetPredicate(
      (widget) =>
          widget is GlassMenu &&
          widget.key is GlobalObjectKey &&
          (widget.key! as GlobalObjectKey).value.toString().startsWith(
            'project_actions_',
          ),
    );
    expect(deviceMenu, findsOneWidget);
    await tester.tap(deviceMenu);
    await _pumpFrames(tester, frames: 12);
    expect(find.text('Rename'), findsOneWidget);
    tester.widget<GlassMenu>(deviceMenu).controller!.close();
    await _pumpFrames(tester, frames: 12);
    await _openCloudTab(tester);
    final cloudMenu = find.descendant(
      of: _cloudCard('syncing-cloud'),
      matching: find.byType(GlassMenu),
    );
    expect(cloudMenu, findsOneWidget);
    await tester.tap(cloudMenu);
    await _pumpFrames(tester, frames: 12);
    expect(tester.widget<GlassMenu>(cloudMenu).controller!.isOpen, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  for (final source in ['Recent', 'Browse', 'Cloud']) {
    testWidgets('$source opens a local project while its cloud save holds the publication lock', (tester) async {
      final auth = _signedInAuth();
      ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
      final directory = (await tester.runAsync(() async {
        final directory = await ProjectManager.createNewProjectDir(name: 'Uploading song');
        final json = await ProjectManager.readProjectJson(directory);
        json.addAll({
          'cloudProjectId': 'uploading-cloud',
          'cloudGroupId': 'song-group',
          'cloudAccountId': 'user-1',
          'cloudDocumentRevision': 7,
        });
        await ProjectManager.writeProjectJson(directory, json);
        return directory;
      }))!;
      final json = await ProjectManager.readProjectJson(directory);
      final service = _FakeCloudProjectService([
        _cloudProject('uploading-cloud', ownerUserId: 'user-1',
          localProjectId: json['projectId'] as String,
          name: 'Uploading song', groupId: 'song-group'),
      ])..authenticated = true;
      addTearDown(service.close);
      final observer = _ProjectOpeningObserver();
      await _pumpProjects(tester, service, auth: auth, navigation: source != 'Cloud',
        navigatorObservers: [observer]);
      final release = await CloudProjectOperations.acquire('user-1', 'uploading-cloud');
      addTearDown(release);
      ProjectManager.cloudProjectSyncInFlight.value = {'uploading-cloud'};
      await _pumpFrames(tester, frames: 2);
      if (source == 'Cloud') await _openCloudTab(tester);
      if (source == 'Browse') {
        await tester.tap(find.text('Browse'));
        await _pumpFrames(tester);
      }
      // Opening must also avoid a network update check during the upload.
      final listing = Completer<CloudProjectAccessSnapshot>();
      service.listing = (_) => listing.future;
      addTearDown(() => listing.complete(service.snapshot));
      if (source == 'Cloud') {
        await tester.tap(_cloudCard('uploading-cloud'));
      } else {
        final project = find.text('Uploading song').first;
        final location = tester.getCenter(project);
        await tester.tapAt(location);
        await tester.tapAt(location);
      }
      for (var attempt = 0; attempt < 50 && observer.openedProject == null; attempt++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(observer.openedProject?.path, directory.path);
      expect(observer.openCount, 1);
      expect(ProjectManager.cloudProjectSyncInFlight.value, contains('uploading-cloud'));
      expect(find.textContaining('Try again when it completes'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('healthy project menus have no manual sync action', (tester) async {
    await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Ready to sync'));
    final service = _FakeCloudProjectService([]);
    addTearDown(service.close);
    await _pumpProjects(tester, service);
    final menu = find.byWidgetPredicate((widget) => widget is GlassMenu &&
        widget.key is GlobalObjectKey &&
        (widget.key! as GlobalObjectKey).value.toString().startsWith('project_actions_'));
    await tester.tap(menu);
    await _pumpFrames(tester);
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Version History'), findsOneWidget);
    expect(find.text('Sync Now'), findsNothing);
    expect(find.text('Sync to Cloud'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Save project to'), findsNothing);
    expect(service.legacyUploads, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final cloudAhead in [false, true]) {
    testWidgets(
      'login leaves unchanged projects quiet; cloud ahead=$cloudAhead',
      (tester) async {
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          paths,
          (call) async => projectRoot.path,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            paths,
            null,
          ),
        );
        final auth = _signedInAuth();
        _primeSignedInAuth(auth, userId: 'quiet-startup-$cloudAhead');
        ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
        final directory = (await tester.runAsync(() async {
          final directory = await ProjectManager.createNewProjectDir(
            name: 'Quiet song',
          );
          final source = await ProjectManager.readProjectJson(directory);
          final assets = await CloudProjectAssetIndex.read(directory);
          final digest = await assets.fingerprint();
          source.addAll({
            'cloudProjectId': 'Quiet song',
            'cloudAccountId': auth.signedInUser!.userId,
            'cloudDocumentRevision': cloudAhead ? 6 : 7,
            'cloudPublishedName': 'Quiet song',
            'cloudPublishedAssetsFingerprint': digest,
          });
          source['cloudChangeFingerprint'] =
              ProjectCompatibilityService.cloudChangeFingerprint(source);
          await ProjectManager.writeProjectJson(directory, source);
          // Exercise quiet repair as well as a newer cloud version with no device edits.
          if (cloudAhead) await assets.saveBaseline(digest);
          return directory;
        }))!;
        final service = _FakeCloudProjectService([
          _cloudProject('Quiet song', ownerUserId: auth.signedInUser!.userId),
        ]);
        addTearDown(service.close);
        final activity = <Set<String>>[];
        void observe() =>
            activity.add(Set.of(ProjectManager.cloudProjectSyncInFlight.value));
        ProjectManager.cloudProjectSyncInFlight.addListener(observe);
        addTearDown(
          () => ProjectManager.cloudProjectSyncInFlight.removeListener(observe),
        );
        await _pumpProjects(tester, service, auth: auth, navigation: true);
        for (
          var i = 0;
          i < 500 && !File('${directory.path}/.cloud-assets.json').existsSync();
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await _pumpFrames(tester, frames: 2);
        }
        expect(File('${directory.path}/.cloud-assets.json').existsSync(), true);
        expect(service.legacyUploads, 0);
        expect(activity, isEmpty);
        expect(find.text('Saving to cloud…'), findsNothing);
        expect(find.text('Choose a version'), findsNothing);
        expect(
          find.text(cloudAhead ? 'Cloud update available' : 'Saved to cloud'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'new Personal and Education projects stay visible after editor saves with Personal cloud full',
    (tester) async {
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        paths,
        (call) async => projectRoot.path,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          paths,
          null,
        ),
      );
      final auth = _signedInAuth();
      _primeSignedInAuth(auth, userId: 'free-personal-and-school');
      ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
      await tester.runAsync(() async {
        for (final workspace in ['', 'education']) {
          final directory = await ProjectManager.createNewProjectDir(
            name: workspace.isEmpty ? 'Personal draft' : 'Academy draft',
            cloudWorkspaceId: workspace,
            cloudOrganizationId: workspace.isEmpty ? '' : 'org-education',
          );
          final snapshot = await ProjectManager.readProjectJson(directory);
          snapshot.remove('libraryAccountId');
          await JsonAudioProjectPersistence().saveProjectState(
            projectDir: directory,
            projectState: snapshot,
            mode: AudioProjectSaveMode.checkpoint,
          );
        }
      });
      final service =
          _FakeCloudProjectService([
              _cloudProject(
                'Existing Personal song',
                ownerUserId: auth.signedInUser!.userId,
              ),
            ])
            ..uploadsSucceed = true
            ..personalCloudFull = true
            ..storageLocations = [
              CloudProjectStorageLocation.fromJson({
                'storage_scope': 'personal',
                'workspace_id': '',
                'label': 'Personal',
                'plan_code': 'free',
                'project_count': 1,
                'project_limit': 1,
                'used_bytes': 0,
                'can_write': true,
              }),
              _workspaceLocation(
                'education',
                'Andrew Test Academy',
                limitBytes: null,
              ),
            ];
      addTearDown(service.close);
      final entitlement = _FakeEntitlementService(
        service.snapshot,
        localPlan: EntitlementSnapshot.fromJson({
          'plan_code': 'education',
        }, fallbackUserId: auth.signedInUser!.userId),
      );
      await _pumpProjects(
        tester,
        service,
        auth: auth,
        entitlement: entitlement,
        navigation: true,
      );
      for (
        var i = 0;
        i < 300 &&
            (service.legacyUploads < 1 ||
                ProjectManager.cloudProjectSyncInFlight.value.isNotEmpty);
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await _pumpFrames(tester, frames: 2);
      }
      await _pumpFrames(tester, frames: 20);
      expect(service.uploadWorkspaceAttempts, ['education']);
      expect(
        service.snapshot.cloudProjects
            .where((project) => project.workspaceId == 'education')
            .single
            .name,
        'Academy draft',
      );
      expect(find.text('Personal draft'), findsOneWidget);
      expect(find.text('Academy draft'), findsOneWidget);
      Future<void> selectLocation(String workspace) async {
        await tester.tap(
          find.byWidgetPredicate(
            (widget) =>
                widget.key is GlobalObjectKey &&
                (widget.key! as GlobalObjectKey).value ==
                    'library_location_selector',
          ),
        );
        await _pumpFrames(tester);
        await tester.tap(find.byKey(ValueKey('project_location_$workspace')));
        await _pumpFrames(tester);
      }

      await selectLocation('');
      expect(find.text('Personal draft'), findsOneWidget);
      expect(find.text('Academy draft'), findsNothing);
      await selectLocation('education');
      expect(find.text('Academy draft'), findsOneWidget);
      expect(find.text('Personal draft'), findsNothing);
      expect(
        (await tester.runAsync(() => ProjectManager.listProjects()))!,
        hasLength(2),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a local save race stays pending and recovers automatically without a failure message', (tester) async {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => projectRoot.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    final auth = _signedInAuth();
    ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
    await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Settling song',
      cloudWorkspaceId: 'academy', cloudOrganizationId: 'org-academy'));
    final service = _FakeCloudProjectService([])..uploadError = const CloudDownloadException(
      'LOCAL_WORK_CHANGED', 'The project changed. Reopen it before syncing.');
    addTearDown(service.close);
    final failures = <String>[];
    final previousPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('Library cloud save failed') == true) failures.add(message!);
    };
    addTearDown(() => debugPrint = previousPrint);
    await _pumpProjects(tester, service, auth: auth, navigation: true);
    await tester.tap(find.text('Browse'));
    for (var i = 0; i < 100 && find.text('Saved on this device · Cloud save pending').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(find.text('Saved on this device · Cloud save pending'), findsOneWidget);
    expect(find.text('Sync failed · Retry'), findsNothing);
    expect(failures, isEmpty);
    service.uploadsSucceed = true;
    await tester.pump(const Duration(minutes: 2));
    for (var i = 0; i < 200 && find.text('Saved to cloud').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(service.legacyUploads, 2);
    expect(find.text('Saved to cloud'), findsOneWidget);
    expect(find.text('Saved on this device · Cloud save pending'), findsNothing);
    expect(failures, isEmpty);
    debugPrint = previousPrint;
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('a successful editor save clears a stale library pending status', (tester) async {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => projectRoot.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    final auth = _signedInAuth();
    ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
    final directory = (await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Recovered song')))!;
    final service = _FakeCloudProjectService([]);
    addTearDown(service.close);
    await _pumpProjects(tester, service, auth: auth, navigation: true);
    await tester.tap(find.text('Browse'));
    for (var i = 0; i < 500 && find.text('Saved on this device · Cloud save pending').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(find.text('Saved on this device · Cloud save pending'), findsOneWidget,
      reason: 'uploads=${service.legacyUploads}, listings=${service.listProjectsCalls}, '
        'syncs=${ProjectManager.cloudProjectSyncInFlight.value}, '
        'texts=${tester.widgetList<Text>(find.byType(Text)).map((w) => w.data).toList()}');
    await tester.runAsync(() async {
      final json = await ProjectManager.readProjectJson(directory);
      final assets = await CloudProjectAssetIndex.read(directory);
      final digest = await assets.fingerprint();
      await assets.saveBaseline(digest);
      json.addAll({'cloudProjectId': 'recovered-cloud', 'cloudAccountId': 'user-1',
        'cloudDocumentRevision': 7, 'cloudPublishedName': json['name'],
        'cloudPublishedAssetsFingerprint': digest});
      json['cloudChangeFingerprint'] = ProjectCompatibilityService.cloudChangeFingerprint(json);
      await ProjectManager.writeProjectJson(directory, json);
      service._projects.add(_cloudProject('recovered-cloud', ownerUserId: 'user-1',
        localProjectId: json['projectId'] as String, name: 'Recovered song'));
      ProjectManager.notifyProjectLibraryChanged();
    });
    for (var i = 0; i < 100 && find.text('Saved to cloud').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(find.text('Saved to cloud'), findsOneWidget);
    expect(find.text('Saved on this device · Cloud save pending'), findsNothing);
    expect(service.legacyUploads, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed automatic saves expose Retry without a destination prompt', (tester) async {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (call) async => projectRoot.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    final auth = _signedInAuth();
    _primeSignedInAuth(auth, userId: 'retry-user');
    ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
    await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Retry song'));
    final service = _FakeCloudProjectService([]);
    addTearDown(service.close);
    await _pumpProjects(tester, service, auth: auth, navigation: true);
    await tester.tap(find.text('Browse'));
    for (var attempt = 0; attempt < 100 && find.text('Saved on this device · Cloud save pending').evaluate().isEmpty; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(service.legacyUploads, 1);
    for (var attempt = 0; attempt < 50; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await _pumpFrames(tester, frames: 2);
    }
    final menu = find.byWidgetPredicate((widget) => widget is GlassMenu &&
        widget.key is GlobalObjectKey &&
        (widget.key! as GlobalObjectKey).value.toString().startsWith('project_actions_'));
    await tester.tap(menu);
    await _pumpFrames(tester);
    expect(find.text('Sync Now'), findsNothing);
    await tester.tap(find.text('Retry'));
    for (var attempt = 0; attempt < 100 && service.legacyUploads < 2; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(service.legacyUploads, 2);
    for (var attempt = 0; attempt < 1000 && ProjectManager.cloudProjectSyncInFlight.value.isNotEmpty; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ProjectManager.cloudProjectSyncInFlight.value, isEmpty);
    expect(find.text('Save project to'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final permanent in [false, true]) {
    testWidgets(
      'pending saves retry offscreen without listing; permanent=$permanent',
      (tester) async {
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          paths,
          (call) async => projectRoot.path,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            paths,
            null,
          ),
        );
        final auth = _signedInAuth();
        _primeSignedInAuth(auth, userId: 'background-retry-$permanent');
        ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
        await tester.runAsync(
          () => ProjectManager.createNewProjectDir(name: 'Pending song'),
        );
        final service = _FakeCloudProjectService([])
          ..uploadError = CloudProjectApiException(
            path: '/upload',
            statusCode: permanent ? 403 : 503,
            body: permanent ? 'quota exceeded' : 'temporarily unavailable',
            message: 'Save failed',
          );
        addTearDown(service.close);
        final active = ValueNotifier(true);
        addTearDown(active.dispose);
        await _pumpProjects(
          tester,
          service,
          auth: auth,
          home: ValueListenableBuilder<bool>(
            valueListenable: active,
            builder: (context, isActive, _) => ProjectsScreen(
              isActive: isActive,
              libraryNavigationEnabled: true,
              hideDemoProjects: true,
              cloudProjectService: service,
            ),
          ),
        );
        for (
          var i = 0;
          i < 1000 &&
              (service.legacyUploads == 0 ||
                  ProjectManager.cloudProjectSyncInFlight.value.isNotEmpty);
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await _pumpFrames(tester, frames: 2);
        }
        expect(service.legacyUploads, 1);
        expect(find.text(permanent ? 'Saved on this device · Cloud storage full' : 'Saved on this device · Cloud save pending'), findsOneWidget);
        active.value = false;
        await _pumpFrames(tester);
        final listings = service.listProjectsCalls;
        service.uploadsSucceed = true;
        await tester.pump(const Duration(minutes: 2));
        for (var i = 0; i < 100; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await _pumpFrames(tester, frames: 2);
          if (service.legacyUploads == 2 &&
              ProjectManager.cloudProjectSyncInFlight.value.isEmpty) {
            break;
          }
        }
        expect(service.legacyUploads, permanent ? 1 : 2);
        expect(service.listProjectsCalls, listings);
        if (!permanent) {
          final synced = (await tester.runAsync(
            () => ProjectManager.listProjects(),
          ))!.single;
          expect(
            await tester.runAsync(
              () => hasUnsyncedDeviceChanges(
                synced,
                'background-retry-$permanent',
                verifyAssetContents: false,
              ),
            ),
            false,
          );
          await tester.pump(const Duration(minutes: 4));
          await _pumpFrames(tester);
          expect(service.legacyUploads, 2);
          expect(service.listProjectsCalls, listings);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('permanent failures pause passive retries and batch five saves into one listing', (tester) async {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (call) async => projectRoot.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    final auth = _signedInAuth();
    _primeSignedInAuth(auth, userId: 'quota-user');
    ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
    await tester.runAsync(() async {
      for (var i = 0; i < 5; i++) {
        await ProjectManager.createNewProjectDir(name: 'Quota song $i');
      }
    });
    final service = _FakeCloudProjectService([])..uploadError = const CloudProjectApiException(
      path: '/upload', statusCode: 403, body: 'quota exceeded', message: 'Full');
    addTearDown(service.close);
    await _pumpProjects(tester, service, auth: auth, navigation: true);
    await tester.tap(find.text('Browse'));
    for (var attempt = 0; attempt < 1500; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 20));
      if (service.legacyUploads == 5 && service.listProjectsCalls > (service.listingsAtFirstUpload ?? 0) &&
          ProjectManager.cloudProjectSyncInFlight.value.isEmpty) break;
    }
    expect(service.legacyUploads, 5);
    expect(service.listProjectsCalls - service.listingsAtFirstUpload!, 1);
    // Advance the periodic retry and its cooldown without waiting in real time.
    await tester.pump(const Duration(minutes: 2));
    for (var attempt = 0; attempt < 30; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(service.legacyUploads, 5);
    // A quota failure needs more capacity, so the menu must not suggest Retry.
    final menu = find.byWidgetPredicate((widget) => widget is GlassMenu &&
        widget.key is GlobalObjectKey &&
        (widget.key! as GlobalObjectKey).value.toString().startsWith('project_actions_'));
    await tester.tap(menu.first);
    await _pumpFrames(tester);
    expect(find.text('Retry'), findsNothing);
    expect(service.legacyUploads, 5);
    expect(find.text('Sync failed · Retry'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (code, onDevice, inCloud, saving) in [
    ('en', 'Saved on this device', 'Saved to cloud', 'Saving to cloud…'),
    ('ko', '이 기기에 저장됨', '클라우드에 저장됨', '클라우드에 저장 중…'),
    ('ja', 'このデバイスに保存済み', 'クラウドに保存済み', 'クラウドに保存中…'),
  ]) {
    testWidgets('save status is explicit and localized in $code', (tester) async {
      await tester.runAsync(() async {
        await ProjectManager.createNewProjectDir(name: 'Device draft');
        final dir = await ProjectManager.createNewProjectDir(name: 'Cloud song');
        final source = await ProjectManager.readProjectJson(dir);
        source.addAll({'cloudProjectId': 'cloud', 'cloudAccountId': 'user-1',
          'cloudDocumentRevision': 7, 'cloudPublishedName': source['name']});
        source['cloudChangeFingerprint'] = ProjectCompatibilityService.cloudChangeFingerprint(source);
        await ProjectManager.writeProjectJson(dir, source);
      });
      final service = _FakeCloudProjectService([_cloudProject('cloud', ownerUserId: 'user-1')]);
      addTearDown(service.close);
      await _pumpProjects(tester, service, navigation: true, appLocale: Locale(code),
        size: const Size(390, 844), textScale: 1.6);
      for (var i = 0; i < 100 && find.text(inCloud).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await _pumpFrames(tester, frames: 2);
      }
      await _pumpFrames(tester);
      expect(find.text(onDevice), findsOneWidget);
      expect(find.text(inCloud), findsOneWidget);
      ProjectManager.cloudProjectSyncInFlight.value = {'cloud'};
      await _pumpFrames(tester);
      expect(find.text(saving), findsOneWidget);
      expect(find.text(inCloud), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('diverged projects expose Choose a version instead of manual sync', (tester) async {
    final directory = (await tester.runAsync(() async {
      final dir = await ProjectManager.createNewProjectDir(name: 'Review song');
      final source = await ProjectManager.readProjectJson(dir);
      source.addAll({'cloudProjectId': 'cloud', 'cloudAccountId': 'user-1',
        'cloudDocumentRevision': 6, 'cloudChangeFingerprint': 'older-content'});
      await ProjectManager.writeProjectJson(dir, source);
      return dir;
    }))!;
    final service = _FakeCloudProjectService([_cloudProject('cloud', ownerUserId: 'user-1')]);
    addTearDown(service.close);
    await _pumpProjects(tester, service, navigation: true);
    await tester.tap(find.text('Browse'));
    await _pumpFrames(tester);
    await tester.tap(_cloudMenuButton('cloud'));
    await _pumpFrames(tester);
    expect(find.widgetWithText(GlassMenuItem, 'Choose a version'), findsOneWidget);
    expect(find.text('Sync Now'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(directory.existsSync(), true);
    expect(service.legacyUploads, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpFrames(tester);
    await tester.tap(find.text('Choose a version'));
    for (var i = 0; i < 100 && find.text('Project versions differ').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(find.text('Project versions differ'), findsOneWidget);
    expect(find.text('This project changed on this device and in the cloud.'), findsOneWidget);
    expect(find.text('Keep both'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('conflict Save a copy starts opening before the delayed library refresh', (tester) async {
    final auth = _signedInAuth();
    _primeSignedInAuth(auth, userId: 'copy-user');
    ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
    final original = (await tester.runAsync(() async {
      final dir = await ProjectManager.createNewProjectDir(name: 'Conflict song');
      final source = await ProjectManager.readProjectJson(dir);
      source.addAll({'cloudProjectId': 'cloud', 'cloudAccountId': 'copy-user',
        'cloudGroupId': 'group', 'cloudDocumentRevision': 6,
        'cloudChangeFingerprint': 'older-content'});
      await ProjectManager.writeProjectJson(dir, source);
      return dir;
    }))!;
    final service = _FakeCloudProjectService([_cloudProject('cloud', ownerUserId: 'copy-user', groupId: 'group')]);
    addTearDown(service.close);
    await _pumpProjects(tester, service, auth: auth, navigation: true);
    await tester.tap(find.text('Browse'));
    await _pumpFrames(tester);
    await tester.tap(_cloudMenuButton('cloud'));
    await _pumpFrames(tester);
    await tester.tap(find.widgetWithText(GlassMenuItem, 'Choose a version'));
    await _pumpFrames(tester);
    await tester.tap(find.text('Save a copy'));
    for (var attempt = 0; attempt < 1000 && find.text('Opening project…').evaluate().isEmpty; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('Opening project…'), findsOneWidget);
    final projects = (await tester.runAsync(ProjectManager.listProjects))!;
    expect(projects, hasLength(2));
    final copy = projects.singleWhere((project) => project.dir.path != original.path);
    expect(copy.libraryAccountId, 'copy-user');
    expect(copy.cloudProjectId, isNull);
    expect(original.existsSync(), true);
    // Stop at navigation preparation before starting the native audio engine.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  for (final action in ['Rename', 'Delete']) {
    for (final duringDialog in [false, true]) {
      testWidgets(
        '$action cannot change a syncing directory, sync starts during dialog=$duringDialog',
        (tester) async {
          final local = (await tester.runAsync(
            () => ProjectManager.createNewProjectDir(name: 'Safe during sync'),
          ))!;
          final original = await ProjectManager.readProjectJson(local);
          final service = _FakeCloudProjectService([]);
          addTearDown(service.close);
          await _pumpProjects(tester, service);
          if (!duringDialog)
            ProjectManager.cloudProjectSyncInFlight.value = {
              original['projectId'] as String,
            };
          await _pumpFrames(tester, frames: 5);
          final menu = find.byWidgetPredicate(
            (widget) =>
                widget is GlassMenu &&
                widget.key is GlobalObjectKey &&
                (widget.key! as GlobalObjectKey).value.toString().startsWith(
                  'project_actions_',
                ),
          );
          await tester.tap(menu);
          await _pumpFrames(tester, frames: 12);
          await tester.tap(find.text(action == 'Delete' ? 'Delete Project' : action));
          if (duringDialog) {
            final dialog = find.byKey(
              ValueKey(
                action == 'Rename'
                    ? 'projects_rename_dialog'
                    : 'projects_delete_dialog',
              ),
            );
            for (var n = 0; n < 30 && dialog.evaluate().isEmpty; n++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 10)),
              );
              await _pumpFrames(tester, frames: 2);
            }
            expect(dialog, findsOneWidget);
            ProjectManager.cloudProjectSyncInFlight.value = {
              original['projectId'] as String,
            };
            if (action == 'Rename') {
              await tester.enterText(
                find.byKey(const ValueKey('projects_rename_field')),
                'Changed',
              );
            }
            await tester.tap(
              find.byKey(
                ValueKey(
                  action == 'Rename'
                      ? 'projects_rename_save'
                      : 'projects_delete_confirm',
                ),
              ),
            );
          }
          final warning = find.text(
            'Please wait for this cloud project to finish syncing.',
          );
          for (var n = 0; n < 30 && warning.evaluate().isEmpty; n++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await _pumpFrames(tester, frames: 2);
          }
          expect(warning, findsOneWidget);
          expect(local.existsSync(), isTrue);
          expect(await ProjectManager.readProjectJson(local), original);
          await _pumpFrames(tester, frames: 12);
          await tester.pumpWidget(const SizedBox.shrink());
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  testWidgets(
    'sync starting in the duplicate-name popup preserves both projects',
    (tester) async {
      final source = (await tester.runAsync(
        () => ProjectManager.createNewProjectDir(name: 'Current'),
      ))!;
      await tester.runAsync(
        () => ProjectManager.createNewProjectDir(name: 'Taken'),
      );
      final original = await ProjectManager.readProjectJson(source);
      final service = _FakeCloudProjectService([]);
      addTearDown(service.close);
      await _pumpProjects(tester, service);
      final card = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.identifier ==
                'device_project_${original['projectId']}',
      );
      final menu = find.descendant(of: card, matching: find.byType(GlassMenu));
      await tester.tap(menu);
      await _pumpFrames(tester, frames: 12);
      await tester.tap(find.text('Rename'));
      final dialog = find.byKey(const ValueKey('projects_rename_dialog'));
      for (var n = 0; n < 30 && dialog.evaluate().isEmpty; n++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await _pumpFrames(tester, frames: 2);
      }
      await tester.enterText(
        find.byKey(const ValueKey('projects_rename_field')),
        'Taken',
      );
      await tester.tap(find.byKey(const ValueKey('projects_rename_save')));
      final conflict = find.text('Save as “Taken #1” instead?');
      for (var n = 0; n < 30 && conflict.evaluate().isEmpty; n++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await _pumpFrames(tester, frames: 2);
      }
      expect(conflict, findsOneWidget);
      ProjectManager.cloudProjectSyncInFlight.value = {
        original['projectId'] as String,
      };
      await tester.tap(find.text('Save Anyway'));
      for (
        var n = 0;
        n < 30 &&
            find
                .text('Please wait for this cloud project to finish syncing.')
                .evaluate()
                .isEmpty;
        n++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await _pumpFrames(tester, frames: 2);
      }
      expect(
        find.text('Please wait for this cloud project to finish syncing.'),
        findsOneWidget,
      );
      expect(await ProjectManager.readProjectJson(source), original);
      expect(
        (await ProjectManager.listProjects()).map((project) => project.name),
        unorderedEquals(['Current', 'Taken']),
      );
      await _pumpFrames(tester, frames: 12);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('account switching clears cloud rows and ignores the old pending list', (tester) async {
    final service = _FakeCloudProjectService([
      _cloudProject('previous-account-project', ownerUserId: 'user-1'),
    ]);
    addTearDown(service.close);
    final auth = _signedInAuth();
    final empty = CloudProjectAccessSnapshot.fromJson({'cloud_projects': []});
    await _pumpProjects(tester, service, auth: auth,
        entitlement: _FakeEntitlementService(empty));
    await _openCloudTab(tester);
    expect(_cloudCard('previous-account-project'), findsOneWidget);
    final response = Completer<CloudProjectAccessSnapshot>();
    var entered = false;
    service.listing = (account) {
      if (account.signedInUser?.userId != 'user-1') return Future.value(empty);
      entered = true;
      return response.future;
    };
    ProjectManager.notifyProjectLibraryChanged();
    for (var i = 0; i < 30 && !entered; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(entered, true);
    _primeSignedInAuth(auth, userId: 'user-2');
    response.complete(service.snapshot);
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _pumpFrames(tester, frames: 2);
    }
    expect(_cloudCard('previous-account-project'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('corrupt recipient recovery cannot hide ordinary local projects', (tester) async {
    await tester.runAsync(() async {
      await ProjectManager.createNewProjectDir(name: 'Ordinary local project');
      final registry = File('${SharedCloudCachePaths.container(projectRoot).path}/.access_v1.json');
      await registry.parent.create(recursive: true);
      await registry.writeAsString('invalid registry');
    });
    final service = _FakeCloudProjectService([]);
    addTearDown(service.close);
    await _pumpProjects(tester, service);
    for (var attempt = 0; attempt < 20 && find.text('Ordinary local project').evaluate().isEmpty; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Ordinary local project'), findsOneWidget);
    expect(find.text('Shared device recovery needs attention. Its files are kept.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('phone local-only Library renders when Cloud is disabled', (
    tester,
  ) async {
    final service = _FakeCloudProjectService([]);
    addTearDown(service.close);
    await _pumpProjects(
      tester,
      service,
      size: const Size(390, 844),
      entitlement: _FakeEntitlementService(
        service.snapshot,
        cloudProjectsEnabled: false,
      ),
    );
    expect(find.text('On Device'), findsOneWidget);
    expect(find.text('Cloud'), findsNothing);
    expect(find.text('Demo Projects'), findsNothing);
    expect(find.byKey(const ValueKey('project-tools-button')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('projects_selection_toggle')),
      findsOneWidget,
    );
    expect(service.listProjectsCalls, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'grouped owner open uses the gated path despite legacy writes being blocked',
    (tester) async {
      final service = _FakeCloudProjectService([
        _cloudProject(
          'owner-group',
          ownerUserId: 'user-1',
          canWrite: false,
          groupId: 'owner-group',
        ),
      ])..authenticated = true;
      addTearDown(service.close);
      await _pumpProjects(tester, service);
      await _openCloudTab(tester);
      expect(find.text('Cloud updates paused'), findsOneWidget);
      expect(find.text('Read-only'), findsNothing);
      await tester.tap(_cloudCard('owner-group'));
      await _pumpFrames(tester, frames: 20);
      expect(service.downloadedProjectIds, ['owner-group']);
      expect(
        find.textContaining(
          'Authenticated cloud downloads are temporarily disabled.',
        ),
        findsOneWidget,
      );
      expect(await ProjectManager.listProjects(), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Library toolbar and sort menu stay out of native window dragging',
    (tester) async {
      const channel = MethodChannel('mixroom/editor_window_controls');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      });
      final service = _FakeCloudProjectService([]);
      addTearDown(service.close);
      await _pumpProjects(tester, service, size: const Size(1180, 720));
      List<Rect> exclusions() =>
          calls.where((call) => call.method == 'dragExclusions').isEmpty
          ? []
          : [
              for (final item
                  in calls
                          .lastWhere((call) => call.method == 'dragExclusions')
                          .arguments
                      as List)
                Rect.fromLTWH(
                  item['x'],
                  item['y'],
                  item['width'],
                  item['height'],
                ),
            ];
      bool protected(Offset point) =>
          exclusions().any((rect) => rect.inflate(2).contains(point));
      final tools = find.byKey(const ValueKey('project-tools-button'));
      final segments = find.byType(MixroomShellSegmentedControl<int>);
      final select = find.byKey(const ValueKey('projects_selection_toggle'));
      for (final target in [tools, segments, select]) {
        final bounds = tester.getRect(target);
        expect(bounds.top, lessThan(34));
        expect(
          protected(Offset(bounds.center.dx, bounds.top + 4)),
          isTrue,
          reason:
              'The upper part of each control must receive clicks, not drag',
        );
      }
      expect(
        protected(Offset(tester.getCenter(tools).dx, 4)),
        isFalse,
        reason: 'Empty titlebar space still permits native window dragging',
      );
      final toolsBounds = tester.getRect(tools);
      await tester.tapAt(Offset(toolsBounds.center.dx, toolsBounds.top + 4));
      await _pumpFrames(tester, frames: 20);
      final menuItem = tester.getRect(
        find.byKey(const ValueKey('project-sort-recent')),
      );
      if (menuItem.top < 34) {
        expect(
          protected(Offset(menuItem.center.dx, menuItem.top + 1)),
          isTrue,
          reason: 'The expanded sort menu is not empty window chrome',
        );
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final selectBounds = tester.getRect(select);
      await tester.tapAt(Offset(selectBounds.center.dx, selectBounds.top + 4));
      await _pumpFrames(tester);
      expect(
        find.byKey(const ValueKey('projects_selection_cancel')),
        findsOneWidget,
      );

      // Switching to another route must replace, not retain, Library exclusions.
      await tester.pumpWidget(
        const MaterialApp(
          home: Stack(
            children: [
              Positioned(
                left: 70,
                top: 12,
                child: EditorWindowDragExclusion(
                  child: SizedBox(width: 40, height: 40),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(exclusions(), [const Rect.fromLTWH(70, 12, 40, 40)]);
      await _pumpProjects(tester, service, size: const Size(1180, 720));
      expect(protected(Offset(tester.getCenter(tools).dx, 18)), isTrue);
      expect(
        exclusions(),
        isNot(contains(const Rect.fromLTWH(70, 12, 40, 40))),
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final (navigation, downloaded) in [(true, false), (true, true), (false, true)]) {
  testWidgets('desktop right-click preserves project options; Browse $navigation downloaded $downloaded', (
    tester,
  ) async {
    PlatformCapabilities.debugResetForCurrentPlatform();
    addTearDown(PlatformCapabilities.debugResetForCurrentPlatform);
    if (downloaded) {
      await tester.runAsync(() async {
        final dir = await ProjectManager.createNewProjectDir(name: 'owner-a');
        final source = await ProjectManager.readProjectJson(dir);
        source['cloudProjectId'] = 'owner-a';
        await ProjectManager.writeProjectJson(dir, source);
      });
    }
    final service = _FakeCloudProjectService([
      _cloudProject('owner-a', ownerUserId: 'user-1'),
    ]);
    addTearDown(service.close);
    await _pumpProjects(tester, service, navigation: navigation, size: const Size(1280, 900));
    if (!navigation) await _openCloudTab(tester);
    for (var i = 0; i < 100 && service.listProjectsCalls == 0; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _pumpFrames(tester, frames: 2);
    }
    final card = _cloudCard('owner-a');
    await tester.ensureVisible(card);
    final menu = tester.widget<GlassMenu>(
      find.descendant(of: card, matching: find.byType(GlassMenu)),
    );
    final position = tester.getTopLeft(card) + const Offset(50, 30);
    await tester.tapAt(position,
      kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await _pumpFrames(tester, frames: 20);
    expect(menu.controller!.isOpen, isTrue);
    expect(find.text('Project Info'), findsOneWidget);
    final actions = menu.items.whereType<GlassMenuItem>().toList();
    expect(actions.last.title, 'Delete Project');
    expect(actions.last.isDestructive, isTrue);
    expect(actions.last.titleStyle?.color, const Color(0xFFFF9B9B));
    expect(actions.last.iconColor, const Color(0xFFFF9B9B));
    if (downloaded) {
      for (final label in ['Rename', 'Duplicate', 'Version History',
          'Save (.mixroom)', 'Share (.mixroom)', 'Export to Audio']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(tester.getTopLeft(find.text('Delete Project')).dy,
        greaterThan(tester.getTopLeft(find.text('Export to Audio')).dy));
    }
    expect(tester.getTopLeft(find.text('Project Info')).dx,
      allOf(greaterThanOrEqualTo(position.dx), lessThan(position.dx + 100)));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu.controller!.isOpen, isFalse);
    if (downloaded) {
      await tester.tapAt(position, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await _pumpFrames(tester);
      await tester.tap(find.text('Delete Project'));
      await _pumpFrames(tester);
      expect(find.textContaining('will be deleted from your library and cloud across devices.'), findsOneWidget);
      expect(service.deletedProjectIds, isEmpty);
      await tester.tap(find.text('Cancel'));
      await _pumpFrames(tester);
    }
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  }

  for (final reduced in [false, true]) {
    testWidgets(
      'Project sort and card menus escape and reopen; reduced motion $reduced',
      (tester) async {
        final service = _FakeCloudProjectService([
          _cloudProject('owner-a', ownerUserId: 'user-1'),
        ]);
        addTearDown(service.close);
        await _pumpProjects(tester, service, reducedMotion: reduced);
        final sortMenuFinder = find.ancestor(
          of: find.byKey(const ValueKey('project-tools-button')),
          matching: find.byType(GlassMenu),
        );
        expect(sortMenuFinder, findsOneWidget);
        final sortMenu = tester.widget<GlassMenu>(sortMenuFinder);
        expect(sortMenu.stretch, reduced ? 0 : 0.5);
        expect(sortMenu.interactionScale, reduced ? 1 : 1.02);
        await tester.tap(find.byKey(const ValueKey('project-tools-button')));
        await _pumpFrames(tester, frames: 20);
        expect(sortMenu.controller!.isOpen, isTrue);
        expect(find.text('Sort alphabetically'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(sortMenu.controller!.isOpen, isFalse);
        await tester.tap(find.byKey(const ValueKey('project-tools-button')));
        await _pumpFrames(tester, frames: 20);
        expect(sortMenu.controller!.isOpen, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(sortMenu.controller!.isOpen, isFalse);

        await _openCloudTab(tester);
        final card = _cloudCard('owner-a');
        await tester.ensureVisible(card);
        final cardMenu = tester.widget<GlassMenu>(
          find.descendant(of: card, matching: find.byType(GlassMenu)),
        );
        expect(cardMenu.stretch, reduced ? 0 : 0.5);
        expect(cardMenu.interactionScale, reduced ? 1 : 1.02);
        expect(cardMenu.menuWidth, anyOf(216, 240));
        await tester.tap(_cloudMenuButton('owner-a'));
        await _pumpFrames(tester, frames: 20);
        expect(cardMenu.controller!.isOpen, isTrue);
        expect(find.text('Project Info'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(cardMenu.controller!.isOpen, isFalse);
        await tester.tap(_cloudMenuButton('owner-a'));
        await _pumpFrames(tester, frames: 20);
        expect(cardMenu.controller!.isOpen, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(cardMenu.controller!.isOpen, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('cloud recovery message wraps on phone at text scale $scale', (
      tester,
    ) async {
      const message =
          'Session expired. Please sign in again to refresh your cloud projects.';
      final service = _FakeCloudProjectService([])
        ..loadError = StateError(message);
      addTearDown(service.close);
      await _pumpProjects(
        tester,
        service,
        size: const Size(384, 824),
        textScale: scale,
      );
      await _openCloudTab(tester);
      final recovery = find.textContaining(message);
      expect(recovery, findsOneWidget);
      final text = tester.widget<Text>(recovery);
      expect(text.maxLines, isNull);
      expect(text.overflow, isNot(TextOverflow.ellipsis));
      expect(text.softWrap, isTrue);
      final bounds = tester.getRect(recovery);
      expect(bounds.height, greaterThan(22 * scale));
      expect(bounds.left, greaterThanOrEqualTo(0));
      expect(bounds.right, lessThanOrEqualTo(384));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('cloud location menu scrolls within a short viewport', (
    tester,
  ) async {
    final service = _FakeCloudProjectService(<CloudProjectAccessItem>[]);
    service.storageLocations = List.generate(
      10,
      (index) => CloudProjectStorageLocation(
        storageScope: 'workspace',
        workspaceId: 'workspace-$index',
        organizationId: 'organization-$index',
        label: 'Location $index',
        usedBytes: 0,
        limitBytes: 1024,
        projectCount: 0,
        projectLimit: 10,
        planCode: 'studio',
        status: 'active',
        workspaceStatus: 'active',
        organizationStatus: 'active',
        canWrite: true,
      ),
    );
    addTearDown(service.close);
    await _pumpProjects(tester, service, size: const Size(800, 600));
    await _openCloudTab(tester);
    final selector = find.byWidgetPredicate(
      (widget) =>
          widget.key is GlobalObjectKey &&
          (widget.key! as GlobalObjectKey).value == 'cloud_location_selector_',
    );
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await _pumpFrames(tester);
    expect(tester.takeException(), isNull);
    final popupScroll = find.byType(Scrollable).last;
    final rect = tester.getRect(popupScroll);
    expect(rect.top, greaterThanOrEqualTo(24));
    expect(rect.bottom, lessThanOrEqualTo(576));
    final position = tester.state<ScrollableState>(popupScroll).position;
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.scrollUntilVisible(
      find.text('Location 9'),
      160,
      scrollable: popupScroll,
    );
    expect(find.text('Location 9').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cloud selection mirrors local interactions and excludes restricted cards',
    (tester) async {
      final service = _FakeCloudProjectService(<CloudProjectAccessItem>[
        _cloudProject('owner-a', ownerUserId: 'user-1'),
        _cloudProject('owner-b', ownerUserId: 'user-1'),
        _cloudProject('other-owner', ownerUserId: 'user-2'),
        _cloudProject('read-only', ownerUserId: 'user-1', canWrite: false),
      ]);
      addTearDown(service.close);
      await _pumpProjects(tester, service);

      await _openCloudTab(tester);
      expect(_cloudCard('owner-a'), findsOneWidget);

      await tester.ensureVisible(_cloudCard('other-owner'));
      await tester.tap(_cloudMenuButton('other-owner'));
      await _pumpFrames(tester);
      expect(find.text('Project Info'), findsOneWidget);
      expect(find.text('Delete Project'), findsNothing);
      await tester.tapAt(const Offset(8, 8));
      await _pumpFrames(tester);

      await tester.ensureVisible(_cloudCard('owner-a'));
      await tester.tap(_cloudMenuButton('owner-a'));
      await _pumpFrames(tester);
      expect(find.text('Delete Project'), findsOneWidget);
      await tester.tapAt(const Offset(8, 8));
      await _pumpFrames(tester);

      await tester.tap(find.byKey(const ValueKey('projects_selection_toggle')));
      await _pumpFrames(tester);
      expect(find.text('0 Projects'), findsOneWidget);

      await tester.tap(_cloudCard('owner-a'));
      await _pumpFrames(tester);
      expect(find.text('1 Projects'), findsOneWidget);
      expect(
        tester.getSemantics(_cloudCard('owner-a')).flagsCollection.isSelected,
        Tristate.isTrue,
      );

      await tester.tap(_cloudCard('other-owner'));
      await _pumpFrames(tester);
      expect(find.text('1 Projects'), findsOneWidget);
      expect(
        find.text('Only the project owner can delete this cloud project.'),
        findsOneWidget,
      );

      await tester.tap(_cloudCard('read-only'));
      await _pumpFrames(tester);
      expect(find.text('1 Projects'), findsOneWidget);
      expect(
        find.text(
          'This cloud project is read-only. Renew or unlock it to make changes.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('projects_selection_cancel')));
      await _pumpFrames(tester);
      expect(
        find.byKey(const ValueKey('projects_selection_delete')),
        findsNothing,
      );

      await tester.longPress(_cloudCard('owner-b'));
      await _pumpFrames(tester);
      expect(find.text('1 Projects'), findsOneWidget);
      await tester.tap(find.text('On Device').first);
      await _pumpFrames(tester);
      expect(
        find.byKey(const ValueKey('projects_selection_delete')),
        findsNothing,
      );
      await _openCloudTab(tester);
      expect(
        tester.getSemantics(_cloudCard('owner-b')).flagsCollection.isSelected,
        isNot(Tristate.isTrue),
      );

      addTearDown(() => ProjectManager.endCloudProjectSync('owner-b'));
      await tester.longPress(_cloudCard('owner-b'));
      await _pumpFrames(tester);
      ProjectManager.beginCloudProjectSync('owner-b');
      await _pumpFrames(tester);
      expect(
        find.byKey(const ValueKey('projects_selection_delete')),
        findsNothing,
      );
      ProjectManager.endCloudProjectSync('owner-b');
      await _pumpFrames(tester);

      ScaffoldMessenger.of(tester.element(_cloudCard('other-owner')))
          .clearSnackBars();
      await _pumpFrames(tester);
      expect(service.downloadedProjectIds, isEmpty);
      await tester.ensureVisible(_cloudCard('other-owner'));
      await _pumpFrames(tester);
      await tester.tap(
        find
            .descendant(
              of: _cloudCard('other-owner'),
              matching: find.byType(InkWell),
            )
            .first,
      );
      await _pumpFrames(tester, frames: 20);
      expect(service.downloadedProjectIds, <String>['other-owner']);
    },
  );

  testWidgets('cloud Select all selects only deletable visible projects', (
    tester,
  ) async {
    final service = _FakeCloudProjectService(<CloudProjectAccessItem>[
      _cloudProject('owner-a', ownerUserId: 'user-1'),
      _cloudProject('owner-b', ownerUserId: 'user-1'),
      _cloudProject('other-owner', ownerUserId: 'user-2'),
      _cloudProject('read-only', ownerUserId: 'user-1', canWrite: false),
    ]);
    addTearDown(service.close);
    await _pumpProjects(tester, service);
    await _openCloudTab(tester);

    await tester.tap(find.byKey(const ValueKey('projects_selection_toggle')));
    await _pumpFrames(tester);
    final toolsButton = find.byWidgetPredicate(
      (widget) =>
          widget is MixroomShellRoundButton &&
          widget.assetPath == kMixroomShellFilterAsset,
    );
    await tester.tap(toolsButton);
    await _pumpFrames(tester);
    await tester.tap(find.text('Select all'));
    await _pumpFrames(tester);

    expect(find.text('2 Projects'), findsOneWidget);
    expect(
      tester.getSemantics(_cloudCard('owner-a')).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    expect(
      tester.getSemantics(_cloudCard('owner-b')).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    expect(
      tester.getSemantics(_cloudCard('other-owner')).flagsCollection.isSelected,
      isNot(Tristate.isTrue),
    );
    expect(
      tester.getSemantics(_cloudCard('read-only')).flagsCollection.isSelected,
      isNot(Tristate.isTrue),
    );

    await tester.tap(find.byKey(const ValueKey('projects_selection_cancel')));
    await tester.enterText(find.byType(TextField), 'owner-b');
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('projects_selection_toggle')));
    await _pumpFrames(tester);
    await tester.tap(toolsButton);
    await _pumpFrames(tester);
    await tester.tap(find.text('Select all'));
    await _pumpFrames(tester);
    expect(find.text('1 Projects'), findsOneWidget);
    expect(
      tester.getSemantics(_cloudCard('owner-b')).flagsCollection.isSelected,
      Tristate.isTrue,
    );
  });

  testWidgets('cloud bulk delete can be cancelled and succeeds sequentially', (
    tester,
  ) async {
    final service = _FakeCloudProjectService(<CloudProjectAccessItem>[
      _cloudProject('owner-a', ownerUserId: 'user-1'),
      _cloudProject('owner-b', ownerUserId: 'user-1'),
    ]);
    final entitlement = _FakeEntitlementService(service.snapshot);
    addTearDown(service.close);
    await _pumpProjects(tester, service, entitlement: entitlement);
    await _openCloudTab(tester);
    final listCallsBeforeDelete = service.listProjectsCalls;

    await tester.tap(find.byKey(const ValueKey('projects_selection_toggle')));
    await tester.tap(_cloudCard('owner-a'));
    await tester.tap(_cloudCard('owner-b'));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('projects_selection_delete')));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('projects_delete_cancel')));
    await _pumpFrames(tester);
    expect(service.deletedProjectIds, isEmpty);
    expect(find.text('2 Projects'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('projects_selection_delete')));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('projects_delete_confirm')));
    await _finishCloudDelete(tester, service);

    expect(service.deletedProjectIds, <String>['owner-a', 'owner-b']);
    expect(service.listProjectsCalls, listCallsBeforeDelete + 1);
    expect(entitlement.refreshCalls, 1);
    expect(_cloudCard('owner-a'), findsNothing);
    expect(_cloudCard('owner-b'), findsNothing);
    expect(
      find.byKey(const ValueKey('projects_selection_delete')),
      findsNothing,
    );
  });

  testWidgets('cloud delete revalidates the account after confirmation', (
    tester,
  ) async {
    final service = _FakeCloudProjectService(<CloudProjectAccessItem>[
      _cloudProject('owner-a', ownerUserId: 'user-1'),
    ]);
    final auth = _signedInAuth();
    addTearDown(service.close);
    await _pumpProjects(tester, service, auth: auth);
    await _openCloudTab(tester);

    await tester.tap(find.byKey(const ValueKey('projects_selection_toggle')));
    await tester.tap(_cloudCard('owner-a'));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('projects_selection_delete')));
    await _pumpFrames(tester);
    _primeSignedInAuth(auth, userId: 'user-2');
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('projects_delete_confirm')));
    await _pumpFrames(tester);

    expect(service.deletedProjectIds, isEmpty);
    expect(
      find.textContaining('Cloud project access changed.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'bulk cloud delete preserves local copy and retains failed selection',
    (tester) async {
      final localDir = (await tester.runAsync(
        () => ProjectManager.createNewProjectDir(name: 'Local Cloud Copy'),
      ))!;
      final localJson = await ProjectManager.readProjectJson(localDir);
      localJson
        ..['cloudProjectId'] = 'owner-a'
        ..['cloudWorkspaceId'] = 'workspace-1'
        ..['cloudOrganizationId'] = 'organization-1'
        ..['cloudDocumentRevision'] = 7
        ..['cloudSourceFingerprint'] = 'fingerprint'
        ..['cloudSyncedAt'] = '2026-09-15T00:00:00Z';
      await ProjectManager.writeProjectJson(localDir, localJson);

      final service = _FakeCloudProjectService(<CloudProjectAccessItem>[
        _cloudProject(
          'owner-a',
          ownerUserId: 'user-1',
          localProjectId: localJson['projectId'].toString(),
        ),
        _cloudProject('owner-b', ownerUserId: 'user-1'),
      ])..failedProjectIds.add('owner-b');
      addTearDown(service.close);
      await _pumpProjects(tester, service);
      await _openCloudTab(tester);

      await tester.tap(find.byKey(const ValueKey('projects_selection_toggle')));
      await _pumpFrames(tester);
      await tester.tap(_cloudCard('owner-a'));
      await tester.tap(_cloudCard('owner-b'));
      await _pumpFrames(tester);
      expect(find.text('2 Projects'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('projects_selection_delete')));
      await _pumpFrames(tester);
      expect(
        find.text(
          '2 projects will be deleted from your library and cloud across devices.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('projects_delete_confirm')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await _finishCloudDelete(tester, service);

      expect(service.deletedProjectIds, <String>['owner-a', 'owner-b']);
      expect(_cloudCard('owner-a'), findsNothing);
      expect(_cloudCard('owner-b'), findsOneWidget);
      expect(find.text('1 Projects'), findsOneWidget);
      expect(
        find.textContaining('1 cloud project could not be deleted.'),
        findsOneWidget,
      );

      expect(localDir.existsSync(), isTrue);
      final preservedJson = await ProjectManager.readProjectJson(localDir);
      for (final key in <String>[
        'cloudProjectId',
        'cloudWorkspaceId',
        'cloudOrganizationId',
        'cloudDocumentRevision',
        'cloudSourceFingerprint',
        'cloudSyncedAt',
      ]) {
        expect(preservedJson.containsKey(key), isFalse, reason: key);
      }
    },
  );
  testWidgets(
    'managed cache stays protected without listing, registry or entry flags',
    (tester) async {
      final root = projectRoot;
      final dir = (await tester.runAsync(
        () => ProjectManager.createNewProjectDir(
          name: 'Protected recipient',
          managedCacheRoot: SharedCloudCachePaths.accountRoot(root, 'user-1'),
        ),
      ))!;
      final foreign = (await tester.runAsync(
        () => ProjectManager.createNewProjectDir(
          name: 'Other account cache',
          managedCacheRoot: SharedCloudCachePaths.accountRoot(root, 'other'),
        ),
      ))!;
      final source = await ProjectManager.readProjectJson(dir);
      source.addAll({
        'cloudAccountId': 'user-1',
        'cloudGroupId': 'group',
        'cloudProjectId': 'shared',
        'cloudDocumentRevision': 5,
      });
      source.remove('cloudGroupId');
      await ProjectManager.writeProjectJson(dir, source);
      final before = File('${dir.path}/project.json').readAsStringSync();
      // A legacy listing with the exact local ID must not stamp this managed
      // cache even when its JSON association is incomplete.
      final service = _FakeCloudProjectService([
        _cloudProject(
          'legacy-collision',
          ownerUserId: 'user-1',
          localProjectId: source['projectId'] as String,
        ),
      ]);
      addTearDown(service.close);
      await _pumpProjects(tester, service);
      await tester.tap(find.text('On Device').first);
      await _pumpFrames(tester, frames: 30);
      expect(find.text('Other account cache'), findsNothing);
      expect(await ProjectManager.listProjects(), hasLength(2));
      expect(await ProjectManager.canCreateNew(maxProjects: 2), false);
      final tile = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            (w.properties.label ?? '').startsWith(
              'Open project Protected recipient,',
            ),
      );
      expect(tile, findsOneWidget);
      await tester.tap(
        find.descendant(of: tile, matching: find.byType(IconButton)).first,
      );
      await _pumpFrames(tester);
      expect(find.text('Save a copy'), findsOneWidget);
      expect(find.text('Remove from Device'), findsNothing);
      expect(find.text('Rename'), findsNothing);
      expect(find.text('Version History'), findsNothing);
      expect(find.text('Sync Now'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpFrames(tester);
      await tester.tap(tile);
      for (
        var i = 0;
        i < 10 &&
            find.textContaining('needs access verification').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await _pumpFrames(tester, frames: 2);
      }
      await _pumpFrames(tester, frames: 20);
      expect(find.byKey(const Key('audio_editor_screen')), findsNothing);
      expect(find.textContaining('needs access verification'), findsOneWidget);
      expect(File('${dir.path}/project.json').readAsStringSync(), before);
      expect(foreign.existsSync(), true);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('cloud deletion retains uncertain preparation provenance', (
    tester,
  ) async {
    final directory = (await tester.runAsync(
      () => ProjectManager.createNewProjectDir(name: 'Pending preparation'),
    ))!;
    final source = await ProjectManager.readProjectJson(directory);
    source.addAll({'cloudProjectId': 'owner-a', 'cloudDocumentRevision': 7});
    await ProjectManager.writeProjectJson(directory, source);
    final before = File('${directory.path}/project.json').readAsStringSync();
    final account = sha256.convert(utf8.encode('user-1'));
    final project = sha256.convert(utf8.encode('owner-a'));
    final journal = File(
      '${projectRoot.path}/.cloud-publications/$account/$project/intent.json',
    );
    journal.parent.createSync(recursive: true);
    journal.writeAsStringSync('retained recovery evidence');
    final service = _FakeCloudProjectService([
      _cloudProject(
        'owner-a',
        ownerUserId: 'user-1',
        localProjectId: source['projectId'].toString(),
      ),
    ]);
    addTearDown(service.close);
    await _pumpProjects(tester, service);
    await _openCloudTab(tester);
    await tester.tap(find.byKey(const ValueKey('projects_selection_toggle')));
    await tester.tap(_cloudCard('owner-a'));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('projects_selection_delete')));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('projects_delete_confirm')));
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await _pumpFrames(tester, frames: 2);
      if (_cloudCard('owner-a').evaluate().isEmpty) break;
    }
    expect(service.deletedProjectIds, ['owner-a']);
    expect(_cloudCard('owner-a'), findsNothing);
    expect(File('${directory.path}/project.json').readAsStringSync(), before);
    expect(journal.readAsStringSync(), 'retained recovery evidence');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'another account cannot detach a source with a retained publication intent',
    (tester) async {
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        paths,
        (call) async => projectRoot.path,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          paths,
          null,
        ),
      );
      final directory = (await tester.runAsync(
        () => ProjectManager.createNewProjectDir(name: 'Pending preparation'),
      ))!;
      final source = await ProjectManager.readProjectJson(directory);
      source.addAll({'cloudProjectId': 'owner-a', 'cloudDocumentRevision': 7});
      await ProjectManager.writeProjectJson(directory, source);
      final before = File('${directory.path}/project.json').readAsStringSync();
      // The prior account's operation remains uncertain after logout/relaunch.
      // The current account has no listing row and all new entry flags are off.
      final owner = sha256.convert(utf8.encode('previous-account'));
      final project = sha256.convert(utf8.encode('owner-a'));
      final journal = File(
        '${projectRoot.path}/.cloud-publications/$owner/$project/intent.json',
      );
      journal.parent.createSync(recursive: true);
      journal.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'account_id': 'previous-account',
          'project_id': 'owner-a',
          'directory': directory.absolute.path,
          'base_revision': 7,
        }),
      );
      final service = _FakeCloudProjectService([]);
      addTearDown(service.close);
      await _pumpProjects(tester, service);
      final tile = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            (w.properties.label ?? '').startsWith(
              'Open project Pending preparation,',
            ),
      );
      await tester.tap(
        find.descendant(of: tile, matching: find.byType(IconButton)).first,
      );
      await _pumpFrames(tester);
      expect(find.text('Sync Now'), findsNothing);
      expect(find.text('Retry'), findsNothing);
      expect(File('${directory.path}/project.json').readAsStringSync(), before);
      expect(service.legacyUploads, 0);
      expect(journal.existsSync(), true);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Finder _cloudCard(String projectId) =>
    find.byKey(ValueKey('cloud_project_card_$projectId'));

Finder _cloudMenuButton(String projectId) => find.descendant(
  of: _cloudCard(projectId),
  matching: find.byType(IconButton),
);

Future<void> _openCloudTab(WidgetTester tester) async {
  await tester.tap(find.text('Cloud').first);
  await _pumpFrames(tester, frames: 30);
}

Future<void> _pumpFrames(WidgetTester tester, {int frames = 8}) async {
  for (var i = 0; i < frames; i += 1) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _finishCloudDelete(WidgetTester tester, _FakeCloudProjectService service) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await _pumpFrames(tester);
    if (service.deletedProjectIds.length == 2 && find.text('Deleting from cloud…').evaluate().isEmpty) return;
  }
  fail('The cloud deletion and device bookkeeping did not settle.');
}

class _ProjectOpeningObserver extends NavigatorObserver {
  Directory? openedProject;
  int openCount = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! MaterialPageRoute || route.settings.name == '/') return;
    final screen = route.builder(navigator!.context);
    if (screen is! AudioEditorScreen) return;
    openedProject = screen.projectDir;
    openCount++;
    // Inspect navigation without starting the native audio engine in this test.
    scheduleMicrotask(() => navigator?.removeRoute(route));
  }
}

Future<void> _pumpProjects(
  WidgetTester tester,
  _FakeCloudProjectService service, {
  AuthService? auth,
  _FakeEntitlementService? entitlement,
  Size size = const Size(430, 1400),
  bool reducedMotion = false,
  bool navigation = false,
  Locale appLocale = const Locale('en'),
  double textScale = 1,
  Widget? home,
  GlobalKey<ProjectsScreenState>? libraryKey,
  List<NavigatorObserver> navigatorObservers = const [],
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final locale = LocaleProvider();
  final resolvedAuth = auth ?? _signedInAuth();
  final resolvedEntitlement =
      entitlement ?? _FakeEntitlementService(service.snapshot);
  addTearDown(locale.dispose);
  addTearDown(resolvedAuth.dispose);
  addTearDown(resolvedEntitlement.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: <SingleChildWidget>[
        ChangeNotifierProvider<LocaleProvider>.value(value: locale),
        ChangeNotifierProvider<AuthService>.value(value: resolvedAuth),
        ChangeNotifierProvider<EntitlementService>.value(
          value: resolvedEntitlement,
        ),
      ],
      child: MaterialApp(
        navigatorObservers: navigatorObservers,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reducedMotion,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        locale: appLocale,
        supportedLocales: L10n.supportedLocales,
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: home ?? ProjectsScreen(
          // These cases preserve the legacy source-specific selection contract.
          libraryNavigationEnabled: navigation,
          hideDemoProjects: true,
          cloudProjectService: service,
          key: libraryKey,
        ),
      ),
    ),
  );
  await _pumpFrames(tester, frames: 30);
  // Library recovery reads real files. Advancing the fake frame clock alone
  // does not finish that work before the test switches tabs.
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await _pumpFrames(tester, frames: 2);
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
  }
}

AuthService _signedInAuth() {
  final auth = AuthService(restoreSessionOnInit: false);
  _primeSignedInAuth(auth, userId: 'user-1');
  return auth;
}

void _primeSignedInAuth(AuthService auth, {required String userId}) {
  auth.debugPrimeSession(
    user: AuthUserProfile(
      userId: userId,
      email: '$userId@example.com',
      displayName: userId,
      provider: AuthProviderType.email,
      emailVerified: true,
      createdAt: DateTime.utc(2026, 9, 15),
    ),
    tokens: CognitoTokens(
      accessToken: 'access-token',
      idToken: 'id-token',
      refreshToken: 'rt_valid_refresh_secret',
      expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
    ),
  );
}

CloudProjectAccessItem _cloudProject(
  String projectId, {
  required String ownerUserId,
  bool canWrite = true,
  String? name,
  String localProjectId = '',
  String groupId = '',
  String workspaceId = '',
  String organizationId = '',
}) {
  return CloudProjectAccessItem(
    projectId: projectId,
    workspaceId: workspaceId,
    organizationId: organizationId,
    ownerUserId: ownerUserId,
    updatedByUserId: ownerUserId,
    name: name ?? projectId,
    status: 'active',
    visibility: 'personal',
    storageMode: 'blob_mixroom',
    storageProvider: 's3',
    documentRevision: 7,
    documentSizeBytes: 2048,
    localProjectId: localProjectId,
    groupId: groupId,
    memberKind: groupId.isEmpty ? '' : 'original',
    canWrite: canWrite,
    ownerProfile: CloudProjectUserSummary(
      userId: ownerUserId,
      username: '',
      displayName: ownerUserId,
    ),
    updatedByProfile: CloudProjectUserSummary(
      userId: ownerUserId,
      username: '',
      displayName: ownerUserId,
    ),
    createdAt: DateTime.utc(2026, 9, 1),
    updatedAt: DateTime.utc(2026, 9, 15),
  );
}

class _FakeCloudProjectService extends CloudProjectService {
  _FakeCloudProjectService(List<CloudProjectAccessItem> projects)
    : _projects = List<CloudProjectAccessItem>.from(projects),
      super(sharingEnabled: false, invitationLinksEnabled: false,
          ownerUploadsEnabled: false);

  final List<CloudProjectAccessItem> _projects;
  final Set<String> failedProjectIds = <String>{};
  final List<String> deletedProjectIds = <String>[];
  final List<String> downloadedProjectIds = <String>[];
  int listProjectsCalls = 0;
  Future<CloudProjectAccessSnapshot> Function(AuthService)? listing;
  Object? loadError;
  List<CloudProjectStorageLocation> storageLocations = [];
  bool authenticated = false;
  int legacyUploads = 0;
  int? listingsAtFirstUpload;
  Object? uploadError;
  bool uploadsSucceed = false;
  bool personalCloudFull = false;
  final uploadWorkspaceAttempts = <String>[];
  final uploadNames = <String>[];

  @override
  Future<CloudProjectUploadResult> uploadBundle({
    required AuthService auth,
    required File bundleFile,
    required String projectId,
    required String name,
    String? cloudProjectId,
    String? workspaceId,
    String? organizationId,
    int? expectedRevision,
  }) async {
    listingsAtFirstUpload ??= listProjectsCalls;
    legacyUploads++;
    uploadWorkspaceAttempts.add(workspaceId ?? '');
    uploadNames.add(name);
    if (personalCloudFull && (workspaceId ?? '').isEmpty && (cloudProjectId ?? '').isEmpty) {
      throw const CloudProjectApiException(path: '/upload', statusCode: 403,
        body: 'Personal project limit reached', message: 'Personal project limit reached');
    }
    if (uploadsSucceed) {
      final project = _cloudProject(cloudProjectId ?? 'saved-$projectId',
        ownerUserId: auth.signedInUser!.userId, localProjectId: projectId, name: name,
        workspaceId: workspaceId ?? '', organizationId: organizationId ?? '');
      _projects.removeWhere((item) => item.projectId == project.projectId);
      _projects.add(project);
      return CloudProjectUploadResult(project: project, storage: snapshot.storage);
    }
    throw uploadError ?? StateError('Legacy upload stopped by test.');
  }

  @override
  bool usesAuthenticatedDownload(CloudProjectAccessItem project) =>
      authenticated && project.isGrouped;

  CloudProjectAccessSnapshot get snapshot => CloudProjectAccessSnapshot(
    cloudProjects: List<CloudProjectAccessItem>.from(_projects),
    summary: CollaborationAccessSummary(
      organizationCount: 1,
      workspaceCount: 1,
      cloudProjectCount: _projects.length,
    ),
    configurable: true,
    storage: CloudProjectStorageSummary(
      usedBytes: _projects.fold<int>(
        0,
        (total, project) => total + project.documentSizeBytes,
      ),
      limitBytes: 1024 * 1024,
      projectCount: _projects.length,
      projectLimit: 10,
      locations: storageLocations,
    ),
  );

  @override
  Future<CloudProjectAccessSnapshot> listProjects({
    required AuthService auth,
  }) async {
    listProjectsCalls += 1;
    if (listing != null) return listing!(auth);
    if (loadError != null) throw loadError!;
    return snapshot;
  }

  @override
  Future<void> deleteProject({
    required AuthService auth,
    required String projectId,
  }) async {
    deletedProjectIds.add(projectId);
    if (failedProjectIds.contains(projectId)) {
      throw const CloudProjectApiException(
        path: '/v1/cloud-projects/test',
        statusCode: 500,
        body: '{"error":"failed"}',
        message: 'failed',
      );
    }
    _projects.removeWhere((project) => project.projectId == projectId);
  }

  @override
  Future<CloudProjectDownloadResult> downloadBundle({
    required AuthService auth,
    required CloudProjectAccessItem project,
    CloudDownloadOperation? operation,
  }) async {
    downloadedProjectIds.add(project.projectId);
    if (usesAuthenticatedDownload(project)) {
      throw const CloudDownloadException(
        'DOWNLOADS_DISABLED',
        'Authenticated cloud downloads are temporarily disabled.',
      );
    }
    throw StateError('Download stopped by test.');
  }
}

class _FakeEntitlementService extends EntitlementService {
  _FakeEntitlementService(this._snapshot, {this.cloudProjectsEnabled = true, this.localPlan});

  final CloudProjectAccessSnapshot _snapshot;
  final bool cloudProjectsEnabled;
  final EntitlementSnapshot? localPlan;
  int refreshCalls = 0;
  Completer<void>? pendingRefresh;
  bool locationsLoading = false;
  List<WorkspaceAccessItem> workspaces = [];
  List<OrganizationAccessItem> organizations = [];

  @override
  bool get isLoadingCloudLocations => locationsLoading;
  @override
  List<WorkspaceAccessItem> get effectiveWorkspaces => workspaces;
  @override
  List<OrganizationAccessItem> get effectiveOrganizations => organizations;

  void finishLocationDiscovery() {
    workspaces = [
      WorkspaceAccessItem.fromJson({
        'workspace_id': 'school',
        'organization_id': 'school',
        'name': 'School',
      }),
    ];
    organizations = [
      OrganizationAccessItem.fromJson({
        'organization_id': 'school',
        'name': 'Northside School',
      }),
    ];
    locationsLoading = false;
    notifyListeners();
  }

  @override
  bool get areCloudProjectsEnabled => cloudProjectsEnabled;

  @override
  bool get isEnforcementEnabled => localPlan != null;

  @override
  EntitlementSnapshot? get entitlement => localPlan;

  @override
  CloudProjectAccessSnapshot get cloudProjectsAccess => _snapshot;

  @override
  bool canUseCapability(String capability) => true;

  @override
  Future<void> refreshAccountSurface({bool force = false}) async {
    refreshCalls += 1;
    await pendingRefresh?.future;
  }
}

CloudProjectStorageLocation _workspaceLocation(String id, String label, {bool canWrite = true, int usedBytes = 0, int? limitBytes = 1024}) =>
    CloudProjectStorageLocation(storageScope: 'workspace', workspaceId: id,
      organizationId: 'org-$id', label: label, usedBytes: usedBytes, limitBytes: limitBytes,
      projectCount: 0, projectLimit: 10, planCode: 'studio', status: canWrite ? 'active' : 'locked',
      workspaceStatus: canWrite ? 'active' : 'locked', organizationStatus: 'active', canWrite: canWrite);
