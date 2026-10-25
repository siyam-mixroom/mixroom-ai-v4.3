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
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/widgets/cloud_project_share_entry.dart';
import 'package:mixroom/helpers/editor_background_exit.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/cloud_bundle_fixture.dart';
import '../test/support/cloud_download_fixture.dart';
import 'test_harness.dart';

// Hold only cloud access; native audio and project persistence are real.
class _HeldShareService extends CloudProjectService {
  _HeldShareService()
    : super(
        authenticatedDownloadsEnabled: true,
        viewerDownloadsEnabled: true,
        sharingEnabled: true,
        invitationLinksEnabled: true,
        ownerUploadsEnabled: true,
      );
  final response = Completer<CloudProjectAccessItem>();
  int requests = 0;
  @override
  bool get invitationEntryEnabled => true;
  @override
  Future<CloudProjectAccessItem> resolveInvitation({
    required CloudDownloadOperation operation,
    required String groupId,
    required String projectId,
    String? shareToken,
  }) {
    requests++;
    return response.future;
  }
}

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

Future<double> _tempoDialog(WidgetTester tester, {double? edit}) async {
  debugPrint('[PRO178_HARNESS] tempo_edit_begin expected=$edit');
  await _wait(
    tester,
    () => _semantic('daw.tempo_settings').hitTestable().evaluate().isNotEmpty,
    'Tempo control did not become interactive',
  );
  await tester.longPress(
    _semantic('daw.tempo_settings').hitTestable().first,
    pointer: 1780001,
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
  await tester.tap(apply.hitTestable().first, pointer: 1780002);
  debugPrint('[PRO178_HARNESS] tempo_edit_apply_tapped');
  await _wait(
    tester,
    () => find.byType(Dialog).evaluate().isEmpty,
    'Tempo edit did not close',
  );
  return initial;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Native focus/accessibility initialization belongs before testWidgets records
  // its outstanding handles. Keep the standard leak checks enabled.
  setUpAll(() async {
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
    'actual editor Exit is usable while checkpoint is held, then reopens the latest edit',
    (tester) async {
      final root = await Directory.systemTemp.createTemp(
        'pro178-focused-native-',
      );
      ProjectManager.setRootDirectoryForTesting(root);
      SharedPreferences.setMockInitialValues({});
      await DawOnboardingPrefs.markSeen('owner');
      const clipCount = int.fromEnvironment('PRO178_CLIPS', defaultValue: 3);
      const seconds = int.fromEnvironment(
        'PRO178_AUDIO_SECONDS',
        defaultValue: 180,
      );
      final service = _HeldShareService();
      final directory = await ProjectManager.createNewProjectDir(
        name: 'PRO178 focused',
      );
      final audio = Directory('${directory.path}/audio');
      await audio.create(recursive: true);
      final sourceHashes = <String, String>{};
      for (var i = 0; i < clipCount; i++) {
        final wav = await File('${audio.path}/tone_$i.wav').writeAsBytes(
          cloudToneWav(
            duration: const Duration(seconds: seconds),
            frequencyHz: 440.0 + 110 * i,
            amplitude: .12,
          ),
          flush: true,
        );
        sourceHashes[wav.path] = sha256
            .convert(await wav.readAsBytes())
            .toString();
      }
      debugPrint(
        '[PRO178_HARNESS] fixture_ready clips=$clipCount seconds=$seconds',
      );
      await ProjectManager.writeProjectJson(directory, {
        'version': 6,
        'projectId': 'pro178-focused',
        'name': 'PRO178 focused',
        'nameConfirmed': true,
        'createdAt': 1700000000178,
        'lastOpenedAt': 1700000000178,
        'tempoBpm': 120.0,
        'tempoStretchEnabled': false,
        'cloudProjectId': 'cp-native',
        'cloudGroupId': 'cp-native',
        'cloudAccountId': 'owner',
        'cloudDocumentRevision': 4,
        'projectKey': 'C',
        'rows': [
          for (var i = 0; i < clipCount; i++)
            {
              'rowId': 17800 + i,
              'name': 'Source $i',
              'kind': 'audio',
              'iconId': 0,
            },
        ],
        'tracks': [
          for (var i = 0; i < clipCount; i++)
            {
              'fileName': 'tone_$i.wav',
              'clipId': 'pro178-clip-$i',
              'clipType': 'audio',
              'rowIndex': i,
              'rowId': 17800 + i,
              'offset': 0.0,
              'trimStartMs': 0,
              'trimEndMs': seconds * 1000,
              'audioDurationMs': seconds * 1000,
              'gain': 1.0,
              'normalizeVolume': false,
              'automation': [
                {'x': 0.0, 'volume': 1.0},
                {'x': 1.0, 'volume': 1.0},
              ],
            },
        ],
      });
      final auth = downloadAuth();
      final opened = <AudioEditorEvaluationController>[];
      final routes = <EditorBackgroundRoute<void>>[];
      var libraryTaps = 0;
      final result = <String, dynamic>{
        'root': root.path,
        'source_sha256': sourceHashes,
        'clip_count': clipCount,
        'clip_duration_seconds': seconds,
        'native_bridge': 'real macOS JUCE',
        'cloud_transport': 'held test service; no production endpoint',
      };
      Completer<void>? release;
      Future<void>? heldLock;
      try {
        await tester.pumpWidget(
          buildIntegrationTestApp(
            authServiceOverride: auth,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    key: const ValueKey('pro178-library-open'),
                    child: const Text('Open project'),
                    onPressed: () {
                      libraryTaps++;
                      final controller = AudioEditorEvaluationController();
                      opened.add(controller);
                      final route = EditorBackgroundRoute<void>(
                        builder: (_) => AudioEditorScreen(
                          mode: 'Pro',
                          projectDir: directory,
                          isProEntitled: true,
                          evaluationController: controller,
                          cloudProjectService: service,
                        ),
                      );
                      routes.add(route);
                      unawaited(Navigator.of(context).push(route));
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        final open = find.byKey(const ValueKey('pro178-library-open'));
        await tester.tap(open);
        await _wait(
          tester,
          () =>
              opened.last.isAttached &&
              opened.last.snapshot()['project_ready'] == true,
          'Initial editor did not become ready',
        );
        expect(opened.last.snapshot()['tempo_bpm'], 120);
        final locked = Completer<void>();
        release = Completer<void>();
        heldLock = ProjectFileOperations.exclusive(directory, () async {
          locked.complete();
          await release!.future;
        });
        await locked.future;
        await _tempoDialog(tester, edit: 143);
        expect(opened.last.snapshot()['tempo_bpm'], 143);
        final primaryBefore = await ProjectManager.readProjectJson(directory);
        expect(primaryBefore['tempoBpm'], 120);
        final export = _semantic('daw.export').hitTestable();
        await _wait(
          tester,
          () => export.evaluate().isNotEmpty,
          'Export did not become interactive',
        );
        await tester.tap(export.first);
        final share = find.byKey(const Key('daw_owner_share')).hitTestable();
        await _wait(
          tester,
          () => share.evaluate().isNotEmpty,
          'Share chooser did not appear',
        );
        final shareClock = Stopwatch()..start();
        await tester.tap(share.first);
        await _wait(
          tester,
          () =>
              find.byKey(const ValueKey('cloud_share_recipient')).hitTestable().evaluate().isNotEmpty,
          'Share did not appear while access/checkpoint were held',
          timeout: const Duration(seconds: 2),
        );
        result['share_entry_visible_ms'] =
            shareClock.elapsedMicroseconds / 1000;
        expect(service.requests, 1);
        expect(service.response.isCompleted, false);
        expect(release.isCompleted, false);
        result['share_visible_while_access_and_save_pending'] = true;
        await tester.tap(
          find.byKey(const ValueKey('cloud_share_close')),
        );
        await _wait(
          tester,
          () => find.byType(CloudProjectShareEntry).evaluate().isEmpty,
          'Share did not close',
        );
        service.response.complete(
          downloadProject({'project_id': 'cp-native', 'group_id': 'cp-native'}),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(CloudProjectShareEntry), findsNothing);
        result['late_share_reply_ignored'] = true;
        debugPrint('[PRO178_HARNESS] share_passed');
        final clock = Stopwatch()..start();
        await tester.tap(_semantic('daw.navigation.back').hitTestable().first);
        await _wait(
          tester,
          () => open.hitTestable().evaluate().isNotEmpty,
          'Library remained blocked by pending checkpoint',
          timeout: const Duration(seconds: 2),
        );
        result['exit_to_usable_library_ms'] = clock.elapsedMicroseconds / 1000;
        expect(release.isCompleted, false);
        expect(
          opened.first.isAttached,
          true,
          reason:
              'Retain the real edited model while its disk write is blocked',
        );
        await tester.tap(open);
        await tester.pump(const Duration(milliseconds: 200));
        expect(libraryTaps, 2);
        expect(
          opened.last.snapshot()['project_ready'],
          false,
          reason: 'Successor must wait for the outgoing local checkpoint/native ownership',
        );
        release.complete();
        await heldLock;
        await _wait(
          tester,
          () =>
              !opened.first.isAttached &&
              opened.last.snapshot()['project_ready'] == true,
          'Reopened editor did not become ready after checkpoint release',
        );
        expect(opened.last.snapshot()['tempo_bpm'], 143);
        final saved = await ProjectManager.readProjectJson(directory);
        expect(saved['tempoBpm'], 143);
        for (final entry in sourceHashes.entries) {
          expect(
            sha256.convert(await File(entry.key).readAsBytes()).toString(),
            entry.value,
          );
        }
        result['all_source_audio_hashes_preserved'] = true;
        final diagnostics = await JuceAudioEngine.getEngineDiagnostics();
        expect(diagnostics.clipCount, clipCount);
        result['native_diagnostics'] = {
          'sample_rate': diagnostics.sampleRate,
          'buffer_size': diagnostics.bufferSize,
          'clip_count': diagnostics.clipCount,
        };
        await JuceAudioEngine.setMasterMeterEnabled(true);
        expect(await JuceAudioEngine.play(), true);
        final start = await JuceAudioEngine.getTransportSeconds();
        await _wait(
          tester,
          () => clock.elapsed > const Duration(seconds: 1),
          'Clock did not advance',
        );
        var progress = await JuceAudioEngine.getTransportSeconds();
        final outputClock = Stopwatch()..start();
        while ((progress - start) * diagnostics.sampleRate <
                8192 +
                    2 *
                        math.max(
                          diagnostics.bufferSize,
                          diagnostics.realtimeCallbackMaxSamples,
                        ) &&
            outputClock.elapsed < const Duration(seconds: 5)) {
          await tester.pump(const Duration(milliseconds: 30));
          progress = await JuceAudioEngine.getTransportSeconds();
        }
        expect(
          (progress - start) * diagnostics.sampleRate,
          greaterThanOrEqualTo(
            8192 +
                2 *
                    math.max(
                      diagnostics.bufferSize,
                      diagnostics.realtimeCallbackMaxSamples,
                    ),
          ),
        );
        final samples = await JuceAudioEngine.getRecentMasterStereoWaveform(
          sampleCount: 512,
        );
        expect(samples.length, 1024);
        expect(samples.every((value) => value.isFinite), true);
        expect(samples.any((value) => value.abs() > .0001), true);
        await JuceAudioEngine.pause();
        result.addAll({
          'tempo_reopened': saved['tempoBpm'],
          'fresh_output_samples': samples.length,
          'transport_progress_seconds': progress - start,
        });
        await tester.tap(_semantic('daw.navigation.back').hitTestable().first);
        await _wait(
          tester,
          () => opened.every((controller) => !controller.isAttached),
          'Final editor did not dispose',
        );
        final closed = await JuceAudioEngine.getEngineDiagnostics();
        expect(closed.clipCount, 0);
        final raw = await const MethodChannel('juce_audio_engine')
            .invokeMethod<Map>('getEngineDiagnostics');
        expect(raw?['deviceOpen'], false);
        expect(raw?['audioCallbackAttached'], false);
        result['device_open_after_exit'] = raw?['deviceOpen'];
        result['audio_callback_attached_after_exit'] =
            raw?['audioCallbackAttached'];
        result['passed'] = true;
        debugPrint('[PRO178_HARNESS] passed ${jsonEncode(result)}');
      } finally {
        if (release != null && !release.isCompleted) release.complete();
        await heldLock;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 100));
        await JuceAudioEngine.shutdown();
        service.close();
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
