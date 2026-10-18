import 'package:mixroom/models/project_comments.dart';

const commentDocumentId = '54b48241-4497-47f5-9fb0-b84f8c1b58b4';
const commentCreatedAt = '2026-10-15T09:00:00.000Z';

Map<String, Object?> commentMessageJson({
  String id = 'message-1',
  String text = '이 부분을 조금 줄여주세요 🎵',
}) => {
  'id': id,
  'version': 0,
  'authorRef': 'local-author-1',
  'authorDisplaySnapshot': {'displayName': '민수', 'username': 'minsu'},
  'provenance': 'local',
  'originalText': text,
  'originalLanguage': 'ko',
  'createdAtUtc': commentCreatedAt,
};

Map<String, Object?> commentThreadJson({String id = 'thread-1'}) => {
  'id': id,
  'memberRef': 'original-member',
  'version': 0,
  'status': 'open',
  'anchor': {'type': 'timeline', 'timeUs': 4500000, 'laneRef': 'lane-1'},
  'creationContext': {
    'timeUs': 4500000,
    'laneRef': 'lane-1',
    'laneLabel': 'Drums',
    'tempo': 120.0,
    'meterNumerator': 4,
    'meterDenominator': 4,
    'musicDigest': 'original-music-digest',
    'facts': {'gainDb': -3.0, 'muted': false},
  },
  'creator': 'local-author-1',
  'createdAtUtc': commentCreatedAt,
  'messages': [commentMessageJson(id: '$id-root')],
};

Map<String, Object?> commentDocumentJson() => {
  'schemaVersion': 1,
  'documentId': commentDocumentId,
  'threads': [commentThreadJson()],
};

ProjectCommentThread commentThread({String id = 'thread-1'}) =>
    ProjectCommentThread.fromJson(commentThreadJson(id: id));

ProjectCommentsDocument commentDocument() =>
    ProjectCommentsDocument.fromJson(commentDocumentJson());
