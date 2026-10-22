import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// One account/canonical namespace, outside every replaceable project folder.
/// Read views are route-scoped: a restricted Frozen read must not replace the
/// cached Original view. These snapshots contain no writable sync outbox.
/// A small device preference maps a previously verified route to that cache.
/// It is a cache locator, never permission or a serialized DAW role.
class ProjectCommentsCloudReader {
  ProjectCommentsCloudReader({
    required this.library,
    required this.operation,
    required CloudProjectCommentsTarget target,
    required this.service,
    // Keep the existing public named argument while allowing verified retargeting.
    // ignore: prefer_initializing_formals
  }) : _target = target;

  final Directory library;
  final CloudDownloadOperation operation;
  CloudProjectCommentsTarget _target;
  CloudProjectCommentsTarget get target => _target;
  final ProjectCommentsService service;
  CloudProjectCommentsBinding? _binding;
  CloudProjectCommentsBinding? get binding => _binding;
  Map<String, Map<String, Object?>> _authorProfiles = const {};
  Map<String, Map<String, Object?>> get authorProfiles {
    try { operation.check(); return _authorProfiles; } catch (_) { return const {}; }
  }
  bool _canPost = false, _canReply = false, _canResolve = false;
  bool _canEdit = false, _canDelete = false, _canMoveThread = false;
  bool _canModerate = false, _canDeleteThread = false;
  bool _canImport = false;
  bool get canCreate => service.createThreadsEnabled && _canPost;
  bool get canReply => service.repliesEnabled && _canReply;
  bool get canResolve => service.resolutionEnabled && _canResolve;
  bool get canMoveThread => service.messageChangesEnabled && _canMoveThread;
  bool get canEdit => service.messageChangesEnabled && _canEdit;
  bool get canDelete => service.messageChangesEnabled && _canDelete;
  bool get canModerate => service.messageChangesEnabled && _canModerate;
  bool get canDeleteThread => service.messageChangesEnabled && _canDeleteThread;
  bool get canImport => service.historyImportsEnabled && _canImport;
  static const _equality = DeepCollectionEquality();

  /// An acknowledged Owner conversion can add sharing to the same canonical
  /// project. Keep this open snapshot and cached capabilities; every outgoing
  /// command still has normal backend authorization. No incoming read occurs.
  Future<void> acknowledgeOwnerAssociation(
    Map<String, dynamic> project,
    CloudProjectAccessItem publication,
  ) async {
    operation.check();
    final old = _binding;
    if (old == null ||
        old.ownerId != operation.accountId ||
        publication.ownerUserId != operation.accountId ||
        publication.projectId != target.projectId ||
        old.canonicalProjectId != publication.projectId ||
        publication.workspaceId.isNotEmpty ||
        publication.organizationId.isNotEmpty ||
        old.scope == 'shared' ||
        publication.groupId.isEmpty) {
      return;
    }
    final next = CloudProjectCommentsBinding.fromJson({
      ...old.toJson(),
      'scope': 'shared',
      'group_id': publication.groupId,
    });
    final nextTarget = CloudProjectCommentsTarget.fromProject(
      project,
      accountId: operation.accountId,
    );
    nextTarget.validate(next, operation.accountId);
    final prefs = await SharedPreferences.getInstance();
    operation.check();
    if (!await prefs.setString(_referenceKey, jsonEncode(next.toJson()))) {
      throw const FileSystemException(
        'Comment association could not be saved.',
      );
    }
    operation.check();
    _target = nextTarget;
    _binding = next;
  }

  String get _referenceKey =>
      'project_comments_binding_v1_${_hash(jsonEncode([operation.accountId, target.projectId]))}';

  Directory canonicalDirectoryFor(CloudProjectCommentsBinding binding) =>
      Directory(
        p.join(
          library.path,
          '.project_comments_v1',
          _hash(operation.accountId),
          _hash('mixroom:project-comments:v1:${binding.canonicalProjectId}'),
        ),
      );

  Directory directoryFor(CloudProjectCommentsBinding binding) => Directory(
    p.join(
      canonicalDirectoryFor(binding).path,
      'views',
      _hash(target.projectId),
    ),
  );

  ProjectCommentsStore get _store =>
      ProjectCommentsStore(requireWrite: operation.check);

  Future<ProjectCommentsLoadResult> loadCached() async {
    operation.check();
    final prefs = await SharedPreferences.getInstance();
    operation.check();
    final reference = prefs.getString(_referenceKey);
    if (reference == null) {
      return const ProjectCommentsLoadResult(
        source: ProjectCommentsLoadSource.missing,
      );
    }
    if (reference.length > 8192) {
      throw const FormatException('Invalid comment cache reference.');
    }
    final json = jsonDecode(reference);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid comment cache reference.');
    }
    final binding = CloudProjectCommentsBinding.fromJson(json);
    if (binding.accountId != operation.accountId ||
        binding.projectId != target.projectId) {
      throw const FormatException('Invalid comment cache reference.');
    }
    _binding = binding;
    try {
      target.validate(binding, operation.accountId);
    } on FormatException {
      // Opening metadata can advance (for example personal -> shared). Do not
      // display a mismatched cached view or let it block a fresh authorized read.
      // Keep the previous canonical identity guard for that read's commit.
      return const ProjectCommentsLoadResult(
        source: ProjectCommentsLoadSource.missing,
      );
    }
    await _checkDirectory(binding, create: false);
    final loaded = await _store.load(directoryFor(binding));
    operation.check();
    if (loaded.state == null) return loaded;
    _validateState(loaded.state!, binding);
    _canPost = loaded.state!.device['canPostComments'] == true;
    _canReply = loaded.state!.device['canReplyComments'] == true;
    _canResolve = loaded.state!.device['canResolveComments'] == true;
    _canEdit = loaded.state!.device['canEditComments'] == true;
    _canMoveThread = loaded.state!.device['canMoveThread'] == true;
    _canDelete = loaded.state!.device['canDeleteComments'] == true;
    _canModerate = loaded.state!.device['canModerateComments'] == true;
    _canDeleteThread = loaded.state!.device['canDeleteThread'] == true;
    _canImport = loaded.state!.device['canImportComments'] == true;
    // Current access to another member is established by the next server read,
    // not inferred from a prior, possibly broader, family snapshot.
    final state = ProjectCommentsState(
      document: loaded.state!.document.withThreads(
        loaded.state!.document.threads
            .where((thread) => thread.memberRef == target.projectId)
            .toList(),
      ),
      device: loaded.state!.device,
    );
    return ProjectCommentsLoadResult(
      source: loaded.source,
      state: state,
      error: loaded.error,
    );
  }

  Future<ProjectCommentsState> fetchAndCache() async {
    final snapshot = await service.read(operation, target);
    operation.check();
    final binding = snapshot.binding;
    final old = _binding;
    if (old != null &&
        !_equality.equals(old.canonicalIdentity, binding.canonicalIdentity)) {
      throw const FormatException('The discussion binding changed.');
    }
    await _checkDirectory(binding, create: true);
    final next = await _store.update(directoryFor(binding), (current) {
      operation.check();
      if (current != null) {
        _validateState(current, binding);
        final revision = current.device['lastFetchedRevision'];
        if (revision is! int || revision > snapshot.revision) {
          throw const ProjectCommentsCloudException('COMMENT_SNAPSHOT_CHANGED');
        }
        final pending = current.device['pendingOperations'];
        if (pending != null && (pending is! List || pending.isNotEmpty)) {
          throw const ProjectCommentsCloudException('COMMENTS_PENDING_WORK');
        }
      }
      return ProjectCommentsState(
        document: snapshot.document.withThreads(
          snapshot.document.threads
              .where((thread) => thread.memberRef == target.projectId)
              .toList(),
        ),
        device: {
          ...?current?.device,
          'cloudIdentity': binding.canonicalIdentity,
          'lastFetchedRevision': snapshot.revision,
          'lastFetchAt': DateTime.now().toUtc().toIso8601String(),
          'canPostComments': snapshot.canPost,
          'canReplyComments': snapshot.canReply,
          'canResolveComments': snapshot.canResolve,
          'canEditComments': snapshot.canEdit,
          'canMoveThread': snapshot.canMoveThread,
          'canDeleteComments': snapshot.canDelete,
          'canModerateComments': snapshot.canModerate,
          'canDeleteThread': snapshot.canDeleteThread,
          'canImportComments': snapshot.canImport,
        },
      );
    });
    operation.check();
    // The document commit is durable first. Interrupted reference bookkeeping
    // never replaces another identity or writes into a project cache.
    final prefs = await SharedPreferences.getInstance();
    operation.check();
    if (!await prefs.setString(_referenceKey, jsonEncode(binding.toJson()))) {
      throw const FileSystemException(
        'Comment cache reference could not be saved.',
      );
    }
    operation.check();
    _binding = binding;
    _canPost = snapshot.canPost;
    _authorProfiles = snapshot.authorProfiles;
    _canReply = snapshot.canReply;
    _canResolve = snapshot.canResolve;
    _canEdit = snapshot.canEdit;
    _canMoveThread = snapshot.canMoveThread;
    _canDelete = snapshot.canDelete;
    _canModerate = snapshot.canModerate;
    _canDeleteThread = snapshot.canDeleteThread;
    _canImport = snapshot.canImport;
    // Other members may appear in a fresh authorized response. Persist only
    // this member, avoiding broader offline access and whole-family duplicates.
    return ProjectCommentsState(
      document: snapshot.document,
      device: next.device,
    );
  }

  Future<ProjectCommentsState> restoreRecovery() async {
    final binding = _binding;
    if (binding == null) throw const ProjectCommentsRecoveryRequired();
    await _checkDirectory(binding, create: false);
    await _store.restoreRecovery(directoryFor(binding));
    return (await loadCached()).state!;
  }

  void _validateState(
    ProjectCommentsState state,
    CloudProjectCommentsBinding binding,
  ) {
    if (state.document.documentId != binding.documentId ||
        !_equality.equals(
          state.device['cloudIdentity'],
          binding.canonicalIdentity,
        )) {
      throw const FormatException(
        'Cached comments belong to another discussion.',
      );
    }
  }

  Future<void> _checkDirectory(
    CloudProjectCommentsBinding binding, {
    required bool create,
  }) async {
    final destination = directoryFor(binding);
    final canonical = canonicalDirectoryFor(binding);
    for (final directory in [
      Directory(p.join(library.path, '.project_comments_v1')),
      canonical.parent,
      canonical,
      destination.parent,
      destination,
    ]) {
      operation.check();
      final type = await FileSystemEntity.type(
        directory.path,
        followLinks: false,
      );
      operation.check();
      if (type == FileSystemEntityType.notFound) {
        if (!create) return;
        await directory.create();
      } else if (type != FileSystemEntityType.directory) {
        throw const FormatException(
          'Comment cache must use regular directories.',
        );
      }
    }
    operation.check();
  }

  void dispose() => operation.dispose();

  Future<void> prepareCanonicalDirectory() async {
    final binding = _binding;
    if (binding == null) {
      throw const FormatException('Comments need a verified binding.');
    }
    await _checkDirectory(binding, create: true);
  }
}

String _hash(String value) => sha256.convert(utf8.encode(value)).toString();
