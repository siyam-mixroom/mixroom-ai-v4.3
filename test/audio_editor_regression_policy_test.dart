import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';

void main() {
  test('resumed source writes and row clearing recheck reduced permission', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final normalization = source.substring(source.indexOf('  Future<void> _normalizeProjectAudioAssetsForCheckpoint()'),
      source.indexOf('  Future<void> _refreshAllPersistedEffectSnapshots()'));
    expect(normalization, contains('_requireProjectSourceWrite();\n        await src.copy(dst.path);'));
    final clear = source.substring(source.indexOf('  Future<void> _clearRowContent('),
      source.indexOf('  _DeletedRowUiState _captureDeletedRowUiState('));
    expect(clear, contains('await _requireNativeClipRemoval(removedEngineClipIds);\n    if (!_allowProjectMutation()) return;'));
    expect(clear, contains('if (!_allowProjectMutation()) return;\n      await JuceAudioEngine.removeTrackEffect'));
  });
  test('Viewer dismissal and export preferences do not require source mutation', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final close = source.substring(source.indexOf('key: _projectSettingsCloseButtonKey,'));
    expect(close.substring(0, close.indexOf('child: Text')), isNot(contains('_allowProjectMutation')));
    final slider = source.substring(source.indexOf('DesktopScrollableSlider(value: settings.normalizeTargetDb'));
    expect(slider.substring(0, slider.indexOf('applySettings(')), isNot(contains('_allowProjectMutation')));
  });

  test('both compact piano windows leave Close clear of corner resizing', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    expect(
      source,
      contains('const double _kPianoRollDesktopResizeCornerHandleSize = 20.0;'),
    );
    expect(
      RegExp(
        r'resizeCornerHandleSize:\s*'
        r'_kPianoRollDesktopResizeCornerHandleSize',
      ).allMatches(source).length,
      2,
    );
  });

  test('desktop floating windows use their titlebar-reduced host viewport', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final windows = source.substring(
      source.indexOf('  Widget _buildHoistedFloatingEditorWindows('),
      source.indexOf('  Widget _buildToolbarPill('),
    );
    expect(windows, contains('return LayoutBuilder('));
    expect(
      RegExp(
        r'PlatformCapabilities\.current\.isDesktop\s*'
        r'\? constraints\.biggest\s*'
        r': MediaQuery\.sizeOf\(overlayContext\)',
      ).hasMatch(windows),
      isTrue,
    );
    // Browser and piano roll must share the bounded desktop host, including
    // fullscreen, rather than independently using the full window height.
    expect(
      'availableBounds: desktopAvailableRect'.allMatches(windows).length,
      2,
    );
    expect(windows, contains('onLayoutChanged: (layout)'));
    expect(windows, contains('onFullscreenChanged:'));
  });

  test('phone browser keeps its expanded window above the floating dock', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final opening = source.substring(
      source.indexOf('  Future<void> _openSampleBrowser('),
      source.indexOf('  Future<void> _closeSampleBrowser('),
    );
    expect(opening, contains('MediaQuery.sizeOf(context).height < 480'));
    expect(opening, contains('_sampleBrowserExpanded = true;'));
    final windows = source.substring(
      source.indexOf('  Widget _buildHoistedFloatingEditorWindows('),
      source.indexOf('  Widget _buildToolbarPill('),
    );
    expect(windows, contains('!usesTabletDawLayout && !_sampleBrowserVisible'));
    expect(
      windows,
      contains('top: _sampleBrowserExpanded ? 0.0 : samplePanelTop'),
    );
    expect(
      windows,
      contains('bottom: _sampleBrowserExpanded ? 0.0 : samplePanelBottom'),
    );
    expect(
      windows,
      contains('ignoringPointersListenable: _sampleDragPassThrough'),
    );
    expect(windows, contains('retractForSampleDrag: true'));
    expect(windows, contains('if (_showPianoRoll && usesTabletDawLayout)'));
    expect(
      source.lastIndexOf('_buildHoistedFloatingEditorWindows('),
      greaterThan(source.lastIndexOf('_buildBottomChatAndTransport(')),
    );
  });

  test('phone history stays within space above its lifted keyboard input', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final history = source.substring(
      source.indexOf('  Widget _buildAnchoredChatHistoryOverlay()'),
      source.indexOf(
        '    final canClearChatHistory =',
        source.indexOf('  Widget _buildAnchoredChatHistoryOverlay()'),
      ),
    );
    expect(
      history,
      contains('final phoneChatHistoryAvailableHeight = math.max('),
    );
    expect(history, contains('chatHistoryBaseBottom - keyboardLift - 8.0'));
    expect(
      history,
      contains(
        'math.min(defaultChatHistoryHeight, phoneChatHistoryAvailableHeight)',
      ),
    );
    // The existing desktop/tablet resizing branch must not be replaced.
    expect(history, contains('final chatHistoryHeight = resizableChatHistory'));
    expect(
      history,
      contains('.clamp(chatHistoryMinHeight, chatHistoryMaxHeight)'),
    );
  });

  test(
    'covered editor leaves shortcuts to the active route after MIDI release',
    () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();
      final handler = source.substring(
        source.indexOf('  bool _handleMacEditorKeyEvent(KeyEvent event)'),
        source.indexOf(
          '  @override\n  void initState()',
          source.indexOf('  bool _handleMacEditorKeyEvent(KeyEvent event)'),
        ),
      );
      final routeGuard = handler.indexOf(
        'if (ModalRoute.of(context)?.isCurrent != true) return false;',
      );
      expect(
        routeGuard,
        greaterThan(handler.indexOf('_dispatchDesktopMidiNoteUp(key)')),
      );
      expect(
        routeGuard,
        lessThan(handler.indexOf('if (!_editorSessionReady)')),
      );
      expect(
        routeGuard,
        lessThan(handler.indexOf('_handleDesktopTopPopupEscape(event)')),
      );
      expect(
        handler.indexOf('focusedRoute != ModalRoute.of(context)'),
        lessThan(handler.indexOf('_handleDesktopTopPopupEscape(event)')),
      );
    },
  );

  test('editor notices share feedback glass without changing timing or dock layout', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final notice = source.substring(
      source.indexOf('  void _showSmallNotice(String message)'),
      source.indexOf('  void _projectLoadTrace('),
    );
    expect(
      notice,
      contains('_insertAssistantActionNoticeSystemText(message);'),
    );
    expect(notice, contains('_localizedNoticeMessage(message)'));
    expect(notice, contains('messenger.hideCurrentSnackBar();'));
    expect(notice, contains('duration: const Duration(seconds: 2)'));
    expect(notice, contains('content: AppSnackBarContent('));
    expect(notice, contains('buildAppSnackBar('));
    final shared = File('lib/helpers/app_popup.dart').readAsStringSync();
    expect(shared, contains('shape: const RoundedRectangleBorder()'));
    expect(shared, contains('backgroundColor: Colors.transparent'));
    expect(notice, isNot(contains('BackdropFilter')));
    expect(notice, isNot(contains('margin:')));
    final undoRedo = source.substring(
      source.indexOf('  Future<void> _performEditorUndo()'),
      source.indexOf('  void _showUndoHistorySheet()'),
    );
    expect('content: AppSnackBarContent('.allMatches(undoRedo).length, 2);
    expect('Duration(milliseconds: 1200)'.allMatches(undoRedo).length, 2);
    expect(undoRedo, contains('_undoManager.undo()'));
    expect(undoRedo, contains('_undoManager.redo()'));
    expect(undoRedo, contains('await _persistUndoHistory();'));
    expect(source, contains('insetPadding: EdgeInsets.fromLTRB('));
    expect(source, contains('snackBottomInset,'));
  });

  test(
    'Settings refresh retains cached route fields without enabling stale edits',
    () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();
      final channel = source.substring(
        source.indexOf('  Widget _buildInputChannelRouteSelector()'),
        source.indexOf('  Widget _buildDawAudioEngineSettingsControls()'),
      );
      expect(channel, contains('final status = !_macInputCapabilitiesLoaded'));
      expect(
        channel,
        isNot(contains('_loadingDevices || !_macInputCapabilitiesLoaded')),
      );
      expect(channel, contains('_macInputCapabilitiesFailed'));
      expect(channel, contains('_macV2InputSelectionEnabled &&'));
      final output = source.substring(
        source.indexOf('  Widget _buildOutputSelector()'),
        source.indexOf('  String _currentOutputRouteLabel()'),
      );
      expect(output, contains('final hasMacV2Snapshot ='));
      expect(output, contains('Platform.isMacOS &&'));
      expect(output, contains('_isBluetoothV2Session &&'));
      expect(output, contains('_macInputCapabilitiesLoaded;'));
      expect(output, contains('if (_loadingDevices && !hasMacV2Snapshot)'));
      expect(output, contains('onChanged: outputSelectionEnabled'));
      final guards = source.substring(
        source.indexOf('  bool get _macV2OutputSelectionEnabled'),
        source.indexOf('  Future<void> _loadMacV2AudioDevices()'),
      );
      expect('return !_loadingDevices'.allMatches(guards).length, 2);
      final refresh = source.substring(
        source.indexOf('  Future<void> _drainMacInputRefresh()'),
        source.indexOf('  MacInputChannelOption get _macSelectedInputChannels'),
      );
      expect(refresh, contains('JuceAudioEngine.getInputDeviceInfos('));
      expect(refresh, contains('JuceAudioEngine.getOutputDevices()'));
      expect(refresh, contains('JuceAudioEngine.getAudioRouteSnapshotV2()'));
      expect(refresh, contains('_macInputCapabilitiesFailed = true;'));
      expect(refresh, contains('_numInputChannels = 0;'));
    },
  );

  test('popup lifecycle refreshes the content owner and clears local Settings updates', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final toggle = source.substring(
      source.indexOf('  bool _toggleTopPopup('),
      source.indexOf('  void _onTopPopupTapAwayPointerDown('),
    );
    final settingsLifecycle = source.substring(
      source.indexOf('  void _openProjectSettings()'),
      source.indexOf('  Widget _buildProjectSettingsPopup()'),
    );
    expect(toggle, contains('_refreshAudioEditorView(() {'));
    expect(settingsLifecycle, contains('_refreshAudioEditorView(() {'));
    expect(
      '_refreshAudioEditorView(() {'.allMatches(settingsLifecycle).length,
      2,
    );
    expect(settingsLifecycle, contains('await _commitProjectSettingsName();'));
    final active = source.substring(
      source.indexOf('  void _setActiveTopPopup('),
      source.indexOf('  void _setDawPanelVisible('),
    );
    expect(active, contains('previousPopup == _TopPopupType.projectSettings'));
    expect(active, contains('_projectSettingsStateSetter = null;'));
    final settings = source.substring(
      source.indexOf('  Widget _buildProjectSettingsPopup()'),
      source.indexOf('  int get _activePluginRestoreNoticeCount'),
    );
    expect(settings, contains('child: StatefulBuilder('));
    expect(settings, contains('_projectSettingsStateSetter = (updater)'));
    expect(settings, contains('if (context.mounted) setPanelState(updater)'));
    expect(settings, contains('key: _projectSettingsCloseButtonKey'));
  });
  test(
    'Settings and Tempo opt into compact reveal without changing other dialogs',
    () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();
      final settings = source.substring(
        source.indexOf('  Widget _buildProjectSettingsPopup()'),
        source.indexOf('  int get _activePluginRestoreNoticeCount'),
      );
      final tempoStart = source.indexOf('  Widget _buildTempoRollDownPanel()');
      final tempo = source.substring(
        tempoStart,
        source.indexOf('\n  Widget ', tempoStart + 50),
      );
      expect(settings, contains('compactMotion: true'));
      expect(tempo, contains('compactMotion: true'));
      expect('compactMotion: true'.allMatches(source).length, 2);
      expect(settings, contains('_projectSettingsDialogKey'));
      expect(tempo, contains('_tempoRollDownPanelKey'));
    },
  );
  test('both Export button locations use the visibility-based highlight', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    expect('active: _isTabletExportControlActive'.allMatches(source).length, 2);
    final getter = source.substring(
      source.indexOf('  bool get _isTabletExportControlActive'),
      source.indexOf('  Duration _estimateTransportClockFromSample()'),
    );
    expect(getter, contains('panelVisible: !_tabletRightPanelCollapsed'));
    expect(
      getter,
      contains("exportPanelSelected: _tabletRightPanelTab == 'export'"),
    );
    expect(getter, contains('_ContainedExportPanelStage.exporting'));
    expect(getter, isNot(contains('_ContainedExportPanelStage.idle')));
  });
  test('top popups stay above toolbar and scrollbar and remain exclusive', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final scrollbar = source.lastIndexOf(
      '_buildTimelineHorizontalScrollbarOverlay(',
    );
    final tempo = source.lastIndexOf('_buildTempoRollDownPanel(),');
    final settings = source.lastIndexOf('_buildProjectSettingsPopup(),');
    final master = source.lastIndexOf('_buildMasterPopup(),');
    expect(scrollbar, greaterThan(0));
    expect(tempo, greaterThan(scrollbar));
    expect(settings, greaterThan(scrollbar));
    expect(master, greaterThan(scrollbar));
    final dock = source.lastIndexOf('_buildBottomChatAndTransport(');
    final floatingWindows = source.lastIndexOf(
      '_buildHoistedFloatingEditorWindows(',
    );
    expect(tempo, greaterThan(dock));
    expect(settings, greaterThan(dock));
    expect(master, greaterThan(dock));
    expect(settings, greaterThan(floatingWindows));
    final settingsOpen = source.substring(
      source.indexOf('  void _openProjectSettings()'),
      source.indexOf('  Future<void> _closeProjectSettings('),
    );
    expect(
      settingsOpen,
      contains('_setActiveTopPopup(_TopPopupType.projectSettings)'),
    );
    expect(settingsOpen, isNot(contains('_TopPopupType.tempo')));
  });
  test('closed tempo popup is unmounted and reopens at the project value', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final panel = source.substring(
      source.indexOf('  Widget _buildTempoRollDownPanel()'),
      source.indexOf('  Widget _buildTempoRollDownPanel()') + 180,
    );
    expect(
      panel,
      contains('if (!_showTempoRollDown) return const SizedBox.shrink();'),
    );
    final toggle = source.substring(
      source.indexOf('  bool _toggleTopPopup('),
      source.indexOf('  void _closeTopPopup('),
    );
    expect(toggle, contains('!_tempoPickerController.hasClients'));
    expect(toggle, contains('initialItem: _tempoPickerItemFor(_tempo)'));
    expect(toggle, contains('WidgetsBinding.instance.addPostFrameCallback'));
    expect(toggle, contains('previousController.dispose();'));
    expect(toggle, isNot(contains('_tempoPickerController.dispose();')));
    expect(toggle, isNot(contains('_setProjectTempoFromUi(')));
    final scrollbar = source.substring(
      source.indexOf('  Widget _buildTimelineHorizontalScrollbarOverlay('),
      source.indexOf('  Widget _buildTimelineHorizontalScrollbarOverlay(') +
          2400,
    );
    expect(scrollbar, contains("value: '\$semanticPosition%',"));
    expect(scrollbar, contains('increasedValue:'));
    expect(scrollbar, contains('decreasedValue:'));
  });
  test(
    'expanded chat respects the Mix control rather than the window edge',
    () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();
      final expansion = source.substring(
        source.indexOf('  Rect _expandedBottomChatBarRect('),
        source.indexOf('  Rect _displayedBottomChatBarRectForOverlay('),
      );
      expect(
        expansion,
        contains('_topPopupAnchorRect(_bottomMixButtonAnchorKey)'),
      );
      expect(expansion, contains('mixRect.left - 10.0'));
      expect(expansion, contains('editorExpandedChatBarRect('));
      expect(expansion, contains('maxWidth: maxWidth'));
      expect(expansion, contains('_kDesktopDawChatBarMaxWidth'));
      expect(expansion, isNot(contains('stackSize.width - rightMargin')));
      expect(source, contains('key: _bottomMixButtonAnchorKey,'));
      expect(source, contains('anchoredChatBarRect.width < 480.0'));
      final bottomRow = source.substring(
        source.indexOf('  Widget _buildTabletDesktopBottomControlRow('),
        source.indexOf('  Widget _buildTabletDesktopUndoRedoPill('),
      );
      expect(bottomRow, contains('maxWidth: chatMaxWidth'));
      expect(bottomRow, contains('alignment: Alignment.center'));
      expect(bottomRow, contains('key: _bottomChatBarAnchorKey,'));
      final history = source.substring(
        source.indexOf('    final rawChatBarRect = alignToChatBar'),
        source.indexOf('    final rawChatBarRect = alignToChatBar') + 4700,
      );
      expect(history, contains('anchoredChatBarRect.left'));
      expect(history, contains('stackSize.width - anchoredChatBarRect.right'));
    },
  );
  group('large project loading safety', () {
    test('editor initialization always clears the loading overlay', () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();
      final initializationStart = source.indexOf(
        'Future<void> _startEditorSession() async {',
      );
      final nextMethod = source.indexOf(
        '\n  Future<void> _runInitialActionIfNeeded()',
        initializationStart,
      );

      expect(initializationStart, greaterThanOrEqualTo(0));
      expect(nextMethod, greaterThan(initializationStart));
      final initialization = source.substring(initializationStart, nextMethod);
      expect(initialization, contains('} catch (error, stackTrace) {'));
      expect(initialization, contains('FlutterError.reportError('));
      expect(initialization, contains('} finally {'));
      expect(initialization, contains('_editorStartupInFlight = false;'));
      expect(initialization, contains('_isLoadingNextScreen = false;'));
    });

    test('the complete project restores in one fail-closed transaction', () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();
      final loadStart = source.indexOf('Future<bool> _loadProjectIfAny()');
      final loadEnd = source.indexOf(
        '\n  void _queueCompatibilityAudioOpenNotice()',
        loadStart,
      );

      expect(loadStart, greaterThanOrEqualTo(0));
      expect(loadEnd, greaterThan(loadStart));
      final load = source.substring(loadStart, loadEnd);
      final begin = load.indexOf(
        'await JuceAudioEngine.beginProjectClipLoad();',
      );
      final restoreRows = load.indexOf(
        'await _restoreRowsFromProjectJson(rowsJson, tracks);',
      );
      final restoreClips = load.indexOf(
        'for (int trackIndex = 0; trackIndex < tracks.length; trackIndex++)',
      );
      final restoreRowState = load.indexOf('for (final rs in rowStatesList)');
      final restoreEffects = load.indexOf(
        'final effectsRestore = Stopwatch()..start();',
      );
      final restoreHostedInstruments = load.indexOf(
        'await _restoreDeferredHostedInstrumentLoadsDuringProjectLoad();',
      );
      final syncAutomation = load.indexOf(
        'await _syncNativeAutomationForAllRows();',
      );
      final detailedEnd = load.indexOf(
        'await JuceAudioEngine.endProjectClipLoadDetailed();',
      );
      final primeTransport = load.indexOf(
        'await JuceAudioEngine.setTransportSeconds(0.001);',
      );

      expect(begin, greaterThanOrEqualTo(0));
      expect(restoreRows, greaterThan(begin));
      expect(restoreClips, greaterThan(restoreRows));
      expect(restoreRowState, greaterThan(restoreClips));
      expect(restoreEffects, greaterThan(restoreRowState));
      expect(restoreHostedInstruments, greaterThan(restoreEffects));
      expect(syncAutomation, greaterThan(restoreHostedInstruments));
      expect(detailedEnd, greaterThan(syncAutomation));
      expect(primeTransport, greaterThan(detailedEnd));
      expect(
        RegExp('beginProjectClipLoad\\(\\)').allMatches(load),
        hasLength(1),
      );
      expect(
        RegExp('endProjectClipLoadDetailed\\(\\)').allMatches(load),
        hasLength(1),
      );
      expect(load, isNot(contains('JuceAudioEngine.endProjectClipLoad();')));
      expect(load, contains('if (!nativeLoadFinalization.succeeded)'));
      expect(load, contains('_rollbackFailedProjectClipPublication('));
      expect(load, contains('Error.throwWithStackTrace('));
      expect(load, contains('[ProjectLoadSummary]'));
      expect(load, contains('rowRestoreMs='));
      expect(load, contains('clipAdmissionMs='));
      expect(load, contains('nativeFinalizeMs='));
      expect(load, contains('deferredSyncMs='));
      expect(load, contains('effectsRestoreMs='));
      expect(load, contains('nativeTransactions='));
      expect(load, contains('nativeDetailedFinalizations='));
    });

    test('publication failure restores the pre-load graph or closes it', () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();
      final rollbackStart = source.indexOf(
        'Future<void> _rollbackFailedProjectClipPublication(',
      );
      final rollbackEnd = source.indexOf(
        '\n  Future<Map<String, dynamic>> _buildProjectJsonSnapshot(',
        rollbackStart,
      );

      expect(rollbackStart, greaterThanOrEqualTo(0));
      expect(rollbackEnd, greaterThan(rollbackStart));
      final rollback = source.substring(rollbackStart, rollbackEnd);
      expect(rollback, contains('await _requireNativeClipRemoval('));
      expect(rollback, contains('snapshot.layout.trackGroups'));
      expect(rollback, contains('await _restoreRowsFromProjectJson('));
      expect(rollback, contains('_restoreProjectLoadRowUi('));
      expect(rollback, contains('await _restoreRowSnapshot('));
      expect(rollback, contains('await _restoreMasterSnapshot('));
      expect(rollback, contains('await _syncNativeAutomationForAllRows();'));
      expect(
        RegExp('beginProjectClipLoad\\(\\)').allMatches(rollback),
        hasLength(1),
      );
      expect(
        RegExp('endProjectClipLoadDetailed\\(\\)').allMatches(rollback),
        hasLength(1),
      );
      expect(rollback, contains('await _shutdownAudioEngineV2Aware();'));
      expect(source, contains('_projectLoadPublicationFailedClosed = true;'));
      expect(
        source,
        contains(
          'This project could not be opened safely. Reopen it to try again.',
        ),
      );
    });

    test('clip IDs are released only after confirmed native removal', () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();

      expect(source, contains('Future<void> _requireNativeClipRemoval('));
      expect(source, contains('unloadClipsDetailed(ids)'));
      expect(source, contains('_unrecyclableEngineClipIds'));
      expect(
        source,
        contains('_unrecyclableEngineClipIds.contains(_nextEngineClipId)'),
      );

      final deleteStart = source.indexOf('class DeleteClipAction');
      final deleteEnd = source.indexOf('class DeleteClipsAction', deleteStart);
      expect(deleteStart, greaterThanOrEqualTo(0));
      expect(deleteEnd, greaterThan(deleteStart));
      final deleteAction = source.substring(deleteStart, deleteEnd);
      expect(
        deleteAction.indexOf('await _requireNativeClipRemoval('),
        lessThan(deleteAction.indexOf('tracks.removeAt(idx);')),
      );
    });

    test(
      'entity load traces are debug-only and transport starts are guarded',
      () {
        final source = File('lib/screens/audio_editor.dart').readAsStringSync();

        expect(source, contains('void _projectLoadTrace(String message)'));
        expect(
          source,
          contains(
            'assert(() {\n'
            "      if (const bool.fromEnvironment('MIXROOM_PROJECT_LOAD_VERBOSE')) {\n"
            '        debugPrint(message);\n'
            '      }\n'
            '      return true;\n'
            '    }());',
          ),
        );
        expect(
          RegExp(r'debugPrint\([\s\S]{0,120}\[ProjectLoad\]').hasMatch(source),
          isFalse,
        );
        expect(
          source,
          contains('logger: _isProjectLoading ? _projectLoadTrace : null'),
        );
        expect(
          source,
          contains(
            '_restoreRowSnapshot(\n'
            '            resolvedSnapshot,\n'
            '            logger: _projectLoadTrace,',
          ),
        );
        expect(
          source,
          contains(
            '_restoreMasterSnapshot(\n'
            '              ms,\n'
            '              logger: _projectLoadTrace,',
          ),
        );
        expect(
          source,
          contains('bool _rejectTransportStartWhileProjectLoading()'),
        );
        expect(
          source,
          contains(
            'if (targetPlaying && _rejectTransportStartWhileProjectLoading())',
          ),
        );
        expect(
          source,
          contains(
            'if (_isPlaying == willPlay) {\n'
            '          _insertSystemChatText(',
          ),
        );
      },
    );
  });

  group('clip inspector target policy', () {
    test('an inactive inspector stays closed', () {
      expect(
        audioEditorClipInspectorTargetAfterSelection(
          currentTargetId: null,
          currentTargetExists: false,
          primarySelectedClipId: 'clip-b',
          origin: TimelineSelectionChangeOrigin.interaction,
        ),
        isNull,
      );
    });

    test('an open inspector follows the primary selection', () {
      expect(
        audioEditorClipInspectorTargetAfterSelection(
          currentTargetId: 'clip-a',
          currentTargetExists: true,
          primarySelectedClipId: 'clip-b',
          origin: TimelineSelectionChangeOrigin.interaction,
        ),
        'clip-b',
      );
    });

    test('empty selection retains the current target', () {
      expect(
        audioEditorClipInspectorTargetAfterSelection(
          currentTargetId: 'clip-a',
          currentTargetExists: true,
          primarySelectedClipId: null,
          origin: TimelineSelectionChangeOrigin.interaction,
        ),
        'clip-a',
      );
    });

    test('reconciliation preserves a surviving stable target', () {
      expect(
        audioEditorClipInspectorTargetAfterSelection(
          currentTargetId: 'clip-a',
          currentTargetExists: true,
          primarySelectedClipId: 'stale-index-clip',
          origin: TimelineSelectionChangeOrigin.reconciliation,
        ),
        'clip-a',
      );
    });

    test('reconciliation closes an inspector whose target disappeared', () {
      expect(
        audioEditorClipInspectorTargetAfterSelection(
          currentTargetId: 'clip-a',
          currentTargetExists: false,
          primarySelectedClipId: null,
          origin: TimelineSelectionChangeOrigin.reconciliation,
        ),
        isNull,
      );
    });

    test('a replacement primary wins when the old target disappeared', () {
      expect(
        audioEditorClipInspectorTargetAfterSelection(
          currentTargetId: 'clip-a',
          currentTargetExists: false,
          primarySelectedClipId: 'clip-b',
          origin: TimelineSelectionChangeOrigin.reconciliation,
        ),
        'clip-b',
      );
    });

    test('interaction follows selection regardless of prior topology', () {
      expect(
        audioEditorClipInspectorTargetAfterSelection(
          currentTargetId: 'clip-a',
          currentTargetExists: true,
          primarySelectedClipId: 'clip-b',
          origin: TimelineSelectionChangeOrigin.interaction,
        ),
        'clip-b',
      );
    });

    test('stale missing-target cleanup cannot close a new target', () {
      expect(
        audioEditorShouldApplyScheduledMissingClipResolution(
          expectedMissingClipId: 'clip-a',
          currentTargetId: 'clip-b',
          expectedTargetExists: false,
        ),
        isFalse,
      );
      expect(
        audioEditorShouldApplyScheduledMissingClipResolution(
          expectedMissingClipId: 'clip-a',
          currentTargetId: 'clip-a',
          expectedTargetExists: false,
        ),
        isTrue,
      );
      expect(
        audioEditorShouldApplyScheduledMissingClipResolution(
          expectedMissingClipId: 'clip-a',
          currentTargetId: 'clip-a',
          expectedTargetExists: true,
        ),
        isFalse,
      );
    });

    test('rename drafts commit only meaningful normalized changes', () {
      expect(
        audioEditorNormalizedClipInspectorRename(
          currentLabel: 'Verse',
          draft: '  Chorus  ',
        ),
        'Chorus',
      );
      expect(
        audioEditorNormalizedClipInspectorRename(
          currentLabel: 'Verse',
          draft: '   ',
        ),
        isNull,
      );
      expect(
        audioEditorNormalizedClipInspectorRename(
          currentLabel: 'Verse',
          draft: 'Verse',
        ),
        isNull,
      );
    });
  });

  group('Project Settings audio-routing visibility', () {
    test('phone and narrow tablet layouts keep the routing launcher', () {
      expect(
        showProjectSettingsAudioRoutingLauncher(
          showInlineAudioRouting: false,
          isMobilePlatform: true,
        ),
        isTrue,
      );
    });

    test('desktop and landscape tablet layouts keep existing routing UI', () {
      expect(
        showProjectSettingsAudioRoutingLauncher(
          showInlineAudioRouting: true,
          isMobilePlatform: false,
        ),
        isTrue,
      );
      expect(
        showProjectSettingsAudioRoutingLauncher(
          showInlineAudioRouting: true,
          isMobilePlatform: true,
        ),
        isTrue,
      );
    });

    test('non-mobile narrow layouts remain unchanged', () {
      expect(
        showProjectSettingsAudioRoutingLauncher(
          showInlineAudioRouting: false,
          isMobilePlatform: false,
        ),
        isFalse,
      );
    });
  });

  group('transport endpoint', () {
    test('short projects use the 128-bar boundary', () {
      final endPoint = audioEditorTransportEndPoint(
        contentEnd: const Duration(seconds: 10),
        bpm: 120,
      );

      expect(endPoint, const Duration(seconds: 256));
    });

    test('projects longer than 128 bars use their content boundary', () {
      const contentEnd = Duration(seconds: 300);

      expect(
        audioEditorTransportEndPoint(contentEnd: contentEnd, bpm: 120),
        contentEnd,
      );
    });

    test(
      'playhead after short content but before bar 128 keeps its position',
      () {
        final endPoint = audioEditorTransportEndPoint(
          contentEnd: const Duration(seconds: 10),
          bpm: 120,
        );

        expect(
          audioEditorPlayheadAtOrPastTransportEnd(
            hasTimelineClips: true,
            playhead: const Duration(seconds: 30),
            transportEnd: endPoint,
          ),
          isFalse,
        );
        expect(
          audioEditorPlayheadAtOrPastTransportEnd(
            hasTimelineClips: true,
            playhead: endPoint,
            transportEnd: endPoint,
          ),
          isTrue,
        );
      },
    );

    test('tempo changes recalculate the 128-bar boundary', () {
      final at120 = audioEditorTransportEndPoint(
        contentEnd: const Duration(seconds: 10),
        bpm: 120,
      );
      final at60 = audioEditorTransportEndPoint(
        contentEnd: const Duration(seconds: 10),
        bpm: 60,
      );

      expect(at120, const Duration(seconds: 256));
      expect(at60, const Duration(seconds: 512));
    });

    test('empty projects do not trigger transport-end restart behavior', () {
      expect(
        audioEditorPlayheadAtOrPastTransportEnd(
          hasTimelineClips: false,
          playhead: const Duration(seconds: 512),
          transportEnd: const Duration(seconds: 256),
        ),
        isFalse,
      );
    });
  });

  group('row grouping safety', () {
    test('system Back dismisses top popups before editor exit', () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();
      final start = source.indexOf('return WillPopScope(');
      final end = source.indexOf('child: RepaintBoundary(', start);
      expect(start, greaterThanOrEqualTo(0));
      expect(end, greaterThan(start));
      final handler = source.substring(start, end);
      expect(handler, contains('_activeTopPopup != _TopPopupType.none'));
      expect(
        handler,
        contains('_closeTopPopup();\n              return false;'),
      );
      expect(
        handler.indexOf('_closeTopPopup();'),
        lessThan(handler.indexOf('await _handleBackPressed();')),
      );
    });

    test('mobile back cancels grouping before editor exit work begins', () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();
      final backStart = source.indexOf('Future<void> _handleBackPressed()');
      final backEnd = source.indexOf(
        '\n  void _handleBackButtonTap()',
        backStart,
      );

      expect(backStart, greaterThanOrEqualTo(0));
      expect(backEnd, greaterThan(backStart));
      final backHandler = source.substring(backStart, backEnd);
      expect(backHandler, contains('_rowGroupingSelectionMode'));
      expect(backHandler, contains('_cancelRowGroupingSelection();'));
      expect(
        backHandler.indexOf('_cancelRowGroupingSelection();'),
        lessThan(backHandler.indexOf('_isDialogOpen = true;')),
      );
    });

    test('bulk row deletion is captured and committed as one undo action', () {
      final source = File('lib/screens/audio_editor.dart').readAsStringSync();
      final deleteStart = source.indexOf(
        'Future<void> _deleteRows(List<int> rows)',
      );
      final deleteEnd = source.indexOf(
        '\n  Future<bool> _renameRowImpl(',
        deleteStart,
      );

      expect(deleteStart, greaterThanOrEqualTo(0));
      expect(deleteEnd, greaterThan(deleteStart));
      final deletion = source.substring(deleteStart, deleteEnd);
      expect(deletion, contains('_undoManager.captureActions'));
      expect(
        deletion,
        contains("CompoundUndoAction('Delete \${actions.length} rows'"),
      );
      expect(source, contains('onDeleteRows: _deleteRows'));
    });
  });
}
