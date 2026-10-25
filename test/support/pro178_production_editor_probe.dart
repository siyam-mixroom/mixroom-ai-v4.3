// Production Dart editor UI with a controlled MethodChannel bridge and real
// persistence. Uses the legacy desktop route, excludes bundled sample-pack
// extraction, and makes no native-audio or on-device latency claim.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/widgets/cloud_project_share_entry.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart' show PrettyGainSlider;
// Public filesystem plugin seam; production persistence is used unchanged.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mixroom/models/app_user_models.dart';
import 'package:mixroom/core/privacy/producer_training_consent.dart';

import '../../integration_test/test_harness.dart';
import 'pro178_editor_route.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String?> getTemporaryPath() async => '${root.path}/tmp';
  @override
  Future<String?> getApplicationDocumentsPath() async => root.path;
  @override
  Future<String?> getApplicationSupportPath() async => '${root.path}/support';
}

class _CaptureAppUser extends IntegrationTestAppUserService {
  @override
  AppUserSnapshot get current => AppUserSnapshot.fromJson({
    ...super.current!.toJson(),
    'username': kDefaultProducerCaptureUsernameAllowlist.first,
  });
}

class _HeldShareService extends CloudProjectService {
  _HeldShareService()
    : super(
        authenticatedDownloadsEnabled: true,
        viewerDownloadsEnabled: true,
        sharingEnabled: true,
        invitationLinksEnabled: true,
        ownerUploadsEnabled: true,
      );
  final resolved = Completer<CloudProjectAccessItem>();
  var resolves = 0;
  @override
  bool get invitationEntryEnabled => true;
  @override
  Future<CloudProjectAccessItem> resolveInvitation({
    required CloudDownloadOperation operation,
    required String groupId,
    required String projectId,
    String? shareToken,
  }) {
    resolves++;
    return resolved.future;
  }
}

Future<void> _until(
  WidgetTester tester,
  bool Function() ready,
  String reason,
) async {
  for (var i = 0; i < 400; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    if (ready()) return;
  }
  fail(reason);
}

void registerPro178ProductionProbe(String scenario) {
  testWidgets(
    scenario == 'exit'
        ? 'production Exit reveals the library while the real project checkpoint is locked'
        : scenario == 'unchanged-shared'
        ? 'unchanged shared Editor Exit preserves its verified cloud representation'
        : scenario == 'edited-shared'
        ? 'edited shared Editor Exit checkpoints and reopens the latest draft'
        : scenario == 'producer'
        ? 'opt-in Producer Capture keeps its review when Exit runs in the background'
        : 'production Share opens before a held access request and project checkpoint',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      PlatformCapabilities.debugResetForCurrentPlatform();
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = _HeldShareService();
      final sharedAuth =
          (scenario == 'unchanged-shared' || scenario == 'edited-shared')
          ? IntegrationTestAuthService()
          : null;
      SharedCloudCacheRecord? sharedRecord;
      final captureUser = scenario == 'producer' ? _CaptureAppUser() : null;
      final rows = <Map<String, dynamic>>[];
      var shutdowns = 0;
      final nativeCalls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      // Bundled sample-pack extraction is unrelated to Exit. Keep graphics assets
      // real, but present an empty pack manifest through the public asset seam.
      messenger.setMockMessageHandler('flutter/assets', (message) {
        final name = utf8.decode(
          message!.buffer.asUint8List(
            message.offsetInBytes,
            message.lengthInBytes,
          ),
        );
        if (name == 'AssetManifest.bin') {
          return SynchronousFuture(
            const StandardMessageCodec().encodeMessage(<String, Object>{}),
          );
        }
        return messenger.delegate.send('flutter/assets', message);
      });
      messenger.setMockMethodCallHandler(
        const MethodChannel('juce_audio_engine'),
        (call) async {
          nativeCalls.add(call.method);
          switch (call.method) {
            case 'getEngineCapabilities':
              return <String, dynamic>{
                if (captureUser != null) 'externalPluginHosting': true,
              };
            case 'getRows':
              return rows;
            case 'addRow':
              final id = rows.length + 1;
              rows.add({'rowId': id, 'name': 'Track $id', 'iconId': 0});
              return id;
            case 'endProjectClipLoadDetailed':
              return 0;
            case 'initialise':
              return null;
            case 'preparePlaybackRoute':
              return true;
            case 'shutdown':
              shutdowns++;
              rows.clear();
              return null;
            case 'getTransportSeconds':
              return 0.0;
            case 'getNumInputChannels':
              return 0;
            case 'getInputDevices':
            case 'getOutputDevices':
            case 'getInputDeviceInfos':
            case 'getDesktopPlugins':
            case 'getMasterEffects':
            case 'getTrackEffects':
              return <dynamic>[];
          }
          return null;
        },
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
        (_) async => null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'),
        (_) async => <String>['none'],
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('juce_audio_engine/events'),
        (_) async => null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('mixroom/editor_window_controls'),
        (_) async => false,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (_) async => 1,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.llfbandit.record/messages'),
        (_) async => null,
      );
      final priorPaths = PathProviderPlatform.instance;
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('pro178-editor-repro-'),
      ))!;
      PathProviderPlatform.instance = _Paths(root);
      ProjectManager.setRootDirectoryForTesting(root);
      SharedPreferences.setMockInitialValues({});
      await DawOnboardingPrefs.markSeen('integration-user');
      if (captureUser != null) await ProducerTrainingConsent.accept();
      final directory = (await tester.runAsync(() async {
        await Directory('${root.path}/tmp').create();
        await Directory('${root.path}/support').create();
        var dir = await ProjectManager.createNewProjectDir(
          name: 'PRO178 checkpoint',
        );
        if (sharedAuth != null) {
          final parent = SharedCloudCachePaths.accountRoot(
            root,
            'integration-user',
          );
          await parent.create(recursive: true);
          dir = await dir.rename('${parent.path}/draft');
        }
        await ProjectManager.writeProjectJson(dir, {
          ...await ProjectManager.readProjectJson(dir),
          'nameConfirmed': true,
          'tempoBpm': 120.0,
          'tracks': [],
          if (captureUser != null) 'ui': {'showProducerCaptureUi': true},
          if (scenario == 'share' || sharedAuth != null) ...{
            'cloudProjectId': 'cp-share',
            'cloudGroupId': 'cp-share',
            'cloudAccountId': 'integration-user',
            'cloudDocumentRevision': 4,
          },
        });
        if (sharedAuth != null) {
          final json = await ProjectManager.readProjectJson(dir);
          sharedRecord = SharedCloudCacheRecord(
            const VerifiedCloudDownload(
              accountId: 'integration-user',
              ownerId: 'owner',
              role: 'editor',
              groupId: 'cp-share',
              projectId: 'cp-share',
              revision: 4,
              sizeBytes: 2,
              contentMd5: '1B2M2Y8AsgTpgAmY7PhCfg==',
              etag: '"verified"',
            ),
            dir.absolute,
            json['projectId'] as String,
            ProjectCompatibilityService.cloudChangeFingerprint(json),
            'Owner',
            DateTime.now().toUtc().toIso8601String(),
            accessRole: 'editor',
            accessVerifiedAt: DateTime.now().toUtc().toIso8601String(),
            baselineTitle: json['name'] as String,
            assetsFingerprint: await cloudProjectAssetsFingerprint(
              dir,
              includeCompatibility: true,
            ),
          );
          final store = SharedCloudCacheStore(root);
          await store.prepare(sharedRecord!);
          await store.complete(sharedRecord!);
        }
        return dir;
      }))!;
      final opened = <AudioEditorEvaluationController>[];
      Completer<void>? release;
      Future<void>? held;
      var heldFinished = false;
      var libraryTaps = 0, completedRoutes = 0;
      try {
        await tester.pumpWidget(
          buildIntegrationTestApp(
            authServiceOverride: sharedAuth,
            appUserServiceOverride: captureUser,
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  child: const Text('Project library'),
                  onPressed: () {
                    libraryTaps++;
                    final controller = AudioEditorEvaluationController();
                    opened.add(controller);
                    unawaited(
                      Navigator.of(context).push(
                        pro178EditorRoute(
                          (_) => AudioEditorScreen(
                            mode: 'Pro',
                            projectDir: directory,
                            isProEntitled: true,
                            evaluationController: controller,
                            cloudProjectService: service,
                            projectAccess: sharedRecord?.context(sharedAuth!),
                          ),
                          onCompleted: () {
                            completedRoutes++;
                          },
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Project library'));
        await _until(
          tester,
          () =>
              opened.isNotEmpty &&
              opened.first.isAttached &&
              opened.first.snapshot()['project_ready'] == true,
          'Production editor did not become ready. Native calls: $nativeCalls',
        );
        final evaluation = opened.first;
        expect(evaluation.snapshot()['tempo_bpm'], 120);
        if (scenario == 'unchanged-shared') {
          expect(
            await tester.runAsync(() => sharedRecord!.hasLocalChanges()),
            false,
            reason: 'The shared cache must start verified and unchanged.',
          );
          final original = await tester.runAsync(
            () => File('${directory.path}/project.json').readAsBytes(),
          );
          await tester.tap(
            find
                .byWidgetPredicate(
                  (widget) =>
                      widget is Semantics &&
                      widget.properties.identifier == 'daw.navigation.back',
                )
                .hitTestable()
                .first,
          );
          await _until(
            tester,
            () => !evaluation.isAttached,
            'Shared Exit did not finish.',
          );
          final current = await tester.runAsync(
            () => File('${directory.path}/project.json').readAsBytes(),
          );
          final changed = await tester.runAsync(
            () => sharedRecord!.hasLocalChanges(),
          );
          debugPrint(
            'PRO178_SHARED_OBSERVATION ${jsonEncode({'verified_bytes_preserved': listEquals(current, original), 'has_local_changes': changed})}',
          );
          expect(
            changed,
            false,
            reason: 'PRO-178: unchanged Exit must not create a phantom unpublished draft.',
          );
          expect(
            current,
            orderedEquals(original!),
            reason: 'PRO-178: opening and exiting an unchanged shared Editor must preserve its verified project bytes.',
          );
          await _until(
            tester,
            () => completedRoutes == opened.length,
            'Shared route did not finish.',
          );
          return;
        }
        if (captureUser != null) {
          final capture = find.byType(Switch).hitTestable();
          await _until(
            tester,
            () => capture.evaluate().isNotEmpty,
            'Opt-in capture control did not appear.',
          );
          await tester.tap(capture.first);
          await _until(
            tester,
            () =>
                tester.widget<Switch>(capture.first).value &&
                tester.widget<Switch>(capture.first).onChanged != null,
            'Opt-in capture did not start.',
          );
        }
        final locked = Completer<void>();
        release = Completer<void>();
        held =
            ProjectFileOperations.exclusive(directory, () async {
              locked.complete();
              await release!.future;
            }).then((_) {
              heldFinished = true;
            });
        await _until(
          tester,
          () => locked.isCompleted,
          'The real project-file lock was not acquired.',
        );
        Finder semantic(String id) => find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.identifier == id,
        );
        if (scenario == 'share') {
          final export = semantic('daw.export').hitTestable();
          await _until(
            tester,
            () => export.evaluate().isNotEmpty,
            'The Share/Export control did not become interactive.',
          );
          await tester.tap(export.first);
          await _until(
            tester,
            () => find
                .byKey(const Key('daw_owner_share'))
                .hitTestable()
                .evaluate()
                .isNotEmpty,
            'The production Share chooser did not appear.',
          );
          await tester.tap(find.byKey(const Key('daw_owner_share')));
          await _until(
            tester,
            () => find
                .byKey(const ValueKey('cloud_share_recipient'))
                .hitTestable()
                .evaluate()
                .isNotEmpty,
            'PRO-178: Share must appear before access resolution or checkpoint work finishes.',
          );
          expect(service.resolves, 1);
          expect(service.resolved.isCompleted, false);
          expect(release.isCompleted, false);
          expect(find.text('Share project'), findsOneWidget);
          final recipient = find.byKey(const ValueKey('cloud_share_recipient'));
          await tester.enterText(recipient, 'friend@example.com');
          expect(find.text('Checking access…'), findsNothing);
          expect(tester.widget<IconButton>(find.byKey(const ValueKey('cloud_share_send'))).onPressed, isNull);
          final close = find.byKey(const ValueKey('cloud_share_close'));
          await tester.tap(close);
          await _until(
            tester,
            () => find.byType(CloudProjectShareEntry).evaluate().isEmpty,
            'Share did not close.',
          );
          service.resolved.complete(
            CloudProjectAccessItem.fromJson({
              'project_id': 'cp-share',
              'group_id': 'cp-share',
              'user_id': 'integration-user',
              'member_kind': 'original',
              'status': 'active',
              'storage_mode': 'blob_mixroom',
              'document_revision': 4,
            }),
          );
          await tester.pump();
          expect(find.byType(CloudProjectShareEntry), findsNothing);
          expect(shutdowns, 0);
          release.complete();
          await _until(
            tester,
            () => heldFinished,
            'The test checkpoint lock did not release.',
          );
          debugPrint(
            'PRO178_SHARE_OBSERVATION ${jsonEncode({'share_visible_while_access_pending': true, 'share_visible_while_checkpoint_held': true, 'late_reply_did_not_reopen': true, 'native_bridge': 'controlled'})}',
          );
          final back = semantic('daw.navigation.back').hitTestable();
          await _until(
            tester,
            () => back.evaluate().isNotEmpty,
            'Back did not become interactive after Share closed.',
          );
          await tester.tap(back.first);
          await _until(
            tester,
            () => !evaluation.isAttached,
            'The Share fixture editor did not close.',
          );
          expect(tester.takeException(), isNull);
          return;
        }
        final tempo = semantic('daw.tempo_settings').hitTestable();
        await _until(
          tester,
          () => tempo.evaluate().isNotEmpty,
          'Tempo control did not become interactive.',
        );
        await tester.longPress(tempo.first);
        await _until(
          tester,
          () => find.text('Set Tempo').evaluate().isNotEmpty,
          'Tempo dialog did not open.',
        );
        final input = find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(input, '143');
        await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
        await _until(
          tester,
          () => find.byType(Dialog).evaluate().isEmpty,
          'Tempo dialog did not close.',
        );
        expect(evaluation.snapshot()['tempo_bpm'], 143);
        if (captureUser != null) {
          final mixPanel = find.byWidgetPredicate(
            (widget) => widget is Tooltip && widget.message == 'Show Mix panel',
          );
          await tester.ensureVisible(mixPanel.first);

          await _until(
            tester,
            () => mixPanel.evaluate().isNotEmpty,
            'Mix panel control did not appear.',
          );
          await tester.tap(mixPanel.first);
          final gains = find.byType(PrettyGainSlider);
          if (gains.evaluate().isEmpty) {
            final expand = find
                .byWidgetPredicate(
                  (widget) =>
                      widget is Tooltip &&
                      widget.message == 'Expand Master Rack',
                )
                .hitTestable();
            await _until(
              tester,
              () => expand.evaluate().isNotEmpty,
              'Master Rack expand control did not appear.',
            );
            await tester.tap(expand.first);
          }
          await _until(
            tester,
            () => gains.evaluate().isNotEmpty,
            'Master gain control did not appear.',
          );
          await tester.ensureVisible(gains.first);
          final slider = find
              .descendant(of: gains.first, matching: find.byType(Slider))
              .hitTestable();
          await tester.drag(slider.first, const Offset(-40, 0));
        }
        final primary = (await tester.runAsync(
          () => File('${directory.path}/project.json').readAsString(),
        ))!;
        expect(
          (jsonDecode(primary) as Map)['tempoBpm'],
          120,
          reason: 'The latest edit must still be unsaved behind the lock.',
        );
        final back = semantic('daw.navigation.back').hitTestable();
        await _until(
          tester,
          () => back.evaluate().isNotEmpty,
          'Back control did not become interactive.',
        );
        final beforeShutdown = shutdowns;
        await tester.tap(back.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pump(const Duration(milliseconds: 16));
        try {
          if (captureUser != null) {
            await _until(
              tester,
              () => find
                  .text('How did your mix go?')
                  .hitTestable()
                  .evaluate()
                  .isNotEmpty,
              'PRO-178: opted-in Producer Capture review must still be offered on Exit.',
            );
            expect(find.text('Project library'), findsOneWidget);
            expect(release.isCompleted, false);
            await tester.tap(find.widgetWithText(TextButton, 'Skip'));
            await _until(
              tester,
              () => find.byType(Dialog).evaluate().isEmpty,
              'Capture review did not close.',
            );
          }
          expect(
            find.text('Project library').hitTestable(),
            findsOneWidget,
            reason: 'PRO-178: Exit must reveal the library while project-file work is held.',
          );
          final observer = tester.state(
            find.byType(AudioEditorScreen, skipOffstage: false),
          ) as WidgetsBindingObserver;
          final callsBeforeResume = nativeCalls.length;
          try {
            // Exercise the real Android legacy lifecycle callback of the retained
            // editor. It must not refresh/reclaim the native route after Exit.
            debugDefaultTargetPlatformOverride = TargetPlatform.android;
            observer.didChangeAppLifecycleState(AppLifecycleState.resumed);
          } finally {
            debugDefaultTargetPlatformOverride = TargetPlatform.linux;
          }
          await tester.pump();
          expect(
            nativeCalls.skip(callsBeforeResume),
            isNot(contains('refreshAudioRoute')),
            reason: 'PRO-178: a departed editor must not reclaim the audio route on app resume.',
          );
          await tester.tap(find.text('Project library'));
          expect(libraryTaps, 2);
          await _until(
            tester,
            () => opened.length == 2 && opened.last.isAttached,
            'The successor editor did not mount.',
          );
          expect(
            opened.last.snapshot()['project_ready'],
            false,
            reason: 'A successor must wait for the pending checkpoint and native lease.',
          );
          expect(
            nativeCalls.where((method) => method == 'initialise').length,
            1,
          );
          expect(heldFinished, false);
          expect(
            evaluation.isAttached,
            true,
            reason:
                'The edited document must survive until checkpoint completion.',
          );
          expect(
            shutdowns,
            beforeShutdown,
            reason: 'Do not shut down the native graph before its checkpoint.',
          );
        } finally {
          release.complete();
          await _until(
            tester,
            () =>
                heldFinished &&
                !evaluation.isAttached &&
                (opened.length == 1 ||
                    opened.last.snapshot()['project_ready'] == true),
            'The editor did not finish its checkpoint and disposal, or its successor did not reopen.',
          );
        }
        final saved = (await tester.runAsync(
          () => File('${directory.path}/project.json').readAsString(),
        ))!;
        expect((jsonDecode(saved) as Map)['tempoBpm'], 143);
        expect(
          shutdowns,
          beforeShutdown + 1,
          reason:
              'Late outgoing disposal must not shut down the successor graph.',
        );
        expect(opened.last.snapshot()['tempo_bpm'], 143);
        debugPrint(
          'PRO178_OBSERVATION ${jsonEncode({'library_usable_while_locked': true, 'unsaved_tempo_before_exit': 143, 'primary_tempo_while_locked': 120, 'reopened_tempo': 143, 'native_initialisations': nativeCalls.where((method) => method == 'initialise').length, 'outgoing_shutdowns': shutdowns - beforeShutdown, 'native_bridge': 'controlled; no audio output tested'})}',
        );
        await tester.tap(semantic('daw.navigation.back').hitTestable().first);
        await _until(
          tester,
          () => !opened.last.isAttached,
          'The successor did not finish Exit.',
        );
        await _until(
          tester,
          () => completedRoutes == opened.length,
          'Outgoing route completion did not settle.',
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        if (release != null && !release.isCompleted) release.complete();
        if (held != null) {
          for (var i = 0; i < 20 && !heldFinished; i++) {
            await tester.pump();
          }
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        service.close();
        sharedAuth?.dispose();
        captureUser?.dispose();
        PathProviderPlatform.instance = priorPaths;
        ProjectManager.setRootDirectoryForTesting(null);
        await tester.runAsync(() async {
          // A consented capture upload may finish a queued status-file write
          // after route disposal. Its temporary fixture is intentionally removed.
          for (var attempt = 0; ; attempt++) {
            try {
              if (await root.exists()) await root.delete(recursive: true);
              break;
            } on FileSystemException catch (error) {
              if (error.osError?.errorCode != 66 || attempt >= 20) rethrow;
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }
          }
        });
        debugDefaultTargetPlatformOverride = null;
        PlatformCapabilities.debugResetForCurrentPlatform();
      }
    },
  );
}
