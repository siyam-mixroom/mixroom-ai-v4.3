part of 'audio_editor.dart';

enum _MidiExportScope {
  clip,
  clipPerformance,
  original,
  track,
  trackPerformance,
  project,
  projectPerformance,
}

class _GeneralMidiAudition {
  _GeneralMidiAudition(this.inputPath, this.projectBpm, this.bank);

  static const _bankPath = String.fromEnvironment('MIXROOM_DEV_GM_BANK');
  static const _bundledReference = bool.fromEnvironment(
    'MIXROOM_DEV_GM_BUNDLE',
  );
  static const _bankDigest = GeneralMidiBankDescriptor.referenceDigest;
  static Future<GeneralMidiBankStore>? _referenceStore;
  static Future<GeneralMidiBankStore>? _releaseStore;
  static bool _reportedReferencePreparation = false;

  static GeneralMidiBankDescriptor? approvedBank(String digest) =>
      GeneralMidiBankDescriptor.approvedForRelease
          .where(
            (bank) => bank.sha256Digest == digest && bank.releaseAsset != null,
          )
          .firstOrNull;

  static Future<File> acquireApprovedBank(
    GeneralMidiBankDescriptor bank,
  ) async {
    final asset = bank.releaseAsset;
    final notice = bank.releaseNoticeAsset;
    if (asset == null ||
        notice == null ||
        approvedBank(bank.sha256Digest) != bank) {
      throw const MidiFileException(
        'The saved General MIDI bank is unavailable.',
      );
    }
    final noticeBytes = await rootBundle.load(notice);
    bank.verifyReleaseNotice(
      noticeBytes.buffer.asUint8List(
        noticeBytes.offsetInBytes,
        noticeBytes.lengthInBytes,
      ),
    );
    final store = await (_releaseStore ??= getApplicationSupportDirectory()
        .then(
          (root) => GeneralMidiBankStore(
            Directory(p.join(root.path, 'verified-gm-banks')),
          ),
        ));
    return store.obtain(
      bank,
      openSource: () async* {
        final bytes = await rootBundle.load(asset);
        yield bytes.buffer.asUint8List(
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        );
      },
    );
  }

  static bool get enabled =>
      kDebugMode &&
      (_bankPath.isNotEmpty || (Platform.isMacOS && _bundledReference));

  final String inputPath;
  final double projectBpm;
  final GeneralMidiBankDescriptor bank;
  Directory? _scratch;
  ja.AudioPlayer? _player;
  Future<String>? _inFlight;
  var _closed = false;

  Future<String> play(bool fileTiming) async {
    if (_closed || _inFlight != null) return 'MIDI preview is busy.';
    final work = _play(fileTiming);
    _inFlight = work;
    try {
      return await work;
    } on MidiFileException catch (error) {
      return error.message;
    } catch (_) {
      return 'Could not play the General MIDI audition.';
    } finally {
      _inFlight = null;
    }
  }

  Future<String> _play(bool fileTiming) async {
    final scratch = _scratch ??= await (await getTemporaryDirectory())
        .createTemp('mixroom-gm-audition-');
    final localBank = bank.releaseAsset == null
        ? await prepareBank()
        : await acquireApprovedBank(bank);
    if (_closed) return '';
    final output = File(
      p.join(scratch.path, fileTiming ? 'source.wav' : 'fit.wav'),
    );
    final player = _player ??= ja.AudioPlayer(
      handleAudioSessionActivation: false,
    );
    await player.stop();
    if (await output.exists()) await output.delete();
    if (_closed) return '';
    final bytes = await JuceAudioEngine.renderGeneralMidiPreview(
      input: inputPath,
      bank: localBank.path,
      output: output.path,
      projectBpm: fileTiming ? 0 : projectBpm,
    );
    if (_closed) return '';
    if (bytes == null) {
      throw const MidiFileException('MIDI audition is unavailable.');
    }
    final info = jsonDecode(utf8.decode(bytes)) as Map;
    if (info['error'] case final String error) throw MidiFileException(error);
    await player.setFilePath(output.path);
    if (!_closed) unawaited(player.play().catchError((Object _) {}));
    final skipped = info['skipped'] as int;
    final unmatched = info['unmatchedNotes'] as int;
    return skipped == 0 && unmatched == 0
        ? 'Playing the source file with General MIDI instruments.'
        : 'Playing with ${skipped + unmatched} unsupported or unmatched events.';
  }

  static Future<File> prepareBank() async {
    final elapsed = Stopwatch()..start();
    if (!enabled) {
      throw const MidiFileException('The reference SoundFont is unavailable.');
    }
    final descriptor = _bankPath.isEmpty
        ? GeneralMidiBankDescriptor.localMacReference
        : GeneralMidiBankDescriptor.reference;
    final root = p.join(
      p.dirname(p.dirname(Platform.resolvedExecutable)),
      'Resources',
      localMacMidiResourceDirectory,
    );
    final bundledAsset = descriptor.releaseAsset;
    final source = bundledAsset == null
        ? File(_bankPath)
        : File(p.join(root, bundledAsset));
    // A missing explicit debug path is also the native fallback test control.
    if (!await source.exists()) {
      throw const MidiFileException('The reference SoundFont is unavailable.');
    }
    if (descriptor.releaseNoticeAsset case final String relativeNotice) {
      final notice = File(p.join(root, relativeNotice));
      if (await notice.length() > 256 * 1024) {
        throw const FormatException('The General MIDI notice is too large.');
      }
      descriptor.verifyReleaseNotice(await notice.readAsBytes());
    }
    final cacheRoot = bundledAsset == null
        ? getTemporaryDirectory
        : getApplicationSupportDirectory;
    final store = await (_referenceStore ??= cacheRoot().then(
      (root) => GeneralMidiBankStore(
        Directory(p.join(root.path, 'verified-gm-banks')),
      ),
    ));
    final file = await store.obtain(descriptor, openSource: source.openRead);
    if (_bundledReference && !_reportedReferencePreparation) {
      _reportedReferencePreparation = true;
      debugPrint(
        'Local General MIDI bank verified in ${elapsed.elapsedMilliseconds} ms.',
      );
    }
    return file;
  }

  Future<void> close() async {
    _closed = true;
    try {
      await _inFlight;
    } catch (_) {
      // Play handles errors in its own dialog.
    }
    try {
      await _player?.dispose();
    } catch (_) {
      // Playback cleanup must not change the outcome of the import.
    } finally {
      final scratch = _scratch;
      try {
        if (scratch != null && await scratch.exists()) {
          await scratch.delete(recursive: true);
        }
      } on FileSystemException {
        // The temporary directory can be collected by the OS.
      }
    }
  }
}

/// One verified SoundFont for the clips prepared by an import or project open.
/// The native worker owns decoded samples and gives each render fresh voices.
class _MidiTimelineBankBatch {
  static final _zoneKey = Object();

  static _MidiTimelineBankBatch? get current =>
      Zone.current[_zoneKey] as _MidiTimelineBankBatch?;

  static Future<T> run<T>(Future<T> Function() action) async {
    if (current != null) return action();
    final batch = _MidiTimelineBankBatch();
    try {
      return await runZoned(action, zoneValues: {_zoneKey: batch});
    } finally {
      await batch._close();
    }
  }

  Future<File>? _stagedBank;
  bool _closed = false;

  Future<File> get bank {
    if (_closed) throw StateError('The MIDI preparation batch is closed.');
    return _stagedBank ??= _GeneralMidiAudition.prepareBank();
  }

  Future<void> _close() async {
    _closed = true;
    final pending = _stagedBank;
    try {
      if (pending != null) {
        final staged = await pending;
        await JuceAudioEngine.releaseGeneralMidiPreviewBank(staged.path)
            .timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      // The worker also expires its bank after idle time.
    }
  }
}

Future<void> _discardMidiPerformanceAudio(Directory scratch) async {
  try {
    await scratch.delete(recursive: true);
  } on FileSystemException {
    // The temporary directory can be collected by the OS.
  }
}

class _MidiPerformanceImportAction extends EditorUndoAction {
  _MidiPerformanceImportAction(this.entry, this.add, this.remove);

  final MidiPerformanceImport entry;
  final Future<void> Function(MidiPerformanceImport) add;
  final void Function(String) remove;

  @override
  String get description => 'Store MIDI performance source';

  @override
  Future<void> redo() => add(entry);

  @override
  Future<void> undo() async => remove(entry.id);

  @override
  Map<String, dynamic> toPersistedUndoCommand() => {
    'type': 'testMidiPerformanceImport',
    'entry': entry.toJson(),
  };
}

extension _AudioEditorMidiFiles on _AudioEditorScreenState2 {
  void _restoreMidiPerformanceImports(Map<String, dynamic> project) {
    _midiPerformanceImports.clear();
    _unrecognizedMidiPerformanceImports = null;
    _localMidiPerformanceProject =
        !_usingCompatibilityAudio &&
        !SharedCloudCachePaths.isManaged(_projectDir) &&
        [
          'cloudProjectId',
          'cloud_project_id',
          'cloudGroupId',
          'cloudPublicationId',
          'cloudWorkspaceId',
          'cloudOrganizationId',
          'cloud_group_id',
          'cloud_publication_id',
          'cloud_workspace_id',
          'cloud_organization_id',
        ].every((field) => (project[field]?.toString().trim() ?? '').isEmpty);
    _inMidiPerformanceTestLibrary =
        kDebugMode &&
        _localMidiPerformanceProject &&
        ProjectManager.isInTestLibrary(_projectDir);
    final revision = project[MidiProjectSafety.revisionKey];
    _midiPerformanceRevision = revision is int && revision > 0
        ? revision
        : null;
    _midiPerformanceWriteBlocked =
        (revision != null && _midiPerformanceRevision == null) ||
        (!_localMidiPerformanceProject && MidiProjectSafety.protects(project));
    final stored = project[MidiPerformanceImport.projectKey];
    if (stored == null) return;
    if (stored is List && stored.length <= MidiPerformanceImport.maxImports) {
      var totalEvents = 0;
      final clipIds = <String>{};
      for (final raw in stored) {
        final entry = MidiPerformanceImport.tryRead(raw);
        if (entry == null ||
            _midiPerformanceImports.containsKey(entry.id) ||
            entry.clips.any((clip) => !clipIds.add(clip.clipId))) {
          break;
        }
        totalEvents += entry.performance.eventCount;
        if (totalEvents > MidiPerformance.maxEvents) break;
        _midiPerformanceImports[entry.id] = entry;
      }
      if (_midiPerformanceImports.length == stored.length) return;
    }
    // Preserve future revisions and malformed metadata alongside the ordinary
    // MIDI projection. Mixing revisions or rewriting an unreadable entry is unsafe.
    _midiPerformanceImports.clear();
    _unrecognizedMidiPerformanceImports = stored;
    _midiPerformanceWriteBlocked = true;
  }

  List<Map<String, Object?>>? _encodeMidiPerformanceImports() =>
      _midiPerformanceImports.isEmpty
      ? null
      : _midiPerformanceImports.values.map((entry) => entry.toJson()).toList();

  bool _hasMidiPerformanceImportCapacity(MidiPerformance performance) =>
      _midiPerformanceImports.length < MidiPerformanceImport.maxImports &&
      _midiPerformanceImports.values.fold(
            performance.eventCount,
            (total, saved) => total + saved.performance.eventCount,
          ) <=
          MidiPerformance.maxEvents;

  _MidiPerformanceImportAction _midiPerformanceImportAction(
    MidiPerformanceImport entry,
  ) => _MidiPerformanceImportAction(entry, (entry) async {
    _requireProjectSourceWrite();
    if (!_localMidiPerformanceProject ||
        _unrecognizedMidiPerformanceImports != null ||
        _midiPerformanceImports.containsKey(entry.id) ||
        !_hasMidiPerformanceImportCapacity(entry.performance) ||
        entry.clips.any(
          (binding) => !_audioTracks.any(
            (clip) => clip.isMidi && clip.clipId == binding.clipId,
          ),
        )) {
      throw StateError('midi_performance_import_conflict');
    }
    _midiPerformanceImports[entry.id] = entry;
    if (_usesRealtimeMidiPerformance ||
        _timelineMidiPerformanceImport == entry) {
      await _MidiTimelineBankBatch.run(() async {
        for (final binding in entry.clips) {
          final clip = _audioTracks.firstWhere(
            (track) => track.clipId == binding.clipId,
          );
          try {
            await _reloadMidiTrackLive(clip, resetSourceClock: false);
          } catch (_) {
            // The import already admitted its compatible instrument.
            debugPrint('Could not prepare General MIDI timeline clip.');
          }
        }
      });
    }
  }, _midiPerformanceImports.remove);

  bool get _usesRealtimeMidiPerformance =>
      _midiFilesSupported &&
      _localMidiPerformanceProject &&
      (_composerGmBank != null ||
          (_inMidiPerformanceTestLibrary &&
              const bool.fromEnvironment('MIXROOM_TEST_GM_REALTIME') &&
              _GeneralMidiAudition.enabled) ||
          _midiPerformanceImports.values.any(
            (entry) =>
                _GeneralMidiAudition.approvedBank(entry.bankSha256) != null,
          ));

  bool get _midiTimelinePreparationEnabled =>
      _GeneralMidiAudition.enabled &&
      (_usesRealtimeMidiPerformance ||
          const bool.fromEnvironment('MIXROOM_TEST_GM_TIMELINE'));

  MidiPerformanceImport? get _timelineMidiPerformanceImport {
    if (!_midiTimelinePreparationEnabled || !_inMidiPerformanceTestLibrary) {
      return null;
    }
    final archive = _midiPerformanceImports.values.firstOrNull;
    return archive != null &&
            archive.bankSha256 == _GeneralMidiAudition._bankDigest &&
            archive.clips.length <= 8
        ? archive
        : null;
  }

  MidiPerformanceImport? _archivedMidiPerformanceForClip(String clipId) =>
      _midiPerformanceImports.values
          .where((entry) => entry.clips.any((clip) => clip.clipId == clipId))
          .firstOrNull;

  String? _readMidiPerformanceSourceId(Object? raw) =>
      raw is String && raw.isNotEmpty && raw.length <= 128 ? raw : null;

  String? _midiPerformanceSourceId(AudioTrack clip) =>
      clip.midiPerformanceSourceClipId ??
      (_archivedMidiPerformanceForClip(clip.clipId) == null
          ? null
          : clip.clipId);

  MidiPerformanceClipBinding? _matchingGmBinding(
    String? sourceId,
    String instrumentId,
  ) {
    if (sourceId == null) return null;
    final archive = _archivedMidiPerformanceForClip(sourceId);
    final binding = archive?.clips
        .where((entry) => entry.clipId == sourceId)
        .firstOrNull;
    if (binding == null || binding.fallbackInstrumentId == null) return null;
    if (binding.fallbackInstrumentId == instrumentId) return binding;
    if (archive?.bankSha256 == GeneralMidiBankDescriptor.referenceDigest &&
        ComposerGmPatch.forChannel(binding.channel, binding.program).id ==
            instrumentId) {
      return binding;
    }
    return null;
  }

  String? _gmPlaybackLabel(AudioTrack clip) {
    if (!_midiFilesSupported) return null;
    final sourceId = clip.midiPerformanceSourceClipId ?? clip.clipId;
    final binding = _matchingGmBinding(sourceId, clip.instrumentId);
    if (binding == null) {
      return null;
    }
    if (_preparedMidiTimelineClips[clip.engineClipId] == clip.clipId) {
      return L10n.translateWithParams(
        context,
        'General MIDI playback · {sound}',
        {
          'sound': L10n.translate(
            context,
            generalMidiSoundName(binding.channel, binding.program),
          ),
        },
      );
    }
    return L10n.translateWithParams(
      context,
      'Mixroom fallback · {instrument}',
      {'instrument': _instrumentNameFromId(binding.fallbackInstrumentId!)},
    );
  }

  bool _midiClipKeepsFileTiming(AudioTrack clip) =>
      _archivedMidiPerformanceForClip(
        clip.midiPerformanceSourceClipId ?? clip.clipId,
      )?.keepFileTiming ==
      true;

  MidiPerformanceImport? _timelineMidiPerformanceForClip(String? clipId) {
    if (clipId == null || !_localMidiPerformanceProject) return null;
    final archive = _archivedMidiPerformanceForClip(clipId);
    if (_midiFilesSupported && archive != null) {
      final approved = _GeneralMidiAudition.approvedBank(archive.bankSha256);
      if (approved != null &&
          (archive.bankId == null ||
              (approved.id == archive.bankId &&
                  approved.version == archive.bankVersion))) {
        return archive;
      }
    }
    if (!_midiTimelinePreparationEnabled ||
        !(_inMidiPerformanceTestLibrary || _localGmReady)) {
      return null;
    }
    if (!_usesRealtimeMidiPerformance) {
      final pilot = _timelineMidiPerformanceImport;
      return pilot?.clips.any((binding) => binding.clipId == clipId) == true
          ? pilot
          : null;
    }
    return archive?.bankSha256 == _GeneralMidiAudition._bankDigest
        ? archive
        : null;
  }

  bool _trackBelongsToTimelineMidiImport(String? clipId) =>
      _timelineMidiPerformanceForClip(clipId) != null;

  Future<bool> _prepareAndLoadRealtimeMidi({
    required String clipId,
    required String instrumentId,
    required List<MidiNote> notes,
    required double sourceTempoBpm,
    required Future<bool> Function(
      ({Uint8List events, String bankPath, String bankKey}),
    )
    install,
  }) async {
    final archive = _timelineMidiPerformanceForClip(clipId);
    final binding = _matchingGmBinding(clipId, instrumentId);
    if (archive == null || binding == null || notes.isEmpty) {
      return false;
    }
    final approved = _GeneralMidiAudition.approvedBank(archive.bankSha256);
    final elapsed = Stopwatch()..start();
    var outcome = 'unsupported_schedule';
    try {
      final events = await Isolate.run(
        () => buildMidiPerformanceTimelineSource(
          archive: archive,
          binding: binding,
          notes: notes,
          sourceTempoBpm: sourceTempoBpm,
          realtime: true,
        ),
      );
      if (events == null) return false;
      final batch = _MidiTimelineBankBatch.current;
      outcome = 'bank_unavailable';
      final bank = approved == null
          ? await (batch?.bank ?? _GeneralMidiAudition.prepareBank())
          : await _GeneralMidiAudition.acquireApprovedBank(approved);
      outcome = 'native_rejected';
      final installed = await install((
        events: events,
        bankPath: bank.path,
        bankKey: archive.bankSha256,
      ));
      if (installed) outcome = 'installed';
      return installed;
    } on FormatException {
      if (outcome == 'bank_unavailable') outcome = 'bank_integrity';
      return false;
    } catch (_) {
      return false;
    } finally {
      if (approved != null) {
        unawaited(
          AnalyticsService.instance.track(
            AnalyticsEvent(
              'general_midi_prepare',
              properties: {
                'outcome': outcome,
                'duration_ms': elapsed.elapsedMilliseconds,
              },
            ),
          ),
        );
      }
    }
  }

  Future<Directory?> _prepareMidiPerformanceTimelineAudio({
    required String? clipId,
    required String instrumentId,
    required List<MidiNote> notes,
    required double sourceTempoBpm,
  }) async {
    final archive = _timelineMidiPerformanceImport;
    final binding = archive?.clips
        .where((binding) => binding.clipId == clipId)
        .firstOrNull;
    if (archive == null ||
        binding == null ||
        instrumentId != binding.fallbackInstrumentId ||
        notes.isEmpty) {
      return null;
    }
    Directory? scratch;
    var success = false;
    try {
      final bytes = buildMidiPerformanceTimelineSource(
        archive: archive,
        binding: binding,
        notes: notes,
        sourceTempoBpm: sourceTempoBpm,
      );
      if (bytes == null) return null;
      scratch = await Directory.systemTemp.createTemp('mixroom-gm-timeline-');
      final batch = _MidiTimelineBankBatch.current;
      final bank = await (batch?.bank ?? _GeneralMidiAudition.prepareBank());
      final input = File(p.join(scratch.path, 'performance.mid'));
      final output = p.join(scratch.path, 'performance.wav');
      await input.writeAsBytes(bytes);
      final rendered = await JuceAudioEngine.renderGeneralMidiPreview(
        input: input.path,
        bank: bank.path,
        output: output,
        projectBpm: 0,
        reuseBank: batch != null,
      );
      if (rendered == null) return null;
      final info = jsonDecode(utf8.decode(rendered)) as Map;
      success =
          info['error'] == null &&
          info['skipped'] == 0 &&
          info['unmatchedNotes'] == 0;
      return success ? scratch : null;
    } catch (_) {
      return null;
    } finally {
      if (!success && scratch != null) {
        await _discardMidiPerformanceAudio(scratch);
      }
    }
  }

  bool get _canImportMidiFile =>
      _midiFilesSupported &&
      !_midiPerformanceWriteBlocked &&
      _allowProjectMutation() &&
      _editorSessionReady &&
      _liveMidiEventPlaybackSupported &&
      !_isProjectLoading &&
      !_isLoadingNextScreen &&
      !_backButtonExitInFlight &&
      !_isLoadingAudio &&
      !_isSyncing &&
      !_usingCompatibilityAudio &&
      !_isRecording &&
      !_isMidiClipRecording &&
      !_recordTransitionInFlight &&
      !_recordStartVisualPending &&
      !_projectRenameInFlight &&
      !_v3ExecutionInProgress &&
      !_undoManager.isCapturingActions;

  bool get _midiFilesSupported =>
      !kIsWeb &&
      (Platform.isMacOS ||
          Platform.isWindows ||
          Platform.isIOS ||
          Platform.isAndroid);

  bool get _canExportMidiFile =>
      _midiFilesSupported &&
      _editorSessionReady &&
      !_isProjectLoading &&
      !_midiImportApplying &&
      !_isViewOnly &&
      _projectAccessPolicy.isValid &&
      _projectAccessError == null &&
      _pendingSharedAccessReduction == null;

  bool get _canExportMacWavStems =>
      _canExportMidiFile &&
      Platform.isMacOS &&
      !_isRecording &&
      !_isMidiClipRecording &&
      !_recordTransitionInFlight &&
      _audioTracks.any((clip) => clip.engineClipId >= 0);

  Future<void> _exportMacWavStems() async {
    if (!_canExportMacWavStems || _midiFileBusy) return;
    _midiFileBusy = true;
    Directory? staging;
    var showingProgress = false;
    try {
      final location = await _runFilePickerRequest(
        () => FilePicker.platform.getDirectoryPath(
          dialogTitle: L10n.translate(context, 'Choose WAV stems folder'),
          lockParentWindow: true,
        ),
      );
      if (location == null || !mounted || !_canExportMacWavStems) return;
      _safeAudioEditorStateSetter(() => _isLoadingNextScreen = true);
      showingProgress = true;
      if (_isPlaying) await _togglePlayPauseAudio(_safeAudioEditorStateSetter);
      staging = await Directory(location).createTemp('.mixroom-stems-');
      final files = await _writeMacWavStems(staging);
      if (!mounted || !_canExportMacWavStems) return;
      final label = ExportSaveDialog.buildSuggestedFileName(
        baseName: '$_projectName stems',
        extension: '',
      );
      final suffix = p.basename(staging.path).split('-').last;
      await staging.rename(p.join(location, '$label-$suffix'));
      staging = null;
      if (mounted) _showSmallNotice('Saved ${files.length} WAV stems.');
    } catch (_) {
      if (mounted) _showSmallNotice('Could not save WAV stems.');
    } finally {
      if (staging != null) {
        try {
          await staging.delete(recursive: true);
        } on FileSystemException catch (_) {}
      }
      _midiFileBusy = false;
      if (mounted && showingProgress) {
        _safeAudioEditorStateSetter(() => _isLoadingNextScreen = false);
      }
    }
  }

  /// Mask clips in the offline snapshot so the live mixer and undo history
  /// keep their existing state. The full snapshot aligns every stem at zero.
  Future<List<File>> _writeMacWavStems(Directory directory) async {
    if (!_canExportMacWavStems) {
      throw const MidiFileException(
        'WAV stems are unavailable for this project.',
      );
    }
    await _prepareNativeEngineStateForExport((_) {});
    await _refreshHostedInstrumentStatesForPersistence();
    final snapshot = _buildNativeExportClipSnapshotJson();
    final rows = <int, List<int>>{};
    for (final clip in _audioTracks) {
      final row = _rowIndexForId(clip.rowId);
      if (row >= 0 && clip.engineClipId >= 0) {
        (rows[row] ??= []).add(clip.engineClipId);
      }
    }
    if (rows.isEmpty) {
      throw const MidiFileException('There are no tracks to export.');
    }
    final stems = <File>[];
    for (final row in rows.keys.toList()..sort()) {
      if (!mounted || !_canExportMacWavStems) {
        throw const MidiFileException('WAV stem export stopped.');
      }
      final name = ExportSaveDialog.buildSuggestedFileName(
        baseName: '${row + 1} - ${_rowDisplayName(row)}',
        extension: 'wav',
      );
      final file = File(p.join(directory.path, name));
      final rendered = await JuceAudioEngine.exportMix(
        file.path,
        sampleRate: 48000,
        wavBitDepth: 24,
        wavDithering: false,
        clipSnapshotJson: snapshot,
        audibleClipIds: rows[row],
        bypassMasterProcessing: true,
      );
      if (rendered != file.path ||
          !await file.exists() ||
          await file.length() <= 44) {
        throw const MidiFileException('A WAV stem could not be rendered.');
      }
      stems.add(file);
    }
    return stems;
  }

  bool get _canPrepareMidiReference =>
      LlmConfig.aiAgentEnabled &&
      _canMutateProject &&
      !_isThinking &&
      !_aiAgentTurnRunning &&
      _aiAgentSession?.hasActiveTurn != true &&
      _chatTextController.text.trim().isEmpty;

  bool get _localGmRequested =>
      _midiFilesSupported &&
      const bool.fromEnvironment('MIXROOM_LOCAL_GM') &&
      _localMidiPerformanceProject &&
      _GeneralMidiAudition.enabled;

  bool get _localGmReady => _localGmRequested && _composerGmBank != null;

  bool get _testMidiCreationEnabled =>
      _inMidiPerformanceTestLibrary &&
      const bool.fromEnvironment('MIXROOM_TEST_MIDI_PERFORMANCE_SAVE') &&
      _GeneralMidiAudition.enabled;

  bool get _canCreateReferenceMidiPerformance =>
      _localGmReady || _testMidiCreationEnabled;

  Future<void> _prepareLocalGmInstruments() async {
    _composerGmBank = null;
    if (!_midiFilesSupported || !_localMidiPerformanceProject) return;
    try {
      if (_localGmRequested ||
          (_testMidiCreationEnabled && _usesRealtimeMidiPerformance)) {
        _composerGmBank = await _GeneralMidiAudition.prepareBank();
      } else {
        final approved = _GeneralMidiAudition.approvedBank(
          GeneralMidiBankDescriptor.referenceDigest,
        );
        if (approved != null) {
          _composerGmBank =
              await _GeneralMidiAudition.acquireApprovedBank(approved);
        }
      }
    } on Exception catch (error) {
      debugPrint('Local GM instruments unavailable: $error');
    }
  }

  bool get _canPickGmInstrument =>
      _composerGmBank != null &&
      _usesRealtimeMidiPerformance &&
      (_canCreateReferenceMidiPerformance ||
          context.read<EntitlementService?>()?.canCreateGeneralMidi == true);

  Future<GeneralMidiBankDescriptor?> _refreshMidiCreationBank() async {
    if (!_midiFilesSupported || !_localMidiPerformanceProject) return null;
    if (_canCreateReferenceMidiPerformance) {
      return GeneralMidiBankDescriptor.reference;
    }
    final approved = GeneralMidiBankDescriptor.approvedForRelease
        .where((entry) => entry.releaseAsset != null)
        .firstOrNull;
    if (approved == null) return null;
    final entitlement = context.read<EntitlementService?>();
    await entitlement?.refreshFeatureFlags(force: true);
    if (entitlement?.canCreateGeneralMidi != true) return null;
    try {
      await _GeneralMidiAudition.acquireApprovedBank(approved);
      return approved;
    } on Exception catch (error) {
      debugPrint('Approved General MIDI bank unavailable: $error');
      return null;
    }
  }

  Future<void> _importMidiFile({
    String? droppedPath,
    int? droppedRowId,
    double? droppedTimeMs,
  }) async {
    if (!_canImportMidiFile || _midiFileBusy) return;
    _midiFileBusy = true;
    _GeneralMidiAudition? audition;
    try {
      final path =
          droppedPath ??
          (await _runFilePickerRequest(
            () => FilePicker.platform.pickFiles(
              type: Platform.isIOS ? FileType.any : FileType.custom,
              allowedExtensions: Platform.isIOS ? null : midiFileExtensions,
            ),
          ))?.files.singleOrNull?.path;
      if (path == null || !mounted || !_canImportMidiFile) return;
      final availableBank = await _refreshMidiCreationBank();
      if (!mounted || !_canImportMidiFile) return;
      final previewBank = _GeneralMidiAudition.enabled && !_localGmRequested
          ? GeneralMidiBankDescriptor.reference
          : availableBank;
      if (previewBank != null && (Platform.isMacOS || Platform.isIOS)) {
        audition = _GeneralMidiAudition(path, _tempo, previewBank);
      }
      final preview = await readStandardMidiFile(
        path,
        includePerformance: availableBank != null || audition != null,
        includeOriginal:
            availableBank != null || (audition != null && _inMidiPerformanceTestLibrary),
      );
      if (!mounted || !_canImportMidiFile) return;
      final projectBeat =
          (droppedTimeMs ?? _globalAudioClock.inMicroseconds / 1000) *
          _tempo /
          60000;
      final instruments = preview.parts.map(_midiImportInstrument).toList();
      final performance = preview.performance;
      String? generalMidiUnavailableReason;
      if (availableBank == null &&
          !_localMidiPerformanceProject &&
          (const bool.fromEnvironment('MIXROOM_LOCAL_GM') || GeneralMidiBankDescriptor.approvedForRelease.isNotEmpty)) {
        generalMidiUnavailableReason = 'This project uses Mixroom instruments. Import into an on-device-only project for General MIDI playback.';
      } else if (availableBank != null) {
        if (performance == null ||
            !_hasMidiPerformanceImportCapacity(performance)) {
          generalMidiUnavailableReason =
              'This file exceeds the supported General MIDI archive limits.';
        } else if (performance.events.any((event) => event.port != 0)) {
          generalMidiUnavailableReason = 'This file uses multiple MIDI ports. Import with Mixroom instruments.';
        }
      }
      final plan = await showMidiImportOptions(
        context,
        name: p.basename(path),
        preview: preview,
        startBeat: math.max(0, projectBeat),
        instruments: instruments.map(_instrumentNameFromId).toList(),
        destinations: {
          for (final row in _rows)
            if (_canImportMidiToRow(row)) row.rowId: row.name,
        },
        preferredRowId: droppedRowId,
        chooseInstrument: _chooseMidiImportInstrument,
        auditionOriginal: performance == null ? null : audition?.play,
        canPrepareAiReference: _canPrepareMidiReference,
        allowGeneralMidiPlayback:
            availableBank != null && generalMidiUnavailableReason == null,
        generalMidiUnavailableReason: generalMidiUnavailableReason,
        canAdoptTempo:
            preview.bpm == _clampTempo(preview.bpm) &&
            !preview.hasMapChanges &&
            (preview.bpm - _tempo).abs() >= 0.0001,
      );
      await audition?.close();
      audition = null;
      if (plan == null || !mounted) return;
      final creationBank = plan.useGeneralMidiPlayback
          ? await _refreshMidiCreationBank()
          : null;
      if (!mounted || !_canImportMidiFile) return;
      await _applyMidiFileImport(
        preview,
        plan,
        instruments,
        creationBank: creationBank,
      );
    } on MidiFileException catch (error) {
      if (mounted) _showSmallNotice(error.message);
    } on AiV3TransactionFailure<void> catch (error) {
      if (mounted) {
        _showSmallNotice(
          error.rollbackIncomplete
              ? 'MIDI import failed and recovery was incomplete. Check the arrangement before saving.'
              : 'MIDI import failed. The arrangement was restored.',
        );
      }
      unawaited(CrashReportingService.instance.captureException(error));
    } catch (_) {
      if (mounted) _showSmallNotice('Could not open the MIDI file.');
    } finally {
      _midiFileBusy = false;
      await audition?.close();
    }
  }

  bool _canImportMidiToRow(TimelineRow row) =>
      row.isInstrumentLane &&
      row.instrumentId.trim().isNotEmpty &&
      !_instrumentIdUsesExternalPlugin(row.instrumentId) &&
      _findInstrumentSpecById(row.instrumentId) != null;

  bool _canChooseMidiImportInstrument(Map<String, dynamic> spec) {
    final id = spec['id']?.toString() ?? '';
    return id.isNotEmpty &&
        !_instrumentIdUsesExternalPlugin(id) &&
        !_isPitchLabToolSpec(spec) &&
        !_isSamplerTemplateSpec(spec) &&
        !_isGranularizerTemplateSpec(spec) &&
        _canUseInstrumentForCurrentPlan(id);
  }

  Future<({String id, String name})?> _chooseMidiImportInstrument() async {
    final spec = await _showInstrumentPickerDialog(
      allowsInstrument: _canChooseMidiImportInstrument,
    );
    if (spec == null || !mounted) return null;
    final id = spec['id'] as String;
    return (id: id, name: _instrumentNameFromId(id));
  }

  String _midiImportInstrument(MidiFilePart part) {
    final program = part.program ?? 0;
    final choices = switch (program) {
      _ when part.channel == 10 => [
        'sfz.virtuosity.mixroom_drum_kit',
        kPreferredDrumKitInstrumentId,
        'mixroom.drum_808_starter',
      ],
      >= 32 && <= 39 => ['mixroom.sub_bass', 'mixroom.mellow_sub'],
      >= 40 && <= 51 => ['mixroom.soft_pad', 'mixroom.vanilla_poly'],
      >= 24 && <= 31 => ['sfz.guitar.steel_acoustic'],
      >= 16 && <= 23 => ['mixroom.house_organ'],
      _ => [kPreferredPianoInstrumentId, 'mixroom.warm_keys'],
    };
    return [
      ?part.exactBundledInstrument,
      ...choices,
      'mixroom.basic_synth',
    ].firstWhere(
      (id) =>
          _findInstrumentSpecById(id) != null &&
          _canUseInstrumentForCurrentPlan(id),
    );
  }

  Future<void> _applyMidiFileImport(
    MidiFilePreview preview,
    MidiImportOptions options,
    List<String> instruments, {
    GeneralMidiBankDescriptor? creationBank,
  }) async {
    final selected = options.partIndices;
    final targetId = options.destinationRowId;
    final previousTempo = _tempo;
    final tempo = options.adoptTempo ? preview.bpm : previousTempo;
    final startMs = options.startBeat * 60000 / tempo;
    final performance = preview.performance;
    if (options.keepFileTiming && (performance == null || options.adoptTempo)) {
      throw const MidiFileException('The source MIDI timing is unavailable.');
    }
    if (options.useGeneralMidiPlayback && creationBank == null) {
      throw const MidiFileException(
        'General MIDI creation is unavailable. Import with Mixroom instruments or try again.',
      );
    }
    final recordPerformance =
        options.useGeneralMidiPlayback &&
        creationBank != null &&
        _unrecognizedMidiPerformanceImports == null &&
        performance != null &&
        !options.prepareAiReference &&
        targetId == null &&
        selected.length == preview.parts.length &&
        _hasMidiPerformanceImportCapacity(performance) &&
        performance.events.every((event) => event.port == 0);
    if (options.useGeneralMidiPlayback && !recordPerformance) {
      throw const MidiFileException(
        'This file exceeds the supported General MIDI archive limits.',
      );
    }
    final placedParts = {
      for (final index in selected)
        index: options.keepFileTiming
            ? preview.parts[index].preserveTiming(performance!, tempo)
            : preview.parts[index],
    };

    void validate() {
      if (mounted &&
          options.useGeneralMidiPlayback &&
          !_canCreateReferenceMidiPerformance &&
          context.read<EntitlementService?>()?.canCreateGeneralMidi != true) {
        throw const MidiFileException('General MIDI creation is unavailable.');
      }
      if (!mounted || !_canImportMidiFile || _tempo != previousTempo) {
        throw const MidiFileException(
          'The project changed. Try importing again.',
        );
      }
      if (selected.any(
        (i) =>
            (options.startBeat + placedParts[i]!.endBeat) * 60 / tempo > 28800,
      )) {
        throw const MidiFileException(
          'The MIDI extends past the supported arrangement length.',
        );
      }
      if (targetId == null && !_canAddRows(selected.length)) {
        throw const MidiFileException(
          'There is not enough room for the selected MIDI tracks.',
        );
      }
      final unavailable = selected.any((index) {
        final id = options.instrumentOverrides[index] ?? instruments[index];
        final spec = _findInstrumentSpecById(id);
        return spec == null || !_canChooseMidiImportInstrument(spec);
      });
      if (targetId == null && unavailable) {
        throw const MidiFileException(
          'A selected MIDI instrument is unavailable.',
        );
      }
      if (targetId != null) {
        final target = _rowIndexForId(targetId);
        if (selected.length != 1 ||
            !_isValidRowIndex(target) ||
            !_canImportMidiToRow(_rows[target])) {
          throw const MidiFileException(
            'Choose a compatible instrument track.',
          );
        }
        final part = placedParts[selected.single]!;
        // Compare in beats so a requested tempo change does not change the result.
        final endBeat = options.startBeat + part.endBeat;
        if (_audioTracks.any(
          (clip) =>
              clip.rowId == targetId &&
              clip.offset * _tempo / 60 < endBeat - 1e-8 &&
              (clip.offset + _clipTimelineDurationSec(clip)) * _tempo / 60 >
                  options.startBeat + 1e-8,
        )) {
          throw const MidiFileException(
            'Choose an empty position or import to new tracks.',
          );
        }
      }
    }

    validate();
    _updateMidiImportApplying(true);
    try {
      if (_isPlaying) await _pausePlayback();
      await _projectAutosaveCoordinator.flush();
      validate();
      _projectAutosaveCoordinator.suspend();
      final imported = <(AudioTrack, MidiFilePart, int, String, Duration)>[];
      MidiPerformanceImport? archivedPerformance;
      try {
        await const AiV3LocalTransaction<EditorUndoAction, void>().run(
          executeAndCapture: () => _undoManager.captureActions(() async {
            await JuceAudioEngine.beginGraphMutationBatch();
            try {
              if (options.adoptTempo) {
                final before = _captureProjectTempoSnapshot();
                try {
                  await _applyProjectTempoChange(tempo, recordUndo: true);
                } catch (_) {
                  await _applyProjectTempoSnapshot(before);
                  rethrow;
                }
              }
              for (final index in selected) {
                if (!mounted || !_allowProjectMutation()) {
                  throw const ProjectAccessDenied();
                }
                final part = placedParts[index]!;
                var rowId = targetId;
                if (rowId == null) {
                  final instrument = recordPerformance && _canPickGmInstrument &&
                          creationBank.sha256Digest == GeneralMidiBankDescriptor.referenceDigest
                      ? ComposerGmPatch.forChannel(part.channel, part.program).id
                      : options.instrumentOverrides[index] ?? instruments[index];
                  final name = part.name;
                  final initialGain = part.initialMix?.gainUi;
                  final initialPan = part.initialMix?.panUi;
                  final create = RowCreateUndoAction(
                    previousSelectedRowId: _isValidRowIndex(_selectedRow)
                        ? _rowIdAt(_selectedRow)
                        : null,
                    persistedDescriptor: {
                      'name': name,
                      'midi': true,
                      'instrumentId': instrument,
                      'position': 'end',
                      'referenceRowId': null,
                      if (initialGain != null) 'initialGain': initialGain,
                      if (initialPan != null) 'initialPan': initialPan,
                    },
                    createRow: (preferredId) => _createAiRow(
                      name: name,
                      midi: true,
                      instrumentId: instrument,
                      position: 'end',
                      referenceRowId: null,
                      preferredRowId: preferredId,
                      initialGain: initialGain,
                      initialPan: initialPan,
                    ),
                    deleteRow: _deleteAiCreatedRow,
                    applySelection: _applyRowSelectionUndoState,
                  );
                  await _undoManager.execute(create);
                  rowId = create.currentRowId;
                }
                final row = _rowIndexForId(rowId);
                if (!_isValidRowIndex(row) ||
                    !_canImportMidiToRow(_rows[row])) {
                  throw StateError('midi_import_destination_changed');
                }
                final lane = _rows[row];
                final trim = Duration(
                  microseconds: (part.endBeat * 60000000 / tempo).ceil(),
                );
                final action = AddMidiClipAction(
                  addMidiClip:
                      ({
                        required instrumentId,
                        required instrumentName,
                        required instrumentParams,
                        required midiNotes,
                        required row,
                        required timeMs,
                        trimEndRequested,
                      }) => _addMidiTrack(
                        instrumentId: instrumentId,
                        instrumentName: instrumentName,
                        instrumentParams: instrumentParams,
                        midiNotes: midiNotes,
                        row: row,
                        timeMs: timeMs,
                        trimEndRequested: trimEndRequested,
                        stretchToProjectTempo: !options.keepFileTiming,
                        label: part.name,
                        strictInstrumentLane: true,
                        notifyUi: false,
                        startWaveform: false,
                        updateProjectDuration: false,
                      ),
                  tracks: _audioTracks,
                  restoreTrack: _addClipFromUndoPayload,
                  instrumentId: lane.instrumentId,
                  instrumentName: lane.instrumentName.isEmpty
                      ? _instrumentNameFromId(lane.instrumentId)
                      : lane.instrumentName,
                  instrumentParams: lane.instrumentParams,
                  midiNotes: [
                    for (final note in part.notes)
                      note.copy(newId: const Uuid().v4()),
                  ],
                  row: row,
                  timeMs: startMs,
                  trimEnd: trim,
                  onRemove: _syncRemovedClipFadesAfterUndo,
                );
                await _undoManager.execute(action);
                if (!action.didChange) {
                  throw StateError('midi_import_clip_failed');
                }
                imported.add((
                  _audioTracks.last,
                  part,
                  rowId,
                  lane.instrumentId,
                  trim,
                ));
              }
              if (recordPerformance) {
                final entry = MidiPerformanceImport(
                  id: const Uuid().v4(),
                  bankSha256: creationBank.sha256Digest,
                  bankId: creationBank.id,
                  bankVersion: creationBank.version,
                  keepFileTiming: options.keepFileTiming,
                  projectionBpm: tempo,
                  performance: performance,
                  originalSmfBase64: preview.originalSmfBase64,
                  clips: [
                    for (final (clip, part, _, _, _) in imported)
                      (
                        clipId: clip.clipId,
                        track: part.sourceTrack,
                        channel: part.channel,
                        program: part.program,
                        fallbackInstrumentId: instruments[selected.firstWhere(
                          (index) => identical(placedParts[index], part),
                        )],
                        rowOwnsVolume: part.initialMix?.gainUi != null,
                        rowOwnsPan: part.initialMix?.panUi != null,
                        originalNoteIds: [
                          for (final note in clip.midiNotes) note.id,
                        ],
                      ),
                  ],
                );
                await _undoManager.execute(_midiPerformanceImportAction(entry));
                archivedPerformance = entry;
              }
            } finally {
              await JuceAudioEngine.endGraphMutationBatch();
            }
          }),
          verify: () async {
            if (!mounted ||
                !_allowProjectMutation() ||
                imported.length != selected.length ||
                (recordPerformance &&
                    (archivedPerformance == null ||
                        _midiPerformanceImports[archivedPerformance!.id] !=
                            archivedPerformance)) ||
                (_tempo - tempo).abs() > 0.0001) {
              return false;
            }
            for (final entry in imported) {
              final clip = entry.$1;
              final nativeSeconds = await _runWithAndroidEngineCriticalSection(
                () => JuceAudioEngine.getTrackDuration(clip.engineClipId),
              );
              if (!nativeSeconds.isFinite ||
                  nativeSeconds <= 0 ||
                  (nativeSeconds - _clipTimelineDurationSec(clip)).abs() >
                      0.001) {
                return false;
              }
            }
            if (!mounted || !_allowProjectMutation()) return false;
            return imported.every((entry) {
              final (clip, part, rowId, instrument, trim) = entry;
              final row = _rowIndexForId(rowId);
              final mix = targetId == null ? part.initialMix : null;
              return _audioTracks.contains(clip) &&
                  _isValidRowIndex(row) &&
                  (mix?.gainUi == null || _rowGain[row] == mix!.gainUi) &&
                  (mix?.panUi == null || _rowPan[row] == mix!.panUi) &&
                  clip.isMidi &&
                  clip.engineClipId >= 0 &&
                  clip.rowId == rowId &&
                  clip.instrumentId == instrument &&
                  clip.stretchToProjectTempo == !options.keepFileTiming &&
                  clip.label == part.name &&
                  clip.trimEnd == trim &&
                  (clip.offset - startMs / 1000).abs() < 1e-8 &&
                  clip.midiNotes.length == part.notes.length &&
                  Iterable<int>.generate(part.notes.length).every((index) {
                    final actual = clip.midiNotes[index];
                    final expected = part.notes[index];
                    return actual.pitch == expected.pitch &&
                        actual.startBeat == expected.startBeat &&
                        actual.lengthBeats == expected.lengthBeats &&
                        actual.velocity == expected.velocity &&
                        actual.midiChannel == expected.midiChannel &&
                        actual.midiProgram == expected.midiProgram &&
                        actual.midiFilePpq == expected.midiFilePpq;
                  });
            });
          },
          observe: () async => [],
          rollback: (action) => action.undo(),
          rollbackAll: _undoEditorActionsInReverse,
          commit: (actions) async {
            final compound = CompoundUndoAction(
              'Import MIDI file',
              actions,
              batchGraphMutations: true,
              atomicRedo: true,
            );
            await _undoManager.addWithoutExecute(compound);
            if (_undoManager.lastAction != compound) {
              throw StateError('midi_import_commit_failed');
            }
          },
        );
      } finally {
        _projectAutosaveCoordinator.resume();
      }
      if (!mounted) return;
      _updateOverallDurationIfNeeded();
      if (options.prepareAiReference && imported.length <= 4) {
        final references = imported.map((item) => item.$1).toList();
        // Let the timeline reconcile the inserted clip before selecting it.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              !_canPrepareMidiReference ||
              !references.every(_audioTracks.contains)) {
            return;
          }
          _prepareImportedMidiReference(references);
        });
      }
      _scheduleProjectAutosave();
      if (archivedPerformance != null &&
          _usesRealtimeMidiPerformance) {
        final prepared = imported
            .where(
              (entry) =>
                  _realtimeMidiTimelineClips[entry.$1.engineClipId] ==
                  entry.$1.clipId,
            )
            .length;
        final fallback = imported.length - prepared;
        _showSmallNotice(
          fallback == 0
              ? 'Imported $prepared General MIDI parts.'
              : 'Imported $prepared General MIDI and $fallback Mixroom instrument parts.',
        );
      } else {
        _showSmallNotice(
          L10n.translateWithParams(
            context,
            'Imported {count} MIDI parts with Mixroom instruments.',
            {'count': selected.length.toString()},
          ),
        );
      }
    } finally {
      _updateMidiImportApplying(false);
    }
  }

  AiAgentMidiReference _bindMidiReference(AudioTrack clip) {
    final start = clip.offset * _tempo / 60;
    final end = start + _clipTimelineDurationSec(clip) * _tempo / 60;
    return AiAgentMidiReference(
      projectId: _projectId.trim(),
      clipId: clip.clipId,
      fingerprint: aiRenderFingerprint({
        'notes': clip.midiNotes.map((note) => note.toJson()).toList(),
        'placement': [start, end, clip.rowId, clip.sourceTempoBpm],
        'instrument': [clip.instrumentId, clip.instrumentParams],
        'transform': [
          clip.trimStart.inMicroseconds,
          clip.trimEnd.inMicroseconds,
          clip.pitchSemitones,
          clip.isReversed,
          clip.stretchToProjectTempo,
        ],
      }),
      startBeat: start,
      endBeat: end,
    );
  }

  bool _midiReferenceDraftIsCurrent(List<AiAgentMidiReference> references) {
    if (references.isEmpty) return true;
    final expires = _midiReferenceDraftExpires;
    if (expires == null || !DateTime.now().isBefore(expires)) return false;
    return references.every((reference) {
      final index = _clipIndexForPersistentId(reference.clipId);
      return reference.projectId == _projectId.trim() &&
          index >= 0 &&
          _audioTracks[index].isMidi &&
          _bindMidiReference(_audioTracks[index]).fingerprint ==
              reference.fingerprint;
    });
  }

  void _removeMidiReferenceDraft() {
    setState(() {
      _midiReferenceDraft = const [];
      _midiReferenceDraftExpires = null;
    });
  }

  void _prepareImportedMidiReference(List<AudioTrack> clips) {
    final prompt = L10n.translate(
      context,
      'Use the attached imported MIDI as read-only references. Create '
      'one complementary instrument clip on a new track at the same position. '
      'Keep the imported clips and their notes unchanged.',
    );
    _chatTextController.value = TextEditingValue(
      text: prompt,
      selection: TextSelection.collapsed(offset: prompt.length),
    );
    _safeAudioEditorStateSetter(() {
      _midiReferenceDraft = List.unmodifiable(clips.map(_bindMidiReference));
      _midiReferenceDraftExpires = DateTime.now().add(
        const Duration(minutes: 15),
      );
      _restoreAiV3ClipSelection(
        selectedClipIds: clips.map((clip) => clip.clipId).toList(),
        primaryClipId: clips.first.clipId,
        selectedRowId: clips.first.rowId,
      );
      _chatExpanded = true;
      _chatInputActive = true;
    });
    _setDawPanelVisible('chat_panel', true);
    _setDawPanelVisible('chat_input', true);
  }

  bool _canExportMidiClipPerformance(AudioTrack clip) =>
      clip.isMidi &&
      clip.midiNotes.isNotEmpty &&
      _archivedMidiPerformanceForClip(
            clip.midiPerformanceSourceClipId ?? clip.clipId,
          ) !=
          null;

  Future<Uint8List> _buildEditedMidiExport(
    _MidiExportScope scope,
    AudioTrack? selected,
    int? rowId,
  ) async {
    final clips = <MidiPerformanceExportClip>[];
    for (final clip in _audioTracks) {
      if (!clip.isMidi ||
          clip.midiNotes.isEmpty ||
          (scope == _MidiExportScope.clipPerformance && clip != selected) ||
          (scope == _MidiExportScope.trackPerformance && clip.rowId != rowId)) {
        continue;
      }
      final originalClipId = clip.midiPerformanceSourceClipId ?? clip.clipId;
      final archive = _archivedMidiPerformanceForClip(originalClipId);
      final binding = archive?.clips
          .where((item) => item.clipId == originalClipId)
          .firstOrNull;
      final ratio = _tempoPlaybackRatioForEngine(clip);
      clips.add((
        name: clip.label,
        archive: archive,
        binding: binding,
        notes: _matchingGmBinding(originalClipId, clip.instrumentId) != null
            ? clip.midiNotes
            : [for (final note in clip.midiNotes)
                note.copy(programOverride: ComposerGmPatch.resolve(clip.instrumentId)?.program)],
        startSec: scope == _MidiExportScope.clipPerformance ? 0.0 : clip.offset,
        trimSec: clip.trimStart.inMicroseconds / 1000000 / ratio,
        lengthSec: _clipTimelineDurationSec(clip),
        noteBpm: _resolvedClipSourceTempoBpm(clip) * ratio,
        drums:
            binding?.channel == 10 || _isMidiExportDrumKit(clip.instrumentId),
      ));
    }
    if (!clips.any((clip) => clip.archive != null)) {
      throw const MidiFileException(
        'The selected MIDI performance is unavailable.',
      );
    }
    final bpm = _tempo;
    final numerator = _timeSignatureNumerator;
    final denominator = _timeSignatureDenominator;
    return Isolate.run(
      () => buildEditedMidiPerformanceFile(
        clips,
        bpm: bpm,
        numerator: numerator,
        denominator: denominator,
      ),
    );
  }

  Future<void> _exportMidiFile() async {
    if (!_canExportMidiFile || _midiFileBusy) return;
    if (!_audioTracks.any((clip) => clip.isMidi && clip.midiNotes.isNotEmpty)) {
      _showSmallNotice('The project has no MIDI notes to export.');
      return;
    }
    _midiFileBusy = true;
    try {
      final clipIndex = _timelinePrimarySelectedClipIndex;
      final selected = clipIndex >= 0 && clipIndex < _audioTracks.length
          ? _audioTracks[clipIndex]
          : null;
      final originalArchive =
          selected != null && _canExportMidiClipPerformance(selected)
          ? _archivedMidiPerformanceForClip(
              selected.midiPerformanceSourceClipId ?? selected.clipId,
            )
          : null;
      final rowId = _isValidRowIndex(_selectedRow)
          ? _rowIdAt(_selectedRow)
          : null;
      final scope = await showEditorGlassDialog<_MidiExportScope>(
        context: context,
        builder: (dialogContext) => buildMidiFileDialog(
          title: 'Export MIDI file',
          content: Text(
            selected != null && _canExportMidiClipPerformance(selected)
                ? 'Source controls exports the edited clip and its original channel controls from beat zero.'
                : 'Choose which MIDI notes to export.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            if (selected != null &&
                selected.isMidi &&
                selected.midiNotes.isNotEmpty)
              TextButton(
                onPressed: () =>
                    Navigator.pop(dialogContext, _MidiExportScope.clip),
                child: const Text('Selected clip'),
              ),
            if (selected != null && _canExportMidiClipPerformance(selected))
              TextButton(
                onPressed: () => Navigator.pop(
                  dialogContext,
                  _MidiExportScope.clipPerformance,
                ),
                child: const Text('Source controls'),
              ),
            if (originalArchive?.originalSmfBase64 != null)
              TextButton(
                onPressed: () =>
                    Navigator.pop(dialogContext, _MidiExportScope.original),
                child: const Text('Original MIDI file'),
              ),
            if (_audioTracks.any(
              (clip) =>
                  clip.rowId == rowId &&
                  clip.isMidi &&
                  clip.midiNotes.isNotEmpty,
            ))
              TextButton(
                onPressed: () =>
                    Navigator.pop(dialogContext, _MidiExportScope.track),
                child: const Text('Selected track'),
              ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, _MidiExportScope.project),
              child: const Text('Project'),
            ),
            if (_audioTracks.any(
              (clip) =>
                  clip.rowId == rowId && _canExportMidiClipPerformance(clip),
            ))
              TextButton(
                onPressed: () => Navigator.pop(
                  dialogContext,
                  _MidiExportScope.trackPerformance,
                ),
                child: const Text('Track with source controls'),
              ),
            if (_audioTracks.any(_canExportMidiClipPerformance))
              TextButton(
                onPressed: () => Navigator.pop(
                  dialogContext,
                  _MidiExportScope.projectPerformance,
                ),
                child: const Text('Project with source controls'),
              ),
          ],
        ),
      );
      if (scope == null || !mounted || !_canExportMidiFile) return;

      final bytes = switch (scope) {
        _MidiExportScope.original =>
          originalArchive?.originalSmfBytes() ??
              (throw const MidiFileException(
                'The original MIDI file is unavailable.',
              )),
        _MidiExportScope.clipPerformance ||
        _MidiExportScope.trackPerformance ||
        _MidiExportScope.projectPerformance => await _buildEditedMidiExport(
          scope,
          selected,
          rowId,
        ),
        _ => await _buildMidiNoteExport(scope, selected, rowId),
      };
      if (!mounted || !_canExportMidiFile) return;
      final name = ExportSaveDialog.buildSuggestedFileName(
        baseName: _projectName,
        extension: 'mid',
      );
      final saved = await _saveMidiExport(bytes, name);
      if (saved && mounted) _showSmallNotice('MIDI file exported.');
    } on MidiFileException catch (error) {
      if (mounted) _showSmallNotice(error.message);
    } catch (_) {
      if (mounted) {
        _showSmallNotice(
          'Could not save the MIDI file. Check the destination and its permissions.',
        );
      }
    } finally {
      _midiFileBusy = false;
    }
  }

  Future<Uint8List> _buildMidiNoteExport(
    _MidiExportScope scope,
    AudioTrack? selected,
    int? rowId,
  ) {
    final tracks = <MidiExportTrack>[];
    var melodicChannel = 0;
    const channels = [1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 14, 15, 16];
    for (final row in _rows) {
      final clips = <MidiExportClip>[];
      for (final clip in _audioTracks) {
        if (!clip.isMidi ||
            clip.rowId != row.rowId ||
            clip.midiNotes.isEmpty ||
            (scope == _MidiExportScope.clip && clip != selected) ||
            (scope == _MidiExportScope.track && clip.rowId != rowId)) {
          continue;
        }
        final sourceBeatsPerSecond = _resolvedClipSourceTempoBpm(clip) / 60;
        clips.add(
          MidiExportClip(
            program: _matchingGmBinding(
              clip.midiPerformanceSourceClipId ?? clip.clipId, clip.instrumentId,
            ) == null ? ComposerGmPatch.resolve(clip.instrumentId)?.program : null,
            offsetBeat: clip.offset * _tempo / 60,
            trimStartBeat:
                clip.trimStart.inMicroseconds / 1e6 * sourceBeatsPerSecond,
            trimEndBeat:
                clip.trimEnd.inMicroseconds / 1e6 * sourceBeatsPerSecond,
            projectBeatsPerSourceBeat: _midiClipKeepsFileTiming(clip)
                ? _tempo / _resolvedClipSourceTempoBpm(clip)
                : 1,
            notes: clip.midiNotes
                .map((note) => note.copy())
                .toList(growable: false),
          ),
        );
      }
      if (clips.isEmpty) continue;
      final drumKit = _isMidiExportDrumKit(row.instrumentId);
      tracks.add(
        MidiExportTrack(
          name: row.name,
          defaultChannel: drumKit
              ? 10
              : channels[melodicChannel++ % channels.length],
          clips: clips,
        ),
      );
    }
    return buildStandardMidiFile(
      tracks,
      bpm: _tempo,
      numerator: _timeSignatureNumerator,
      denominator: _timeSignatureDenominator,
    );
  }

  bool _isMidiExportDrumKit(String instrumentId) {
    final spec = _findInstrumentSpecById(instrumentId);
    return spec?['category'] == 'drum' ||
        instrumentId == 'mixroom.drum_808_starter' ||
        instrumentId.contains('drum_kit') ||
        instrumentId == 'sfz.fischer.tr_808';
  }

  Future<bool> _saveMidiExport(Uint8List bytes, String name) async {
    if (Platform.isAndroid || Platform.isIOS) {
      final directory = await (await getTemporaryDirectory()).createTemp(
        'mixroom-midi-',
      );
      try {
        final source = await File(p.join(directory.path, name))
            .writeAsBytes(bytes, flush: true);
        if (!mounted || !_canExportMidiFile) return false;
        final saved = await _runFilePickerRequest(
          () => ExportSaveDialog.saveExportedFile(
            sourceFilePath: source.path,
            suggestedFileName: name,
            propagateFailure: true,
          ),
        );
        return saved != null && saved.isNotEmpty;
      } finally {
        await directory.delete(recursive: true);
      }
    }

    var path = await _runFilePickerRequest(
      () => FilePicker.platform.saveFile(
        dialogTitle: 'Export MIDI file',
        fileName: name,
        type: FileType.custom,
        allowedExtensions: midiFileExtensions,
        lockParentWindow: true,
      ),
    );
    if (path == null || path.isEmpty || !mounted || !_canExportMidiFile) {
      return false;
    }
    if (p.extension(path).isEmpty) path = '$path.mid';
    if (!isStandardMidiPath(path)) {
      throw const MidiFileException('Use a .mid or .midi file name.');
    }
    final exists = await File(path).exists();
    if (!mounted || !_canExportMidiFile) return false;
    if (exists) {
      final confirmed = await showEditorGlassDialog<bool>(
        context: context,
        builder: (dialogContext) => buildMidiFileDialog(
          title: 'Replace MIDI file?',
          content: Text(p.basename(path!)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Replace'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || !_canExportMidiFile) return false;
    }
    await writeStandardMidiFile(path, bytes, overwrite: exists);
    return true;
  }
}
