part of 'audio_editor.dart';

extension _EditorDictation on _AudioEditorScreenState2 {
  bool get _dictationAvailable =>
      mounted &&
      chatDictationEnabled &&
      _editorSessionReady &&
      _canMutateProject &&
      !_commentToolActive &&
      !_dawTutorialChatPromptLocked &&
      !_showDawOnboarding &&
      !_isRecording &&
      !_isMidiClipRecording &&
      !_recordTransitionInFlight &&
      !_recordStartVisualPending &&
      _activePreparedRecordingSession == null &&
      !_audioHoldActive &&
      !_playbackDeferredForCall &&
      (_aiAgentChoice == null || _aiAgentChoice!.isCompleted) &&
      _aiV3ClarificationSession.activeId == null &&
      (!_isThinking || (LlmConfig.aiAgentEnabled && _aiAgentTurnRunning));

  bool _dictationInScope() =>
      _dictationAvailable &&
      (_dictation?.phase != DictationPhase.recording ||
          !_isPlaying ||
          _dictationPlayThrough) &&
      _dictationProject == _projectId &&
      _dictationConversation == _assistantConversationSessionId &&
      identical(_dictationOwner, context.read<AuthService>()) &&
      _dictationAccount == _dictationOwner?.sessionGeneration &&
      ModalRoute.of(context)?.isCurrent == true;

  void _dictationNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      buildAppSnackBar(content: Text(L10n.translate(context, message))),
    );
  }

  void _dictationChanged() {
    if (mounted) _safeAudioEditorStateSetter(() {});
  }

  Future<void> _beginDictation({bool held = false}) async {
    if (!_dictationAvailable || _dictation?.busy == true) return;
    final auth = context.read<AuthService>();
    final controller = _dictation ??= (ChatDictation(
      draft: _chatTextController,
      apiFactory: () => ChatDictationApi(
        origin: chatDictationOrigin!,
        token: _dictationOwner!.getIdTokenOrNull,
        refresh: _dictationOwner!.refreshIdTokenOrNull,
        inScope: _dictationInScope,
      ),
      report: _dictationNotice,
    )..addListener(_dictationChanged));
    _dictationPlayThrough = false;
    _dictationProject = _projectId;
    _dictationConversation = LlmConfig.aiAgentEnabled
        ? _ensureAiAgentConversationSessionId()
        : _ensureAssistantConversationSessionId();
    _dictationOwner = auth;
    _dictationAccount = auth.sessionGeneration;
    _handleBottomChatBarTap(trackUiClick: false);
    await controller.start(
      inScope: _dictationInScope,
      prepare: (current) async {
        final prefs = await SharedPreferences.getInstance();
        if (!mounted || !current()) return false;
        if (prefs.getBool('chat_dictation_openai_consent_v1') != true) {
          final accepted = await showAppConfirmDialog(
            context: context,
            title: 'Use chat dictation?',
            message: 'Mixroom sends your microphone recording to OpenAI for transcription when you finish. The words appear in your draft for you to review and send.',
            confirmLabel: 'Allow dictation',
            cancelLabel: 'Cancel',
          );
          if (!mounted || !accepted) return false;
          await prefs.setBool('chat_dictation_openai_consent_v1', true);
          if (held) {
            _dictationNotice('Hold the dictation shortcut again to record.');
            return false;
          }
        }
        if (!mounted || !current()) return false;
        if (_isPlaying) {
          // Use simultaneous capture only on device/route combinations accepted in listening tests.
          AudioRouteInfo route;
          try {
            route = await JuceAudioEngine.getAudioRouteInfo().timeout(
              const Duration(seconds: 2),
            );
          } catch (_) {
            route = AudioRouteInfo.unknown;
          }
          if (!mounted || !current()) return false;
          _dictationPlayThrough = _dictationCanPlayThrough(route);
          if (!_dictationPlayThrough) {
            final pause = await showAppConfirmDialog(
              context: context,
              title: 'Pause playback for dictation?',
              message: 'Recording on this audio route may interrupt playback. You can restart playback from the transport when you finish.',
              confirmLabel: 'Pause playback',
              cancelLabel: 'Cancel',
            );
            if (!pause || !mounted || !current()) return false;
            if (_isPlaying) {
              _transportDesiredPlaying = false;
              ++_transportCommandSerial;
              await _pausePlayback();
              if (mounted) {
                _safeAudioEditorStateSetter(() => _isPlaying = false);
              }
            }
            if (held) return false;
          }
        }
        return !held || _dictationHeldKey != null;
      },
    );
  }

  bool _dictationCanPlayThrough(AudioRouteInfo route) =>
      const bool.fromEnvironment('AI_DICTATION_VERIFIED_WIRED_PLAYBACK') &&
      PlatformCapabilities.current.isDesktop &&
      !route.inputIsBluetoothHeadset &&
      route.inputDeviceName.isNotEmpty &&
      route.outputRouteKind == AudioRouteKind.wired;

  Future<void> _cancelDictation() {
    _dictationHeldKey = null;
    return _dictation?.cancel() ?? Future.value();
  }

  bool _dictationKey(KeyEvent event) {
    if (!chatDictationEnabled) return false;
    if (_dictationHeldKey == event.logicalKey) {
      if (event is KeyUpEvent) {
        _dictationHeldKey = null;
        unawaited(_dictation?.finish(_dictationInScope));
      }
      return true;
    }
    if (_dictation?.busy == true &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      unawaited(_cancelDictation());
      return true;
    }
    if (!_dictationAvailable ||
        !_chatFocusNode.hasFocus ||
        event is! KeyDownEvent ||
        !_matchesDesktopShortcut(_kDesktopShortcutDictate, event)) {
      return false;
    }
    if (_dictation?.busy != true) {
      _dictationHeldKey = event.logicalKey;
      unawaited(_beginDictation(held: true));
    }
    return true;
  }

  Widget? _buildDictationControl() {
    if (!chatDictationEnabled) return null;
    final current = _dictation;
    if (!_dictationAvailable) {
      if (current?.busy == true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_dictationAvailable) unawaited(_cancelDictation());
        });
      }
      return null;
    }
    final phase = current?.phase ?? DictationPhase.idle;
    Widget button(String label, IconData icon, VoidCallback tap) => IconButton(
      tooltip: L10n.translate(context, label),
      onPressed: tap,
      constraints: const BoxConstraints(minWidth: 40, minHeight: 44),
      padding: const EdgeInsets.all(6),
      iconSize: 19,
      color: Colors.white,
      icon: Icon(icon),
    );
    return TextFieldTapRegion(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          switch (phase) {
            DictationPhase.idle => button(
              'Dictate message',
              Icons.mic_none_rounded,
              () => unawaited(_beginDictation()),
            ),
            DictationPhase.recording => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${current!.seconds}s',
                  style: const TextStyle(color: Colors.white),
                ),
                button(
                  'Finish dictation',
                  Icons.check,
                  () => unawaited(current.finish(_dictationInScope)),
                ),
              ],
            ),
            DictationPhase.awaitingInsert => TextButton(
              onPressed: () => current!.insert(_dictationInScope),
              child: Text(L10n.translate(context, 'Insert at cursor')),
            ),
            _ => Semantics(
              label: L10n.translate(
                context,
                phase == DictationPhase.preparing
                    ? 'Preparing microphone'
                    : 'Transcribing',
              ),
              liveRegion: true,
              child: const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          },
          if (phase != DictationPhase.idle)
            button(
              'Cancel dictation',
              Icons.close,
              () => unawaited(_cancelDictation()),
            ),
        ],
      ),
    );
  }
}
