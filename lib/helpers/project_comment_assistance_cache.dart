import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:path/path.dart' as p;

enum CommentAssistanceCacheStatus { hit, missing, stale, unavailable }

class CommentAssistanceCacheLookup {
  const CommentAssistanceCacheLookup(this.status, [this.result]);
  final CommentAssistanceCacheStatus status;
  final CommentAssistanceResult? result;
}

/// Optional private answers, isolated from human discussion, journals and drafts.
/// The original account/scope never changes, including while an accepted save
/// finishes after the assistance surface or editor closes.
class ProjectCommentAssistanceCache {
  ProjectCommentAssistanceCache.local({
    required Directory library,
    required String accountId,
    required String projectId,
    required String documentId,
    bool translations = false,
  }) : this._(
         library,
         {
           'account': accountId,
           'kind': 'local',
           'project': projectId,
           'document': documentId,
           if (translations) 'task': 'translate',
         },
         [
           '.project_comments_v1',
           _hash(accountId),
           translations ? 'local-translations' : 'local-assistance',
           _hash(jsonEncode([projectId, documentId])),
         ],
       );

  factory ProjectCommentAssistanceCache.cloud(
    ProjectCommentsCloudReader reader, {
    bool translations = false,
  }) {
    reader.operation.check();
    final binding = reader.binding;
    if (binding == null) throw const FormatException('No verified discussion.');
    reader.target.validate(binding, reader.operation.accountId);
    return ProjectCommentAssistanceCache._(
      reader.library,
      {
        'account': reader.operation.accountId,
        'kind': 'cloud',
        'canonical': binding.canonicalProjectId,
        'member': reader.target.projectId,
        'document': binding.documentId,
        ...binding.canonicalIdentity.map(
          (key, value) => MapEntry(key, value as String),
        ),
        if (translations) 'task': 'translate',
      },
      [
        '.project_comments_v1',
        _hash(reader.operation.accountId),
        p.basename(reader.canonicalDirectoryFor(binding).path),
        translations ? 'translations' : 'assistance',
        _hash(reader.target.projectId),
      ],
    );
  }

  ProjectCommentAssistanceCache._(
    this._library,
    Map<String, String> identity,
    List<String> segments,
  ) : _identity = Map.unmodifiable(identity),
      _segments = List.unmodifiable(segments) {
    if (identity.values.any((s) => s.isEmpty)) {
      throw const FormatException('Invalid assistance cache identity.');
    }
  }

  static const maxEntries = 32, maxBytes = 256 * 1024;
  static const _version = 1;
  static const _equality = DeepCollectionEquality();
  final Directory _library;
  final Map<String, String> _identity;
  final List<String> _segments;
  Directory get directory =>
      Directory(p.joinAll([_library.path, ..._segments]));

  // Include directory preparation in operation ordering. A quick reopening
  // must wait for an accepted save, including its first directory creation.
  // This key creates no file; the store keeps its own atomic file transaction.
  Future<T> _ordered<T>(Future<T> Function() action) =>
      ProjectFileOperations.exclusive(
        Directory(p.join(directory.path, '.cache-operation')),
        action,
      );

  Future<CommentAssistanceCacheLookup> lookup(
    CommentAssistanceRequest request,
    CommentAssistanceOperation operation,
  ) => _ordered(() => _lookup(request, operation));

  Future<CommentAssistanceCacheLookup> _lookup(
    CommentAssistanceRequest request,
    CommentAssistanceOperation operation,
  ) async {
    void check() {
      operation.check();
      _checkRequest(request, operation.auth);
    }

    try {
      check();
      if (!await _directories(check, create: false)) {
        check();
        return const CommentAssistanceCacheLookup(
          CommentAssistanceCacheStatus.missing,
        );
      }
      final loaded = await const ProjectCommentsStore().load(directory);
      check();
      final state = loaded.state;
      if (state == null) {
        return const CommentAssistanceCacheLookup(
          CommentAssistanceCacheStatus.missing,
        );
      }
      final entries = _entries(state);
      final entry = entries.where((e) => _sameSource(e, request)).firstOrNull;
      if (entry == null) {
        return const CommentAssistanceCacheLookup(
          CommentAssistanceCacheStatus.missing,
        );
      }
      if (entry['fingerprint'] != request.persistenceFingerprint) {
        return const CommentAssistanceCacheLookup(
          CommentAssistanceCacheStatus.stale,
        );
      }
      return CommentAssistanceCacheLookup(
        CommentAssistanceCacheStatus.hit,
        CommentAssistanceResult(
          requestId: entry['requestId'] as String,
          sourceFingerprint: request.sourceFingerprint,
          text: entry['text'] as String,
        ),
      );
    } catch (_) {
      // Cancellation is not a cache miss and must never trigger generation.
      operation.check();
      return const CommentAssistanceCacheLookup(
        CommentAssistanceCacheStatus.unavailable,
      );
    }
  }

  Future<bool> save(
    CommentAssistanceRequest request,
    CommentAssistanceResult result,
    AuthService auth,
  ) {
    final operation = CloudDownloadOperation(auth);
    return _ordered(() => _save(request, result, auth, operation));
  }

  Future<bool> _save(
    CommentAssistanceRequest request,
    CommentAssistanceResult result,
    AuthService auth,
    CloudDownloadOperation operation,
  ) async {
    void check() {
      operation.check();
      _checkRequest(request, auth);
    }

    try {
      check();
      if (result.sourceFingerprint != request.sourceFingerprint ||
          result.requestId != request.requestId) {
        throw const FormatException('Suggestion does not match its request.');
      }
      validateCommentAssistanceText(result.text);
      final source = request.toJson()['source'] as Map;
      final entry = <String, Object?>{
        'threadId': source['thread_id'],
        'messageId': source['message_id'],
        'language': request.toJson()['output_language'],
        'fingerprint': request.persistenceFingerprint,
        'requestId': result.requestId,
        'generatedAt': DateTime.now().toUtc().toIso8601String(),
        'text': result.text,
      };
      await _directories(check, create: true);
      check();
      await ProjectCommentsStore(requireWrite: check).update(directory, (
        current,
      ) {
        check();
        final old = current == null
            ? <Map<String, Object?>>[]
            : _entries(current);
        final repeated = old
            .where((e) => e['requestId'] == result.requestId)
            .firstOrNull;
        if (repeated != null) {
          if (repeated['fingerprint'] != entry['fingerprint'] ||
              repeated['text'] != result.text) {
            throw const FormatException('Saved request identity was reused.');
          }
          return current!;
        }
        final entries = [...old.where((e) => !_sameSource(e, request)), entry];
        entries.sort((a, b) {
          final time = DateTime.parse(a['generatedAt'] as String)
              .compareTo(DateTime.parse(b['generatedAt'] as String));
          return time != 0
              ? time
              : (a['requestId'] as String).compareTo(b['requestId'] as String);
        });
        ProjectCommentsState state() => ProjectCommentsState(
          document: ProjectCommentsDocument(documentId: _identity['document']!),
          device: {
            'assistanceCacheVersion': _version,
            'identity': _identity,
            'entries': entries,
          },
        );
        while (entries.length > maxEntries ||
            utf8.encode(jsonEncode(state().toJson())).length > maxBytes) {
          entries.removeAt(0);
        }
        return state();
      });
      check();
      return true;
    } catch (_) {
      // Optional caching cannot turn an accepted provider result into failure.
      return false;
    } finally {
      operation.dispose();
    }
  }

  void _checkRequest(CommentAssistanceRequest request, AuthService auth) {
    if (auth.signedInUser?.userId != _identity['account'] ||
        request.toJson()['task'] != (_identity['task'] ?? 'suggest') ||
        request.toJson()['source']['document_id'] != _identity['document']) {
      throw const FormatException('Assistance cache scope changed.');
    }
  }

  bool _sameSource(
    Map<String, Object?> entry,
    CommentAssistanceRequest request,
  ) {
    final body = request.toJson(), source = body['source'] as Map;
    return entry['threadId'] == source['thread_id'] &&
        entry['messageId'] == source['message_id'] &&
        entry['language'] == body['output_language'];
  }

  List<Map<String, Object?>> _entries(ProjectCommentsState state) {
    final device = state.device;
    if (state.document.documentId != _identity['document'] ||
        state.document.threads.isNotEmpty ||
        device['assistanceCacheVersion'] != _version ||
        !_equality.equals(device['identity'], _identity) ||
        device['entries'] is! List ||
        (device['entries'] as List).length > maxEntries ||
        utf8.encode(jsonEncode(state.toJson())).length > maxBytes ||
        device.keys.any(
          (k) => !const {
            'assistanceCacheVersion',
            'identity',
            'entries',
          }.contains(k),
        )) {
      throw const FormatException('Invalid private assistance cache.');
    }
    final entries = <Map<String, Object?>>[];
    for (final raw in device['entries'] as List) {
      if (raw is! Map<String, Object?> ||
          raw.length != 7 ||
          raw['threadId'] is! String ||
          (raw['threadId'] as String).isEmpty ||
          raw['messageId'] is! String ||
          (raw['messageId'] as String).isEmpty ||
          !const {'en', 'ko', 'ja'}.contains(raw['language']) ||
          raw['fingerprint'] is! String ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(raw['fingerprint'] as String) ||
          raw['requestId'] is! String ||
          !RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
          ).hasMatch(raw['requestId'] as String) ||
          raw['generatedAt'] is! String ||
          DateTime.tryParse(raw['generatedAt'] as String)?.isUtc != true ||
          raw['text'] is! String) {
        throw const FormatException('Invalid saved suggestion.');
      }
      validateCommentAssistanceText(raw['text'] as String);
      if (entries.any(
        (e) =>
            e['threadId'] == raw['threadId'] &&
            e['messageId'] == raw['messageId'] &&
            e['language'] == raw['language'],
      )) {
        throw const FormatException('Duplicate saved suggestion.');
      }
      entries.add(raw);
    }
    return entries;
  }

  Future<bool> _directories(
    void Function() check, {
    required bool create,
  }) async {
    var path = _library.path;
    for (final segment in ['', ..._segments]) {
      if (segment.isNotEmpty) path = p.join(path, segment);
      check();
      final type = await FileSystemEntity.type(path, followLinks: false);
      check();
      if (type == FileSystemEntityType.notFound) {
        if (!create) return false;
        try {
          await Directory(path).create();
        } on FileSystemException {
          if (await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.directory) {
            rethrow;
          }
        }
      } else if (type != FileSystemEntityType.directory) {
        throw const FormatException(
          'Private assistance requires regular directories.',
        );
      }
    }
    return true;
  }
}

String _hash(String value) => sha256.convert(utf8.encode(value)).toString();
