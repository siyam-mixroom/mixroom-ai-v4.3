import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/models/project_comment_suggestion.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/models/project_comments.dart';

import 'support/project_comments_fixture.dart';

void main() {
  CommentAssistanceProjectSnapshot project({
    List<CommentAssistanceClipSnapshot> clips = const [],
    String digest = 'current-music',
  }) => CommentAssistanceProjectSnapshot(
    tempo: 122,
    meterNumerator: 4,
    meterDenominator: 4,
    musicDigest: digest,
    laneLabels: const {'lane-1': 'Drums current'},
    clips: clips,
  );

  ProjectCommentsDocument clipDocument(ClipCommentAnchor anchor) =>
      ProjectCommentsDocument.fromJson({
        ...commentDocumentJson(),
        'threads': [
          {
            ...commentThreadJson(),
            'anchor': anchor.toJson(),
            'creationContext': {
              ...Map<String, Object?>.from(
                commentThreadJson()['creationContext'] as Map,
              ),
              'clipRef': anchor.clipRef,
            },
          },
        ],
      });

  CommentAssistanceRequest capture({
    ProjectCommentsDocument? document,
    CommentAssistanceProjectSnapshot? snapshot,
    String language = 'ko',
    bool canLocate = true,
    String message = 'thread-1-root',
  }) => CommentAssistanceRequest.capture(
    document: document ?? commentDocument(),
    threadId: 'thread-1',
    messageId: message,
    project: snapshot ?? project(),
    outputLanguage: language,
    canLocate: canLocate,
    requestId: '22222222-2222-4222-8222-222222222222',
  );

  CommentSuggestionIntent intent(CommentAssistanceRequest request) =>
      CommentSuggestionIntent(
        request,
        CommentAssistanceResult(
          requestId: request.requestId,
          sourceFingerprint: request.sourceFingerprint,
          text: 'Lower this part.',
        ),
      );

  test('actual local document produces the same wire contract as the Python handler fixture', () {
    final expected = (jsonDecode(
      File('test/fixtures/comment_assistance_v1.json').readAsStringSync(),
    ) as Map)['request'];
    expect(capture().toJson(), expected);
  });

  test('request is immutable, contains only its chosen source and excludes device/profile data', () {
    final json = commentDocumentJson();
    json['_device'] = {'draft': 'PRIVATE DRAFT', 'credentials': 'SECRET'};
    final thread = (json['threads'] as List).first as Map;
    (thread['creationContext'] as Map)['facts'] = {
      'path': '/private/audio.wav',
      'credentials': 'SECRET',
      'clip': {
        'gain': .5,
        'path': '/private/audio.wav',
        'fileName': 'private.wav',
        'author': 'PRIVATE PROFILE',
      },
    };
    (thread['messages'] as List).add(
      commentMessageJson(id: 'unrelated', text: 'UNRELATED REPLY'),
    );
    final request = capture(document: ProjectCommentsDocument.fromJson(json));
    final body = request.toJson();
    (body['source'] as Map)['text'] = 'Mutation';
    expect(request.toJson()['source']['text'], contains('이 부분'));
    for (final private in [
      'PRIVATE',
      'SECRET',
      '/private',
      'private.wav',
      'UNRELATED REPLY',
      'authorRef',
      'authorDisplaySnapshot',
    ]) {
      expect(request.encodedBody, isNot(contains(private)));
    }
    expect(request.toJson()['source']['creation_context']['facts'], {
      'clip': {'gain': .5},
    });
  });

  test(
    'gain slider units are bounded and distinguish saved legacy context',
    () {
      CommentAssistanceRequest withFacts(Map<String, Object?> facts) => capture(
        document: clipDocument(
          ClipCommentAnchor.audio(clipRef: 'audio', sourceTimeUs: 1000000),
        ),
        snapshot: project(
          clips: [
            CommentAssistanceClipSnapshot(
              geometry: const CommentClipGeometry(
                clipRef: 'audio',
                laneRef: 'lane-1',
                startUs: 0,
                durationUs: 2000000,
                sourceStartUs: 0,
                sourceEndUs: 2000000,
              ),
              facts: facts,
            ),
          ],
        ),
      );
      for (final value in [0.0, 2.0, 3.0]) {
        final request = withFacts({'gainUi': value});
        expect(
          request.toJson()['current_context']['facts']['clip']['gainUi'],
          value,
        );
      }
      for (final value in [-1, 3.1, true, '2']) {
        expect(() => withFacts({'gainUi': value}), throwsFormatException);
      }
      expect(
        withFacts({'gainUi': 2}).persistenceFingerprint,
        isNot(withFacts({'gain': 2}).persistenceFingerprint),
      );
    },
  );

  test('reply includes its root only and survives deleted root/resolved/imported history', () {
    final thread = {
      ...commentThreadJson(),
      'status': 'resolved',
      'resolvedBy': 'historical',
      'resolvedAtUtc': commentCreatedAt,
      'messages': [
        {
          ...commentMessageJson(id: 'thread-1-root'),
          'originalText': 'Never send deleted body',
          'deletedAtUtc': commentCreatedAt,
        },
        {
          ...commentMessageJson(id: 'chosen', text: '選んだ返信'),
          'provenance': 'imported',
        },
        commentMessageJson(id: 'other', text: 'Do not include this reply'),
      ],
    };
    final document = ProjectCommentsDocument.fromJson({
      ...commentDocumentJson(),
      'threads': [thread],
    });
    final result = capture(document: document, message: 'chosen');
    expect(result.toJson()['source']['message_version'], 0);
    expect(result.toJson()['source']['root']['text'], '');
    expect(result.toJson()['source']['root']['deleted'], true);
    expect(result.encodedBody, isNot(contains('Never send deleted body')));
    expect(result.encodedBody, isNot(contains('Do not include this reply')));
    expect(() => capture(document: document), throwsFormatException);
  });

  test('missing thread/message or deleted conversation is rejected', () {
    final deleted = ProjectCommentsDocument.fromJson({
      ...commentDocumentJson(),
      'threads': [
        {...commentThreadJson(), 'deletedAtUtc': commentCreatedAt},
      ],
    });
    expect(() => capture(document: deleted), throwsFormatException);
    expect(
      () => capture(
        document: ProjectCommentsDocument(documentId: commentDocumentId),
      ),
      throwsFormatException,
    );
    expect(() => capture(message: 'does-not-exist'), throwsFormatException);
  });

  test('audio split resolution uses its surviving child, not the first or selected clip', () {
    const original = CommentClipGeometry(
      clipRef: 'original',
      laneRef: 'lane-1',
      startUs: 0,
      durationUs: 8000000,
      sourceStartUs: 0,
      sourceEndUs: 8000000,
    );
    final spans = original.splitSources(4000000);
    final left = CommentAssistanceClipSnapshot(
      geometry: CommentClipGeometry(
        clipRef: 'left',
        laneRef: 'lane-1',
        startUs: 0,
        durationUs: 4000000,
        sourceStartUs: 0,
        sourceEndUs: 4000000,
        commentSource: spans.left,
      ),
    );
    final right = CommentAssistanceClipSnapshot(
      geometry: CommentClipGeometry(
        clipRef: 'right',
        laneRef: 'lane-1',
        startUs: 20000000,
        durationUs: 4000000,
        sourceStartUs: 4000000,
        sourceEndUs: 8000000,
        commentSource: spans.right,
      ),
      facts: {'gain': .4},
    );
    final distracting = CommentAssistanceClipSnapshot(
      geometry: const CommentClipGeometry(
        clipRef: 'selected-other',
        laneRef: 'lane-1',
        startUs: 0,
        durationUs: 8000000,
        sourceStartUs: 0,
        sourceEndUs: 8000000,
      ),
    );
    final document = clipDocument(
      ClipCommentAnchor.audio(clipRef: 'original', sourceTimeUs: 5000000),
    );
    final request = capture(
      document: document,
      snapshot: project(clips: [distracting, left, right]),
    );
    final result = request.toJson();
    expect(intent(request).context['execution_target']['clip_id'], 'right');
    expect(intent(request).context['source']['anchor']['clipRef'], 'original');
    expect(result['current_context']['target']['clipRef'], 'right');
    expect(result['current_context']['target']['timeUs'], 21000000);
    expect(result['current_context']['facts']['clip']['clipId'], 'right');
    expect(result['current_context']['facts']['clip']['gain'], .4);
    expect(result['source']['anchor']['clipRef'], 'original');
    expect(result['source']['creation_context']['timeUs'], 4500000);
  });

  test(
    'MIDI source beats resolve with existing geometry and current source tempo',
    () {
      final clip = CommentAssistanceClipSnapshot(
        geometry: const CommentClipGeometry(
          clipRef: 'midi',
          laneRef: 'lane-1',
          startUs: 3000000,
          durationUs: 8000000,
          sourceStartUs: 0,
          sourceEndUs: 8000000,
          midiSourceTempo: 120,
        ),
      );
      final request = capture(
        document: clipDocument(
          ClipCommentAnchor.midi(clipRef: 'midi', sourceBeat: 4),
        ),
        snapshot: project(clips: [clip]),
      );
      final body = request.toJson();
      expect(intent(request).context['execution_target']['clip_id'], 'midi');
      expect(intent(request).context['execution_target']['time_ms'], 5000.0);
      expect(body['current_context']['target']['timeUs'], 5000000);
      expect(body['current_context']['facts']['clip']['sourceTempo'], 120);
      expect(body['current_context']['facts']['clip']['kind'], 'midi');
    },
  );

  test('removed ambiguous trimmed or inaccessible member target stays unavailable with no unrelated facts', () {
    final clip = CommentAssistanceClipSnapshot(
      geometry: const CommentClipGeometry(
        clipRef: 'same',
        laneRef: 'lane-1',
        startUs: 0,
        durationUs: 1000000,
        sourceStartUs: 0,
        sourceEndUs: 1000000,
      ),
    );
    final doc = clipDocument(
      ClipCommentAnchor.audio(clipRef: 'same', sourceTimeUs: 500000),
    );
    for (final clips in [
      <CommentAssistanceClipSnapshot>[],
      [clip, clip],
    ]) {
      final body = capture(
        document: doc,
        snapshot: project(clips: clips),
      ).toJson();
      expect(body['current_context']['target'], {'kind': 'unavailable'});
      expect(body['current_context']['facts'], isEmpty);
    }
    expect(
      capture(
        document: doc,
        snapshot: project(clips: [clip]),
        canLocate: false,
      ).toJson()['current_context']['target'],
      {'kind': 'unavailable'},
    );
    final trimmed = clipDocument(
      ClipCommentAnchor.audio(clipRef: 'same', sourceTimeUs: 2000000),
    );
    expect(
      capture(
        document: trimmed,
        snapshot: project(clips: [clip]),
      ).toJson()['current_context']['target'],
      {'kind': 'unavailable'},
    );
  });

  test('source fingerprints detect edits, project changes, locale changes and deleted messages', () {
    final r = capture();
    expect(
      r.matchesCurrent(
        document: commentDocument(),
        project: project(),
        canLocate: true,
      ),
      true,
    );
    expect(
      r.matchesCurrent(
        document: commentDocument(),
        project: project(digest: 'new-music'),
        canLocate: true,
      ),
      false,
    );
    expect(
      r.matchesCurrent(
        document: commentDocument(),
        project: project(),
        canLocate: true,
        outputLanguage: 'ja',
      ),
      false,
    );
    final edited = commentDocumentJson();
    (((edited['threads'] as List).first as Map)['messages'] as List)
            .first['originalText'] =
        'Edited later';
    expect(
      r.matchesCurrent(
        document: ProjectCommentsDocument.fromJson(edited),
        project: project(),
        canLocate: true,
      ),
      false,
    );
  });

  test('suggestions infer the visible source language without trusting its stored locale', () {
    for (final sample in [
      ('드럼을 조금 줄여 주세요', 'ko'),
      ('ドラムを小さくしてください', 'ja'),
      ('Lower the drums', 'en'),
    ]) {
      final raw = commentDocumentJson();
      final message = (((raw['threads'] as List).first as Map)['messages'] as List).first as Map;
      message['originalText'] = sample.$1;
      message['originalLanguage'] = 'en';
      final request = CommentAssistanceRequest.capture(
        document: ProjectCommentsDocument.fromJson(raw), threadId: 'thread-1',
        messageId: 'thread-1-root', project: project(), canLocate: true);
      expect(request.toJson()['output_language'], sample.$2);
      expect(request.toJson()['source']['text'], sample.$1);
    }
  });

  test('a visible translation changes advice input and invalidates original-language caches', () {
    final original = CommentAssistanceRequest.capture(document: commentDocument(),
      threadId: 'thread-1', messageId: 'thread-1-root', project: project(), canLocate: true);
    final translated = CommentAssistanceRequest.capture(document: commentDocument(),
      threadId: 'thread-1', messageId: 'thread-1-root', project: project(), canLocate: true,
      visibleText: 'ドラムを小さくしてください', outputLanguage: 'ja');
    expect(translated.toJson()['source']['text'], 'ドラムを小さくしてください');
    expect(translated.toJson()['source']['message_version'], original.toJson()['source']['message_version']);
    expect(translated.toJson()['output_language'], 'ja');
    expect(translated.persistenceFingerprint, isNot(original.persistenceFingerprint));
  });

  test('supported locale variants normalize and unsupported locale falls back to English', () {
    for (final entry in {
      'ko-KR': 'ko',
      'ja_JP': 'ja',
      'en-GB': 'en',
      'fr': 'en',
    }.entries) {
      expect(
        capture(language: entry.key).toJson()['output_language'],
        entry.value,
      );
    }
  });

  test('large MIDI facts stay bounded and exclude unrecognized fields', () {
    final clip = CommentAssistanceClipSnapshot(
      geometry: const CommentClipGeometry(
        clipRef: 'midi',
        laneRef: 'lane-1',
        startUs: 0,
        durationUs: 4000000,
        sourceStartUs: 0,
        sourceEndUs: 4000000,
        midiSourceTempo: 120,
      ),
      facts: {
        'instrumentName': 'Piano',
        'relevantMidiNotes': List.generate(
          40,
          (i) => {
            'pitch': 60,
            'startBeat': i.toDouble(),
            'lengthBeats': 1.0,
            'velocity': .8,
            'path': 'PRIVATE',
          },
        ),
      },
    );
    final body = capture(
      document: clipDocument(
        ClipCommentAnchor.midi(clipRef: 'midi', sourceBeat: 1),
      ),
      snapshot: project(clips: [clip]),
    ).toJson();
    final facts = body['current_context']['facts']['clip'];
    expect(facts['relevantMidiNotes'], hasLength(32));
    expect(facts['midiNotesOmitted'], true);
    expect(jsonEncode(body), isNot(contains('PRIVATE')));
    expect(() => clip.facts['gain'] = .1, throwsUnsupportedError);
  });

  test('invalid numerical facts and response Unicode are rejected', () {
    expect(() => project(digest: ''), throwsFormatException);
    expect(
      () => CommentAssistanceProjectSnapshot(
        tempo: double.nan,
        meterNumerator: 4,
        meterDenominator: 4,
        musicDigest: 'music',
      ),
      throwsFormatException,
    );
    expect(
      () => validateCommentAssistanceText('x' * 4001),
      throwsFormatException,
    );
    expect(
      () => validateCommentAssistanceText(String.fromCharCode(0xd800)),
      throwsFormatException,
    );
    expect(() => validateCommentAssistanceText('   '), throwsFormatException);
  });

  test('unknown audio source tempo is omitted without changing saved comment context', () {
    for (final tempo in [0.0, -1.0, 120.0]) {
      final raw = jsonDecode(
        jsonEncode(
          clipDocument(
            ClipCommentAnchor.audio(clipRef: 'audio', sourceTimeUs: 1000000),
          ).toJson(),
        ),
      ) as Map<String, dynamic>;
      final thread = (raw['threads'] as List).first as Map;
      (thread['creationContext'] as Map)['facts'] = {
        'clip': {'sourceTempo': tempo, 'gain': 0.0},
      };
      final document = ProjectCommentsDocument.fromJson(raw);
      final before = jsonEncode(document.toJson());
      final body = capture(document: document).toJson();
      final facts = body['source']['creation_context']['facts']['clip'] as Map;
      expect(facts['gain'], 0.0);
      expect(facts.containsKey('sourceTempo'), tempo > 0);
      expect(jsonEncode(document.toJson()), before);
      final current = CommentAssistanceClipSnapshot(
        geometry: const CommentClipGeometry(
          clipRef: 'audio',
          laneRef: 'lane-1',
          startUs: 0,
          durationUs: 2000000,
          sourceStartUs: 0,
          sourceEndUs: 2000000,
        ),
        facts: {'sourceTempo': tempo},
      );
      expect(current.facts.containsKey('sourceTempo'), tempo > 0);
    }
  });

  test('autosave alone preserves validity while the original request keeps its provenance', () {
    final pending = CommentAssistanceProjectSnapshot(
      tempo: 122,
      meterNumerator: 4,
      meterDenominator: 4,
      musicDigest: 'current-music',
      laneLabels: const {'lane-1': 'Drums current'},
      hasUnsavedChanges: true,
    );
    final request = capture(snapshot: pending);
    final saved = capture(snapshot: project());
    expect(
      request.toJson()['current_context']['facts']['musicHasUnsavedChanges'],
      isTrue,
    );
    expect(
      saved.toJson()['current_context']['facts']['musicHasUnsavedChanges'],
      isFalse,
    );
    expect(request.sourceFingerprint, saved.sourceFingerprint);
    expect(
      request.matchesCurrent(
        document: commentDocument(),
        project: project(),
        canLocate: true,
      ),
      isTrue,
    );
    expect(
      request.matchesCurrent(
        document: commentDocument(),
        project: project(digest: 'different-music'),
        canLocate: true,
      ),
      isFalse,
    );
  });

  test(
    'saved matching ignores only opening digest and current save provenance',
    () {
      final initial = capture();
      final savedOpening = capture(
        snapshot: project(digest: 'different-opening-json'),
      );
      expect(initial.sourceFingerprint, isNot(savedOpening.sourceFingerprint));
      expect(
        initial.persistenceFingerprint,
        savedOpening.persistenceFingerprint,
      );
      expect(
        initial.matchesCurrent(
          document: commentDocument(),
          project: project(digest: 'different-opening-json'),
          canLocate: true,
        ),
        isFalse,
      );
      final musicalChange = capture(
        snapshot: CommentAssistanceProjectSnapshot(
          tempo: 130,
          meterNumerator: 4,
          meterDenominator: 4,
          musicDigest: 'different-opening-json',
        ),
      );
      expect(
        initial.persistenceFingerprint,
        isNot(musicalChange.persistenceFingerprint),
      );
      final before = initial.encodedBody;
      expect(initial.persistenceFingerprint, initial.persistenceFingerprint);
      expect(initial.encodedBody, before);
    },
  );

  test('saved reply matching includes its root, original context and live target facts', () {
    final raw = commentDocumentJson();
    (((raw['threads'] as List).first as Map)['messages'] as List).add(
      commentMessageJson(id: 'reply', text: 'A reply'),
    );
    final initial = capture(
      document: ProjectCommentsDocument.fromJson(raw),
      message: 'reply',
    );
    for (final change in ['root', 'context', 'root-deleted']) {
      final changed = jsonDecode(jsonEncode(raw)) as Map<String, Object?>;
      final thread = (changed['threads'] as List).first as Map;
      if (change == 'root') {
        (thread['messages'] as List).first['originalText'] = 'Edited root';
      }
      if (change == 'context') {
        (thread['creationContext'] as Map)['tempo'] = 125;
      }
      if (change == 'root-deleted') {
        (thread['messages'] as List).first['deletedAtUtc'] = commentCreatedAt;
      }
      expect(
        capture(
          document: ProjectCommentsDocument.fromJson(changed),
          message: 'reply',
        ).persistenceFingerprint,
        isNot(initial.persistenceFingerprint),
      );
    }
    final document = clipDocument(
      ClipCommentAnchor.audio(clipRef: 'audio', sourceTimeUs: 1000000),
    );
    CommentAssistanceClipSnapshot clip(double gain) =>
        CommentAssistanceClipSnapshot(
          geometry: const CommentClipGeometry(
            clipRef: 'audio',
            laneRef: 'lane-1',
            startUs: 0,
            durationUs: 2000000,
            sourceStartUs: 0,
            sourceEndUs: 2000000,
          ),
          facts: {'gain': gain},
        );
    expect(
      capture(
        document: document,
        snapshot: project(clips: [clip(.5)]),
      ).persistenceFingerprint,
      isNot(
        capture(
          document: document,
          snapshot: project(clips: [clip(.9)]),
        ).persistenceFingerprint,
      ),
    );
  });

  test('each explicit retry allocates a new request ID with the same immutable source', () {
    CommentAssistanceRequest make() => CommentAssistanceRequest.capture(
      document: commentDocument(),
      threadId: 'thread-1',
      messageId: 'thread-1-root',
      project: project(),
      canLocate: true,
    );
    final a = make(), b = make();
    expect(a.requestId, isNot(b.requestId));
    expect(a.sourceFingerprint, b.sourceFingerprint);
  });
}
