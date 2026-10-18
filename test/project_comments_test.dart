import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/models/project_comments.dart';

import 'support/project_comments_fixture.dart';

void main() {
  test(
    'portable round trip retains replies, tombstones and unknown v1 fields',
    () {
      final thread = commentThreadJson();
      thread['status'] = 'resolved';
      thread['resolvedBy'] = 'local-author-1';
      thread['resolvedAtUtc'] = '2026-10-15T09:05:00.000Z';
      thread['futureThreadField'] = {
        'labels': ['review'],
      };
      final anchor = thread['anchor'] as Map<String, Object?>;
      anchor['futureAnchorField'] = true;
      final context = thread['creationContext'] as Map<String, Object?>;
      context['futureContextField'] = 'retained';
      final root = (thread['messages'] as List).first as Map<String, Object?>;
      root['futureMessageField'] = 3;
      (root['authorDisplaySnapshot'] as Map)['futureAuthorField'] = 'retained';
      (thread['messages'] as List).add({
        ...commentMessageJson(id: 'reply-1', text: ''),
        'deletedAtUtc': '2026-10-15T09:04:00.000Z',
        'provenance': 'imported',
      });
      final json = {
        ...commentDocumentJson(),
        'threads': [thread],
        'futureDocumentField': {'source': 'portable'},
      };

      final document = ProjectCommentsDocument.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, Object?>,
      );
      expect(document.toJson(), json);
      expect(document.threads.single.status, ProjectCommentStatus.resolved);
      expect(document.threads.single.messages.last.isDeleted, isTrue);
      expect(document.threads.single.messages.first.createdAtUtc.isUtc, isTrue);
    },
  );

  test(
    'audio and MIDI pins retain source points and original factual context',
    () {
      for (final anchor in [
        ClipCommentAnchor.audio(clipRef: 'clip-1', sourceTimeUs: 12345678901),
        ClipCommentAnchor.midi(clipRef: 'clip-1', sourceBeat: 5.125),
      ]) {
        final json = commentThreadJson();
        json['anchor'] = anchor.toJson();
        (json['creationContext'] as Map)['clipRef'] = 'clip-1';
        (json['creationContext'] as Map)['clipLabel'] = 'Original drum take';
        final thread = ProjectCommentThread.fromJson(json);
        final restored = ProjectCommentThread.fromJson(
          jsonDecode(jsonEncode(thread.toJson())) as Map<String, Object?>,
        );
        expect(restored.anchor.toJson(), anchor.toJson());
        expect(restored.creationContext.timeUs, 4500000);
        expect(restored.creationContext.facts, {
          'gainDb': -3.0,
          'muted': false,
        });
        expect(
          restored.creationContext.toJson()['clipLabel'],
          'Original drum take',
        );
      }
      final noLane = TimelineCommentAnchor(timeUs: 0);
      expect(noLane.laneRef, isNull);
      expect(noLane.timeUs, 0);
    },
  );

  test('caller mutations cannot alter a comment or its creation facts', () {
    final json = commentDocumentJson();
    final document = ProjectCommentsDocument.fromJson(json);
    final sourceThread = (json['threads'] as List).single as Map;
    ((sourceThread['creationContext'] as Map)['facts'] as Map)['gainDb'] = 12;
    final thread = document.threads.single;
    expect(thread.creationContext.facts['gainDb'], -3.0);
    expect(
      () => thread.creationContext.facts['gainDb'] = 12,
      throwsUnsupportedError,
    );
    expect(() => document.threads.clear(), throwsUnsupportedError);
    expect(() => thread.messages.clear(), throwsUnsupportedError);
    expect(() => thread.toJson()['anchor'] = {}, throwsUnsupportedError);
  });

  test('device state is separate and never enters portable serialization', () {
    final state = ProjectCommentsState.fromJson({
      ...commentDocumentJson(),
      '_device': {
        'draftsByTarget': {'new': '개인 초안'},
        'pendingOperations': [
          {'id': 'operation-1'},
        ],
      },
    });
    expect(state.toJson()['_device'], state.device);
    expect(state.document.toJson().containsKey('_device'), isFalse);
    expect(
      ProjectCommentsDocument.fromJson(state.toJson()).toJson(),
      commentDocumentJson(),
    );
    expect(
      () => (state.device['draftsByTarget'] as Map)['new'] = 'changed',
      throwsUnsupportedError,
    );
  });

  test('empty documents have independent stable UUIDs', () {
    final first = ProjectCommentsDocument.empty();
    final second = ProjectCommentsDocument.empty();
    expect(first.documentId, isNot(second.documentId));
    expect(
      ProjectCommentsDocument.fromJson(first.toJson()).documentId,
      first.documentId,
    );
    expect(first.threads, isEmpty);
  });

  test('message limits count Unicode scalars and retain exact human text', () {
    final text = '${'🎵' * 3998}\n한';
    final message = ProjectCommentMessage.fromJson(
      commentMessageJson(text: text),
    );
    expect(message.originalText, text);
    for (final invalid in ['🎵' * 4001, ' \n\t', String.fromCharCode(0xd800)]) {
      expect(
        () => ProjectCommentMessage.fromJson(commentMessageJson(text: invalid)),
        throwsFormatException,
      );
    }
  });

  test('rejects unsafe anchor and context combinations', () {
    final invalidAnchors = <Map<String, Object?>>[
      {'type': 'timeline', 'timeUs': -1},
      {'type': 'timeline', 'timeUs': 1.5},
      {'type': 'timeline', 'timeUs': 9007199254740992},
      {'type': 'screen', 'x': 40, 'y': 50},
      {
        'type': 'clip',
        'clipRef': '',
        'sourcePosition': {'unit': 'beats', 'value': 1},
      },
      {
        'type': 'clip',
        'clipRef': 'c',
        'sourcePosition': {'unit': 'microseconds', 'value': 1.2},
      },
      {
        'type': 'clip',
        'clipRef': 'c',
        'sourcePosition': {'unit': 'beats', 'value': double.nan},
      },
    ];
    for (final anchor in invalidAnchors) {
      expect(
        () => ProjectCommentAnchor.fromJson(anchor),
        throwsFormatException,
      );
    }
    final mismatch = commentThreadJson();
    mismatch['anchor'] = ClipCommentAnchor.audio(
      clipRef: 'other-clip',
      sourceTimeUs: 10,
    ).toJson();
    expect(
      () => ProjectCommentThread.fromJson(mismatch),
      throwsFormatException,
    );
    final noMusic = Map<String, Object?>.from(
      commentThread().creationContext.toJson(),
    )..remove('musicDigest');
    expect(
      () => ProjectCommentCreationContext.fromJson(noMusic),
      throwsFormatException,
    );
  });

  test('rejects duplicate identities and inconsistent thread metadata', () {
    final original = commentThreadJson();
    final invalidThreads = [
      {...original, 'messages': []},
      {
        ...original,
        'messages': [commentMessageJson(), commentMessageJson()],
      },
      {...original, 'status': 'unknown'},
      {...original, 'status': 'resolved'},
      {...original, 'resolvedBy': 'author'},
      {...original, 'creator': 'different-author'},
      {...original, 'createdAtUtc': '2026-10-15T09:00:00'},
      {...original, 'version': -1},
    ];
    for (final json in invalidThreads) {
      expect(() => ProjectCommentThread.fromJson(json), throwsFormatException);
    }
    expect(
      () => ProjectCommentsDocument.fromJson({
        ...commentDocumentJson(),
        'threads': [original, original],
      }),
      throwsFormatException,
    );
    expect(
      () => ProjectCommentsDocument.fromJson({
        ...commentDocumentJson(),
        'threads': [
          original,
          {...original, 'id': 'different-thread'},
        ],
      }),
      throwsFormatException,
    );
    expect(
      () => ProjectCommentsDocument.fromJson({
        ...commentDocumentJson(),
        'schemaVersion': 2,
      }),
      throwsA(isA<UnsupportedProjectCommentsVersion>()),
    );
  });

  test('capacity limits reject excess without truncating content', () {
    final document = commentDocument();
    final context = document.threads.single.creationContext.toJson();
    expect(
      () => ProjectCommentCreationContext.fromJson({
        ...context,
        'facts': {'large': 'x' * ProjectCommentLimits.contextBytes},
      }),
      throwsFormatException,
    );
    expect(
      () => ProjectCommentsDocument.fromJson({
        ...document.toJson(),
        'large': 'x' * ProjectCommentLimits.documentBytes,
      }),
      throwsFormatException,
    );
    expect(
      () => ProjectCommentsDocument.fromJson({
        ...document.toJson(),
        'threads': List.filled(
          ProjectCommentLimits.threads + 1,
          commentThreadJson(),
        ),
      }),
      throwsFormatException,
    );
    expect(
      () => ProjectCommentsState(
        document: document,
        device: {'large': 'x' * ProjectCommentLimits.deviceBytes},
      ),
      throwsFormatException,
    );
    expect(
      document.threads.single.messages.single.originalText,
      '이 부분을 조금 줄여주세요 🎵',
    );
  });
}
