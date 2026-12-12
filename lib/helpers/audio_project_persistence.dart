import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/midi_project_safety.dart';
import 'package:mixroom/helpers/midi_performance_import.dart';
import 'package:mixroom/helpers/cloud_publication_provenance.dart';

enum AudioProjectSaveMode { autosave, checkpoint }

enum AudioProjectLoadSource { primary, autosaveBackup, checkpointBackup }

class AudioProjectRecoverySnapshot {
  const AudioProjectRecoverySnapshot({
    required this.mode,
    required this.file,
    required this.modifiedAt,
  });

  final AudioProjectSaveMode mode;
  final File file;
  final DateTime modifiedAt;
}

class AudioProjectLoadResult {
  const AudioProjectLoadResult({
    required this.projectState,
    required this.source,
    required this.availableSnapshots,
    this.sourceFile,
    this.warningMessage,
  });

  final Map<String, dynamic> projectState;
  final AudioProjectLoadSource source;
  final List<AudioProjectRecoverySnapshot> availableSnapshots;
  final File? sourceFile;
  final String? warningMessage;

  bool get usedRecoveryBackup => source != AudioProjectLoadSource.primary;
}

abstract class AudioProjectPersistence {
  Future<AudioProjectLoadResult> loadProjectState(Directory projectDir);

  Future<void> saveProjectState({
    required Directory projectDir,
    required Map<String, dynamic> projectState,
    required AudioProjectSaveMode mode,
  });
}

class JsonAudioProjectPersistence implements AudioProjectPersistence {
  JsonAudioProjectPersistence({this.requireWrite});

  final void Function()? requireWrite;
  static const String _recoveryDirName = '.mixroom_recovery';
  static const int _autosaveHistoryLimit = 8;
  static const int _checkpointHistoryLimit = 6;

  @override
  Future<AudioProjectLoadResult> loadProjectState(Directory projectDir) async {
    final primaryFile = File(p.join(projectDir.path, 'project.json'));
    final snapshots = await _listRecoverySnapshots(projectDir);

    try {
      final decoded = await _readProjectFile(primaryFile);
      return AudioProjectLoadResult(
        projectState: decoded,
        source: AudioProjectLoadSource.primary,
        sourceFile: primaryFile,
        availableSnapshots: snapshots,
      );
    } catch (primaryError) {
      for (final fallback in snapshots) {
        try {
          final decoded = await _readProjectFile(fallback.file);
          return AudioProjectLoadResult(
            projectState: decoded,
            source: fallback.mode == AudioProjectSaveMode.autosave
                ? AudioProjectLoadSource.autosaveBackup
                : AudioProjectLoadSource.checkpointBackup,
            sourceFile: fallback.file,
            availableSnapshots: snapshots,
            warningMessage:
                'Recovered project from ${fallback.mode.name} backup after the primary project file could not be read.',
          );
        } catch (_) {
          continue;
        }
      }
      rethrow;
    }
  }

  @override
  Future<void> saveProjectState({
    required Directory projectDir,
    required Map<String, dynamic> projectState,
    required AudioProjectSaveMode mode,
  }) => ProjectFileOperations.exclusiveWrite(
    projectDir,
    () => _saveProjectState(
      projectDir: projectDir,
      projectState: projectState,
      mode: mode,
    ),
  );

  Future<void> _saveProjectState({
    required Directory projectDir,
    required Map<String, dynamic> projectState,
    required AudioProjectSaveMode mode,
  }) async {
    requireWrite?.call();
    final state = Map<String, dynamic>.from(projectState);
    final primary = File(p.join(projectDir.path, 'project.json'));
    Map? current;
    if (await primary.exists()) {
      try {
        final raw = jsonDecode(await primary.readAsString());
        if (raw is Map) current = raw;
      } on FormatException {
        // A valid backup can supply the committed MIDI revision below.
      }
    }
    if (current == null) {
      final snapshots = await _listRecoverySnapshots(projectDir);
      if (snapshots.isNotEmpty) {
        try {
          final recovered = (await loadProjectState(projectDir)).projectState;
          if (MidiProjectSafety.protects(recovered)) current = recovered;
        } on FormatException {
          // There is no valid JSON recovery candidate.
        }
      }
    }
    if (current != null) {
      // Editor snapshots must not discard the directory's library membership,
      // including local-only work that has never reached the cloud.
      final owner = current['libraryAccountId'] ?? current['cloudAccountId'];
      if (owner is String && owner.isNotEmpty) {
        state['libraryAccountId'] = owner;
      }
      preserveCloudPublication(state, current);
    }
    final revision = MidiProjectSafety.advanceEditorRevision(state, current);
    if (revision != null) {
      state[MidiProjectSafety.revisionKey] = revision;
      if (state[MidiPerformanceImport.projectKey] == null) {
        state.remove(MidiPerformanceImport.projectKey);
      }
    }
    final target = primary;
    final temp = File('${target.path}.tmp');
    final encoded = await compute<Map<String, dynamic>, String>(
      _encodeProjectState,
      state,
      debugLabel: switch (mode) {
        AudioProjectSaveMode.autosave => 'project-autosave-json-encode',
        AudioProjectSaveMode.checkpoint => 'project-checkpoint-json-encode',
      },
    );

    requireWrite?.call();
    await temp.writeAsString(encoded, flush: true);
    await ProjectFileOperations.replaceFile(temp, target, requireWrite: requireWrite);
    if (revision != null) projectState[MidiProjectSafety.revisionKey] = revision;
    await _writeRecoverySnapshot(
      projectDir: projectDir,
      encodedProjectState: encoded,
      mode: mode,
    );
  }

  Future<Map<String, dynamic>> _readProjectFile(File file) async {
    final encoded = await file.readAsString();
    return compute<String, Map<String, dynamic>>(
      _decodeProjectState,
      encoded,
      debugLabel: 'project-json-decode',
    );
  }

  /// Folder that holds every recovery snapshot of [projectDir].
  static Directory recoveryDirectoryFor(Directory projectDir) {
    return Directory(p.join(projectDir.path, _recoveryDirName));
  }

  Directory _recoveryDir(Directory projectDir, AudioProjectSaveMode mode) {
    return Directory(p.join(recoveryDirectoryFor(projectDir).path, mode.name));
  }

  Future<List<AudioProjectRecoverySnapshot>> _listRecoverySnapshots(
    Directory projectDir,
  ) async {
    final snapshots = <AudioProjectRecoverySnapshot>[];
    if (await projectDir.exists()) {
      await for (final entry in projectDir.list(followLinks: false)) {
        if (entry is File &&
            p.basename(entry.path).startsWith('project.json.replace-backup-')) {
          snapshots.add(AudioProjectRecoverySnapshot(
            mode: AudioProjectSaveMode.checkpoint,
            file: entry,
            modifiedAt: (await entry.stat()).modified,
          ));
        }
      }
    }
    for (final mode in AudioProjectSaveMode.values) {
      final dir = _recoveryDir(projectDir, mode);
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File || !entity.path.toLowerCase().endsWith('.json')) {
          continue;
        }
        final stat = await entity.stat();
        snapshots.add(
          AudioProjectRecoverySnapshot(
            mode: mode,
            file: entity,
            modifiedAt: stat.modified,
          ),
        );
      }
    }
    snapshots.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return snapshots;
  }

  Future<void> _writeRecoverySnapshot({
    required Directory projectDir,
    required String encodedProjectState,
    required AudioProjectSaveMode mode,
  }) async {
    requireWrite?.call();
    final dir = _recoveryDir(projectDir, mode);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final file = File(
      p.join(
        dir.path,
        '${DateTime.now().millisecondsSinceEpoch}_${mode.name}.json',
      ),
    );
    requireWrite?.call();
    await file.writeAsString(encodedProjectState, flush: true);
    await _trimRecoverySnapshots(projectDir, mode);
  }

  Future<void> _trimRecoverySnapshots(
    Directory projectDir,
    AudioProjectSaveMode mode,
  ) async {
    final dir = _recoveryDir(projectDir, mode);
    if (!await dir.exists()) return;
    final files = await dir
        .list(followLinks: false)
        .where((entity) => entity is File)
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.toLowerCase().compareTo(a.path.toLowerCase()));
    final maxCount = switch (mode) {
      AudioProjectSaveMode.autosave => _autosaveHistoryLimit,
      AudioProjectSaveMode.checkpoint => _checkpointHistoryLimit,
    };
    for (var i = maxCount; i < files.length; i++) {
      requireWrite?.call();
      try {
        await files[i].delete();
      } catch (_) {}
    }
  }
}

class AutosaveCoordinator {
  final Future<void> Function() performSave;
  final void Function(Object error, StackTrace stackTrace)? onError;
  final bool Function()? canSave;

  Timer? _timer;
  bool _dirty = false;
  bool _inFlight = false;
  bool _suspended = false;
  Completer<void>? _activeSaveCompleter;

  AutosaveCoordinator({required this.performSave, this.onError, this.canSave});

  bool get isDirty => _dirty;
  bool get isInFlight => _inFlight;

  void markDirty() {
    if (canSave?.call() == false) return;
    _dirty = true;
  }

  void clearDirty() {
    _dirty = false;
    _timer?.cancel();
    _timer = null;
  }

  void schedule({Duration debounce = const Duration(seconds: 1)}) {
    if (canSave?.call() == false) return;
    _dirty = true;
    _timer?.cancel();
    if (_suspended) return;
    _timer = Timer(debounce, () {
      _timer = null;
      unawaited(flush());
    });
  }

  /// A directory move must not start another save at the old path. Edits made
  /// while suspended remain dirty and are saved at the new path on resume.
  void suspend() {
    _suspended = true;
    _timer?.cancel();
    _timer = null;
  }

  void resume() {
    _suspended = false;
    if (_dirty) schedule();
  }

  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;

    while (true) {
      if (_suspended) return;
      if (_inFlight) {
        final activeSaveCompleter = _activeSaveCompleter;
        if (activeSaveCompleter != null) {
          await activeSaveCompleter.future;
          continue;
        }
      }

      if (canSave?.call() == false) {
        clearDirty();
        return;
      }
      if (!_dirty) {
        return;
      }

      _dirty = false;
      _inFlight = true;
      final saveCompleter = Completer<void>();
      _activeSaveCompleter = saveCompleter;
      try {
        await performSave();
      } catch (error, stackTrace) {
        _dirty = canSave?.call() != false;
        onError?.call(error, stackTrace);
        return;
      } finally {
        _inFlight = false;
        final activeSaveCompleter = _activeSaveCompleter;
        _activeSaveCompleter = null;
        activeSaveCompleter?.complete();
      }
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

String _encodeProjectState(Map<String, dynamic> projectState) {
  return jsonEncode(projectState);
}

Map<String, dynamic> _decodeProjectState(String encoded) {
  final decoded = jsonDecode(encoded);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Project state must decode to a JSON object.');
  }
  return decoded;
}
