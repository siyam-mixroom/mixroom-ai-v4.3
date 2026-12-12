part of 'audio_editor.dart';

// Meter the complete native export for editable projects on the local Mac gateway.
extension on _AudioEditorScreenState2 {
  bool get _wholeSongPeakTrialEnabled {
    final uri = Uri.tryParse(LlmConfig.aiAgentBaseUrl.trim());
    return kDebugMode && Platform.isMacOS && uri?.scheme == 'ws' &&
        (uri?.host == '127.0.0.1' || uri?.host == '::1') &&
        const bool.fromEnvironment('AI_AGENT_WHOLE_SONG_PEAK', defaultValue: true);
  }

  Future<Object> _measureAiAgentWholeSongPeak(Map<String, dynamic> args) async {
    final milliseconds = args['budget_ms'];
    final gain = args['gain_db'];
    if (!_wholeSongPeakTrialEnabled ||
        !_canMutateProject ||
        _wholeSongPeakMetering ||
        _isPlaying ||
        _isRecording ||
        _isMidiClipRecording ||
        _v3ExecutionInProgress ||
        _midiImportApplying ||
        !_editorSessionReady ||
        _isProjectLoading ||
        _audioTracks.isEmpty ||
        _audioTracks.length > 64 ||
        _rowSoloed.contains(true) ||
        _trackGroups.any((group) => group.soloed) ||
        milliseconds is! int ||
        milliseconds < 100 ||
        milliseconds > 90000 ||
        (gain != null && (gain is! num || !gain.isFinite))) {
      throw const AiAgentQueryException(
        'The full-song master render is unavailable.',
        code: 'unsupported_whole_song_profile',
      );
    }
    final revision = _freshAiV3StateFingerprint();
    if (args['expected_state_digest'] != revision) {
      throw const AiAgentQueryException(
        'The project changed before rendering.',
        code: 'stale_state',
      );
    }
    final currentGain = rowGainUiToDb(_masterGain);
    final production = args['purpose'] == 'production_loudness';
    if (gain is num &&
        (gain < -60 || gain > 6 || (production
            ? (gain - currentGain).abs() > 6.001
            : gain > currentGain || currentGain - gain > .901))) {
      throw const AiAgentQueryException(
        'The candidate exceeds the permitted master gain range.',
        code: 'unsupported_whole_song_profile',
      );
    }
    final flow = _activeChatFlowId;
    final session = _aiAgentSession;
    final budget = AiAgentRenderBudget(
      Duration(milliseconds: milliseconds),
      () =>
          !mounted ||
          flow == null ||
          flow != _activeChatFlowId ||
          session?.queryActive != true ||
          !_canMutateProject ||
          _isPlaying ||
          _isRecording ||
          _isMidiClipRecording,
    );
    void check() {
      if (budget.stopped) {
        throw const AiAgentQueryException(
          'The render stopped.',
          code: 'render_stopped',
        );
      }
      if (revision != _freshAiV3StateFingerprint()) {
        throw const AiAgentQueryException(
          'The project changed while rendering.',
          code: 'stale_state',
        );
      }
    }

    final clock = Stopwatch()..start();
    _wholeSongPeakMetering = true;
    Directory? directory;
    Timer? watcher;
    try {
      check();
      final seconds = _audioTracks
          .map((clip) => clip.offset + _clipTimelineDurationSec(clip))
          .reduce(math.max);
      if (!seconds.isFinite || seconds <= 0 || seconds > 120.001) {
        throw const AiAgentQueryException(
          'The project exceeds the full-song render limit.',
          code: 'unsupported_whole_song_profile',
        );
      }
      final endBeat = seconds * _tempo / 60;
      final clipId = _audioTracks.first.clipId;
      final override = gain is num ? rowGainDbToUi(gain.toDouble()) : null;
      final captureStarted = clock.elapsedMilliseconds;
      final original = await _captureAiMidiRenderState(
        clipId,
        0.0,
        endBeat,
        masterGainOverride: override,
        bindProtectedContent: true,
        allowProductionLimiter: true,
      );
      final initialCaptureMs = clock.elapsedMilliseconds - captureStarted;
      check();
      directory = await AiAgentWaveformEvaluator.createRenderDirectory(
        widget.evaluationController?.waveformTemporaryDirectory ??
            await getTemporaryDirectory(),
      );
      check();
      final output = File(p.join(directory.path, 'whole-song.wav'));
      watcher = budget.watchNative(output);
      final nativeStarted = clock.elapsedMilliseconds;
      final rendered = await JuceAudioEngine.exportMix(
        output.path,
        sampleRate: 48000,
        wavBitDepth: 16,
        wavDithering: false,
        clipSnapshotJson: original.snapshot,
        preserveRealtimePlayback: true,
        wholeSongMasterAnalysis: true,
        isolatedMasterGainUi: override,
        renderBudgetMs: budget.remaining.inMilliseconds,
      );
      final nativeMs = clock.elapsedMilliseconds - nativeStarted;
      watcher.cancel();
      check();
      if (rendered != output.path) {
        throw const AiAgentQueryException(
          'JUCE did not complete the full-song render.',
          code: 'render_unavailable',
        );
      }
      final meterStarted = clock.elapsedMilliseconds;
      final waveform = await AiAgentWaveformEvaluator.measure(
        output,
        gateway: LlmConfig.aiAgentBaseUrl.trim(),
        revision: revision,
        startBeat: 0.0,
        endBeat: endBeat,
        durationSeconds: seconds,
        sampleRate: 48000,
        configuration: 'juce_whole_song_master_pcm16_v1',
        wholeSong: true,
        budget: budget,
      );
      check();
      if (waveform == null) {
        throw const AiAgentQueryException(
          'Whole-song loudness could not be verified.',
          code: 'render_unavailable',
        );
      }
      final finalCaptureStarted = clock.elapsedMilliseconds;
      final after = await _captureAiMidiRenderState(
        clipId,
        0.0,
        endBeat,
        masterGainOverride: override,
        bindProtectedContent: true,
        allowProductionLimiter: true,
      );
      check();
      if (after.source != original.source ||
          after.candidate != original.candidate) {
        throw const AiAgentQueryException(
          'The render inputs changed.',
          code: 'stale_state',
        );
      }
      if (gain is num) {
        _verifiedMasterGainCandidate = (
          flow: flow,
          revision: revision,
          gain: gain.toDouble(),
          fingerprint: original.candidate,
          endBeat: endBeat,
          expires: DateTime.now().add(const Duration(minutes: 2)),
        );
      }
      return {
        'analysis': {
          'source': 'export',
          'window_beats': [0.0, endBeat],
          'pcm_duration_seconds': (waveform['frames'] as int) / 48000,
          'pcm_sample_rate': 48000,
          'pcm_channels': 2,
          'timings_ms': {
            'native_export': nativeMs,
            'meter': finalCaptureStarted - meterStarted,
            'input_capture':
                initialCaptureMs +
                clock.elapsedMilliseconds -
                finalCaptureStarted,
          },
          'waveform': {
            ...waveform,
            'trial_gain_db': gain,
            'observed_gain_db': currentGain,
            'protected_fingerprint': original.protected,
            'render_fingerprint': original.candidate,
          },
        },
      };
    } finally {
      watcher?.cancel();
      try {
        await directory?.delete(recursive: true);
      } finally {
        _wholeSongPeakMetering = false;
      }
    }
  }

  Future<bool> _checkVerifiedMasterGainCandidate(
    List<Map<String, dynamic>> commands,
    String digest,
    String? expected,
  ) async {
    final candidate = _verifiedMasterGainCandidate;
    if (!_wholeSongPeakTrialEnabled ||
        candidate == null ||
        commands.length != 1 ||
        candidate.flow == null ||
        candidate.flow != _activeChatFlowId ||
        candidate.revision != digest ||
        expected != digest ||
        DateTime.now().isAfter(candidate.expires) ||
        _isPlaying ||
        _isRecording ||
        _isMidiClipRecording ||
        _audioTracks.isEmpty) {
      return false;
    }
    final args = commands.single['args'];
    if (args is! Map ||
        args['gain_db'] != candidate.gain ||
        args['candidate_fingerprint'] != candidate.fingerprint) {
      return false;
    }
    try {
      final captured = await _captureAiMidiRenderState(
        _audioTracks.first.clipId,
        0.0,
        candidate.endBeat,
        masterGainOverride: rowGainDbToUi(candidate.gain),
        allowProductionLimiter: true,
      );
      return mounted &&
          _canMutateProject &&
          _aiAgentSession?.queryActive == true &&
          _activeChatFlowId == candidate.flow &&
          !_isPlaying &&
          !_isRecording &&
          !_isMidiClipRecording &&
          digest == _freshAiV3StateFingerprint() &&
          captured.candidate == candidate.fingerprint &&
          DateTime.now().isBefore(candidate.expires);
    } on AiAgentQueryException {
      return false;
    } on FileSystemException {
      return false;
    }
  }

  Future<void> _captureComposerSongEvidence(
    Directory output,
    bool Function() cancelled,
  ) async {
    const sampleRate = 48000;
    const bitDepth = 16;
    final budget = AiAgentRenderBudget(const Duration(minutes: 3), cancelled);
    void checkAvailable() {
      if (cancelled()) throw StateError('composer_render_cancelled');
      if (budget.stopped) {
        throw StateError('composer_render_deadline');
      }
      if (!mounted ||
          !_editorSessionReady ||
          _isProjectLoading ||
          _isPlaying ||
          _isRecording ||
          _isMidiClipRecording ||
          _v3ExecutionInProgress ||
          _midiImportApplying ||
          _aiAgentSession?.hasActiveTurn == true) {
        throw StateError('composer_render_requires_idle_editor');
      }
    }

    checkAvailable();
    if (await FileSystemEntity.type(output.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('composer_render_output_already_exists');
    }
    final snapshot = _buildNativeExportClipSnapshotJson();
    final clips = (jsonDecode(snapshot) as List).cast<Map<String, dynamic>>();
    if (clips.isEmpty ||
        clips.length != _audioTracks.length ||
        _audioTracks.any((clip) => _clipUsesExternalPluginInstrument(clip))) {
      throw StateError('composer_render_clip_roster_unavailable');
    }
    final timelineSeconds = clips
        .map(
          (clip) =>
              (clip['startSec'] as double) + (clip['lengthSec'] as double),
        )
        .reduce(math.max);
    if (!timelineSeconds.isFinite ||
        timelineSeconds <= 0 ||
        timelineSeconds > 120.001) {
      throw StateError('composer_render_duration_out_of_bounds');
    }
    final rows = <int, List<Map<String, dynamic>>>{};
    for (final clip in clips) {
      rows.putIfAbsent(clip['rowId'] as int, () => []).add(clip);
    }
    final groups = _trackGroups
        .where((group) => group.rowIds.any(rows.containsKey))
        .toList();
    if (rows.length > 8 || groups.length > 4) {
      throw StateError('composer_render_stem_limit');
    }

    final revision = _freshAiV3StateFingerprint();
    final routing = aiRenderFingerprint(_aiRenderRoutingState());
    String captureIdentity() {
      if (!mounted) throw StateError('composer_render_detached');
      return aiRenderFingerprint([
        _freshAiV3StateFingerprint(),
        _aiRenderRoutingState(),
        _buildNativeExportClipSnapshotJson(),
      ]);
    }

    final identity = captureIdentity();
    // Reuse the existing capture's resolved assets and supported effect check.
    final source = await _captureAiMidiRenderState(
      _audioTracks.first.clipId,
      0,
      1,
    );
    void checkRevision() {
      checkAvailable();
      if (identity != captureIdentity()) {
        throw StateError('composer_render_revision_conflict');
      }
    }

    checkRevision();
    await output.parent.create(recursive: true);
    final staging = await output.parent.createTemp('.composer-pending-');
    var published = false;
    try {
      final takes = <Map<String, Object?>>[];
      Future<void> render(
        String id,
        String kind,
        List<int> trackIds, {
        String? groupId,
      }) async {
        checkRevision();
        final isMaster = kind == 'master';
        final file = File('${staging.path}/$id.wav');
        final audible = isMaster
            ? null
            : [
                for (final row in trackIds)
                  for (final clip in rows[row]!) clip['clipId'] as int,
              ];
        final watcher = budget.watchNative(file);
        final String result;
        try {
          result = await JuceAudioEngine.exportMix(
            file.path,
            sampleRate: sampleRate,
            wavBitDepth: bitDepth,
            wavDithering: false,
            clipSnapshotJson: snapshot,
            audibleClipIds: audible,
            bypassMasterProcessing: !isMaster,
            bypassGroupProcessing: kind == 'track',
            renderBudgetMs: budget.remaining.inMilliseconds,
          );
        } finally {
          watcher.cancel();
        }
        checkRevision();
        if (result != file.path || !await file.exists()) {
          throw StateError('composer_render_failed:$id');
        }
        final digest = (await aiRenderAssetVersions([file.path]))[file.path]!;
        takes.add({
          'artifact': '$id.wav',
          'kind': kind,
          'track_ids': trackIds,
          'group_id': groupId,
          'start_seconds': 0,
          'sha256': digest,
        });
      }

      await render('master', 'master', rows.keys.toList());
      for (final row in rows.keys) {
        await render('track-$row', 'track', [row]);
      }
      for (final (index, group) in groups.indexed) {
        await render(
          'group-$index',
          'group',
          group.rowIds.where(rows.containsKey).toList(),
          groupId: group.id,
        );
      }
      final after = await _captureAiMidiRenderState(
        _audioTracks.first.clipId,
        0,
        1,
      );
      checkRevision();
      if (after.source != source.source) {
        throw StateError('composer_render_assets_changed');
      }
      await File('${staging.path}/manifest.json').writeAsString(
        jsonEncode({
          'version': 'juce-full-song-v1',
          'project_revision': revision,
          'render_source_sha256': source.source,
          'routing_sha256': routing,
          'soloed_track_ids': [
            for (var i = 0; i < _rowCount; i++)
              if (i < _rowSoloed.length && _rowSoloed[i]) _rowIdAt(i),
          ],
          'soloed_group_ids': [
            for (final group in _trackGroups)
              if (group.soloed) group.id,
          ],
          'sample_rate': sampleRate,
          'channels': 2,
          'bit_depth': bitDepth,
          'timeline_seconds': timelineSeconds,
          'takes': takes,
        }),
      );
      checkRevision();
      await staging.rename(output.path);
      published = true;
    } finally {
      if (!published) await staging.delete(recursive: true);
    }
  }
}
