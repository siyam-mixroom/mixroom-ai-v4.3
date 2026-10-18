import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

enum ProjectCommentsLoadSource { missing, primary, recovery }

class ProjectCommentsLoadResult {
  const ProjectCommentsLoadResult({
    required this.source,
    this.state,
    this.error,
  });
  final ProjectCommentsLoadSource source;
  final ProjectCommentsState? state;

  /// The primary failure, retained for a comment-specific recovery notice.
  final Object? error;
  bool get needsRecovery => source == ProjectCommentsLoadSource.recovery;
}

class ProjectCommentsRecoveryRequired implements Exception {
  const ProjectCommentsRecoveryRequired();

  @override
  String toString() => 'Review and restore recovered comments before editing.';
}

/// Local persistence only: no auth, music save, network, or audio dependency.
/// Callers supply an existing project directory (or, later, canonical store).
class ProjectCommentsStore {
  const ProjectCommentsStore({this.requireWrite});

  static const fileName = 'comments.json';
  static const recoveryFileName = 'comments.json.recovery';
  final void Function()? requireWrite;

  Future<ProjectCommentsLoadResult> load(Directory directory) =>
      ProjectFileOperations.exclusive(directory, () => _load(directory));

  /// Read an atomic file snapshot for copy/export, which may already own the
  /// project lock. This never repairs files or waits on that same lock again.
  Future<ProjectCommentsLoadResult> readSnapshot(Directory directory) =>
      _load(directory);

  /// Read/modify/write in one shared project lock, including device state.
  /// The callback must be synchronous and must not reenter this store.
  Future<ProjectCommentsState> update(
    Directory directory,
    ProjectCommentsState Function(ProjectCommentsState? current) change, {
    Future<void> Function()? beforeChange,
  }) => ProjectFileOperations.exclusive(directory, () async {
    requireWrite?.call();
    // Reserve the existing write order before asynchronous local preparation.
    // This hook must not reenter the store or perform network work.
    if (beforeChange != null) {
      await beforeChange();
      requireWrite?.call();
    }
    final loaded = await _load(directory);
    if (loaded.needsRecovery) throw const ProjectCommentsRecoveryRequired();
    final next = change(loaded.state);
    if (loaded.state != null &&
        next.document.documentId != loaded.state!.document.documentId) {
      throw StateError('An existing comment document keeps its identity.');
    }
    final encoded = await compute(_encode, next);
    // Keep a valid recovery snapshot before replacing the primary, including
    // the first save. Recovery still requires explicit review after a failed
    // first commit; it is not an acknowledgement that posting succeeded.
    await _writeAndReplace(
      directory,
      recoveryFileName,
      loaded.state == null ? encoded : await compute(_encode, loaded.state!),
    );
    await _writeAndReplace(directory, fileName, encoded);
    return next;
  });

  /// Recovery is explicit. Preserve damaged primary bytes for inspection.
  /// Unsupported versions are never replaced by an older recovery snapshot.
  Future<ProjectCommentsState> restoreRecovery(Directory directory) =>
      ProjectFileOperations.exclusive(directory, () async {
        requireWrite?.call();
        final loaded = await _load(directory);
        if (!loaded.needsRecovery || loaded.state == null) {
          throw StateError('No recoverable comment snapshot was selected.');
        }
        final encoded = await compute(_encode, loaded.state!);
        // A recovered temp becomes the primary below. Retain a separate valid
        // snapshot first so recovery itself does not consume the only backup.
        await _writeAndReplace(directory, recoveryFileName, encoded);
        final primary = File(p.join(directory.path, fileName));
        if (await FileSystemEntity.type(primary.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          requireWrite?.call();
          await primary.rename('${primary.path}.damaged-${const Uuid().v4()}');
        }
        await _writeAndReplace(directory, fileName, encoded);
        return loaded.state!;
      });

  Future<ProjectCommentsLoadResult> _load(Directory directory) async {
    final primary = File(p.join(directory.path, fileName));
    Object? primaryError;
    try {
      final state = await _readIfPresent(primary);
      if (state != null) {
        return ProjectCommentsLoadResult(
          source: ProjectCommentsLoadSource.primary,
          state: state,
        );
      }
    } on UnsupportedProjectCommentsVersion {
      rethrow;
    } on FormatException catch (error) {
      primaryError = error;
    }

    // Prefer the retained recovery snapshot over a temp. Both require review;
    // an interrupted write is never silently acknowledged as a saved post.
    for (final name in [recoveryFileName, '$fileName.tmp']) {
      try {
        final state = await _readIfPresent(File(p.join(directory.path, name)));
        if (state != null) {
          return ProjectCommentsLoadResult(
            source: ProjectCommentsLoadSource.recovery,
            state: state,
            error: primaryError,
          );
        }
      } on UnsupportedProjectCommentsVersion {
        rethrow;
      } on FormatException catch (error) {
        primaryError ??= error;
      }
    }
    if (primaryError != null) throw primaryError;
    return const ProjectCommentsLoadResult(
      source: ProjectCommentsLoadSource.missing,
    );
  }

  Future<ProjectCommentsState?> _readIfPresent(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) {
      throw const FormatException('Comment storage must be a regular file.');
    }
    // Bound reads, including files changed by another process while reading.
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      if (bytes.length + chunk.length > ProjectCommentLimits.fileBytes) {
        throw const FormatException('Comments file exceeds its storage limit.');
      }
      bytes.add(chunk);
    }
    return compute(_decode, bytes.takeBytes());
  }

  Future<void> _writeAndReplace(
    Directory directory,
    String name,
    String encoded,
  ) async {
    final target = File(p.join(directory.path, name));
    final temp = File('${target.path}.tmp');
    final type = await FileSystemEntity.type(temp.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const FormatException('Comment temporary storage is not a file.');
    }
    requireWrite?.call();
    await temp.writeAsString(encoded, flush: true);
    requireWrite?.call();
    // Rename replaces an existing file. Never delete a primary to retry a
    // failed rename: a failed write must leave the committed state intact.
    await temp.rename(target.path);
  }
}

ProjectCommentsState _decode(Uint8List bytes) {
  final json = jsonDecode(utf8.decode(bytes));
  if (json is! Map<String, Object?>) {
    throw const FormatException('Comments must decode to a JSON object.');
  }
  return ProjectCommentsState.fromJson(json);
}

String _encode(ProjectCommentsState state) {
  final encoded = jsonEncode(state.toJson());
  if (utf8.encode(encoded).length > ProjectCommentLimits.fileBytes) {
    throw const FormatException('Comments file exceeds its storage limit.');
  }
  return encoded;
}
