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
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cognito_auth_client.dart';
import 'package:mixroom/helpers/entitlement_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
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

  testWidgets(
    'manual sync shows locations before waiting for account refresh',
    (tester) async {
      await tester.runAsync(
        () => ProjectManager.createNewProjectDir(name: 'Ready to sync'),
      );
      final service = _FakeCloudProjectService([])
        ..storageLocations = [
          const CloudProjectStorageLocation(
            storageScope: 'workspace',
            workspaceId: 'studio',
            organizationId: 'org',
            label: 'My Studio',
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
        ];
      addTearDown(service.close);
      final entitlement = _FakeEntitlementService(service.snapshot);
      await _pumpProjects(tester, service, entitlement: entitlement);
      entitlement.pendingRefresh = Completer<void>();
      final before = entitlement.refreshCalls;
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
      await tester.tap(find.text('Sync to Cloud'));
      for (
        var i = 0;
        i < 20 && find.text('Save project to').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await _pumpFrames(tester, frames: 2);
      }
      expect(find.text('Save project to'), findsOneWidget);
      expect(find.text('My Studio'), findsOneWidget);
      expect(entitlement.refreshCalls, before);
      await tester.tapAt(const Offset(10, 10));
      await _pumpFrames(tester, frames: 12);
      expect(entitlement.refreshCalls, before);
      entitlement.pendingRefresh!.complete();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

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
          await tester.tap(find.text(action));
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

  testWidgets('desktop project card right-click opens its existing options', (
    tester,
  ) async {
    PlatformCapabilities.debugResetForCurrentPlatform();
    addTearDown(PlatformCapabilities.debugResetForCurrentPlatform);
    final service = _FakeCloudProjectService([
      _cloudProject('owner-a', ownerUserId: 'user-1'),
    ]);
    addTearDown(service.close);
    await _pumpProjects(tester, service);
    await _openCloudTab(tester);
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
    expect(tester.getTopLeft(find.text('Project Info')).dx,
      allOf(greaterThanOrEqualTo(position.dx), lessThan(position.dx + 100)));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu.controller!.isOpen, isFalse);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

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
      expect(find.text('Delete from Cloud'), findsNothing);
      await tester.tapAt(const Offset(8, 8));
      await _pumpFrames(tester);

      await tester.ensureVisible(_cloudCard('owner-a'));
      await tester.tap(_cloudMenuButton('owner-a'));
      await _pumpFrames(tester);
      expect(find.text('Delete from Cloud'), findsOneWidget);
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
          '2 cloud projects will be deleted from cloud storage. Local copies on this device will remain.',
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
      expect(find.text('Remove from Device'), findsOneWidget);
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
      await tester.tap(find.text('Sync Now'));
      var recoveryNoticeShown = false;
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await _pumpFrames(tester, frames: 2);
        recoveryNoticeShown |= find
            .textContaining('account that started this cloud save')
            .evaluate()
            .isNotEmpty;
        if (recoveryNoticeShown) break;
      }
      expect(recoveryNoticeShown, true);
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

Future<void> _pumpProjects(
  WidgetTester tester,
  _FakeCloudProjectService service, {
  AuthService? auth,
  _FakeEntitlementService? entitlement,
  Size size = const Size(430, 1400),
  bool reducedMotion = false,
  double textScale = 1,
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
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reducedMotion,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        locale: const Locale('en'),
        supportedLocales: L10n.supportedLocales,
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: ProjectsScreen(
          // These cases preserve the legacy source-specific selection contract.
          libraryNavigationEnabled: false,
          hideDemoProjects: true,
          cloudProjectService: service,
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
  String localProjectId = '',
  String groupId = '',
}) {
  return CloudProjectAccessItem(
    projectId: projectId,
    workspaceId: '',
    organizationId: '',
    ownerUserId: ownerUserId,
    updatedByUserId: ownerUserId,
    name: projectId,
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
    legacyUploads++;
    throw StateError('Legacy upload stopped by test.');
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
  _FakeEntitlementService(this._snapshot, {this.cloudProjectsEnabled = true});

  final CloudProjectAccessSnapshot _snapshot;
  final bool cloudProjectsEnabled;
  int refreshCalls = 0;
  Completer<void>? pendingRefresh;

  @override
  bool get areCloudProjectsEnabled => cloudProjectsEnabled;

  @override
  bool get isEnforcementEnabled => false;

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
