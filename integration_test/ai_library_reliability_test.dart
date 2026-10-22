import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mixroom/ai/ai_library_scanner.dart';
import 'package:mixroom/ai/v3/ai_v3_context.dart';
import 'package:mixroom/ai/v3/ai_v3_contract.dart';
import 'package:mixroom/ai/v3/ai_v3_planner_service.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:mixroom/helpers/desktop_editor_prefs.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/sample_browser_roots.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/screens/audio_editor.dart';
// Tests isolate path_provider's existing platform implementation; no app dependency is added.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

class _Auth extends IntegrationTestAuthService {
  var accountId = 'integration-user';
  var generation = 0;
  @override
  int get sessionGeneration => generation;
  @override
  AuthUserProfile get signedInUser => AuthUserProfile(
    userId: accountId,
    email: 'fixture@mixroom.test',
    displayName: 'Test',
    provider: AuthProviderType.email,
    emailVerified: true,
    createdAt: DateTime.utc(2025),
  );
}

class _Planner implements AiV3Planner {
  final contexts = <AiV3CoreContext>[];
  Future<void> Function()? beforeReturn;
  @override
  Future<AiV3PlannerResult> plan({
    required AiV3CoreContext context,
    required String originalRequest,
    String? promptTraceId,
    String? conversationSessionId,
  }) async {
    contexts.add(context);
    final assets = (context.data['library_assets'] as List).cast<Map>();
    final kick = assets.where((asset) => asset['path'] == 'healthy/kick.wav');
    await beforeReturn?.call();
    return AiV3PlannerResult(
      plan: AiV3Plan(
        outcome: originalRequest == 'insert healthy sample'
            ? 'plan'
            : 'respond',
        userMessage: 'Folder reliability test completed.',
        commands: originalRequest == 'insert healthy sample'
            ? [
                AiV3Command(
                  commandId: 'place',
                  type: 'sample.place',
                  arguments: {
                    'destination': {
                      'row_id': (context.data['rows'] as List).first['row_id'],
                    },
                    'placements': [
                      {'asset_id': kick.single['asset_id'], 'start_beat': 0},
                    ],
                  },
                ),
              ]
            : const [],
      ),
      meta: const {'architecture': 'pro166_test'},
    );
  }
}

Uint8List _wav() {
  final bytes = ByteData(44 + 9600);
  void text(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      bytes.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  bytes.setUint32(4, bytes.lengthInBytes - 8, Endian.little);
  text(8, 'WAVEfmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, 1, Endian.little);
  bytes.setUint32(24, 48000, Endian.little);
  bytes.setUint32(28, 96000, Endian.little);
  bytes.setUint16(32, 2, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  text(36, 'data');
  bytes.setUint32(40, 9600, Endian.little);
  return bytes.buffer.asUint8List();
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'broken folder references cannot block AI and reselection recovers',
    (tester) async {
      final root = await Directory.systemTemp.createTemp('pro166_native_');
      final previousPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(root.path);
      ProjectManager.setRootDirectoryForTesting(root);
      SharedPreferences.setMockInitialValues({});
      await DawOnboardingPrefs.markSeen('integration-user');
      final previousError = FlutterError.onError;
      FlutterError.onError = (details) {
        final text = details.exceptionAsString();
        if (text.contains(
              'A SemanticsNode with action "increase" needs to be annotated',
            ) ||
            (text.contains("'package:flutter/src/rendering/object.dart'") &&
                text.contains("'node.built'"))) {
          return;
        }
        previousError?.call(details);
      };
      final healthy = await Directory('${root.path}/healthy').create();
      final broken = await Directory('${root.path}/broken').create();
      final moved = await Directory('${root.path}/moved').create();
      await File('${healthy.path}/kick.wav').writeAsBytes(_wav());
      await File('${broken.path}/snare.wav').writeAsBytes(_wav());
      final fixture = await createDevelopmentEvalFixture('empty_one_row');
      final planner = _Planner();
      final auth = _Auth();
      var brokenAvailable = false;
      var allUnavailable = false;
      var allEmpty = false;
      var scans = 0;
      Completer<AiLibraryRootScanResult>? pendingScan;
      Completer<void>? scanStarted;
      final nativeCalls = <String>[];
      var renewalFails = false;
      var nextToken = 'renewed';
      Completer<Map<String, Object?>>? pendingRestore;
      Completer<void>? restoreStarted;
      String? deferredRestorePath;
      Completer<bool>? pendingScope;
      Completer<void>? scopeStarted;
      const channel = MethodChannel('mixroom/sample_browser_access');
      const scopeChannel = MethodChannel('accessing_security_scoped_resource');
      final messenger = tester.binding.defaultBinaryMessenger;
      // Exercise the real native error translation before installing the deterministic fixture.
      expect(
        await SampleBrowserAccess.restore(
          SampleBrowserRootAccess(
            path: broken.path,
            persistentToken: 'invalid bookmark !',
          ),
        ),
        isNull,
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        nativeCalls.add('${call.method}:${args['token'] ?? ''}');
        if (call.method == 'createBookmark') {
          return {'path': args['path'], 'persistentToken': nextToken};
        }
        if (call.method == 'restoreAccess') {
          if (pendingRestore != null) {
            final pending = pendingRestore!;
            pendingRestore = null;
            deferredRestorePath = args['path'] as String;
            restoreStarted!.complete();
            return pending.future;
          }
          if (args['token'] == 'invalid' || renewalFails) {
            throw PlatformException(code: 'access_denied');
          }
          return {
            'path': args['token'] == 'moved-token' ? moved.path : args['path'],
            'persistentToken': args['token'],
          };
        }
        return null;
      });
      messenger.setMockMethodCallHandler(scopeChannel, (call) async {
        if (pendingScope != null &&
            (call.arguments as Map)['filePath'] == healthy.path) {
          final pending = pendingScope!;
          pendingScope = null;
          scopeStarted!.complete();
          return pending.future;
        }
        return false;
      });
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(scopeChannel, null);
        FlutterError.onError = previousError;
        PathProviderPlatform.instance = previousPaths;
        ProjectManager.setRootDirectoryForTesting(null);
        auth.dispose();
        await root.delete(recursive: true);
      });
      const account = 'integration-user';
      final access = [
        SampleBrowserRootAccess(path: healthy.path, persistentToken: 'invalid'),
        SampleBrowserRootAccess(path: broken.path, persistentToken: 'invalid'),
        SampleBrowserRootAccess(
          path: '${root.path}/old',
          persistentToken: 'moved-token',
        ),
        SampleBrowserRootAccess(path: moved.path),
      ];
      await DesktopEditorPrefs.saveSampleBrowserAccess(account, access);
      await MobileSampleBrowserPrefs.saveSampleBrowserAccess(account, access);

      AudioEditorEvaluationController controller() =>
          AudioEditorEvaluationController(
            aiV3Planner: planner,
            libraryRootScanner: (path) async {
              scans++;
              if (path == healthy.path && pendingScan != null) {
                final pending = pendingScan!;
                pendingScan = null;
                scanStarted!.complete();
                return pending.future;
              }
              if (allUnavailable) {
                return const AiLibraryRootScanResult(
                  entries: [],
                  available: false,
                );
              }
              if (allEmpty) {
                return const AiLibraryRootScanResult(
                  entries: [],
                  available: true,
                );
              }
              return scanAiLibraryAudioRoot(
                path,
                audioExtensions: {
                  '.wav',
                  '.wave',
                  '.mp3',
                  '.flac',
                  '.aif',
                  '.aiff',
                  '.m4a',
                  '.aac',
                  '.ogg',
                  '.opus',
                  '.caf',
                },
                listDirectory: path == broken.path && !brokenAvailable
                    ? (_) async* {
                        yield File('${broken.path}/snare.wav');
                        throw const FileSystemException('revoked descendant');
                      }
                    : null,
              );
            },
          );
      Future<void> open(
        AudioEditorEvaluationController controller, {
        Future<void> Function()? beforeReady,
      }) async {
        await tester.pumpWidget(
          buildIntegrationTestApp(
            authServiceOverride: auth,
            home: AudioEditorScreen(
              mode: 'edit',
              projectDir: fixture.directory,
              isProEntitled: true,
              evaluationController: controller,
            ),
          ),
        );
        await beforeReady?.call();
        for (var i = 0; i < 600; i++) {
          if (controller.isAttached &&
              controller.snapshot()['project_ready'] == true) {
            return;
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
        fail('Editor did not become ready');
      }

      if (Platform.isMacOS || Platform.isLinux) {
        // Use the production scanner and real OS failures, independently of the
        // deterministic scanner override used for the lifecycle checks below.
        final blocked = await Directory('${broken.path}/blocked').create();
        await File('${blocked.path}/clap.wav').writeAsBytes(_wav());
        Future<void> chmod(Directory directory, String mode) async {
          final result = await Process.run('/bin/chmod', [
            mode,
            directory.path,
          ]);
          expect(
            result.exitCode,
            0,
            reason: 'Permission fixture setup/cleanup',
          );
        }

        try {
          await chmod(broken, '000');
          expect(await broken.exists(), isTrue);
          await expectLater(
            broken.list().toList(),
            throwsA(isA<FileSystemException>()),
            reason: 'The fixture must reproduce an existing unreadable folder',
          );
          final actual = AudioEditorEvaluationController(aiV3Planner: planner);
          await open(actual);
          await actual.submit('insert healthy sample');
          expect(
            planner.contexts,
            hasLength(1),
            reason: 'An existing unreadable root must not block AI dispatch',
          );
          expect(actual.snapshot()['clips'], hasLength(1));
          expect(
            (planner.contexts.last.data['library_assets'] as List).any(
              (e) => (e['path'] as String).startsWith('broken/'),
            ),
            isFalse,
          );
          await actual.undo();
          await chmod(broken, '700');
          expect(
            ((await actual.libraryContext())['sample_paths'] as Map).keys,
            contains('broken/snare.wav'),
            reason: 'Restored access must recover on the next request',
          );

          await chmod(blocked, '000');
          await actual.addSampleFolder(broken.path);
          await actual.submit('explain project with unreadable descendant');
          expect(planner.contexts, hasLength(2));
          final descendantFailure = await actual.libraryContext();
          expect(
            (descendantFailure['sample_paths'] as Map).keys,
            contains('healthy/kick.wav'),
          );
          expect(
            (descendantFailure['sample_paths'] as Map).keys.any(
              (path) => (path as String).startsWith('broken/'),
            ),
            isFalse,
            reason: 'An unreadable descendant excludes its entire root',
          );
          await chmod(blocked, '700');
          expect(
            ((await actual.libraryContext())['sample_paths'] as Map).keys,
            containsAll(['broken/snare.wav', 'broken/blocked/clap.wav']),
          );
          await tester.pumpWidget(const SizedBox.shrink());
        } finally {
          await chmod(broken, '700');
          await chmod(blocked, '700');
        }
        await blocked.delete(recursive: true);
        planner.contexts.clear();
        nativeCalls.clear();
        await DesktopEditorPrefs.saveSampleBrowserAccess(account, access);
        await MobileSampleBrowserPrefs.saveSampleBrowserAccess(account, access);
      }

      final first = controller();
      await open(first);
      await first.submit('explain project');
      expect(
        planner.contexts,
        hasLength(1),
        reason: 'Actual editor submission reaches AI dispatch',
      );
      final initial = await first.libraryContext();
      expect(
        (initial['sample_paths'] as Map).keys,
        contains('healthy/kick.wav'),
      );
      expect(
        (initial['sample_paths'] as Map).keys,
        isNot(contains('broken/snare.wav')),
      );
      expect(initial['snapshot'], isNot(contains('snare.wav')));
      expect(initial['snapshot'], contains('built_in_instruments:'));
      expect(
        (initial['diagnostics'] as Map)['library_unavailable_root_count'],
        greaterThan(0),
      );
      final restoredPaths = (initial['access'] as List)
          .map((e) => e['path'])
          .toList();
      expect(restoredPaths, isNot(contains('${root.path}/old')));
      expect(restoredPaths.where((path) => path == moved.path), hasLength(1));

      expect(
        (planner.contexts.last.data['library_assets'] as List).any(
          (e) => e['path'] == 'broken/snare.wav',
        ),
        isFalse,
      );
      await first.submit('insert healthy sample');
      expect(planner.contexts, hasLength(2));
      expect(first.snapshot()['clips'], hasLength(1));
      await first.undo();
      expect(first.snapshot()['clips'], isEmpty);
      final beforeUnavailableAction = first.snapshot();
      planner.beforeReturn = () async =>
          File('${healthy.path}/kick.wav').delete();
      await first.submit('insert healthy sample');
      expect(planner.contexts, hasLength(3));
      expect(first.snapshot()['clips'], isEmpty);
      expect(
        first.snapshot()['undo_depth'],
        beforeUnavailableAction['undo_depth'],
      );
      planner.beforeReturn = null;
      await File('${healthy.path}/kick.wav').writeAsBytes(_wav());

      brokenAvailable = true;
      final recovered = await first.libraryContext();
      expect(
        (recovered['sample_paths'] as Map).keys,
        contains('broken/snare.wav'),
      );
      final scanCount = scans;
      expect((await first.libraryContext())['cache_hit'], isTrue);
      expect(
        scans,
        scanCount,
        reason: 'Complete scans keep normal cache reuse',
      );

      expect(await first.addSampleFolder(broken.path), isFalse);
      final refreshed = await first.libraryContext();
      expect(refreshed['cache_hit'], isFalse);
      expect(
        nativeCalls,
        isNot(contains('releaseAccess:invalid')),
        reason: 'The healthy root still retains the shared old token',
      );
      final saved = Platform.isMacOS
          ? await DesktopEditorPrefs.loadSampleBrowserAccess(account)
          : await MobileSampleBrowserPrefs.loadSampleBrowserAccess(account);
      expect(
        saved.singleWhere((e) => e.path == broken.path).persistentToken,
        'renewed',
      );
      renewalFails = true;
      await first.addSampleFolder(broken.path);
      expect(
        ((await first.libraryContext())['access'] as List).singleWhere(
          (e) => e['path'] == broken.path,
        )['persistentToken'],
        'renewed',
      );
      renewalFails = false;

      // Concurrent renewals release the token actually replaced at commit time.
      nextToken = 'slow';
      final slowRestore = Completer<Map<String, Object?>>();
      pendingRestore = slowRestore;
      final slowStarted = Completer<void>();
      restoreStarted = slowStarted;
      final renewingSlowly = first.addSampleFolder(healthy.path);
      await slowStarted.future;
      nextToken = 'fast';
      await first.addSampleFolder(healthy.path);
      slowRestore.complete({'path': healthy.path, 'persistentToken': 'slow'});
      await renewingSlowly;
      expect(nativeCalls, contains('releaseAccess:fast'));
      nextToken = 'renewed';

      // An older scan must not publish after a same-path reselection invalidates it.
      await first.addSampleFolder(healthy.path);
      expect(nativeCalls, contains('releaseAccess:invalid'));

      // Removing one root must retain a grant still used by another root.
      first.removeSampleFolder(healthy.path);
      expect(nativeCalls, isNot(contains('releaseAccess:renewed')));
      await first.addSampleFolder(healthy.path);

      // Default-root preparation is part of the build and must respect newer removals.
      final preparingScope = Completer<bool>();
      pendingScope = preparingScope;
      final preparingStarted = Completer<void>();
      scopeStarted = preparingStarted;
      final preparing = first.libraryContext();
      await preparingStarted.future;
      first.removeSampleFolder(healthy.path);
      preparingScope.complete(false);
      final afterRemoval = await preparing;
      expect(
        (afterRemoval['access'] as List).map((e) => e['path']),
        isNot(contains(healthy.path)),
      );
      expect(
        (afterRemoval['sample_paths'] as Map).keys,
        isNot(contains('healthy/kick.wav')),
      );
      await first.addSampleFolder(healthy.path);

      // Removing a root while its grant refreshes must not re-add it later.
      nextToken = 'removed';
      final removedRestore = Completer<Map<String, Object?>>();
      pendingRestore = removedRestore;
      final removedStarted = Completer<void>();
      restoreStarted = removedStarted;
      final removing = first.addSampleFolder(healthy.path);
      await removedStarted.future;
      first.removeSampleFolder(healthy.path);
      removedRestore.complete({
        'path': healthy.path,
        'persistentToken': 'removed',
      });
      expect(await removing, isFalse);
      expect(nativeCalls, contains('releaseAccess:removed'));
      expect(
        ((await first.libraryContext())['access'] as List).map(
          (e) => e['path'],
        ),
        isNot(contains(healthy.path)),
      );
      nextToken = 'renewed';
      await first.addSampleFolder(healthy.path);

      final stale = Completer<AiLibraryRootScanResult>();
      pendingScan = stale;
      final started = Completer<void>();
      scanStarted = started;
      final building = first.libraryContext();
      await started.future;
      await first.addSampleFolder(healthy.path);
      stale.complete(
        const AiLibraryRootScanResult(entries: ['stale.wav'], available: true),
      );
      final current = await building;
      expect(
        (current['sample_paths'] as Map).keys,
        contains('healthy/kick.wav'),
      );
      expect(
        (current['sample_paths'] as Map).keys,
        isNot(contains('healthy/stale.wav')),
      );

      // Invalidation also removes previously indexed assets, even if every root fails.
      allUnavailable = true;
      await first.addSampleFolder(healthy.path);
      final unavailable = await first.libraryContext();
      expect(unavailable['sample_paths'], isEmpty);
      expect(unavailable['role_paths'], isEmpty);
      expect(
        (unavailable['client_context'] as Map)['ai_v3_library_assets'],
        isEmpty,
      );
      expect(
        (unavailable['client_context'] as Map)['ai_v3_instrument_catalog'],
        isNotEmpty,
      );
      await first.submit('explain project without samples');
      expect(planner.contexts, hasLength(4));
      expect(planner.contexts.last.data['library_assets'], isEmpty);
      allUnavailable = false;
      expect((await first.libraryContext())['sample_paths'], isNotEmpty);

      allEmpty = true;
      await first.addSampleFolder(healthy.path);
      final empty = await first.libraryContext();
      expect(empty['sample_paths'], isEmpty);
      expect(empty['role_paths'], isEmpty);
      expect(
        (empty['diagnostics'] as Map)['library_unavailable_root_count'],
        0,
      );
      final emptyScanCount = scans;
      expect((await first.libraryContext())['cache_hit'], isTrue);
      expect(scans, emptyScanCount);
      await first.submit('explain project with empty folders');
      expect(planner.contexts, hasLength(5));
      expect(planner.contexts.last.data['library_assets'], isEmpty);
      allEmpty = false;
      await first.addSampleFolder(healthy.path);

      await tester.pumpWidget(const SizedBox.shrink());
      final reopened = controller();
      // Startup restoration must preserve edits made while an old grant waits.
      final startupRestore = Completer<Map<String, Object?>>();
      pendingRestore = startupRestore;
      final startupStarted = Completer<void>();
      restoreStarted = startupStarted;
      String? removedDuringRestore;
      String? refreshedDuringRestore;
      try {
        final startupAdded = await Directory('${root.path}/startup-added')
            .create(recursive: true);
        await open(
          reopened,
          beforeReady: () async {
            for (var i = 0; i < 100 && !startupStarted.isCompleted; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
            expect(startupStarted.isCompleted, isTrue);
            removedDuringRestore = deferredRestorePath!;
            refreshedDuringRestore = removedDuringRestore == healthy.path
                ? broken.path
                : healthy.path;
            nextToken = 'startup-refreshed';
            await reopened.addSampleFolder(refreshedDuringRestore!);
            nextToken = 'startup-fresh';
            await reopened.addSampleFolder(startupAdded.path);
            reopened.removeSampleFolder(removedDuringRestore!);
            startupRestore.complete({
              'path': removedDuringRestore,
              'persistentToken': 'stale-startup',
            });
          },
        );
        final afterStartup = await reopened.libraryContext();
        expect(
          (afterStartup['access'] as List).map((entry) => entry['path']),
          isNot(contains(removedDuringRestore)),
          reason: 'A delayed restore must not resurrect a removed root',
        );
        expect(
          (afterStartup['access'] as List).singleWhere(
            (e) => e['path'] == startupAdded.path,
          )['persistentToken'],
          'startup-fresh',
          reason: 'A delayed restore must not discard a newly added root',
        );
        expect(nativeCalls, contains('releaseAccess:stale-startup'));
        expect(nativeCalls, isNot(contains('releaseAccess:startup-fresh')));
        expect(
          (afterStartup['access'] as List).singleWhere(
            (entry) => entry['path'] == refreshedDuringRestore,
          )['persistentToken'],
          'startup-refreshed',
          reason: 'A delayed restore must not overwrite a newer grant',
        );
        expect(nativeCalls, isNot(contains('releaseAccess:startup-refreshed')));
      } catch (error, stackTrace) {
        debugPrintSynchronously(
          'Startup restoration regression failed: $error\n$stackTrace',
        );
        rethrow;
      }

      // A grant that completes for a replaced account cannot update either account.
      nextToken = 'late';
      final lateRestore = Completer<Map<String, Object?>>();
      pendingRestore = lateRestore;
      final lateStarted = Completer<void>();
      restoreStarted = lateStarted;
      final replacing = reopened.addSampleFolder(healthy.path);
      await lateStarted.future;
      auth.accountId = 'other-account';
      auth.generation++;
      lateRestore.complete({'path': healthy.path, 'persistentToken': 'late'});
      expect(await replacing, isFalse);
      expect(nativeCalls, contains('releaseAccess:late'));
      expect(
        await DesktopEditorPrefs.loadSampleBrowserAccess('other-account'),
        isEmpty,
      );
      expect(
        await MobileSampleBrowserPrefs.loadSampleBrowserAccess('other-account'),
        isEmpty,
      );

      // Disposed editors also release a late grant without publishing or persisting it.
      auth.accountId = account;
      auth.generation++;
      nextToken = 'disposed';
      final disposedRestore = Completer<Map<String, Object?>>();
      pendingRestore = disposedRestore;
      final disposedStarted = Completer<void>();
      restoreStarted = disposedStarted;
      final disposing = reopened.addSampleFolder(healthy.path);
      await disposedStarted.future;
      await tester.pumpWidget(const SizedBox.shrink());
      disposedRestore.complete({
        'path': healthy.path,
        'persistentToken': 'disposed',
      });
      expect(await disposing, isFalse);
      expect(nativeCalls, contains('releaseAccess:disposed'));
    },
  );
}
