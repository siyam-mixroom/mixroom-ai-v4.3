import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';
import 'package:mixroom/widgets/effects_panel.dart';
import 'package:mixroom/widgets/unavailable_effect_tile.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';
import 'package:mixroom/widgets/piano_roll_editor.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/test_harness.dart';
import 'support/cloud_bundle_fixture.dart';
import 'support/fake_ffmpeg_kit.dart';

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

Finder semantic(String id) => find
    .byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.identifier == id,
    )
    .hitTestable();

Future<void> until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 500; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    if (ready()) return;
  }
  fail('Editor did not reach the expected state.');
}

void main() {
  testWidgets(
    'Original save/open handles clean, available and unavailable plugins',
    (tester) async {
      for (final (hostPlugins, language) in [
        (false, 'en'),
        (true, 'en'),
        (true, 'ko'),
        (true, 'ja'),
      ]) {
        String translated(String message) => L10n.translate(
          tester.element(find.byType(AudioEditorScreen).last),
          message,
        );
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        PlatformCapabilities.debugResetForCurrentPlatform();
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1;
        final root = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('pro224-'),
        ))!;
        final priorPaths = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _Paths(root);
        ProjectManager.setRootDirectoryForTesting(root);
        SharedPreferences.setMockInitialValues({});
        await DawOnboardingPrefs.markSeen('integration-user');
        final messenger = tester.binding.defaultBinaryMessenger;
        FakeFfmpegKit(messenger).install();
        final calls = <MethodCall>[];
        final rows = <Map<String, dynamic>>[];
        final rowEffects = <int, List<String>>{};
        final individualEffects = <int, List<String>>{};
        var rejectEffectState = false;
        final masterEffects = <String>[];
        var engineGeneration = 0;
        var nextEffectId = 0;
        final effectInstances = Map<List<String>, List<String>>.identity();
        List<String> instances(List<String> chain) => effectInstances.putIfAbsent(
          chain, () => [for (final _ in chain) 'fx-$engineGeneration-${nextEffectId++}']);
        void insertEffect(List<String> chain, String name) {
          final ids = instances(chain);
          chain.add(name);
          ids.add('fx-$engineGeneration-${nextEffectId++}');
        }
        void removeEffect(List<String> chain, int index) {
          instances(chain).removeAt(index);
          chain.removeAt(index);
        }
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
            calls.add(call);
            final args = call.arguments is Map
                ? call.arguments as Map
                : const {};
            final effectRows = args['forceIndividualRow'] == true
                ? individualEffects
                : rowEffects;
            switch (call.method) {
              case 'getEngineCapabilities':
                return {
                  'externalPluginHosting': hostPlugins,
                  'supportedPluginFormats': hostPlugins ? ['VST3'] : <String>[],
                };
              case 'getRows':
                return rows;
              case 'addRow':
                final id = (args['preferredRowId'] as int?) ?? rows.length + 1;
                rows.add({'rowId': id, 'name': 'Track $id', 'iconId': 0});
                return id;
              case 'endProjectClipLoadDetailed':
              case 'loadClipDetailed':
                return 0;
              case 'updateMidiClipEvents':
                return args['instrumentId'] != 'vst3:broken-synth';
              case 'loadMidiClip':
                return args['instrumentId'] != 'vst3:broken-synth';
              case 'unloadClips':
                return (args['clips'] as List).length;
              case 'preparePlaybackRoute':
                return true;
              case 'supportsLiveMidiClipPlayback':
                return true;
              case 'getTransportSeconds':
                return 0.0;
              case 'getNumInputChannels':
                return 0;
              case 'insertTrackEffect':
                if (args['path'] == 'vst3:broken-fx') return false;
                insertEffect(effectRows[args['row']] ??= [], args['path'] as String);
                return true;
              case 'getTrackEffectInstanceIdsForRow':
                return List<String>.of(instances(effectRows[args['row']] ??= []));
              case 'getMasterEffectInstanceIds':
                return List<String>.of(instances(masterEffects));
              case 'getTrackEffectsForRow':
              case 'getTrackEffectIdsForRow':
                return effectRows[args['row']] ?? <String>[];
              case 'removeTrackEffect':
                removeEffect(effectRows[args['row']]!, args['effect'] as int);
                return null;
              case 'reorderTrackEffects':
              case 'reorderMasterEffects':
                final chain = call.method == 'reorderMasterEffects'
                    ? masterEffects : effectRows[args['row']]!;
                final ids = instances(chain);
                final from = args['from'] as int;
                final to = args['to'] as int;
                chain.insert(to, chain.removeAt(from));
                ids.insert(to, ids.removeAt(from));
                return null;
              case 'insertMasterEffect':
                if (args['path'] == 'vst3:broken-fx') return false;
                insertEffect(masterEffects, args['path'] as String);
                return true;
              case 'setTrackEffectState':
              case 'setMasterEffectState':
                return !rejectEffectState;
              case 'setMidiClipPluginState':
                return true;
              case 'getTrackEffectState':
              case 'getMasterEffectState':
                return rejectEffectState ? 'replacement-state' : 'saved-fx';
              case 'getMidiClipPluginState':
                return 'saved-synth';
              case 'getTrackPluginParameters':
              case 'getMasterPluginParameters':
                return [
                  {
                    'id': 'Volume',
                    'name': 'Volume',
                    'type': 'float',
                    'min': 0.0,
                    'max': 1.0,
                    'value': .5,
                  },
                ];
              case 'getMasterEffects':
              case 'getMasterEffectIds':
                return masterEffects;
              case 'removeMasterEffect':
                removeEffect(masterEffects, args['effect'] as int);
                return null;
              case 'shutdown':
                engineGeneration++;
                rows.clear();
                rowEffects.clear();
                individualEffects.clear();
                masterEffects.clear();
                effectInstances.clear();
                return null;
              case 'getInputDevices':
              case 'getOutputDevices':
              case 'getInputDeviceInfos':
                return <dynamic>[];
              case 'scanPlugins':
              case 'rescanPlugins':
                return [
                  for (final id in [
                    'vst3:broken-synth',
                    'vst3:broken-fx',
                    'vst3:available-synth',
                    'vst3:available-fx',
                  ])
                    {
                      'id': id,
                      'name': id,
                      'isInstrument': id.endsWith('synth'),
                    },
                ];
            }
            return null;
          },
        );
        for (final channel in [
          'juce_audio_engine/events',
          'dev.fluttercommunity.plus/connectivity_status',
          'com.llfbandit.record/messages',
        ]) {
          messenger.setMockMethodCallHandler(
            MethodChannel(channel),
            (_) async => null,
          );
        }
        messenger.setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/connectivity'),
          (_) async => <String>['none'],
        );
        messenger.setMockMethodCallHandler(
          const MethodChannel('mixroom/editor_window_controls'),
          (_) async => false,
        );
        messenger.setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/permissions/methods'),
          (_) async => 1,
        );
        final missingFx = {
          'effectId': 'vst3:missing-fx',
          'bypassed': false,
          'params': {'mix': .4},
          'displayName': 'Missing Delay',
          'stateBase64': 'saved-fx',
        };
        final brokenFx = {
          ...missingFx,
          'effectId': 'vst3:broken-fx',
          'displayName': 'Broken FX',
        };
        final activeFx = {
          'effectId': 'Gain',
          'bypassed': false,
          'params': <String, dynamic>{},
        };
        final directory = (await tester.runAsync(() async {
          await Directory('${root.path}/tmp').create();
          await Directory('${root.path}/support').create();
          final dir = await ProjectManager.createNewProjectDir(
            name: 'Missing plugins',
          );
          await File('${dir.path}/audio/cached.wav')
              .writeAsBytes(cloudToneWav());
          await ProjectManager.writeProjectJson(dir, {
            ...await ProjectManager.readProjectJson(dir),
            'nameConfirmed': true,
            'rows': [
              for (var i = 0; i < 2; i++)
                {
                  'rowId': i + 1,
                  'name': 'Missing Synth',
                  'kind': 'instrument',
                  'instrumentId': i == 1 && hostPlugins
                      ? 'vst3:broken-synth'
                      : 'vst3:missing-synth',
                  'instrumentName': 'Missing Synth',
                  'hostedInstrumentStateB64': 'saved-synth',
                },
            ],
            'tracks': [
              for (var i = 0; i < 2; i++)
                {
                  'clipId': 'midi-$i',
                  'fileName': i == 0 ? 'cached.wav' : 'absent.wav',
                  'clipType': 'midi',
                  'rowIndex': i,
                  'rowId': i + 1,
                  'instrumentId': i == 1 && hostPlugins
                      ? 'vst3:broken-synth'
                      : 'vst3:missing-synth',
                  'instrumentName': 'Missing Synth',
                  'hostedInstrumentStateB64': 'saved-synth',
                  'trimStartMs': 0,
                  'trimEndMs': 2000,
                  'midiNotes': [
                    {
                      'id': 'note-$i',
                      'pitch': 60,
                      'startBeat': 0.0,
                      'lengthBeats': 4.0,
                      'velocity': .8,
                    },
                  ],
                },
            ],
            'rowStates': [
              {
                'row': 0,
                'rowId': 1,
                'automationLanes': [
                  {
                    'targetId': 'master:1:Volume',
                    'effectIndex': 1,
                    'paramId': 'Volume',
                    'label': 'Master • Gain • Volume',
                    'points': [
                      {'x': 0.0, 'volume': .65},
                      {'x': 1000.0, 'volume': .75},
                    ],
                  },
                  {
                    'targetId': 'fx:1:Volume',
                    'effectIndex': 1,
                    'paramId': 'Volume',
                    'label': 'Gain • Volume',
                    'points': [
                      {'x': 0.0, 'volume': .6},
                      {'x': 1000.0, 'volume': .7},
                    ],
                  },
                  for (final target in [
                    'fx:0:Volume',
                    'master:0:Volume',
                    'fx:0:mix',
                    'fxid:vst3%3Amissing-fx%230:mix',
                    'instrument:midi-0:mix',
                  ])
                    {
                      'targetId': target,
                      'label': 'Missing plugin mix',
                      'effectIndex': 0,
                      'paramId': 'mix',
                      'type': 'float',
                      'min': 0.0,
                      'max': 1.0,
                      'points': [
                        {'x': 0.0, 'volume': .4},
                        {'x': 1000.0, 'volume': .8},
                      ],
                    },
                ],
              },
            ],
            'rowEffects': [
              {
                'row': 0,
                'rowId': 1,
                'effects': [missingFx, activeFx, brokenFx],
              },
            ],
            'master': {
              'gain': 1.0,
              'pan': .5,
              'effects': {
                'effects': [missingFx, activeFx, brokenFx],
              },
            },
          });
          return dir;
        }))!;
        final opened = <AudioEditorEvaluationController>[];
        try {
          await tester.pumpWidget(
            buildIntegrationTestApp(
              locale: Locale(language),
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    child: const Text('Open project'),
                    onPressed: () {
                      final controller = AudioEditorEvaluationController();
                      opened.add(controller);
                      unawaited(
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => AudioEditorScreen(
                              mode: 'Pro',
                              projectDir: directory,
                              isProEntitled: true,
                              evaluationController: controller,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          );
          for (var attempt = 0; attempt < 2; attempt++) {
            await tester.tap(find.text('Open project'));
            try {
              await until(
                tester,
                () =>
                    opened.last.isAttached &&
                    opened.last.snapshot()['project_ready'] == true,
              );
            } catch (_) {
              debugPrint(
                'Native calls: ${calls.map((c) => c.method).toList()}',
              );
              rethrow;
            }
            final controller = opened.last;
            expect(controller.snapshot()['clips'], hasLength(2));
            expect(find.text('Mix not ready on this device'), findsNothing);
            expect(
              find.text(translated('Listen to rendered audio')),
              findsNothing,
              reason: 'No opening choice without current prepared audio.',
            );
            if (attempt == 0) {
              await tester.pumpAndSettle();
              await tester.tap(
                find.text(translated('Details')).hitTestable().last,
              );
              await tester.pumpAndSettle();
              expect(find.text(translated('Project Recovery')), findsOneWidget);
              expect(
                find.textContaining(
                  translated(
                    'This instrument is unavailable on this device. Its MIDI notes and plugin settings are kept; it will stay silent until you choose an available instrument.',
                  ),
                ),
                findsWidgets,
              );
              expect(
                find.textContaining(
                  translated(
                    'This plugin is unavailable on this device. Its settings are kept; audio passes through without it.',
                  ),
                ),
                findsWidgets,
              );
              expect(find.textContaining('Missing Synth'), findsWidgets);
              expect(tester.takeException(), isNull);
              await tester.tap(find.byIcon(Icons.close_rounded).last);
              await tester.pumpAndSettle();
            }
            for (final call in calls.where(
              (call) => call.method == 'loadMidiClip',
            )) {
              if ((call.arguments as Map)['instrumentId'] ==
                  'vst3:broken-synth') {
                continue;
              }
              expect(
                (call.arguments as Map)['instrumentId'],
                'mixroom.basic_synth',
              );
              expect((call.arguments as Map)['notes'], isEmpty);
            }
            expect(
              calls.where((call) => call.method == 'loadClipDetailed'),
              isEmpty,
              reason: 'A missing instrument must stay silent even with an old render.',
            );
            if (hostPlugins) {
              expect(
                calls.any(
                  (call) =>
                      call.method == 'loadMidiClip' &&
                      (call.arguments as Map)['instrumentId'] ==
                          'vst3:broken-synth',
                ),
                true,
              );
            }
            expect(rowEffects[0], ['Gain']);
            expect(masterEffects, ['Gain']);
            expect(
              calls.where(
                (call) => call.method == 'setTrackEffectAutomationPoints',
              ),
              isNotEmpty,
              reason: 'Available FX automation must survive preceding missing slots.',
            );
            for (final call in calls.where(
              (call) => call.method == 'setTrackEffectAutomationPoints',
            )) {
              final args = call.arguments as Map;
              expect(args['effect'], 0);
              expect(
                (args['points'] as List).map(
                  (point) => (point as Map)['value'],
                ),
                containsAll([.6, .7]),
              );
            }
            if (attempt == 0) {
              final timeline = tester.widget<AudioCanvasTimeline>(
                find.byType(AudioCanvasTimeline).first,
              );
              await tester.runAsync(() => timeline.onClearRowEffects!(0));
              await until(
                tester,
                () => (controller.snapshot()['rows'][0]['effects'] as List)
                    .isEmpty,
              );
              await tester.runAsync(() => controller.undo());
              await until(
                tester,
                () =>
                    (controller.snapshot()['rows'][0]['effects'] as List)
                        .length ==
                    3,
              );
              timeline.onCopyRowEffects!();
              await until(
                tester,
                () => tester
                    .widget<AudioCanvasTimeline>(
                      find.byType(AudioCanvasTimeline).first,
                    )
                    .hasCopiedRowEffects,
              );
              await tester.runAsync(
                () => tester
                    .widget<AudioCanvasTimeline>(
                      find.byType(AudioCanvasTimeline).first,
                    )
                    .onPasteRowEffects!(1),
              );
              await until(
                tester,
                () =>
                    (controller.snapshot()['rows'][1]['effects'] as List)
                        .length ==
                    3,
              );
              await tester.runAsync(() => controller.undo());
              await tester.tap(find.text(translated('FX')).hitTestable().last);
              await tester.pumpAndSettle();
              tester
                  .widget<EditorPanelMasterMeter>(
                    find.byType(EditorPanelMasterMeter).first,
                  )
                  .onToggle();
              await tester.pumpAndSettle();
              final master = tester.widget<MasterEffectsPanel>(
                find.byType(MasterEffectsPanel).first,
              );
              await tester.runAsync(() => master.onClearMasterEffects!());
              await until(
                tester,
                () => (controller.snapshot()['master_effects'] as List).isEmpty,
              );
              await tester.runAsync(() => controller.undo());
              await until(
                tester,
                () =>
                    (controller.snapshot()['master_effects'] as List).length ==
                    3,
              );
              tester
                  .widget<EditorPanelMasterMeter>(
                    find.byType(EditorPanelMasterMeter).first,
                  )
                  .onToggle();
              await tester.pumpAndSettle();
              tester
                  .widget<AudioCanvasTimeline>(
                    find.byType(AudioCanvasTimeline).first,
                  )
                  .onOpenMidiClip!(0);
              await tester.pumpAndSettle();
              final piano = tester.widget<PianoRollEditor>(
                find.byType(PianoRollEditor).first,
              );
              await tester.runAsync(() => piano.onPreviewNote!(65, .8));
              expect(
                calls.where((call) => call.method == 'playPreviewMidiNote'),
                isEmpty,
              );
              for (final call in calls.where(
                (call) => call.method == 'setLiveMidiInputTargetClip',
              )) {
                expect((call.arguments as Map)['clip'], -1);
              }
              await tester.runAsync(
                () => piano.onCommit(
                  notes: [piano.clip.midiNotes.first.copy()..pitch = 65],
                  instrumentParams: piano.clip.instrumentParams,
                  instrumentId: piano.clip.instrumentId,
                  instrumentName: piano.clip.instrumentName,
                ),
              );
              await until(
                tester,
                () =>
                    calls.any((call) => call.method == 'updateMidiClipEvents'),
              );
              for (final call in calls.where(
                (call) => call.method == 'updateMidiClipEvents',
              )) {
                expect(
                  (call.arguments as Map)['instrumentId'],
                  'mixroom.basic_synth',
                );
                expect((call.arguments as Map)['notes'], isEmpty);
              }
              piano.onClose();
              await tester.pumpAndSettle();
              await tester.runAsync(() => controller.undo());
              await tester.runAsync(() => controller.redo());
            }
            await tester.runAsync(() => controller.deleteClip('midi-1'));
            await tester.runAsync(() => controller.undo());
            await tester.tap(semantic('daw.navigation.back').first);
            await until(tester, () => !controller.isAttached);
            await tester.pumpAndSettle();
            final saved = (await tester.runAsync(
              () => ProjectManager.readProjectJson(directory),
            ))!;
            expect(saved['tracks'], hasLength(2));
            final targets = (saved['rowStates'][0]['automationLanes'] as List)
                .map((lane) => lane['targetId']);
            expect(
              targets,
              containsAll([
                'fx:0:mix',
                'fxid:vst3%3Amissing-fx%230:mix',
                'instrument:midi-0:mix',
              ]),
            );
            final availableLanes =
                (saved['rowStates'][0]['automationLanes'] as List).where(
                  (lane) => (lane['label'] as String).contains('Gain'),
                );
            expect(availableLanes, hasLength(2));
            expect(
              availableLanes.map((lane) => lane['effectIndex']),
              everyElement(1),
            );
            for (final track in saved['tracks'] as List) {
              expect(
                track['instrumentId'],
                track['clipId'] == 'midi-1' && hostPlugins
                    ? 'vst3:broken-synth'
                    : 'vst3:missing-synth',
              );
              expect(track['hostedInstrumentStateB64'], 'saved-synth');
              expect(track['midiNotes'], hasLength(1));
              expect(
                track['midiNotes'][0]['pitch'],
                track['clipId'] == 'midi-0' ? 65 : 60,
              );
            }
            expect(
              saved['rowEffects'][0]['effects'][0],
              missingFx..putIfAbsent('pluginOrigin', () => 'third_party'),
            );
            expect(saved['master']['effects']['effects'][0], missingFx);
            expect(
              saved['rowEffects'][0]['effects'][2]['stateBase64'],
              'saved-fx',
            );
            expect(
              saved['master']['effects']['effects'][2]['stateBase64'],
              'saved-fx',
            );
          }
          if (hostPlugins) {
            // Prepare from the saved representation, then prove that the default
            // still opens MIDI and that frozen playback requires an explicit choice.
            await tester.runAsync(() async {
              final source = await ProjectManager.readProjectJson(directory);
              // A current render of an older project must remain usable on open.
              source['version'] = 1;
              await ProjectManager.writeProjectJson(directory, source);
              final inspected = ProjectCompatibilityService.inspect(source);
              final artifacts = <ProjectCompatibilityArtifact>[];
              const fileName = 'compatibility/audio/master.wav';
              await File('${directory.path}/$fileName').parent
                  .create(recursive: true);
              await File('${directory.path}/$fileName')
                  .writeAsBytes(cloudToneWav());
              for (final dependency in inspected.dependencies) {
                artifacts.add(
                  ProjectCompatibilityArtifact(
                    dependencyKey: dependency.key,
                    fileName: fileName,
                    fingerprint:
                        ProjectCompatibilityService.artifactFingerprint(
                          source,
                          dependency,
                        ),
                  ),
                );
              }
              await ProjectCompatibilityService.writeCompatibleCopy(
                projectDir: directory,
                sourceProject: source,
                artifacts: artifacts,
                referenceMixFileName: fileName,
              );
            });
            await tester.tap(find.text('Open project'));
            await until(
              tester,
              () =>
                  opened.last.isAttached &&
                  opened.last.snapshot()['project_ready'] == true,
            );
            expect(
              (opened.last.snapshot()['clips'] as List).every(
                (clip) => clip['kind'] == 'midi',
              ),
              true,
            );
            await tester.pumpAndSettle();
            expect(
              find.text(
                translated(
                  'Original opened with unavailable plugins disabled. Rendered audio is available for the full sound.',
                ),
              ),
              findsOneWidget,
            );
            expect(
              find.text(translated('Listen to rendered audio')),
              findsOneWidget,
            );
            await tester.pump(const Duration(seconds: 9));
            expect(
              find.text(translated('Listen to rendered audio')),
              findsOneWidget,
            );
            await tester.tap(find.text(translated('Listen to rendered audio')));
            await until(
              tester,
              () => find.text(translated('Listen only')).evaluate().isNotEmpty,
            );
            expect(
              tester
                  .widget<AudioEditorScreen>(find.byType(AudioEditorScreen))
                  .usePreparedAudio,
              true,
            );
            await tester.tap(find.text(translated('OK')).last);
            await tester.pumpAndSettle();
            if (language == 'en') {
              await tester.tap(semantic('daw.project_settings').first);
              await tester.pumpAndSettle();
              final audioSettings = find.byKey(
                const ValueKey('project_settings_audio'),
              );
              await tester.ensureVisible(audioSettings);
              await tester.tap(audioSettings);
              await tester.pumpAndSettle();
              await tester.tap(find.text(translated('Open Original')));
              await until(
                tester,
                () =>
                    !tester
                        .widget<AudioEditorScreen>(
                          find.byType(AudioEditorScreen).last,
                        )
                        .usePreparedAudio &&
                    find
                        .text(translated('Listen to rendered audio'))
                        .evaluate()
                        .isNotEmpty,
              );
            }
            await tester.tap(semantic('daw.navigation.back').first);
            await until(
              tester,
              () =>
                  find.text('Open project').hitTestable().evaluate().isNotEmpty,
            );
            var saved = false;
            unawaited(
              ProjectFileOperations.waitForBackgroundSave(directory)
                  .then((_) => saved = true),
            );
            await until(tester, () => saved);
            await tester.pumpAndSettle();
          }
          if (hostPlugins) {
            await until(tester, () => rows.isEmpty);
            await tester.pumpAndSettle();
            await tester.runAsync(() async {
              final source = await ProjectManager.readProjectJson(directory);
              source['tempoBpm'] = (source['tempoBpm'] as num) + 1;
              await ProjectManager.writeProjectJson(directory, source);
              expect(
                await ProjectCompatibilityService.isCurrent(directory),
                false,
              );
            });
            await tester.tap(find.text('Open project'));
            await until(
              tester,
              () =>
                  opened.last.isAttached &&
                  opened.last.snapshot()['project_ready'] == true,
            );
            await tester.pumpAndSettle();
            expect(
              find.text(translated('Listen to rendered audio')),
              findsNothing,
            );
            expect(
              (opened.last.snapshot()['clips'] as List).every(
                (clip) => clip['kind'] == 'midi',
              ),
              true,
            );
            await tester.tap(semantic('daw.navigation.back').first);
            await until(tester, () => !opened.last.isAttached);
            await tester.pumpAndSettle();
          }
          if (hostPlugins) {
            await until(tester, () => rows.isEmpty);
            await tester.pumpAndSettle();
            for (final external in [false, true]) {
              final instrument = external
                  ? 'vst3:available-synth'
                  : 'mixroom.basic_synth';
              final effect = external
                  ? {
                      ...missingFx,
                      'effectId': 'vst3:available-fx',
                      'displayName': 'Available FX',
                    }
                  : activeFx;
              await tester.runAsync(() async {
                final source = await ProjectManager.readProjectJson(directory);
                source['rows'] = [
                  {
                    'rowId': 1,
                    'name': 'Working synth',
                    'kind': 'instrument',
                    'instrumentId': instrument,
                    'instrumentName': 'Working synth',
                  },
                ];
                source['tracks'] = [
                  {
                    ...(source['tracks'] as List).first as Map,
                    'instrumentId': instrument,
                    'instrumentOrigin': external ? 'third_party' : 'mixroom',
                    'rowIndex': 0,
                    'rowId': 1,
                    'hostedInstrumentStateB64': external ? 'saved-synth' : '',
                  },
                ];
                source['rowStates'] = [];
                source['rowEffects'] = [
                  {
                    'row': 0,
                    'rowId': 1,
                    'effects': [effect],
                  },
                ];
                source['master'] = {
                  'gain': 1.0,
                  'pan': .5,
                  'effects': {
                    'effects': [effect],
                  },
                };
                await ProjectManager.writeProjectJson(directory, source);
                if (external) {
                  const fileName = 'compatibility/audio/master.wav';
                  await ProjectCompatibilityService.writeCompatibleCopy(
                    projectDir: directory,
                    sourceProject: source,
                    referenceMixFileName: fileName,
                    artifacts: [
                      for (final dependency
                          in ProjectCompatibilityService.inspect(source)
                              .dependencies)
                        ProjectCompatibilityArtifact(
                          dependencyKey: dependency.key,
                          fileName: fileName,
                          fingerprint:
                              ProjectCompatibilityService.artifactFingerprint(
                                source,
                                dependency,
                              ),
                        ),
                    ],
                  );
                  expect(
                    await ProjectCompatibilityService.isCurrent(directory),
                    true,
                  );
                }
              });
              for (var attempt = 0; attempt < 2; attempt++) {
                ScaffoldMessenger.of(tester.element(find.text('Open project')))
                    .clearSnackBars();
                await tester.tap(find.text('Open project'));
                await until(
                  tester,
                  () =>
                      opened.last.isAttached &&
                      opened.last.snapshot()['project_ready'] == true,
                );
                await tester.pumpAndSettle();
                expect(
                  find.text(
                    translated(
                      'Some plugins are unavailable. Their instruments are silent and effects are skipped. Your notes and settings are kept. See Project Settings for details.',
                    ),
                  ),
                  findsNothing,
                );
                expect(find.text(translated('Listen only')), findsNothing);
                expect(
                  find.text(translated('Listen to rendered audio')),
                  findsNothing,
                );
                expect(
                  find.text(
                    translated(
                      'Original opened with unavailable plugins disabled. Rendered audio is available for the full sound.',
                    ),
                  ),
                  findsNothing,
                );
                expect(opened.last.snapshot()['clips'], hasLength(1));
                expect(rowEffects[0], [effect['effectId']]);
                expect(masterEffects, [effect['effectId']]);
                await tester.runAsync(() => opened.last.deleteClip('midi-0'));
                await tester.runAsync(() => opened.last.undo());
                await tester.tap(semantic('daw.navigation.back').first);
                await until(tester, () => !opened.last.isAttached);
                await tester.pumpAndSettle();
                final saved = (await tester.runAsync(
                  () => ProjectManager.readProjectJson(directory),
                ))!;
                expect(saved['tracks'], hasLength(1));
                expect(saved['tracks'][0]['instrumentId'], instrument);
                expect(saved['tracks'][0]['midiNotes'], hasLength(1));
                expect(saved['rowEffects'][0]['effects'], hasLength(1));
                expect(saved['master']['effects']['effects'], hasLength(1));
              }
            }
          }
          if (hostPlugins && language == 'en') {
            // Existing projects use the lead row's slot for the group bus.
            // Equal, different and empty group metadata must not change it.
            for (final metadata in [
              [
                missingFx,
                {...activeFx, 'pluginOrigin': 'mixroom'},
              ],
              [
                {...activeFx, 'pluginOrigin': 'mixroom'},
              ],
              <Map<String, dynamic>>[],
            ]) {
              final bus = metadata.isEmpty ? [missingFx, activeFx] : [activeFx];
              await until(tester, () => rows.isEmpty);
              await tester.runAsync(() async {
                final source = await ProjectManager.readProjectJson(directory);
                final firstRow = Map<String, dynamic>.from(source['rows'][0]);
                source['rows'] = [
                  {...firstRow, 'rowId': 1, 'groupId': 'group-1'},
                  {...firstRow, 'rowId': 2, 'groupId': 'group-1'},
                ];
                source['trackGroups'] = [
                  {
                    'id': 'group-1',
                    'name': 'Group',
                    'rowIds': [1, 2],
                    'effects': metadata,
                  },
                ];
                source['rowStates'] = [];
                source['rowEffects'] = [
                  {'row': 0, 'rowId': 1, 'effects': bus},
                ];
                source['master']['effects']['effects'] = [];
                await ProjectManager.writeProjectJson(directory, source);
              });
              for (var attempt = 0; attempt < 2; attempt++) {
                await tester.tap(find.text('Open project'));
                await until(
                  tester,
                  () =>
                      opened.last.isAttached &&
                      opened.last.snapshot()['project_ready'] == true,
                );
                expect(individualEffects[0] ?? [], isEmpty);
                expect(rowEffects[0], ['Gain']);
                await tester.tap(semantic('daw.navigation.back').first);
                await until(tester, () => !opened.last.isAttached);
                await tester.pumpAndSettle();
                final grouped = (await tester.runAsync(
                  () => ProjectManager.readProjectJson(directory),
                ))!;
                expect(grouped['trackGroups'][0]['effects'], metadata);
                expect(grouped.containsKey('separateGroupEffects'), false);
                final savedBus = grouped['rowEffects'][0]['effects'] as List;
                expect(
                  savedBus.map((fx) => fx['effectId']),
                  bus.map((fx) => fx['effectId']),
                );
                if (metadata.isEmpty) expect(savedBus.first, missingFx);
              }
            }

            await until(tester, () => rows.isEmpty);
            await tester.runAsync(() async {
              final source = await ProjectManager.readProjectJson(directory);
              source['rows'] = [
                {
                  ...Map<String, dynamic>.from(source['rows'][0]),
                  'groupId': '',
                },
              ];
              source['trackGroups'] = [];
              final partial = {
                ...missingFx,
                'effectId': 'vst3:available-fx',
                'displayName': 'Available FX',
              };
              source['rowEffects'] = [
                {
                  'row': 0,
                  'rowId': 1,
                  'effects': [partial],
                },
              ];
              source['master']['effects']['effects'] = [partial];
              await ProjectManager.writeProjectJson(directory, source);
            });
            rejectEffectState = true;
            await tester.tap(find.text('Open project'));
            await until(
              tester,
              () =>
                  opened.last.isAttached &&
                  opened.last.snapshot()['project_ready'] == true,
            );
            expect(rowEffects[0] ?? [], isEmpty);
            expect(masterEffects, isEmpty);
            await tester.tap(semantic('daw.navigation.back').first);
            await until(tester, () => !opened.last.isAttached);
            await tester.pumpAndSettle();
            final preserved = (await tester.runAsync(
              () => ProjectManager.readProjectJson(directory),
            ))!;
            expect(
              preserved['rowEffects'][0]['effects'][0]['stateBase64'],
              'saved-fx',
            );
            expect(
              preserved['master']['effects']['effects'][0]['stateBase64'],
              'saved-fx',
            );
            rejectEffectState = false;
          }
          if (!hostPlugins && language == 'en') {
            // The same live plugin type on both sides makes numeric/type matching
            // ambiguous. Exercise the actual row/master edit and persistence paths.
            await until(tester, () => rows.isEmpty);
            await tester.runAsync(() async {
              final source = await ProjectManager.readProjectJson(directory);
              source['rowEffects'][0]['effects'] = [activeFx, missingFx, activeFx];
              source['master']['effects']['effects'] = [activeFx, missingFx, activeFx];
              await ProjectManager.writeProjectJson(directory, source);
            });
            await tester.tap(find.text('Open project'));
            await until(
              tester,
              () =>
                  opened.last.isAttached &&
                  opened.last.snapshot()['project_ready'] == true,
            );
            final controller = opened.last;
            final timeline = tester.widget<AudioCanvasTimeline>(
              find.byType(AudioCanvasTimeline).first,
            );
            List<String> chainIds(bool master) =>
                ((master
                            ? controller.snapshot()['master_effects']
                            : controller.snapshot()['rows'][0]['effects'])
                        as List)
                    .map((fx) => fx['effect_id'] as String)
                    .toList();
            Future<void> chainEquals(bool master, List<String> expected) async {
              await until(tester, () => listEquals(chainIds(master), expected));
              expect(chainIds(master), expected);
            }

            final originalRowInstances = List<String>.of(instances(rowEffects[0]!));
            await tester.runAsync(
              () => timeline.reorderRowProjectEffectSlots!(0, 2, 0),
            );
            await chainEquals(false, ['Gain', 'Gain', 'vst3:missing-fx']);
            expect(instances(rowEffects[0]!), originalRowInstances.reversed.toList());
            await tester.runAsync(() => controller.undo());
            await chainEquals(false, ['Gain', 'vst3:missing-fx', 'Gain']);
            expect(instances(rowEffects[0]!), originalRowInstances);
            final survivingRowInstance = instances(rowEffects[0]!).last;
            await tester.runAsync(() => timeline.removeRowEffect(0, 0, 'Gain', false));
            await chainEquals(false, ['vst3:missing-fx', 'Gain']);
            await tester.runAsync(() => controller.undo());
            await chainEquals(false, ['Gain', 'vst3:missing-fx', 'Gain']);
            await tester.runAsync(() => controller.redo());
            await chainEquals(false, ['vst3:missing-fx', 'Gain']);
            expect(instances(rowEffects[0]!), [survivingRowInstance]);

            ScaffoldMessenger.of(tester.element(find.byType(AudioCanvasTimeline).first))
                .removeCurrentSnackBar();
            await tester.pumpAndSettle();
            await tester.tap(find.text(translated('FX')).hitTestable().last);
            await tester.pumpAndSettle();
            tester
                .widget<EditorPanelMasterMeter>(
                  find.byType(EditorPanelMasterMeter).first,
                )
                .onToggle();
            await tester.pumpAndSettle();
            final master = tester.widget<MasterEffectsPanel>(
              find.byType(MasterEffectsPanel).first,
            );
            final originalMasterInstances = List<String>.of(instances(masterEffects));
            await tester.runAsync(() => master.reorderProjectEffectSlots!(2, 0));
            await chainEquals(true, ['Gain', 'Gain', 'vst3:missing-fx']);
            expect(instances(masterEffects), originalMasterInstances.reversed.toList());
            await tester.runAsync(() => controller.undo());
            await chainEquals(true, ['Gain', 'vst3:missing-fx', 'Gain']);
            expect(instances(masterEffects), originalMasterInstances);
            final survivingMasterInstance = instances(masterEffects).last;
            await tester.runAsync(() => master.removeMasterEffect(0, 'Gain', false));
            await chainEquals(true, ['vst3:missing-fx', 'Gain']);
            await tester.runAsync(() => controller.undo());
            await chainEquals(true, ['Gain', 'vst3:missing-fx', 'Gain']);
            await tester.runAsync(() => controller.redo());
            await chainEquals(true, ['vst3:missing-fx', 'Gain']);
            expect(instances(masterEffects), [survivingMasterInstance]);

            // Removing the missing entry itself remains undoable and does not
            // confuse it with the remaining native processor at index zero.
            final callsBeforeMissingRemoval = calls.length;
            final rowSlots = (await tester.runAsync(
              () => timeline.getRowProjectEffectSlots!(0),
            ))!;
            await tester.runAsync(
              () => timeline.removeUnavailableRowEffect!(0, rowSlots.first.effect),
            );
            await chainEquals(false, ['Gain']);
            await tester.runAsync(() => controller.undo());
            await chainEquals(false, ['vst3:missing-fx', 'Gain']);
            await tester.runAsync(() => controller.redo());
            await chainEquals(false, ['Gain']);
            await tester.runAsync(() => controller.undo());
            await chainEquals(false, ['vst3:missing-fx', 'Gain']);
            final masterSlots = (await tester.runAsync(master.getProjectEffectSlots!))!;
            await tester.runAsync(
              () => master.removeUnavailableEffect!(masterSlots.first.effect),
            );
            await chainEquals(true, ['Gain']);
            final missingMasterTile = find.descendant(
                of: find.byType(MasterEffectsPanel),
                matching: find.byType(UnavailableEffectTile));
            await until(tester, () => missingMasterTile.evaluate().isEmpty);
            await tester.runAsync(() => controller.undo());
            await chainEquals(true, ['vst3:missing-fx', 'Gain']);
            await until(tester, () => missingMasterTile.evaluate().length == 1);
            expect(rowEffects[0], ['Gain']);
            expect(masterEffects, ['Gain']);
            expect(instances(rowEffects[0]!), [survivingRowInstance]);
            expect(instances(masterEffects), [survivingMasterInstance]);
            expect(
              calls
                  .skip(callsBeforeMissingRemoval)
                  .where(
                    (call) => const [
                      'removeTrackEffect',
                      'removeMasterEffect',
                      'insertTrackEffect',
                      'insertMasterEffect',
                      'setTrackEffectState',
                      'setMasterEffectState',
                    ].contains(call.method),
                  ),
              isEmpty,
            );

            await tester.tap(semantic('daw.navigation.back').first);
            await until(tester, () => !controller.isAttached);
            await tester.pumpAndSettle();
            final saved = (await tester.runAsync(
              () => ProjectManager.readProjectJson(directory),
            ))!;
            for (final chain in [
              saved['rowEffects'][0]['effects'],
              saved['master']['effects']['effects'],
            ]) {
              expect((chain as List).map((fx) => fx['effectId']), [
                'vst3:missing-fx',
                'Gain',
              ]);
              expect(chain.first['stateBase64'], 'saved-fx');
              expect(chain.every((fx) => !fx.containsKey('runtimeInstanceId')), true);
            }
            await tester.tap(find.text('Open project'));
            await until(
              tester,
              () =>
                  opened.last.isAttached &&
                  opened.last.snapshot()['project_ready'] == true,
            );
            final reopened = opened.last.snapshot();
            expect(
              (reopened['rows'][0]['effects'] as List).map((fx) => fx['effect_id']),
              ['vst3:missing-fx', 'Gain'],
            );
            expect((reopened['master_effects'] as List).map((fx) => fx['effect_id']), [
              'vst3:missing-fx',
              'Gain',
            ]);
            await tester.tap(semantic('daw.navigation.back').first);
            await until(tester, () => !opened.last.isAttached);
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.pumpAndSettle();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          PathProviderPlatform.instance = priorPaths;
          ProjectManager.setRootDirectoryForTesting(null);
          debugDefaultTargetPlatformOverride = null;
          PlatformCapabilities.debugResetForCurrentPlatform();
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          await tester.runAsync(() => root.delete(recursive: true));
        }
      }
    },
  );
}
