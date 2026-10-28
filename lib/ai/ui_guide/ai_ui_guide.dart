import 'package:mixroom/ai/v3/ai_v3_contract.dart';

enum AiUiGuideGoal {
  export('export'),
  addAudioTrack('add_audio_track'),
  addInstrumentTrack('add_instrument_track'),
  trackEffects('track_effects'),
  trackVolume('track_volume'),
  trackAutomation('track_automation'),
  masterEffects('master_effects'),
  oneButtonMix('one_button_mix'),
  record('record'),
  projectSettings('project_settings'),
  tempoAndKey('tempo_and_key'),
  playPause('play_pause'),
  restart('restart'),
  timeline('timeline'),
  pianoRoll('piano_roll'),
  trackMute('track_mute'),
  trackSolo('track_solo'),
  trackPan('track_pan'),
  masterVolume('master_volume'),
  trackEffectParameter('track_effect_parameter');

  const AiUiGuideGoal(this.wireName);
  final String wireName;

  bool get needsTrack => switch (this) {
    trackEffects ||
    trackVolume ||
    trackAutomation ||
    trackMute ||
    trackSolo ||
    trackPan ||
    trackEffectParameter => true,
    _ => false,
  };

  static AiUiGuideGoal? fromWire(String? value) {
    for (final goal in values) {
      if (goal.wireName == value) return goal;
    }
    return null;
  }
}

enum AiUiGuideLayout { phone, tabletDesktop }

/// What the user has to do to move past a step. The last step has none: it
/// ends when the user taps the highlighted control or "Got it".
enum AiUiGuideAdvance {
  addPanelOpened,
  rowExpanded,
  rowTabSelected,
  masterOpened,
}

enum AiUiGuideCaption {
  export,
  addButton,
  addAudio,
  addInstrument,
  addTrackFirst,
  rowHeader,
  effectsTab,
  addEffect,
  volumeTab,
  mixer,
  automationTab,
  masterButton,
  masterRack,
  masterVolume,
  oneButtonMix,
  record,
  projectSettings,
  tempoAndKey,
  playPause,
  restart,
  timeline,
  pianoRoll,
  openMidi,
  trackMute,
  trackSolo,
  trackPan,
  effectParameter,
}

const int aiUiGuideVolumeTab = 0;
const int aiUiGuideEffectsTab = 1;
const int aiUiGuideAutomationTab = 2;

class AiUiGuideStep {
  const AiUiGuideStep({
    required this.caption,
    required this.haloKeys,
    this.advance,
    this.row,
    this.tab,
    this.combineTargets = false,
  });

  final AiUiGuideCaption caption;
  final List<String> haloKeys;
  final AiUiGuideAdvance? advance;
  final int? row;
  final int? tab;
  final bool combineTargets;

  bool get isLast => advance == null;
}

/// The parts of the editor state that decide which steps are already done.
class AiUiGuideUiState {
  const AiUiGuideUiState({
    required this.rowCount,
    this.selectedRow = 0,
    this.expandedRows = const <int>{},
    this.rowTabs = const <int, int>{},
    this.addPanelOpen = false,
    this.masterOpen = false,
    this.pianoRollOpen = false,
    this.effectOnTrack,
    this.effectIndex,
  });

  final int rowCount;
  final int selectedRow;
  final Set<int> expandedRows;
  final Map<int, int> rowTabs;
  final bool addPanelOpen;
  final bool masterOpen;
  final bool pianoRollOpen;

  /// Null when the editor has not checked the track's effects yet.
  final bool? effectOnTrack;
  final int? effectIndex;

  /// A row opens on the tab it showed last, so this holds before it opens.
  bool rowShowsTab(int row, int tab) =>
      (rowTabs[row] ?? aiUiGuideVolumeTab) == tab;
}

class AiUiGuideRequest {
  const AiUiGuideRequest({
    required this.goal,
    this.rowId,
    this.effectId,
    this.parameterId,
  });

  final AiUiGuideGoal goal;
  final int? rowId;
  final String? effectId;
  final String? parameterId;

  static AiUiGuideRequest? fromPlanJson(Object? plan) {
    if (plan is! Map) return null;
    if (!aiV3UiGuideOutcomes.contains(plan['outcome'])) return null;
    return fromJson(plan['ui_guide']);
  }

  static AiUiGuideRequest? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final goal = AiUiGuideGoal.fromWire(raw['goal']?.toString());
    if (goal == null) return null;
    final rowId = raw['row_id'];
    final effectId = raw['effect_id']?.toString().trim();
    final parameterId = raw['parameter_id']?.toString().trim();
    return AiUiGuideRequest(
      goal: goal,
      rowId: rowId is int ? rowId : null,
      effectId: effectId == null || effectId.isEmpty ? null : effectId,
      parameterId: parameterId == null || parameterId.isEmpty
          ? null
          : parameterId,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'goal': goal.wireName,
    'row_id': rowId,
    if (effectId != null) 'effect_id': effectId,
    if (parameterId != null) 'parameter_id': parameterId,
  };
}

String aiUiGuideSlug(String raw) {
  return raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
}

List<String> _effectParameterHaloKeys({
  required int row,
  required String? effectId,
  required String? parameterId,
  required int? effectIndex,
  required bool? effectOnTrack,
}) {
  if (effectOnTrack == false) return <String>['row:$row:add_effect'];
  final parameter = aiUiGuideSlug(parameterId ?? '');
  final effect = aiUiGuideSlug(effectId ?? '');
  if (effectIndex == null || parameter.isEmpty) {
    return <String>[
      'row:$row:add_effect',
      if (effect.isNotEmpty) 'row:$row:fx_contains:$effect',
    ];
  }
  return <String>[
    'row:$row:fx_index:$effectIndex:param:$parameter',
    if (effect.isNotEmpty) 'row:$row:fx_contains:$effect',
  ];
}

/// Picks the track a row goal is about: the AI's row, else the selected one.
int? resolveAiUiGuideRow({
  required int? requestedRowIndex,
  required AiUiGuideUiState state,
}) {
  if (state.rowCount <= 0) return null;
  if (requestedRowIndex != null &&
      requestedRowIndex >= 0 &&
      requestedRowIndex < state.rowCount) {
    return requestedRowIndex;
  }
  return state.selectedRow.clamp(0, state.rowCount - 1).toInt();
}

List<AiUiGuideStep> resolveAiUiGuideSteps({
  required AiUiGuideGoal goal,
  required int? rowIndex,
  required AiUiGuideLayout layout,
  required AiUiGuideUiState state,
  String? effectId,
  String? parameterId,
}) {
  const addButton = AiUiGuideStep(
    caption: AiUiGuideCaption.addButton,
    haloKeys: <String>['tutorial:add_button'],
    advance: AiUiGuideAdvance.addPanelOpened,
  );
  List<AiUiGuideStep> openAddPanelThen(AiUiGuideStep last) => <AiUiGuideStep>[
    if (!state.addPanelOpen) addButton,
    last,
  ];

  switch (goal) {
    case AiUiGuideGoal.export:
      return const <AiUiGuideStep>[
        AiUiGuideStep(
          caption: AiUiGuideCaption.export,
          haloKeys: <String>['tutorial:export'],
        ),
      ];
    case AiUiGuideGoal.oneButtonMix:
      return const <AiUiGuideStep>[
        AiUiGuideStep(
          caption: AiUiGuideCaption.oneButtonMix,
          haloKeys: <String>['tutorial:one_button_mix'],
        ),
      ];
    case AiUiGuideGoal.record:
      return const <AiUiGuideStep>[
        AiUiGuideStep(
          caption: AiUiGuideCaption.record,
          haloKeys: <String>['tutorial:transport:record'],
        ),
      ];
    case AiUiGuideGoal.projectSettings:
      return const <AiUiGuideStep>[
        AiUiGuideStep(
          caption: AiUiGuideCaption.projectSettings,
          haloKeys: <String>['tutorial:project_settings'],
        ),
      ];
    case AiUiGuideGoal.tempoAndKey:
      return const <AiUiGuideStep>[
        AiUiGuideStep(
          caption: AiUiGuideCaption.tempoAndKey,
          haloKeys: <String>['tutorial:tempo'],
        ),
      ];
    case AiUiGuideGoal.playPause:
      return const <AiUiGuideStep>[
        AiUiGuideStep(
          caption: AiUiGuideCaption.playPause,
          haloKeys: <String>['tutorial:transport:play'],
        ),
      ];
    case AiUiGuideGoal.restart:
      return const <AiUiGuideStep>[
        AiUiGuideStep(
          caption: AiUiGuideCaption.restart,
          haloKeys: <String>['tutorial:transport:restart'],
        ),
      ];
    case AiUiGuideGoal.timeline:
      return const <AiUiGuideStep>[
        AiUiGuideStep(
          caption: AiUiGuideCaption.timeline,
          haloKeys: <String>['tutorial:timeline'],
        ),
      ];
    case AiUiGuideGoal.pianoRoll:
      return <AiUiGuideStep>[
        AiUiGuideStep(
          caption: state.pianoRollOpen
              ? AiUiGuideCaption.pianoRoll
              : AiUiGuideCaption.openMidi,
          haloKeys: <String>[
            state.pianoRollOpen ? 'tutorial:piano_roll' : 'tutorial:timeline',
          ],
        ),
      ];
    case AiUiGuideGoal.masterVolume:
      return <AiUiGuideStep>[
        if (!state.masterOpen)
          const AiUiGuideStep(
            caption: AiUiGuideCaption.masterButton,
            haloKeys: <String>['tutorial:master_button'],
            advance: AiUiGuideAdvance.masterOpened,
          ),
        const AiUiGuideStep(
          caption: AiUiGuideCaption.masterVolume,
          haloKeys: <String>[
            'master:gain',
            'master:param:gain',
            'master:pan',
            'master:param:pan',
          ],
          combineTargets: true,
        ),
      ];
    case AiUiGuideGoal.addAudioTrack:
      return openAddPanelThen(
        const AiUiGuideStep(
          caption: AiUiGuideCaption.addAudio,
          haloKeys: <String>['tutorial:add_audio'],
        ),
      );
    case AiUiGuideGoal.addInstrumentTrack:
      return openAddPanelThen(
        const AiUiGuideStep(
          caption: AiUiGuideCaption.addInstrument,
          haloKeys: <String>['tutorial:add_instrument'],
        ),
      );
    case AiUiGuideGoal.masterEffects:
      return <AiUiGuideStep>[
        if (!state.masterOpen)
          const AiUiGuideStep(
            caption: AiUiGuideCaption.masterButton,
            haloKeys: <String>['tutorial:master_button'],
            advance: AiUiGuideAdvance.masterOpened,
          ),
        const AiUiGuideStep(
          caption: AiUiGuideCaption.masterRack,
          haloKeys: <String>['tutorial:master_rack'],
        ),
      ];
    case AiUiGuideGoal.trackEffects:
    case AiUiGuideGoal.trackVolume:
    case AiUiGuideGoal.trackAutomation:
    case AiUiGuideGoal.trackMute:
    case AiUiGuideGoal.trackSolo:
    case AiUiGuideGoal.trackPan:
    case AiUiGuideGoal.trackEffectParameter:
      break;
  }

  final row = rowIndex;
  if (row == null || state.rowCount <= 0) {
    return openAddPanelThen(
      const AiUiGuideStep(
        caption: AiUiGuideCaption.addTrackFirst,
        haloKeys: <String>['tutorial:add_audio', 'tutorial:add_instrument'],
        combineTargets: true,
      ),
    );
  }
  if (goal == AiUiGuideGoal.trackMute || goal == AiUiGuideGoal.trackSolo) {
    final mute = goal == AiUiGuideGoal.trackMute;
    return <AiUiGuideStep>[
      AiUiGuideStep(
        caption: mute ? AiUiGuideCaption.trackMute : AiUiGuideCaption.trackSolo,
        haloKeys: <String>[
          mute ? 'row:$row:header:mute' : 'row:$row:header:solo',
          mute ? 'row:$row:mute' : 'row:$row:solo',
        ],
        row: row,
        combineTargets: true,
      ),
    ];
  }
  final (tab, tabCaption, tabKey) = switch (goal) {
    AiUiGuideGoal.trackEffects || AiUiGuideGoal.trackEffectParameter => (
      aiUiGuideEffectsTab,
      AiUiGuideCaption.effectsTab,
      'row:$row:effects_tab',
    ),
    AiUiGuideGoal.trackAutomation => (
      aiUiGuideAutomationTab,
      AiUiGuideCaption.automationTab,
      'row:$row:automation_tab',
    ),
    _ => (
      aiUiGuideVolumeTab,
      AiUiGuideCaption.volumeTab,
      'row:$row:volume_tab',
    ),
  };
  final expanded = state.expandedRows.contains(row);
  final onTab = state.rowShowsTab(row, tab);
  final steps = <AiUiGuideStep>[
    if (!expanded)
      AiUiGuideStep(
        caption: AiUiGuideCaption.rowHeader,
        haloKeys: <String>['row:$row:header'],
        advance: AiUiGuideAdvance.rowExpanded,
        row: row,
      ),
  ];
  switch (goal) {
    case AiUiGuideGoal.trackEffects:
      if (!onTab) {
        steps.add(
          AiUiGuideStep(
            caption: tabCaption,
            haloKeys: <String>[tabKey],
            advance: AiUiGuideAdvance.rowTabSelected,
            row: row,
            tab: tab,
          ),
        );
      }
      steps.add(
        AiUiGuideStep(
          caption: AiUiGuideCaption.addEffect,
          haloKeys: <String>['row:$row:add_effect'],
          row: row,
        ),
      );
    case AiUiGuideGoal.trackVolume:
      if (!onTab) {
        steps.add(
          AiUiGuideStep(
            caption: tabCaption,
            haloKeys: <String>[tabKey],
            advance: AiUiGuideAdvance.rowTabSelected,
            row: row,
            tab: tab,
          ),
        );
      }
      steps.add(
        AiUiGuideStep(
          caption: AiUiGuideCaption.mixer,
          haloKeys: <String>['row:$row:volume_tab', 'row:$row:mixer'],
          row: row,
          combineTargets: layout == AiUiGuideLayout.phone,
        ),
      );
    case AiUiGuideGoal.trackPan:
      if (!onTab) {
        steps.add(
          AiUiGuideStep(
            caption: tabCaption,
            haloKeys: <String>[tabKey],
            advance: AiUiGuideAdvance.rowTabSelected,
            row: row,
            tab: tab,
          ),
        );
      }
      steps.add(
        AiUiGuideStep(
          caption: AiUiGuideCaption.trackPan,
          haloKeys: <String>['row:$row:pan', 'row:$row:param:pan'],
          row: row,
          combineTargets: true,
        ),
      );
    case AiUiGuideGoal.trackEffectParameter:
      if (!onTab) {
        steps.add(
          AiUiGuideStep(
            caption: tabCaption,
            haloKeys: <String>[tabKey],
            advance: AiUiGuideAdvance.rowTabSelected,
            row: row,
            tab: tab,
          ),
        );
      }
      steps.add(
        AiUiGuideStep(
          caption: state.effectOnTrack == false
              ? AiUiGuideCaption.addEffect
              : AiUiGuideCaption.effectParameter,
          haloKeys: _effectParameterHaloKeys(
            row: row,
            effectId: effectId,
            parameterId: parameterId,
            effectIndex: state.effectIndex,
            effectOnTrack: state.effectOnTrack,
          ),
          row: row,
          combineTargets: true,
        ),
      );
    default:
      steps.add(
        AiUiGuideStep(
          caption: tabCaption,
          haloKeys: <String>[tabKey],
          row: row,
          tab: tab,
        ),
      );
  }
  return steps;
}
