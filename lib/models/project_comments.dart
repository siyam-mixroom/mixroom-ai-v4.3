import 'dart:convert';

import 'package:uuid/uuid.dart';

/// Limits for the portable document, independent of music and device caches.
abstract final class ProjectCommentLimits {
  static const schemaVersion = 1;
  static const messageScalars = 4000;
  static const messageBytes = 16 * 1024;
  static const contextBytes = 32 * 1024;
  static const documentBytes = 8 * 1024 * 1024;
  static const threads = 1000;
  static const messages = 10000;
  static const deviceBytes = 1024 * 1024;
  static const fileBytes = documentBytes + deviceBytes + 64;
}

class UnsupportedProjectCommentsVersion implements Exception {
  const UnsupportedProjectCommentsVersion(this.version);
  final int version;

  @override
  String toString() => 'Unsupported comments schema version: $version';
}

enum ProjectCommentStatus { open, resolved }

/// Attribution in an imported file is historical data, never authentication.
enum ProjectCommentProvenance { local, imported, serverVerified }

sealed class ProjectCommentAnchor {
  const ProjectCommentAnchor();

  Map<String, Object?> toJson();

  factory ProjectCommentAnchor.fromJson(Map<String, Object?> json) {
    return switch (json['type']) {
      'timeline' => TimelineCommentAnchor.fromJson(json),
      'clip' => ClipCommentAnchor.fromJson(json),
      _ => throw const FormatException('Unknown comment anchor type.'),
    };
  }
}

class TimelineCommentAnchor extends ProjectCommentAnchor {
  TimelineCommentAnchor({required int timeUs, String? laneRef})
    : this.fromJson({
        'type': 'timeline',
        'timeUs': timeUs,
        if (laneRef != null) 'laneRef': laneRef,
      });

  TimelineCommentAnchor.fromJson(Map<String, Object?> json)
    : _json = _object(json) {
    if (_json['type'] != 'timeline') {
      throw const FormatException('Expected a timeline anchor.');
    }
    _integer(_json, 'timeUs');
    _optionalId(_json, 'laneRef');
  }

  final Map<String, Object?> _json;
  int get timeUs => _json['timeUs'] as int;
  String? get laneRef => _json['laneRef'] as String?;

  @override
  Map<String, Object?> toJson() => _json;
}

/// The source point stays fixed; current timeline geometry is resolved later.
class ClipCommentAnchor extends ProjectCommentAnchor {
  ClipCommentAnchor.audio({required String clipRef, required int sourceTimeUs})
    : this.fromJson({
        'type': 'clip',
        'clipRef': clipRef,
        'sourcePosition': {'unit': 'microseconds', 'value': sourceTimeUs},
      });

  ClipCommentAnchor.midi({required String clipRef, required double sourceBeat})
    : this.fromJson({
        'type': 'clip',
        'clipRef': clipRef,
        'sourcePosition': {'unit': 'beats', 'value': sourceBeat},
      });

  ClipCommentAnchor.fromJson(Map<String, Object?> json)
    : _json = _object(json) {
    if (_json['type'] != 'clip') {
      throw const FormatException('Expected a clip anchor.');
    }
    _id(_json, 'clipRef');
    final position = _object(_json['sourcePosition']);
    switch (position['unit']) {
      case 'microseconds':
        _integer(position, 'value');
      case 'beats':
        _number(position, 'value', allowZero: true);
      default:
        throw const FormatException('Unknown comment source position unit.');
    }
  }

  final Map<String, Object?> _json;
  String get clipRef => _json['clipRef'] as String;
  bool get isAudio => sourcePosition['unit'] == 'microseconds';
  Map<String, Object?> get sourcePosition =>
      _json['sourcePosition'] as Map<String, Object?>;
  int? get sourceTimeUs => isAudio ? sourcePosition['value'] as int : null;
  double? get sourceBeat =>
      isAudio ? null : (sourcePosition['value'] as num).toDouble();

  @override
  Map<String, Object?> toJson() => _json;
}

/// An immutable factual snapshot of where and what the author commented on.
/// Moving a clip must never rewrite this snapshot.
class ProjectCommentCreationContext {
  ProjectCommentCreationContext({
    required int timeUs,
    required double tempo,
    required int meterNumerator,
    required int meterDenominator,
    String? laneRef,
    String? clipRef,
    String? laneLabel,
    String? clipLabel,
    String? musicRevision,
    String? musicDigest,
    Map<String, Object?> facts = const {},
  }) : this.fromJson({
         'timeUs': timeUs,
         'tempo': tempo,
         'meterNumerator': meterNumerator,
         'meterDenominator': meterDenominator,
         if (laneRef != null) 'laneRef': laneRef,
         if (clipRef != null) 'clipRef': clipRef,
         if (laneLabel != null) 'laneLabel': laneLabel,
         if (clipLabel != null) 'clipLabel': clipLabel,
         if (musicRevision != null) 'musicRevision': musicRevision,
         if (musicDigest != null) 'musicDigest': musicDigest,
         'facts': facts,
       });

  ProjectCommentCreationContext.fromJson(Map<String, Object?> json)
    : _json = _object(json) {
    _integer(_json, 'timeUs');
    _number(_json, 'tempo');
    _integer(_json, 'meterNumerator', minimum: 1);
    _integer(_json, 'meterDenominator', minimum: 1);
    for (final key in ['laneRef', 'clipRef', 'musicRevision', 'musicDigest']) {
      _optionalId(_json, key);
    }
    for (final key in ['laneLabel', 'clipLabel']) {
      _optionalString(_json, key);
    }
    if (_json['musicRevision'] == null && _json['musicDigest'] == null) {
      throw const FormatException('Comment context needs a music reference.');
    }
    _object(_json['facts']);
    _checkBytes(_json, ProjectCommentLimits.contextBytes, 'Comment context');
  }

  final Map<String, Object?> _json;
  int get timeUs => _json['timeUs'] as int;
  String? get laneRef => _json['laneRef'] as String?;
  String? get clipRef => _json['clipRef'] as String?;
  double get tempo => (_json['tempo'] as num).toDouble();
  int get meterNumerator => _json['meterNumerator'] as int;
  int get meterDenominator => _json['meterDenominator'] as int;
  Map<String, Object?> get facts => _json['facts'] as Map<String, Object?>;
  Map<String, Object?> toJson() => _json;
}

// Local account comments keep the account: prefix when published to cloud.
// Display names are never evidence of authorship.
bool projectCommentAuthorMatches(String authorRef, String currentAuthorRef) {
  String account(String value) => value.startsWith('account:')
      ? value.substring('account:'.length) : value;
  return account(authorRef) == account(currentAuthorRef);
}

class ProjectCommentMessage {
  ProjectCommentMessage({
    required String id,
    required String authorRef,
    required Map<String, Object?> authorDisplaySnapshot,
    required String originalText,
    required DateTime createdAtUtc,
    int version = 0,
    ProjectCommentProvenance provenance = ProjectCommentProvenance.local,
    String? originalLanguage,
    DateTime? serverCreatedAtUtc,
    DateTime? editedAtUtc,
    DateTime? deletedAtUtc,
  }) : this.fromJson({
         'id': id,
         'version': version,
         'authorRef': authorRef,
         'authorDisplaySnapshot': authorDisplaySnapshot,
         'provenance': provenance.name,
         'originalText': originalText,
         if (originalLanguage != null) 'originalLanguage': originalLanguage,
         'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
         if (serverCreatedAtUtc != null)
           'serverCreatedAtUtc': serverCreatedAtUtc.toUtc().toIso8601String(),
         if (editedAtUtc != null)
           'editedAtUtc': editedAtUtc.toUtc().toIso8601String(),
         if (deletedAtUtc != null)
           'deletedAtUtc': deletedAtUtc.toUtc().toIso8601String(),
       });

  ProjectCommentMessage.fromJson(Map<String, Object?> json)
    : _json = _object(json) {
    _id(_json, 'id');
    _id(_json, 'authorRef');
    _integer(_json, 'version');
    final display = _object(_json['authorDisplaySnapshot']);
    _string(display, 'displayName');
    _optionalString(display, 'username');
    _enumValue(ProjectCommentProvenance.values, _json['provenance']);
    final text = _string(_json, 'originalText');
    if (_json['deletedAtUtc'] == null && text.trim().isEmpty) {
      throw const FormatException('Comment text is empty.');
    }
    if (text.runes.length > ProjectCommentLimits.messageScalars ||
        text.runes.any((rune) => rune >= 0xd800 && rune <= 0xdfff) ||
        utf8.encode(text).length > ProjectCommentLimits.messageBytes) {
      throw const FormatException('Comment text exceeds limits or is invalid.');
    }
    _optionalId(_json, 'originalLanguage');
    _date(_json, 'createdAtUtc');
    for (final key in ['serverCreatedAtUtc', 'editedAtUtc', 'deletedAtUtc']) {
      if (_json[key] != null) _date(_json, key);
    }
  }

  final Map<String, Object?> _json;
  String get id => _json['id'] as String;
  int get version => _json['version'] as int;
  String get authorRef => _json['authorRef'] as String;
  Map<String, Object?> get authorDisplaySnapshot =>
      _json['authorDisplaySnapshot'] as Map<String, Object?>;
  ProjectCommentProvenance get provenance =>
      _enumValue(ProjectCommentProvenance.values, _json['provenance']);
  String get originalText => _json['originalText'] as String;
  String? get originalLanguage => _json['originalLanguage'] as String?;
  DateTime get createdAtUtc => _date(_json, 'createdAtUtc');
  bool get isDeleted => _json['deletedAtUtc'] != null;
  Map<String, Object?> toJson() => _json;
}

class ProjectCommentThread {
  ProjectCommentThread({
    required String id,
    required ProjectCommentAnchor anchor,
    required ProjectCommentCreationContext creationContext,
    required String creator,
    required DateTime createdAtUtc,
    required List<ProjectCommentMessage> messages,
    String? memberRef,
    int version = 0,
    ProjectCommentStatus status = ProjectCommentStatus.open,
    String? resolvedBy,
    DateTime? resolvedAtUtc,
    DateTime? deletedAtUtc,
  }) : this.fromJson({
         'id': id,
         if (memberRef != null) 'memberRef': memberRef,
         'version': version,
         'status': status.name,
         'anchor': anchor.toJson(),
         'creationContext': creationContext.toJson(),
         'creator': creator,
         'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
         if (resolvedBy != null) 'resolvedBy': resolvedBy,
         if (resolvedAtUtc != null)
           'resolvedAtUtc': resolvedAtUtc.toUtc().toIso8601String(),
         if (deletedAtUtc != null)
           'deletedAtUtc': deletedAtUtc.toUtc().toIso8601String(),
         'messages': messages.map((message) => message.toJson()).toList(),
       });

  ProjectCommentThread.fromJson(Map<String, Object?> json)
    : _json = _object(json) {
    _id(_json, 'id');
    _optionalId(_json, 'memberRef');
    if (_json.containsKey('locationUnavailable') &&
        _json['locationUnavailable'] is! bool) {
      throw const FormatException('Invalid comment location availability.');
    }
    _integer(_json, 'version');
    _id(_json, 'creator');
    _date(_json, 'createdAtUtc');
    final status = _enumValue(ProjectCommentStatus.values, _json['status']);
    _optionalId(_json, 'resolvedBy');
    if (_json['resolvedAtUtc'] != null) _date(_json, 'resolvedAtUtc');
    if ((status == ProjectCommentStatus.resolved) !=
            (_json['resolvedBy'] != null) ||
        (status == ProjectCommentStatus.resolved) !=
            (_json['resolvedAtUtc'] != null)) {
      throw const FormatException('Inconsistent comment resolution state.');
    }
    if (_json['deletedAtUtc'] != null) _date(_json, 'deletedAtUtc');
    final originalAnchor = ProjectCommentAnchor.fromJson(
      _object(_json['anchor']),
    );
    anchor = _json['locationAnchor'] == null
        ? originalAnchor
        : ProjectCommentAnchor.fromJson(_object(_json['locationAnchor']));
    creationContext = ProjectCommentCreationContext.fromJson(
      _object(_json['creationContext']),
    );
    if (originalAnchor case ClipCommentAnchor(:final clipRef)) {
      if (creationContext.clipRef != clipRef) {
        throw const FormatException('Clip anchor and original context differ.');
      }
    } else if (originalAnchor case TimelineCommentAnchor(
      :final timeUs,
      :final laneRef,
    )) {
      if (creationContext.timeUs != timeUs ||
          creationContext.laneRef != laneRef ||
          creationContext.clipRef != null) {
        throw const FormatException(
          'Timeline anchor and original context differ.',
        );
      }
    }
    final rawMessages = _list(_json, 'messages', ProjectCommentLimits.messages);
    if (rawMessages.isEmpty) {
      throw const FormatException('A comment thread needs its root message.');
    }
    messages = List.unmodifiable(
      rawMessages.map(
        (value) => ProjectCommentMessage.fromJson(_object(value)),
      ),
    );
    final ids = <String>{};
    for (final message in messages) {
      if (!ids.add(message.id)) {
        throw const FormatException('Duplicate comment message ID.');
      }
    }
    if (messages.first.authorRef != creator ||
        messages.first.createdAtUtc != createdAtUtc) {
      throw const FormatException(
        'Thread and root message attribution differ.',
      );
    }
  }

  final Map<String, Object?> _json;
  /// Current attachment; JSON anchor and creationContext keep the original location.
  late final ProjectCommentAnchor anchor;
  late final ProjectCommentCreationContext creationContext;
  late final List<ProjectCommentMessage> messages;
  late final List<ProjectCommentMessage> visibleMessages = List.unmodifiable(
    messages.where((message) => !message.isDeleted),
  );
  String get id => _json['id'] as String;
  String? get memberRef => _json['memberRef'] as String?;
  int get version => _json['version'] as int;
  String get creator => _json['creator'] as String;
  DateTime get createdAtUtc => _date(_json, 'createdAtUtc');
  ProjectCommentStatus get status =>
      _enumValue(ProjectCommentStatus.values, _json['status']);
  bool get isDeleted => _json['deletedAtUtc'] != null;
  Map<String, Object?> toJson() => _json;
}

/// Portable project-owned data. Unknown v1 fields round-trip at every level.
/// [_device] is deliberately excluded even when reading a local store file.
class ProjectCommentsDocument {
  ProjectCommentsDocument({
    required String documentId,
    List<ProjectCommentThread> threads = const [],
  }) : this.fromJson({
         'schemaVersion': ProjectCommentLimits.schemaVersion,
         'documentId': documentId,
         'threads': threads.map((thread) => thread.toJson()).toList(),
       });

  factory ProjectCommentsDocument.empty() =>
      ProjectCommentsDocument(documentId: const Uuid().v4());

  ProjectCommentsDocument.fromJson(Map<String, Object?> json)
    : _json = _object({
        for (final entry in json.entries)
          if (entry.key != '_device') entry.key: entry.value,
      }) {
    final version = _integer(_json, 'schemaVersion', minimum: 1);
    if (version != ProjectCommentLimits.schemaVersion) {
      throw UnsupportedProjectCommentsVersion(version);
    }
    final id = _id(_json, 'documentId');
    if (!RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(id)) {
      throw const FormatException('Comment document ID must be a UUID.');
    }
    _checkBytes(_json, ProjectCommentLimits.documentBytes, 'Comments document');
    threads = List.unmodifiable(
      _list(
        _json,
        'threads',
        ProjectCommentLimits.threads,
      ).map((value) => ProjectCommentThread.fromJson(_object(value))),
    );
    final threadIds = <String>{};
    final messageIds = <String>{};
    for (final thread in threads) {
      if (!threadIds.add(thread.id)) {
        throw const FormatException('Duplicate comment thread ID.');
      }
      for (final message in thread.messages) {
        if (!messageIds.add(message.id)) {
          throw const FormatException('Duplicate document message ID.');
        }
      }
    }
    if (messageIds.length > ProjectCommentLimits.messages) {
      throw const FormatException('Too many comment messages.');
    }
  }

  final Map<String, Object?> _json;
  late final List<ProjectCommentThread> threads;
  String get documentId => _json['documentId'] as String;
  Map<String, Object?> toJson() => _json;

  ProjectCommentsDocument withThreads(List<ProjectCommentThread> threads) =>
      ProjectCommentsDocument.fromJson({
        ..._json,
        'threads': threads.map((thread) => thread.toJson()).toList(),
      });
}

/// The device envelope is stored atomically with the portable document.
/// It is private local state, not a source of cloud access or permissions.
class ProjectCommentsState {
  ProjectCommentsState({
    required this.document,
    Map<String, Object?> device = const {},
  }) : device = _object(device) {
    _checkBytes(
      this.device,
      ProjectCommentLimits.deviceBytes,
      'Comment device state',
    );
  }

  factory ProjectCommentsState.fromJson(Map<String, Object?> json) =>
      ProjectCommentsState(
        document: ProjectCommentsDocument.fromJson(json),
        device: json.containsKey('_device')
            ? _object(json['_device'])
            : const {},
      );

  final ProjectCommentsDocument document;
  final Map<String, Object?> device;

  Map<String, Object?> toJson() => {
    ...document.toJson(),
    if (device.isNotEmpty) '_device': device,
  };
}

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const FormatException('Expected a comment JSON object.');
  }
  return Map.unmodifiable(
    value.map((key, value) => MapEntry(key, _freeze(value))),
  );
}

Object? _freeze(Object? value) {
  if (value is Map) return _object(value);
  if (value is List) return List<Object?>.unmodifiable(value.map(_freeze));
  if (value == null ||
      value is String ||
      value is bool ||
      (value is num && value.isFinite)) {
    return value;
  }
  throw const FormatException('Invalid comment JSON value.');
}

String _string(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String) throw FormatException('Invalid comment $key.');
  return value;
}

void _optionalString(Map<String, Object?> json, String key) {
  if (json[key] != null) _string(json, key);
}

String _id(Map<String, Object?> json, String key) {
  final value = _string(json, key);
  if (value.isEmpty ||
      value != value.trim() ||
      value.length > 256 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    throw FormatException('Invalid comment $key.');
  }
  return value;
}

void _optionalId(Map<String, Object?> json, String key) {
  if (json[key] != null) _id(json, key);
}

int _integer(Map<String, Object?> json, String key, {int minimum = 0}) {
  final value = json[key];
  if (value is! int || value < minimum || value > 9007199254740991) {
    throw FormatException('Invalid comment $key.');
  }
  return value;
}

num _number(Map<String, Object?> json, String key, {bool allowZero = false}) {
  final value = json[key];
  if (value is! num ||
      !value.isFinite ||
      (allowZero ? value < 0 : value <= 0)) {
    throw FormatException('Invalid comment $key.');
  }
  return value;
}

DateTime _date(Map<String, Object?> json, String key) {
  final raw = _string(json, key);
  final value = DateTime.tryParse(raw);
  if (value == null || !RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(raw)) {
    throw FormatException('Invalid comment $key; a timezone is required.');
  }
  return value.toUtc();
}

T _enumValue<T extends Enum>(List<T> values, Object? name) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw const FormatException('Invalid comment state.');
}

List<Object?> _list(Map<String, Object?> json, String key, int limit) {
  final value = json[key];
  if (value is! List<Object?> || value.length > limit) {
    throw FormatException('Invalid or oversized comment $key.');
  }
  return value;
}

void _checkBytes(Object value, int limit, String label) {
  if (utf8.encode(jsonEncode(value)).length > limit) {
    throw FormatException('$label exceeds its storage limit.');
  }
}
