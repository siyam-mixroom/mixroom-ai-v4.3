part of 'audio_editor.dart';

// This export is reachable only from the disposable-project evaluation bridge.
// The existing live audio-query and isolated MIDI trial limits still apply.
extension on _AudioEditorScreenState2 {
  Future<void> _captureComposerSongEvidence(
    Directory output,
    bool Function() cancelled,
  ) async {
    const sampleRate = 48000;
    const bitDepth = 16;
    final clock = Stopwatch()..start();
    void checkAvailable() {
      if (cancelled()) throw StateError('composer_render_cancelled');
      if (clock.elapsed >= const Duration(minutes: 3)) {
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
        final result = await JuceAudioEngine.exportMix(
          file.path,
          sampleRate: sampleRate,
          wavBitDepth: bitDepth,
          wavDithering: false,
          clipSnapshotJson: snapshot,
          audibleClipIds: audible,
          bypassMasterProcessing: !isMaster,
          bypassGroupProcessing: kind == 'track',
        );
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
