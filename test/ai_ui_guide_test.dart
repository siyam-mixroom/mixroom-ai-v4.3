import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/ui_guide/ai_ui_guide.dart';
import 'package:mixroom/ai/ui_guide/ai_ui_guide_copy.dart';
import 'package:mixroom/ai/ui_guide/ai_ui_guide_preferences.dart';
import 'package:mixroom/ai/v3/ai_v3_contract.dart';
import 'package:mixroom/widgets/ai_ui_guide_replay_chip.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _reply(
  String outcome, {
  Object? uiGuide = _missing,
  String message = 'Tap Export at the top.',
}) => <String, dynamic>{
  'schema_version': aiV3PlanVersion,
  'outcome': outcome,
  'user_message': message,
  'commands': const <Object>[],
  'question_options': const <String>[],
  if (!identical(uiGuide, _missing)) 'ui_guide': uiGuide,
};

const Object _missing = Object();

List<AiUiGuideCaption> _captions(List<AiUiGuideStep> steps) =>
    steps.map((step) => step.caption).toList();

void main() {
  group('plan parser', () {
    test('old plans without ui_guide still parse', () {
      final plan = AiV3Plan.fromJson(_reply('respond'));
      expect(plan.uiGuide, isNull);
      expect(plan.toJson().containsKey('ui_guide'), isFalse);
    });

    test('a null ui_guide is a plain reply', () {
      final plan = AiV3Plan.fromJson(_reply('respond', uiGuide: null));
      expect(plan.uiGuide, isNull);
    });

    test('respond and unsupported keep the guide', () {
      final howTo = AiV3Plan.fromJson(
        _reply(
          'respond',
          uiGuide: <String, dynamic>{'goal': 'track_effects', 'row_id': 3},
        ),
      );
      expect(howTo.uiGuide?.goal, 'track_effects');
      expect(howTo.uiGuide?.rowId, 3);
      expect(howTo.toJson()['ui_guide'], <String, dynamic>{
        'goal': 'track_effects',
        'row_id': 3,
      });

      final cannot = AiV3Plan.fromJson(
        _reply(
          'unsupported',
          message: "I can't export from chat. Tap Export and choose MP3.",
          uiGuide: <String, dynamic>{'goal': 'export', 'row_id': null},
        ),
      );
      expect(cannot.uiGuide?.goal, 'export');
      expect(cannot.uiGuide?.rowId, isNull);
    });

    test('bad guides are rejected', () {
      void expectCode(Map<String, dynamic> raw, String code) {
        expect(
          () => AiV3Plan.fromJson(raw),
          throwsA(
            isA<AiV3ContractException>().having((e) => e.code, 'code', code),
          ),
        );
      }

      expectCode(
        _reply(
          'respond',
          uiGuide: <String, dynamic>{'goal': 'open_settings', 'row_id': null},
        ),
        'v3_ui_guide_invalid',
      );
      expectCode(
        _reply('respond', uiGuide: <String, dynamic>{'goal': 'export'}),
        'v3_ui_guide_invalid',
      );
      expectCode(
        _reply(
          'respond',
          uiGuide: <String, dynamic>{
            'goal': 'export',
            'row_id': null,
            'steps': <String>[],
          },
        ),
        'v3_ui_guide_invalid',
      );
      expectCode(
        _reply(
          'clarify',
          uiGuide: <String, dynamic>{'goal': 'export', 'row_id': null},
        ),
        'v3_ui_guide_outcome_invalid',
      );
      expectCode(<String, dynamic>{
        ..._reply('respond'),
        'extra': true,
      }, 'v3_plan_fields_invalid');
    });

    test('every client goal matches the contract list', () {
      expect(
        AiUiGuideGoal.values.map((goal) => goal.wireName).toSet(),
        aiV3UiGuideGoals,
      );
    });
  });

  group('guide request', () {
    test('reads the goal from a respond or unsupported plan', () {
      final request = AiUiGuideRequest.fromPlanJson(
        _reply(
          'unsupported',
          uiGuide: <String, dynamic>{'goal': 'record', 'row_id': null},
        ),
      );
      expect(request?.goal, AiUiGuideGoal.record);
      expect(
        AiUiGuideRequest.fromPlanJson(_reply('respond', uiGuide: null)),
        isNull,
      );
      expect(
        AiUiGuideRequest.fromPlanJson(
          _reply(
            'plan',
            uiGuide: <String, dynamic>{'goal': 'export', 'row_id': null},
          ),
        ),
        isNull,
      );
    });
  });

  group('step recipes', () {
    const empty = AiUiGuideUiState(rowCount: 0);
    const twoRows = AiUiGuideUiState(rowCount: 2, selectedRow: 1);

    List<AiUiGuideStep> steps(
      AiUiGuideGoal goal, {
      AiUiGuideUiState state = twoRows,
      int? row,
      AiUiGuideLayout layout = AiUiGuideLayout.phone,
    }) => resolveAiUiGuideSteps(
      goal: goal,
      rowIndex: resolveAiUiGuideRow(requestedRowIndex: row, state: state),
      layout: layout,
      state: state,
    );

    test('one-control goals have a single last step', () {
      for (final goal in <AiUiGuideGoal>[
        AiUiGuideGoal.export,
        AiUiGuideGoal.oneButtonMix,
        AiUiGuideGoal.record,
      ]) {
        final result = steps(goal);
        expect(result, hasLength(1), reason: goal.wireName);
        expect(result.single.isLast, isTrue);
      }
      expect(steps(AiUiGuideGoal.export).single.haloKeys, <String>[
        'tutorial:export',
      ]);
      expect(steps(AiUiGuideGoal.projectSettings).single.haloKeys, <String>[
        'tutorial:project_settings',
      ]);
      expect(steps(AiUiGuideGoal.tempoAndKey).single.haloKeys, <String>[
        'tutorial:tempo',
      ]);
      expect(steps(AiUiGuideGoal.playPause).single.haloKeys, <String>[
        'tutorial:transport:play',
      ]);
      expect(steps(AiUiGuideGoal.restart).single.haloKeys, <String>[
        'tutorial:transport:restart',
      ]);
      expect(steps(AiUiGuideGoal.timeline).single.haloKeys, <String>[
        'tutorial:timeline',
      ]);
    });

    test('piano roll points at the editor only while it is open', () {
      expect(steps(AiUiGuideGoal.pianoRoll).single.haloKeys, <String>[
        'tutorial:timeline',
      ]);
      expect(
        steps(AiUiGuideGoal.pianoRoll).single.caption,
        AiUiGuideCaption.openMidi,
      );
      expect(
        steps(
          AiUiGuideGoal.pianoRoll,
          state: const AiUiGuideUiState(rowCount: 2, pianoRollOpen: true),
        ).single.haloKeys,
        <String>['tutorial:piano_roll'],
      );
    });

    test('mute and solo point at the track header buttons', () {
      expect(steps(AiUiGuideGoal.trackMute, row: 0).single.haloKeys, <String>[
        'row:0:header:mute',
        'row:0:mute',
      ]);
      expect(steps(AiUiGuideGoal.trackSolo).single.haloKeys, <String>[
        'row:1:header:solo',
        'row:1:solo',
      ]);
    });

    test('a missing effect falls back to add effect', () {
      final result = steps(
        AiUiGuideGoal.trackEffectParameter,
        state: const AiUiGuideUiState(
          rowCount: 2,
          expandedRows: {0},
          rowTabs: {0: 1},
          effectOnTrack: false,
        ),
        row: 0,
      );
      expect(result.single.caption, AiUiGuideCaption.addEffect);
      expect(result.single.haloKeys, <String>['row:0:add_effect']);
    });

    test('master volume opens the master, then the volume and pan', () {
      final closed = steps(AiUiGuideGoal.masterVolume);
      expect(_captions(closed), <AiUiGuideCaption>[
        AiUiGuideCaption.masterButton,
        AiUiGuideCaption.masterVolume,
      ]);
      expect(closed.last.haloKeys, containsAll(<String>[
        'master:gain',
        'master:pan',
      ]));
      final open = steps(
        AiUiGuideGoal.masterVolume,
        state: const AiUiGuideUiState(rowCount: 1, masterOpen: true),
      );
      expect(_captions(open), <AiUiGuideCaption>[
        AiUiGuideCaption.masterVolume,
      ]);
    });

    test('pan on a closed track opens the header, then the knob', () {
      final result = steps(AiUiGuideGoal.trackPan, row: 0);
      expect(_captions(result), <AiUiGuideCaption>[
        AiUiGuideCaption.rowHeader,
        AiUiGuideCaption.trackPan,
      ]);
      expect(result.last.haloKeys, <String>[
        'row:0:pan',
        'row:0:param:pan',
      ]);
    });

    test('pan switches back to the volume tab when another tab is open', () {
      final result = steps(
        AiUiGuideGoal.trackPan,
        row: 0,
        state: const AiUiGuideUiState(
          rowCount: 2,
          expandedRows: {0},
          rowTabs: {0: aiUiGuideEffectsTab},
        ),
      );
      expect(_captions(result), <AiUiGuideCaption>[
        AiUiGuideCaption.volumeTab,
        AiUiGuideCaption.trackPan,
      ]);
    });

    test('a known effect parameter is the last highlight', () {
      final result = resolveAiUiGuideSteps(
        goal: AiUiGuideGoal.trackEffectParameter,
        rowIndex: 0,
        layout: AiUiGuideLayout.tabletDesktop,
        state: const AiUiGuideUiState(
          rowCount: 2,
          expandedRows: {0},
          rowTabs: {0: 1},
          effectOnTrack: true,
          effectIndex: 2,
        ),
        effectId: 'Reverb',
        parameterId: 'Mix',
      );
      expect(result.single.caption, AiUiGuideCaption.effectParameter);
      expect(result.single.haloKeys, contains('row:0:fx_index:2:param:mix'));
      final punctuated = resolveAiUiGuideSteps(
        goal: AiUiGuideGoal.trackEffectParameter,
        rowIndex: 0,
        layout: AiUiGuideLayout.phone,
        state: const AiUiGuideUiState(
          rowCount: 2,
          expandedRows: {0},
          rowTabs: {0: 1},
          effectOnTrack: true,
          effectIndex: 2,
        ),
        parameterId: 'Dry/Wet',
      );
      expect(
        punctuated.single.haloKeys,
        contains('row:0:fx_index:2:param:dry_wet'),
      );
    });

    test('add track opens the add menu first unless it is open', () {
      expect(_captions(steps(AiUiGuideGoal.addAudioTrack)), <AiUiGuideCaption>[
        AiUiGuideCaption.addButton,
        AiUiGuideCaption.addAudio,
      ]);
      expect(
        _captions(
          steps(
            AiUiGuideGoal.addInstrumentTrack,
            state: const AiUiGuideUiState(rowCount: 1, addPanelOpen: true),
          ),
        ),
        <AiUiGuideCaption>[AiUiGuideCaption.addInstrument],
      );
    });

    test('track effects walks header, tab, then add effect', () {
      final result = steps(AiUiGuideGoal.trackEffects, row: 0);
      expect(_captions(result), <AiUiGuideCaption>[
        AiUiGuideCaption.rowHeader,
        AiUiGuideCaption.effectsTab,
        AiUiGuideCaption.addEffect,
      ]);
      expect(result.first.haloKeys, <String>['row:0:header']);
      expect(result.first.advance, AiUiGuideAdvance.rowExpanded);
      expect(result[1].advance, AiUiGuideAdvance.rowTabSelected);
      expect(result[1].tab, aiUiGuideEffectsTab);
      expect(result.last.haloKeys, <String>['row:0:add_effect']);
      expect(result.last.isLast, isTrue);
    });

    test('steps already done are skipped', () {
      final open = steps(
        AiUiGuideGoal.trackEffects,
        state: const AiUiGuideUiState(
          rowCount: 2,
          selectedRow: 1,
          expandedRows: <int>{1},
        ),
      );
      expect(_captions(open), <AiUiGuideCaption>[
        AiUiGuideCaption.effectsTab,
        AiUiGuideCaption.addEffect,
      ]);
      final onTab = steps(
        AiUiGuideGoal.trackEffects,
        state: const AiUiGuideUiState(
          rowCount: 2,
          selectedRow: 1,
          expandedRows: <int>{1},
          rowTabs: <int, int>{1: aiUiGuideEffectsTab},
        ),
      );
      expect(_captions(onTab), <AiUiGuideCaption>[AiUiGuideCaption.addEffect]);
      expect(
        _captions(
          steps(
            AiUiGuideGoal.masterEffects,
            state: const AiUiGuideUiState(rowCount: 1, masterOpen: true),
          ),
        ),
        <AiUiGuideCaption>[AiUiGuideCaption.masterRack],
      );
    });

    test('row goals use the selected track when the AI names none', () {
      final result = steps(AiUiGuideGoal.trackAutomation);
      expect(result.first.haloKeys, <String>['row:1:header']);
      expect(result.last.haloKeys, <String>['row:1:automation_tab']);
      expect(result.last.isLast, isTrue);
      expect(resolveAiUiGuideRow(requestedRowIndex: 9, state: twoRows), 1);
    });

    test('volume combines the tab and mixer only on phone', () {
      final phone = steps(AiUiGuideGoal.trackVolume, row: 0);
      expect(_captions(phone), <AiUiGuideCaption>[
        AiUiGuideCaption.rowHeader,
        AiUiGuideCaption.mixer,
      ]);
      expect(phone.last.combineTargets, isTrue);
      final desktop = steps(
        AiUiGuideGoal.trackVolume,
        row: 0,
        layout: AiUiGuideLayout.tabletDesktop,
      );
      expect(desktop.last.combineTargets, isFalse);
    });

    test('row goals in an empty project start with adding a track', () {
      final result = steps(AiUiGuideGoal.trackEffects, state: empty);
      expect(_captions(result), <AiUiGuideCaption>[
        AiUiGuideCaption.addButton,
        AiUiGuideCaption.addTrackFirst,
      ]);
    });
  });

  group('captions', () {
    test('every caption has English, Korean and Japanese text', () {
      for (final caption in AiUiGuideCaption.values) {
        final english = aiUiGuideCaptionText(caption, 'en');
        for (final language in <String>['ko', 'ja']) {
          final text = aiUiGuideCaptionText(caption, language);
          expect(text.title, isNotEmpty);
          expect(
            text.title,
            isNot(english.title),
            reason: '$caption $language',
          );
        }
      }
      expect(
        aiUiGuideCaptionText(AiUiGuideCaption.export, 'fr').title,
        aiUiGuideCaptionText(AiUiGuideCaption.export, 'en').title,
      );
    });
  });

  group('preferences', () {
    test('the guide is on when nothing is saved', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      expect(await AiUiGuidePreferences.isEnabled(), isTrue);
      expect(AiUiGuidePreferences.enabled.value, isTrue);
    });

    test('turning it off is saved and read back', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await AiUiGuidePreferences.setEnabled(false);
      expect(AiUiGuidePreferences.enabled.value, isFalse);
      AiUiGuidePreferences.enabled.value = true;
      expect(await AiUiGuidePreferences.isEnabled(), isFalse);
      expect(AiUiGuidePreferences.enabled.value, isFalse);
      await AiUiGuidePreferences.setEnabled(true);
    });

    test('the capability is advertised only while the guide is on', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await AiUiGuidePreferences.setEnabled(true);
      expect(AiUiGuidePreferences.advertisedCapabilities, <String>[
        aiV3UiGuideCapability,
      ]);
      await AiUiGuidePreferences.setEnabled(false);
      expect(AiUiGuidePreferences.advertisedCapabilities, isEmpty);
      await AiUiGuidePreferences.setEnabled(true);
    });
  });

  group('replay chip', () {
    testWidgets('shows the label and replays on tap', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AiUiGuideReplayChip(
              label: aiUiGuideLabel('show_me_again', 'en'),
              onPressed: () => taps++,
            ),
          ),
        ),
      );
      expect(find.text(aiUiGuideLabel('show_me_again', 'en')), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('ai_ui_guide_replay')),
      );
      expect(taps, 1);
    });
  });
}
