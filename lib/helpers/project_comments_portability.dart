import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// A frozen readable view for a particular source, never a live cloud binding.
/// A null document explicitly means no readable discussion; do not fall back to
/// a downloaded sidecar. The caller owns the session for the whole operation.
class ProjectCommentsPortableSnapshot {
  const ProjectCommentsPortableSnapshot({
    required this.source,
    required this.document,
    required this.requireCurrent,
    this.sourceBinding = const {},
  });
  final Directory source;
  final ProjectCommentsDocument? document;
  final void Function() requireCurrent;
  final Map<String, String> sourceBinding;

  void validateProject(Map<String, dynamic> project) {
    final actual = projectCommentsSourceBinding(project);
    if (sourceBinding.entries.any((e) => actual[e.key] != e.value)) {
      throw StateError(
        'The project binding changed during export. Reopen it and try again.',
      );
    }
  }

  void validateFor(Directory directory) {
    requireCurrent();
    if (!p.equals(source.absolute.path, directory.absolute.path)) {
      throw StateError('The comment snapshot belongs to another project.');
    }
  }
}

Map<String, String> projectCommentsSourceBinding(
  Map<String, dynamic> project,
) => Map.unmodifiable({
  for (final key in [
    'projectId',
    'cloudAccountId',
    'cloudProjectId',
    'cloudGroupId',
    'cloudWorkspaceId',
    'cloudOrganizationId',
  ])
    key:
        (project[key] ??
                switch (key) {
                  'projectId' => project['project_id'],
                  'cloudProjectId' => project['cloud_project_id'],
                  'cloudWorkspaceId' => project['cloud_workspace_id'],
                  'cloudOrganizationId' => project['cloud_organization_id'],
                  _ => null,
                } ??
                '')
            .toString(),
});

/// A different family member can reuse clip/lane IDs. Preserve its discussion
/// in detached files without pretending that this member contains its target.
ProjectCommentsDocument portableProjectCommentsForMember(
  ProjectCommentsDocument source,
  String member,
) => source.withThreads(
  source.threads
      .map(
        (thread) => thread.memberRef != null && thread.memberRef != member
            ? ProjectCommentThread.fromJson({
                ...thread.toJson(),
                'locationUnavailable': true,
              })
            : thread,
      )
      .toList(),
);

ProjectCommentsDocument independentProjectComments(
  ProjectCommentsDocument source,
) {
  return ProjectCommentsDocument.fromJson({
    ...source.toJson(),
    'documentId': const Uuid().v4(),
    'originDocumentId':
        source.toJson()['originDocumentId'] ?? source.documentId,
    'threads': source.threads
        .map(
          (thread) => {
            ...thread.toJson(),
            'id': const Uuid().v4(),
            'originThreadId': thread.toJson()['originThreadId'] ?? thread.id,
            if (thread.toJson()['resolvedBy'] != null)
              'resolutionProvenance': 'imported',
            'messages': thread.messages
                .map(
                  (message) => {
                    ...message.toJson(),
                    'id': const Uuid().v4(),
                    'provenance': 'imported',
                    'originMessageId':
                        message.toJson()['originMessageId'] ?? message.id,
                  },
                )
                .toList(),
          },
        )
        .toList(),
  });
}

/// Materialize portable discussion, never copy private drafts/recovery files.
/// Corruption must be resolved explicitly rather than silently omitting comments.
Future<void> copyPortableProjectComments({
  required Directory source,
  required Directory destination,
  bool independent = false,
  bool localHistorySource = true,
  ProjectCommentsPortableSnapshot? snapshot,
}) async {
  snapshot?.validateFor(source);
  ProjectCommentsDocument? document;
  if (snapshot != null) {
    document = snapshot.document;
  } else {
    final loaded = await const ProjectCommentsStore().readSnapshot(source);
    if (loaded.needsRecovery) throw const ProjectCommentsRecoveryRequired();
    document = loaded.state?.document;
  }
  if (document == null) return;
  final encoded = await compute(_portableCommentsJson, {
    'document': document.toJson(),
    'independent': independent,
    'localHistorySource': localHistorySource,
  });
  snapshot?.validateFor(source);
  await File(p.join(destination.path, ProjectCommentsStore.fileName))
      .writeAsString(encoded, flush: true);
}

/// Invalid/unsupported annotations remain recoverable without rejecting music.
Future<void> importProjectComments({
  required Directory source,
  required Directory destination,
  required bool independent,
  bool localHistorySource = true,
}) async {
  await _restoreBundledComments(source);
  try {
    await copyPortableProjectComments(
      source: source,
      destination: destination,
      independent: independent,
      localHistorySource: localHistorySource,
    );
  } catch (error) {
    if (error is! FormatException &&
        error is! UnsupportedProjectCommentsVersion &&
        error is! ProjectCommentsRecoveryRequired &&
        error is! StackOverflowError) {
      rethrow;
    }
    // Untrusted recursive annotations can exceed the model decoder's stack.
    // Preserve their bytes just like other unreadable discussion documents.
    await File(p.join(source.path, ProjectCommentsStore.fileName))
        .copy(p.join(destination.path, ProjectCommentsStore.fileName));
  }
}

/// Materialize only in import staging. Earlier root-sidecar bundles keep their
/// existing precedence, including when their annotations need recovery.
Future<void> _restoreBundledComments(Directory source) async {
  final comments = File(p.join(source.path, ProjectCommentsStore.fileName));
  if (await comments.exists()) return;
  final metadata = File(p.join(source.path, 'meta.json'));
  if (!await metadata.exists()) return;
  String? encoded;
  try {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in metadata.openRead()) {
      if (bytes.length + chunk.length >
          ProjectCommentLimits.documentBytes + 64 * 1024) {
        throw const FormatException('Comments bundle metadata is too large.');
      }
      bytes.add(chunk);
    }
    encoded = await compute(_bundledComments, bytes.takeBytes());
  } on FormatException {
    // Preserve unreadable input through the same path as a damaged sidecar.
    // Music can still import; comment editing remains blocked until recovery.
    await metadata.copy(comments.path);
    return;
  }
  if (encoded != null) {
    await comments.writeAsString(encoded, flush: true);
  }
}

String? _bundledComments(Uint8List bytes) {
  try {
    final meta = jsonDecode(utf8.decode(bytes));
    if (meta is! Map) {
      throw const FormatException('Invalid comments bundle metadata.');
    }
    // Presence is intentional: null/unsupported values must not become an empty
    // discussion or bypass the existing recoverable annotation import behavior.
    if (!meta.containsKey('projectComments')) return null;
    return jsonEncode(meta['projectComments']);
  } on JsonUnsupportedObjectError {
    // Decoding a syntactically valid number such as 1e999 can produce Infinity.
    // Keep it as recoverable annotation input rather than rejecting the music.
    throw const FormatException('Invalid comments bundle metadata value.');
  } on StackOverflowError {
    throw const FormatException(
      'Comments bundle metadata is too deeply nested.',
    );
  }
}

String _portableCommentsJson(Map<String, Object?> input) {
  final source = ProjectCommentsDocument.fromJson(
    input['document'] as Map<String, Object?>,
  );
  final document = source.withThreads(
    source.threads
        .map(
          (thread) => ProjectCommentThread.fromJson({
            ...thread.toJson(),
            'messages': [
              for (final message in thread.messages)
                {
                  ...message.toJson(),
                  'authorDisplaySnapshot': portableCommentDisplaySnapshot(
                    message.authorDisplaySnapshot,
                  ),
                },
            ],
          }),
        )
        .toList(),
  );
  final independent = input['independent'] == true;
  return jsonEncode(
    ProjectCommentsState(
      document: independent ? independentProjectComments(document) : document,
      // A new local discussion may later be published by its verified owner.
      // This is newly created device state, never inherited bundle metadata.
      device: independent && input['localHistorySource'] == true
          ? const {'localHistorySource': true}
          : const {},
    ).toJson(),
  );
}

/// Public photo references may travel; authenticated/expiring URLs may not.
Map<String, Object?> portableCommentDisplaySnapshot(
  Map<String, Object?> source,
) {
  final result = {...source};
  final raw = result['avatarUrl'];
  final uri = raw is String ? Uri.tryParse(raw) : null;
  if (uri == null ||
      !const {'https', 'http'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      raw is! String ||
      raw.length > 2048 ||
      RegExp(r'\s').hasMatch(raw)) {
    result.remove('avatarUrl');
  }
  return result;
}
