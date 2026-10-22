import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/models/project_comments.dart';

const commentAssistanceRequestBytes = 128 * 1024;

/// Facts for one current clip, supplied without reading files or native state.
class CommentAssistanceClipSnapshot {
  CommentAssistanceClipSnapshot({
    required this.geometry,
    Map<String, Object?> facts = const {},
    this.label,
  }) : facts = _freeze(_facts({'clip': facts})['clip']) as Map<String, Object?>;

  final CommentClipGeometry geometry;
  final Map<String, Object?> facts;
  final String? label;
}

class CommentAssistanceProjectSnapshot {
  CommentAssistanceProjectSnapshot({
    required this.tempo,
    required this.meterNumerator,
    required this.meterDenominator,
    this.musicDigest,
    this.musicRevision,
    Iterable<CommentAssistanceClipSnapshot> clips = const [],
    Map<String, String> laneLabels = const {},
    this.hasUnsavedChanges = false,
  }) : clips = List.unmodifiable(clips),
       laneLabels = Map.unmodifiable(laneLabels) {
    if (musicDigest == null && musicRevision == null) {
      throw const FormatException('A current music reference is required.');
    }
    if (musicDigest != null) _id(musicDigest!);
    if (musicRevision != null) _id(musicRevision!);
    _number(tempo, positive: true);
    _number(meterNumerator, positive: true, integer: true);
    _number(meterDenominator, positive: true, integer: true);
  }

  final double tempo;
  final int meterNumerator, meterDenominator;
  final String? musicDigest, musicRevision;
  final List<CommentAssistanceClipSnapshot> clips;
  final Map<String, String> laneLabels;
  final bool hasUnsavedChanges;
}

/// Frozen explicit-action input, independent of cloud binding and music writes.
class CommentAssistanceRequest {
  CommentAssistanceRequest._(Map<String, Object?> body)
    : encodedBody = jsonEncode(body),
      requestId = body['request_id'] as String,
      sourceFingerprint = _sourceFingerprint(body) {
    if (utf8.encode(encodedBody).length > commentAssistanceRequestBytes) {
      throw const FormatException('Comment assistance request exceeds limits.');
    }
  }

  factory CommentAssistanceRequest.capture({
    required ProjectCommentsDocument document,
    required String threadId,
    required String messageId,
    required CommentAssistanceProjectSnapshot project,
    String? outputLanguage,
    String? visibleText,
    required bool canLocate,
    String? requestId,
  }) {
    final thread = document.threads.where((t) => t.id == threadId).firstOrNull;
    final message = thread?.messages
        .where((m) => m.id == messageId)
        .firstOrNull;
    if (thread == null ||
        message == null ||
        thread.isDeleted ||
        message.isDeleted) {
      throw const FormatException('The source comment is unavailable.');
    }
    final selectedText = visibleText ?? message.originalText;
    validateCommentAssistanceText(selectedText);
    final language = outputLanguage ?? commentTextLanguage(selectedText);
    final id = requestId ?? const Uuid().v4();
    if (!RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    ).hasMatch(id)) {
      throw const FormatException('Invalid assistance request identity.');
    }
    Map<String, Object?> messageData(ProjectCommentMessage m) => {
      'message_id': m.id,
      'message_version': m.version,
      'text': m.isDeleted ? '' : m.originalText,
      if (m.originalLanguage != null) 'original_language': m.originalLanguage,
    };
    final raw = thread.creationContext.toJson();
    final creation = <String, Object?>{
      for (final key in [
        'timeUs',
        'tempo',
        'meterNumerator',
        'meterDenominator',
        'musicDigest',
        'musicRevision',
        'laneRef',
        'clipRef',
      ])
        if (raw[key] != null) key: raw[key],
      for (final key in ['laneLabel', 'clipLabel'])
        if (raw[key] != null) key: _label(raw[key] as String),
      'facts': _facts(thread.creationContext.facts),
    };
    var target = <String, Object?>{'kind': 'unavailable'};
    var currentFacts = <String, Object?>{};
    if (thread.anchor case ClipCommentAnchor anchor when canLocate) {
      final resolved = resolveCommentClipAnchor(
        anchor,
        project.clips.map((c) => c.geometry),
      );
      if (resolved != null) {
        final clip = project.clips[resolved.index],
            g = project.clips[resolved.index].geometry;
        target = {
          'kind': 'clip',
          'timeUs': resolved.timeUs,
          'clipRef': g.clipRef,
          'laneRef': g.laneRef,
          if (clip.label != null) 'clipLabel': _label(clip.label!),
          if (project.laneLabels[g.laneRef] != null)
            'laneLabel': _label(project.laneLabels[g.laneRef]!),
        };
        currentFacts = _facts({
          'musicHasUnsavedChanges': project.hasUnsavedChanges,
          'clip': {
            ...clip.facts,
            'clipId': g.clipRef,
            'kind': g.midiSourceTempo == null ? 'audio' : 'midi',
            'startUs': g.startUs,
            'durationUs': g.durationUs,
            'trimStartUs': g.sourceStartUs,
            'trimEndUs': g.sourceEndUs,
            'reversed': g.reversed,
            if (g.midiSourceTempo != null) 'sourceTempo': g.midiSourceTempo,
          },
        });
      }
    } else if (thread.anchor case TimelineCommentAnchor anchor when canLocate) {
      target = {
        'kind': 'timeline',
        'timeUs': anchor.timeUs,
        if (project.laneLabels.containsKey(anchor.laneRef)) ...{
          'laneRef': anchor.laneRef,
          'laneLabel': _label(project.laneLabels[anchor.laneRef]!),
        },
      };
      currentFacts = {'musicHasUnsavedChanges': project.hasUnsavedChanges};
    }
    final current = <String, Object?>{
      if (project.musicDigest != null) 'musicDigest': project.musicDigest,
      if (project.musicRevision != null) 'musicRevision': project.musicRevision,
      'tempo': project.tempo,
      'meterNumerator': project.meterNumerator,
      'meterDenominator': project.meterDenominator,
      'target': target,
      'facts': currentFacts,
    };
    for (final context in [creation, current]) {
      if (utf8.encode(jsonEncode(context)).length >
          ProjectCommentLimits.contextBytes) {
        throw const FormatException('Assistance context exceeds limits.');
      }
    }
    return CommentAssistanceRequest._({
      'schema_version': 1,
      'task': 'suggest',
      'request_id': id,
      'source': {
        'document_id': document.documentId,
        'thread_id': thread.id,
        ...messageData(message),
        'text': selectedText,
        if (message.id != thread.messages.first.id)
          'root': {
            ...messageData(thread.messages.first),
            'deleted': thread.messages.first.isDeleted,
          },
        'anchor': thread.anchor.toJson(),
        'creation_context': creation,
      },
      'current_context': current,
      'output_language':
          {
            'en',
            'ko',
            'ja',
          }.contains(language.split(RegExp('[-_]')).first.toLowerCase())
          ? language.split(RegExp('[-_]')).first.toLowerCase()
          : 'en',
    });
  }

  /// Translation needs the readable source, not a music snapshot or selection.
  factory CommentAssistanceRequest.translation({
    required ProjectCommentsDocument document,
    required String threadId,
    required String messageId,
    required String outputLanguage,
    String? requestId,
  }) {
    final thread = document.threads.where((t) => t.id == threadId).firstOrNull;
    final message = thread?.messages
        .where((m) => m.id == messageId)
        .firstOrNull;
    if (thread == null ||
        thread.isDeleted ||
        message == null ||
        message.isDeleted ||
        !const {'en', 'ko', 'ja'}.contains(outputLanguage)) {
      throw const FormatException('The source comment is unavailable.');
    }
    return CommentAssistanceRequest._({
      'schema_version': 1,
      'task': 'translate',
      'request_id': requestId ?? const Uuid().v4(),
      'source': {
        'document_id': document.documentId,
        'thread_id': threadId,
        'message_id': messageId,
        'message_version': message.version,
        'text': message.originalText,
        if (message.originalLanguage != null)
          'original_language': message.originalLanguage,
      },
      'output_language': outputLanguage,
    });
  }

  final String encodedBody, requestId, sourceFingerprint;

  /// Matching saved advice across openings; request-lifetime matching stays strict.
  String get persistenceFingerprint {
    final body = toJson()..remove('request_id');
    // Advice cached before this policy may use the app locale.
    if (body['task'] == 'suggest') {
      body['language_policy'] = 'visible_text_v2';
    }
    if (body['current_context'] case final Map<String, dynamic> current) {
      current.remove('musicDigest');
      (current['facts'] as Map).remove('musicHasUnsavedChanges');
    }
    Object? canonical(Object? value) => value is Map
        ? {
            for (final key in value.keys.cast<String>().toList()..sort())
              key: canonical(value[key]),
          }
        : value is List
        ? value.map(canonical).toList()
        : value;
    return sha256.convert(utf8.encode(jsonEncode(canonical(body)))).toString();
  }

  Map<String, dynamic> toJson() =>
      jsonDecode(encodedBody) as Map<String, dynamic>;

  bool matchesCurrent({
    required ProjectCommentsDocument document,
    required CommentAssistanceProjectSnapshot project,
    required bool canLocate,
    String? outputLanguage,
    String? visibleText,
  }) {
    final body = toJson(), source = toJson()['source'] as Map;
    try {
      return sourceFingerprint ==
          CommentAssistanceRequest.capture(
            document: document,
            project: project,
            threadId: source['thread_id'] as String,
            messageId: source['message_id'] as String,
            canLocate: canLocate,
            visibleText: visibleText,
            outputLanguage: outputLanguage ?? body['output_language'] as String,
            requestId: requestId,
          ).sourceFingerprint;
    } on FormatException {
      return false;
    }
  }
}

/// Script detection supplies a useful hint even to older assistance handlers.
/// The provider still infers the language of the visible text itself.
String commentTextLanguage(String text) {
  final korean = RegExp(r'[ᄀ-ᇿ㄰-㆏가-힯]').allMatches(text).length;
  final japanese = RegExp(r'[぀-ヿ一-鿿]').allMatches(text).length;
  if (korean > 0 && korean >= japanese) return 'ko';
  if (japanese > 0) return 'ja';
  return 'en';
}

String _sourceFingerprint(Map<String, Object?> body) {
  if (body['task'] == 'translate') {
    return sha256
        .convert(utf8.encode(jsonEncode({...body}..remove('request_id'))))
        .toString();
  }
  final current = body['current_context'] as Map<String, Object?>;
  // Autosave changes this provenance flag without changing the musical state.
  // Keep it in the immutable request, but do not invalidate/recharge for a save.
  final facts = Map<String, Object?>.from(current['facts'] as Map)
    ..remove('musicHasUnsavedChanges');
  final stable = {...body, 'language_policy': 'visible_text_v2'}
    ..remove('request_id');
  stable['current_context'] = {...current, 'facts': facts};
  return sha256.convert(utf8.encode(jsonEncode(stable))).toString();
}

void validateCommentAssistanceText(String text) {
  if (text.trim().isEmpty ||
      text.runes.length > ProjectCommentLimits.messageScalars ||
      text.runes.any((r) => r >= 0xd800 && r <= 0xdfff) ||
      utf8.encode(text).length > ProjectCommentLimits.messageBytes) {
    throw const FormatException('Invalid suggestion text.');
  }
}

Object? _freeze(Object? value) => value is Map
    ? Map<String, Object?>.unmodifiable(
        value.map((k, v) => MapEntry(k as String, _freeze(v))),
      )
    : value is List
    ? List<Object?>.unmodifiable(value.map(_freeze))
    : value;
String _label(String value) => String.fromCharCodes(value.runes.take(256));
void _id(String value) {
  if (value.trim().isEmpty ||
      value != value.trim() ||
      value.runes.length > 256 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    throw const FormatException('Invalid context identity.');
  }
}

void _number(
  Object? value, {
  bool positive = false,
  bool integer = false,
  bool nonnegative = false,
}) {
  if (value is! num ||
      !value.isFinite ||
      value.abs() > 9007199254740991 ||
      integer && value is! int ||
      positive && value <= 0 ||
      nonnegative && value < 0) {
    throw const FormatException('Invalid context number.');
  }
}

Map<String, Object?> _facts(Map<String, Object?> raw) {
  final output = <String, Object?>{};
  for (final key in ['musicHasUnsavedChanges', 'labelsTruncated']) {
    if (raw.containsKey(key)) {
      if (raw[key] is! bool) {
        throw const FormatException('Invalid context flag.');
      }
      output[key] = raw[key];
    }
  }
  if (!raw.containsKey('clip')) return output;
  if (raw['clip'] is! Map) throw const FormatException('Invalid clip context.');
  final source = raw['clip'] as Map, clip = <String, Object?>{};
  for (final key in [
    'clipId',
    'startUs',
    'durationUs',
    'trimStartUs',
    'trimEndUs',
    'kind',
    'sourceTempo',
    'reversed',
    'gain',
    'gainUi',
    'pitchSemitones',
    'instrumentName',
    'midiNoteCount',
    'relevantMidiNotes',
    'midiNotesOmitted',
  ]) {
    final value = source[key];
    if (value == null) continue;
    // AudioTrack uses nonpositive BPM for unknown, including saved context.
    if (key == 'sourceTempo' && value is num && value.isFinite && value <= 0) {
      continue;
    }
    if ([
      'startUs',
      'durationUs',
      'trimStartUs',
      'trimEndUs',
      'midiNoteCount',
    ].contains(key)) {
      _number(value, integer: true, nonnegative: true);
    } else if ([
      'sourceTempo',
      'gain',
      'gainUi',
      'pitchSemitones',
    ].contains(key)) {
      _number(
        value,
        positive: key == 'sourceTempo',
        nonnegative: key == 'gain' || key == 'gainUi',
      );
      if (key == 'gainUi' && (value as num) > 3) {
        throw const FormatException('Invalid gain slider value.');
      }
    } else if (key == 'reversed' || key == 'midiNotesOmitted') {
      if (value is! bool) throw const FormatException('Invalid clip flag.');
    } else if (key == 'kind') {
      if (!{'audio', 'midi'}.contains(value)) {
        throw const FormatException('Invalid clip kind.');
      }
    } else if (key == 'clipId') {
      if (value is! String) {
        throw const FormatException('Invalid clip identity.');
      }
      _id(value);
    } else if (key == 'instrumentName') {
      if (value is! String) {
        throw const FormatException('Invalid instrument label.');
      }
      clip[key] = _label(value);
      continue;
    } else if (key == 'relevantMidiNotes') {
      if (value is! List) throw const FormatException('Invalid MIDI facts.');
      clip[key] = value.take(32).map((raw) {
        if (raw is! Map) {
          throw const FormatException('Invalid MIDI note.');
        }
        final note = <String, Object?>{};
        for (final field in ['pitch', 'startBeat', 'lengthBeats', 'velocity']) {
          _number(raw[field], integer: field == 'pitch', nonnegative: true);
          note[field] = raw[field];
        }
        if ((note['pitch'] as num) > 127 || (note['velocity'] as num) > 1) {
          throw const FormatException('Invalid MIDI note range.');
        }
        if (raw['id'] is String && (raw['id'] as String).length <= 256) {
          _id(raw['id'] as String);
          note['id'] = raw['id'];
        }
        return note;
      }).toList();
      if (value.length > 32) clip['midiNotesOmitted'] = true;
      continue;
    }
    if (key == 'midiNotesOmitted' && clip[key] == true) continue;
    clip[key] = value;
  }
  output['clip'] = clip;
  return output;
}
