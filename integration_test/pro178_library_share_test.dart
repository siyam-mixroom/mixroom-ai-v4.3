import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/projects.dart';
import 'package:mixroom/widgets/cloud_project_share_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/cloud_bundle_fixture.dart';
import '../test/support/cloud_download_fixture.dart';
import '../test/support/shared_asset_read_gate.dart';
import 'support/pro178_loopback_cloud.dart';
import 'test_harness.dart';

Finder _semantic(String id) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.identifier == id,
);

Future<void> _wait(
  WidgetTester tester,
  bool Function() ready,
  String message, {
  Duration timeout = const Duration(seconds: 45),
}) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < timeout) {
    expect(WidgetsBinding.instance.lifecycleState, AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 16));
    if (ready()) return;
  }
  throw StateError(message);
}

int _gesturePointer = 1780100;

Future<double> _tempoDialog(WidgetTester tester, {double? edit}) async {
  debugPrint('[PRO178_HARNESS] tempo_edit_begin expected=$edit');
  await _wait(tester, () {
    final control = _semantic('daw.tempo_settings').hitTestable();
    if (control.evaluate().isEmpty) return false;
    final route = ModalRoute.of(tester.element(control.first));
    return route?.isCurrent == true &&
        route?.secondaryAnimation?.status == AnimationStatus.dismissed;
  }, 'Tempo control did not become interactive');
  await tester.longPress(
    _semantic('daw.tempo_settings').hitTestable().first,
    pointer: ++_gesturePointer,
    kind: ui.PointerDeviceKind.mouse,
  );
  await _wait(
    tester,
    () => find.text('Set Tempo').evaluate().isNotEmpty,
    'Tempo dialog did not open',
  );
  final input = find.descendant(
    of: find.byType(Dialog),
    matching: find.byType(TextField),
  );
  final apply = find.widgetWithText(FilledButton, 'Apply');
  await _wait(
    tester,
    () =>
        input.evaluate().isNotEmpty &&
        ModalRoute.of(tester.element(input))?.animation?.status ==
            AnimationStatus.completed &&
        apply.hitTestable().evaluate().isNotEmpty,
    'Tempo dialog opening transition did not finish',
    timeout: const Duration(seconds: 15),
  );
  // IntegrationTest deliberately leaves TestTextInput unregistered. Deliver
  // the editing value to the real EditableText client, as the native comments
  // journeys do, then activate the actual dialog Apply button.
  final initial = double.parse(
    tester.widget<TextField>(input).controller!.text,
  );
  if (edit == null) {
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await _wait(
      tester,
      () => find.byType(Dialog).evaluate().isEmpty,
      'Tempo inspection did not close',
    );
    return initial;
  }
  final text = edit.toString();
  tester
      .state<EditableTextState>(
        find.descendant(of: input, matching: find.byType(EditableText)),
      )
      .userUpdateTextEditingValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        ),
        SelectionChangedCause.keyboard,
      );
  expect(tester.widget<TextField>(input).controller!.text, text);
  debugPrint('[PRO178_HARNESS] tempo_edit_value_delivered');
  await tester.tap(
    apply.hitTestable().first,
    pointer: ++_gesturePointer,
    kind: ui.PointerDeviceKind.mouse,
  );
  debugPrint('[PRO178_HARNESS] tempo_edit_apply_tapped');
  await _wait(
    tester,
    () => find.byType(Dialog).evaluate().isEmpty,
    'Tempo edit did not close',
  );
  return initial;
}

Future<void> _share(WidgetTester tester) async {
  await tester.tap(_semantic('daw.export').hitTestable().first);
  final share = find.byKey(const Key('daw_owner_share')).hitTestable();
  await _wait(
    tester,
    () => share.evaluate().isNotEmpty,
    'Share chooser unavailable',
  );
  await tester.tap(share.first);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Native verification may combine framework assertions with actual desktop
  // pointer input from the automation client. Keep normal test defaults unless
  // this explicit native-input mode is selected before testWidgets starts.
  binding.shouldPropagateDevicePointerEvents = const bool.fromEnvironment(
    'PRO178_NATIVE_POINTER_INPUT',
  );
  setUpAll(() async {
    // Allow the automation client to focus this isolated verification app and
    // initialize native accessibility before testWidgets records its handles.
    const focusGrace = int.fromEnvironment('PRO178_FOCUS_GRACE_SECONDS');
    if (focusGrace > 0) {
      await Future<void>.delayed(Duration(seconds: focusGrace));
    }
    final initial = ui.PlatformDispatcher.instance.initialLifecycleState;
    if (binding.lifecycleState == null && initial.isNotEmpty) {
      binding.platformDispatcher.initialLifecycleStateTestValue = initial;
      binding.readTestInitialLifecycleStateFromNativeWindow();
      binding.platformDispatcher.resetInitialLifecycleState();
    }
    final foreground = Stopwatch()..start();
    while (binding.lifecycleState != AppLifecycleState.resumed &&
        foreground.elapsed < const Duration(seconds: 45)) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(binding.lifecycleState, AppLifecycleState.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  testWidgets(
    'real library, Share cancellation/retry and retained Exit preserve the complete project',
    (tester) async {
      final root = await Directory.systemTemp.createTemp(
        'pro178-library-share-',
      );
      final originalIO = IOOverrides.current;
      ProjectManager.setRootDirectoryForTesting(root);
      SharedPreferences.setMockInitialValues({});
      await DawOnboardingPrefs.markSeen('owner');
      final auth = downloadAuth();
      final cloud = await Pro178LoopbackCloud.start(root);
      final directory = await ProjectManager.createNewProjectDir(
        name: 'PRO178 three songs',
      );
      final audio = await Directory('${directory.path}/audio')
          .create(recursive: true);
      final hashes = <String, String>{};
      for (var i = 0; i < 3; i++) {
        final file = await File('${audio.path}/tone_$i.wav').writeAsBytes(
          cloudToneWav(
            duration: const Duration(seconds: 180),
            frequencyHz: 440.0 + 110 * i,
            amplitude: .12,
          ),
          flush: true,
        );
        hashes['audio/tone_$i.wav'] = sha256
            .convert(await file.readAsBytes())
            .toString();
      }
      final source = <String, dynamic>{
        'version': 6,
        'projectId': 'pro178-library-own',
        'name': 'PRO178 three songs',
        'nameConfirmed': true,
        'createdAt': 1700000000178,
        'lastOpenedAt': 1700000000178,
        'tempoBpm': 120.0,
        'tempoStretchEnabled': false,
        'projectKey': 'C',
        'rows': [
          for (var i = 0; i < 3; i++)
            {
              'rowId': 17800 + i,
              'name': 'Source $i',
              'kind': 'audio',
              'iconId': 0,
            },
        ],
        'tracks': [
          for (var i = 0; i < 3; i++)
            {
              'fileName': 'tone_$i.wav',
              'clipId': 'pro178-clip-$i',
              'clipType': 'audio',
              'rowIndex': i,
              'rowId': 17800 + i,
              'offset': 0.0,
              'trimStartMs': 0,
              'trimEndMs': 180000,
              'audioDurationMs': 180000,
              'gain': 1.0,
              'normalizeVolume': false,
              'automation': [
                {'x': 0.0, 'volume': 1.0},
                {'x': 1.0, 'volume': 1.0},
              ],
            },
        ],
      };
      await ProjectManager.writeProjectJson(directory, source);
      final shared = await Directory(
        '${SharedCloudCachePaths.accountRoot(root, 'owner').path}/shared',
      ).create(recursive: true);
      final sharedAudio = await Directory('${shared.path}/audio').create();
      final sharedFile = await File('${sharedAudio.path}/shared.wav')
          .writeAsBytes(cloudToneWav());
      final sharedJson = <String, dynamic>{
        'version': 6,
        'projectId': 'pro178-library-shared',
        'name': 'PRO178 shared cache',
        'nameConfirmed': true,
        'tempoBpm': 120.0,
        'cloudAccountId': 'owner',
        'cloudProjectId': 'shared-cp',
        'cloudGroupId': 'shared-cp',
        'cloudDocumentRevision': 4,
        'tracks': [
          {'fileName': 'shared.wav', 'rowIndex': 0},
        ],
      };
      await ProjectManager.writeProjectJson(shared, sharedJson);
      final now = DateTime.now().toUtc().toIso8601String();
      final record = SharedCloudCacheRecord(
        VerifiedCloudDownload(
          accountId: 'owner',
          ownerId: 'publisher',
          groupId: 'shared-cp',
          projectId: 'shared-cp',
          role: 'editor',
          revision: 4,
          sizeBytes: 4,
          contentMd5: '1B2M2Y8AsgTpgAmY7PhCfg==',
          etag: '"verified"',
        ),
        shared,
        'pro178-library-shared',
        ProjectCompatibilityService.cloudChangeFingerprint(sharedJson),
        'Publisher',
        now,
        accessRole: 'editor',
        accessVerifiedAt: now,
        baselineTitle: sharedJson['name'] as String,
        assetsFingerprint: await cloudProjectAssetsFingerprint(
          shared,
          includeCompatibility: true,
        ),
      );
      final store = SharedCloudCacheStore(root);
      await store.prepare(record);
      await store.complete(record);
      expect(await record.hasLocalChanges(), false);
      final sharedBefore = await File('${shared.path}/project.json')
          .readAsString();
      var gate = SharedAssetReadGate(sharedFile);
      IOOverrides.global = gate;
      final result = <String, dynamic>{
        'root': root.path,
        'source_audio_sha256': hashes,
        'clip_count': 3,
        'clip_seconds': 180,
        'native_bridge': 'real macOS JUCE',
        'cloud_transport': 'real streaming HTTP to isolated loopback fixture',
        'passed': false,
      };
      Completer<void>? releaseCheckpoint;
      Future<void>? heldCheckpoint;
      Timer? heartbeat;
      final gaps = <double>[];
      final gapClock = Stopwatch()..start();
      var lastTick = gapClock.elapsedMicroseconds;
      try {
        debugPrint('[PRO178_FLOW] fixture_ready');
        final cold = Stopwatch()..start();
        await tester.pumpWidget(
          buildIntegrationTestApp(
            authServiceOverride: auth,
            home: ProjectsScreen(
              cloudProjectService: cloud.service,
              hideDemoProjects: true,
              showBackground: false,
              libraryNavigationEnabled: true,
            ),
          ),
        );
        final tile = _semantic('device_project_pro178-library-own');
        await _wait(
          tester,
          () =>
              gate.entered.isCompleted &&
              tile.hitTestable().evaluate().isNotEmpty,
          'Real library rows blocked by shared audio verification',
        );
        expect(gate.released.isCompleted, false);
        expect(find.text('Checking for updates…'), findsOneWidget);
        result['cold_library_usable_while_hash_held_ms'] =
            cold.elapsedMicroseconds / 1000;
        await tester.tap(tile.hitTestable().first);
        await _wait(
          tester,
          () =>
              _semantic('daw.tempo_settings')
                  .hitTestable()
                  .evaluate()
                  .isNotEmpty,
          'Real project tile did not open editor',
        );
        gate.release();
        final firstEditor = tester.state(find.byType(AudioEditorScreen));
        expect(await _tempoDialog(tester, edit: 137), 120);
        await _wait(
          tester,
          () => _semantic('daw.export').hitTestable().evaluate().isNotEmpty,
          'Export unavailable',
        );
        lastTick = gapClock.elapsedMicroseconds;
        heartbeat = Timer.periodic(const Duration(milliseconds: 16), (_) {
          final now = gapClock.elapsedMicroseconds;
          gaps.add((now - lastTick) / 1000);
          lastTick = now;
        });
        final shareClock = Stopwatch()..start();
        await _share(tester);
        await _wait(
          tester,
          () => find
              .byKey(const ValueKey('cloud_preparation_progress'))
              .hitTestable()
              .evaluate()
              .isNotEmpty,
          'Share preparation surface did not appear',
        );
        result['share_preparation_visible_ms'] =
            shareClock.elapsedMicroseconds / 1000;
        await _wait(
          tester,
          () =>
              cloud.uploads.isNotEmpty ||
              cloud.failures.isNotEmpty ||
              find
                  .byKey(const ValueKey('cloud_preparation_error'))
                  .evaluate()
                  .isNotEmpty,
          'Real ZIP preparation did not reach PUT',
          timeout: const Duration(seconds: 90),
        );
        expect(cloud.failures, isEmpty);
        expect(
          find.byKey(const ValueKey('cloud_preparation_error')),
          findsNothing,
        );
        result['first_share_to_uploaded_bytes_ms'] =
            shareClock.elapsedMicroseconds / 1000;
        expect(cloud.uploads, hasLength(1));
        expect(cloud.completed, 0);
        expect(cloud.uploads.single['audio_sha256'], hashes);
        expect((cloud.uploads.single['project'] as Map)['tempoBpm'], 137);
        final cancel = Stopwatch()..start();
        await tester.tap(
          find.byKey(const ValueKey('cloud_prepare_cancel')).hitTestable(),
        );
        await _wait(
          tester,
          () =>
              find.byType(CloudProjectShareEntry).evaluate().isEmpty &&
              _semantic('daw.tempo_settings')
                  .hitTestable()
                  .evaluate()
                  .isNotEmpty,
          'Cancel did not restore usable editor',
        );
        result['share_cancel_to_usable_editor_ms'] =
            cancel.elapsedMicroseconds / 1000;
        expect(cloud.completed, 0);
        cloud.releaseUploads();
        await _wait(
          tester,
          () => cloud.aborted == 1,
          'Cancelled upload was not aborted safely',
        );
        await CloudProjectOperations.waitForIdle(
          'family:owner',
          personalCloudProjectId('owner', 'pro178-library-own'),
        );
        await tester.pump();
        expect(
          (await ProjectManager.readProjectJson(
            directory,
          ))['cloudDocumentRevision'],
          isNull,
        );
        debugPrint('[PRO178_FLOW] cancelled_upload_verified');
        final retry = Stopwatch()..start();
        await _share(tester);
        final recipient = find.byKey(const ValueKey('cloud_share_recipient'));
        await _wait(
          tester,
          () =>
              recipient.hitTestable().evaluate().isNotEmpty ||
              cloud.failures.isNotEmpty ||
              find
                  .byKey(const ValueKey('cloud_preparation_error'))
                  .evaluate()
                  .isNotEmpty ||
              find
                  .byKey(const ValueKey('cloud_share_error'))
                  .evaluate()
                  .isNotEmpty,
          'Share retry did not reach verified invitation controls',
          timeout: const Duration(seconds: 90),
        );
        expect(cloud.failures, isEmpty);
        expect(
          find.byKey(const ValueKey('cloud_preparation_error')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('cloud_share_error')), findsNothing);
        expect(recipient.hitTestable(), findsOneWidget);
        expect(tester.widget<TextField>(recipient).enabled, true);
        await _wait(
          tester,
          () =>
              find
                  .byKey(const Key('cloud_general_access'))
                  .evaluate()
                  .isNotEmpty ||
              find.byKey(const Key('cloud_link_error')).evaluate().isNotEmpty,
          'Share link settings did not finish loading',
        );
        expect(find.byKey(const Key('cloud_general_access')), findsOneWidget);
        expect(find.byKey(const Key('cloud_link_error')), findsNothing);
        expect(find.byKey(const ValueKey('cloud_people_error')), findsNothing);

        result['share_retry_to_usable_invitation_controls_ms'] =
            retry.elapsedMicroseconds / 1000;
        expect(cloud.completed, 1);
        expect(cloud.uploads, hasLength(2));
        expect(cloud.uploads.last['audio_sha256'], hashes);
        expect((cloud.uploads.last['project'] as Map)['tempoBpm'], 137);
        expect(
          find.byKey(const ValueKey('cloud_preparation_progress')),
          findsNothing,
        );
        final published = await ProjectManager.readProjectJson(directory);
        expect(published['cloudDocumentRevision'], 1);
        expect(published['tempoBpm'], 137);
        expect(published['cloudAccountId'], 'owner');
        await tester.tap(
          find.byKey(const ValueKey('cloud_share_close')).hitTestable(),
        );
        await _wait(
          tester,
          () => find.byType(CloudProjectShareEntry).evaluate().isEmpty,
          'Share did not close',
        );
        heartbeat.cancel();
        final sorted = List<double>.of(gaps)..sort();
        result['preparation_heartbeat_ms'] = {
          'samples': sorted.length,
          'max': sorted.last,
          'p95':
              sorted[(sorted.length * .95).floor().clamp(0, sorted.length - 1)],
        };
        final acquired = Completer<void>();
        releaseCheckpoint = Completer<void>();
        heldCheckpoint = ProjectFileOperations.exclusive(directory, () async {
          acquired.complete();
          await releaseCheckpoint!.future;
        });
        await acquired.future;
        await _tempoDialog(tester, edit: 149);
        gate = SharedAssetReadGate(sharedFile);
        IOOverrides.global = gate;
        final exit = Stopwatch()..start();
        await tester.tap(_semantic('daw.navigation.back').hitTestable().first);
        await _wait(
          tester,
          () => tile.hitTestable().evaluate().isNotEmpty,
          'Exit did not return to usable actual project library',
          timeout: const Duration(seconds: 2),
        );
        result['exit_to_usable_actual_library_ms'] =
            exit.elapsedMicroseconds / 1000;
        expect(releaseCheckpoint.isCompleted, false);
        expect(firstEditor.mounted, true);
        await _wait(
          tester,
          () => gate.entered.isCompleted,
          'Natural library refresh did not check shared audio',
        );
        final libraryState = tester.state(find.byType(ProjectsScreen));
        await tester.tap(tile.hitTestable().first);
        await _wait(
          tester,
          () => find.byType(AudioEditorScreen).evaluate().isNotEmpty,
          'Rapid reopen failed',
        );
        expect(firstEditor.mounted, true);
        expect(releaseCheckpoint.isCompleted, false);
        releaseCheckpoint.complete();
        await heldCheckpoint;
        await _wait(
          tester,
          () =>
              !firstEditor.mounted &&
              _semantic('daw.tempo_settings')
                  .hitTestable()
                  .evaluate()
                  .isNotEmpty,
          'Successor editor did not become usable after checkpoint',
        );
        expect(await _tempoDialog(tester), 149);
        expect(gate.released.isCompleted, false);
        gate.release();
        final saved = await ProjectManager.readProjectJson(directory);
        expect(saved['tempoBpm'], 149);
        expect(saved['cloudDocumentRevision'], 1);
        expect(
          (saved['tracks'] as List).map((dynamic t) => t['clipId']).toList(),
          (source['tracks'] as List).map((dynamic t) => t['clipId']).toList(),
        );
        for (final entry in hashes.entries) {
          expect(
            sha256
                .convert(
                  await File('${directory.path}/${entry.key}').readAsBytes(),
                )
                .toString(),
            entry.value,
          );
        }
        expect(
          await File('${shared.path}/project.json').readAsString(),
          sharedBefore,
        );
        final diagnostics = await JuceAudioEngine.getEngineDiagnostics();
        expect(diagnostics.clipCount, 3);
        await JuceAudioEngine.setMasterMeterEnabled(true);
        expect(await JuceAudioEngine.play(), true);
        final start = await JuceAudioEngine.getTransportSeconds();
        var progress = start;
        final playback = Stopwatch()..start();
        final requiredSamples =
            8192 +
            2 *
                math.max(
                  diagnostics.bufferSize,
                  diagnostics.realtimeCallbackMaxSamples,
                );
        while ((progress - start) * diagnostics.sampleRate < requiredSamples &&
            playback.elapsed < const Duration(seconds: 5)) {
          await tester.pump(const Duration(milliseconds: 30));
          progress = await JuceAudioEngine.getTransportSeconds();
        }
        expect(
          (progress - start) * diagnostics.sampleRate,
          greaterThanOrEqualTo(requiredSamples),
        );
        final samples = await JuceAudioEngine.getRecentMasterStereoWaveform(
          sampleCount: 512,
        );
        expect(samples.length, 1024);
        expect(samples.every((value) => value.isFinite), true);
        expect(samples.any((value) => value.abs() > .0001), true);
        await JuceAudioEngine.pause();
        final lastEditor = tester.state(find.byType(AudioEditorScreen));
        await tester.tap(_semantic('daw.navigation.back').hitTestable().first);
        await _wait(
          tester,
          () => tile.hitTestable().evaluate().isNotEmpty && !lastEditor.mounted,
          'Final editor did not finish',
        );
        expect(
          identical(libraryState, tester.state(find.byType(ProjectsScreen))),
          true,
        );
        final closed = await const MethodChannel('juce_audio_engine')
            .invokeMethod<Map>('getEngineDiagnostics');
        expect(closed?['deviceOpen'], false);
        expect(closed?['audioCallbackAttached'], false);
        expect((await JuceAudioEngine.getEngineDiagnostics()).clipCount, 0);
        expect(cloud.unexpectedRequests, isEmpty);
        expect(cloud.failures, isEmpty);
        result.addAll({
          'all_source_audio_hashes_preserved': true,
          'shared_primary_unchanged': true,
          'latest_tempo_after_rapid_reopen': saved['tempoBpm'],
          'fresh_output_samples': samples.length,
          'transport_progress_seconds': progress - start,
          'device_closed_after_exit': true,
          'uploads': cloud.uploads
              .map((row) => {...row}..remove('project'))
              .toList(),
          'completed_publications': cloud.completed,
          'aborted_publications': cloud.aborted,
          'unexpected_cloud_requests': cloud.unexpected,
          'passed': true,
        });
        debugPrint('[PRO178_FLOW] passed ${jsonEncode(result)}');
      } catch (error, stack) {
        result.addAll({
          'error': '$error',
          'stack': '$stack',
          'server_failures': cloud.failures,
          'unexpected_cloud_requests': cloud.unexpectedRequests,
        });
        rethrow;
      } finally {
        heartbeat?.cancel();
        gate.release();
        if (releaseCheckpoint != null && !releaseCheckpoint.isCompleted) {
          releaseCheckpoint.complete();
        }
        await heldCheckpoint;
        IOOverrides.global = originalIO;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 100));
        await JuceAudioEngine.shutdown();
        await cloud.close();
        auth.dispose();
        ProjectManager.setRootDirectoryForTesting(null);
        final destination = const String.fromEnvironment('PRO178_RESULT');
        if (destination.isNotEmpty) {
          await File(destination).writeAsString(
            const JsonEncoder.withIndent('  ').convert(result),
            flush: true,
          );
        }
      }
    },
  );
}
