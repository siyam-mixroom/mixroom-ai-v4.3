import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/models/project_comment_suggestion.dart';
import 'package:mixroom/models/project_comments.dart';

import 'support/project_comments_fixture.dart';

void main() {
  CommentAssistanceRequest request({bool reply = false}) {
    final raw = commentDocumentJson();
    if (reply) {
      (((raw['threads'] as List).first as Map)['messages'] as List).add(
        commentMessageJson(id: 'reply', text: 'Lower only this part'),
      );
    }
    return CommentAssistanceRequest.capture(
      document: ProjectCommentsDocument.fromJson(raw),
      threadId: 'thread-1',
      messageId: reply ? 'reply' : 'thread-1-root',
      canLocate: true,
      project: CommentAssistanceProjectSnapshot(
        tempo: 120,
        meterNumerator: 4,
        meterDenominator: 4,
        musicDigest: 'current',
        laneLabels: const {'lane-1': 'Drums'},
      ),
    );
  }

  CommentAssistanceResult answer(
    CommentAssistanceRequest request, {
    String? fingerprint,
    String text = 'Lower the drums slightly.',
  }) => CommentAssistanceResult(
    requestId: request.requestId,
    sourceFingerprint: fingerprint ?? request.sourceFingerprint,
    text: text,
  );

  test('handoff context keeps selected reply and location immutable', () {
    final captured = request(reply: true);
    final intent = CommentSuggestionIntent(captured, answer(captured));
    final original = jsonEncode(intent.context);
    (intent.context['source'] as Map)['text'] = 'mutated';
    expect(jsonEncode(intent.context), original);
    expect(intent.context['source']['message_id'], 'reply');
    expect(intent.context['source']['text'], 'Lower only this part');
    expect(intent.context['source']['root']['message_id'], 'thread-1-root');
    expect(intent.context['execution_target'], {
      'scope': 'timeline',
      'time_ms': 4500.0,
      'time_beat': 9.0,
    });
    expect(original, isNot(contains('authorDisplaySnapshot')));
    expect(intent.context.containsKey('output_language'), isFalse);
    expect(intent.text, contains('language of the selected comment'));
    expect(intent.text, contains('Lower the drums slightly.'));
  });

  test('mismatched or empty advice cannot enter chat', () {
    final captured = request();
    expect(
      () => CommentSuggestionIntent(
        captured,
        answer(captured, fingerprint: 'stale-source'),
      ),
      throwsFormatException,
    );
    expect(
      () => CommentSuggestionIntent(captured, answer(captured, text: '  ')),
      throwsFormatException,
    );
  });

  test('handoff rejects advice beyond scalar and UTF-8 limits', () {
    final captured = request();
    for (final text in ['a' * 4001, '🎵' * 4001]) {
      expect(
        () => CommentSuggestionIntent(captured, answer(captured, text: text)),
        throwsFormatException,
      );
    }
  });
}
