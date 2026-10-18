import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixroom/core/privacy/comment_training_consent.dart';
import 'package:mixroom/helpers/project_comment_capture.dart';
import 'package:mixroom/helpers/project_comment_capture_delivery.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('unrecognized portable anchor fields never enter dedicated capture', () {
    final thread = ProjectCommentThread.fromJson({
      ...commentThreadJson(),
      'anchor': {
        ...commentThread().anchor.toJson(),
        'future': {'refresh_token': 'never-send-this-token'},
      },
    });
    final event = commentCaptureEvent(
      actorRef: thread.creator,
      documentId: commentDocumentId,
      type: 'created',
      thread: thread,
    );
    expect(jsonEncode(event), isNot(contains('never-send-this-token')));
    expect(
      thread.anchor.toJson()['future'],
      isNotNull,
    ); // Portable source is preserved.
  });
  test('legacy location paths cannot be queued as training identifiers', () {
    final raw = commentThreadJson(), original = commentThread();
    final thread = ProjectCommentThread.fromJson({
      ...raw,
      'anchor': {...original.anchor.toJson(), 'laneRef': '/Users/private/lane'},
      'creationContext': {
        ...original.creationContext.toJson(),
        'laneRef': '/Users/private/lane',
      },
    });
    final state = ProjectCommentsState(document: commentDocument());
    final event = commentCaptureEvent(
      actorRef: thread.creator,
      documentId: commentDocumentId,
      type: 'created',
      thread: thread,
    );
    expect(
      appendCommentCapture(
        state,
        event,
        thread.creator,
      ).device.containsKey(commentCaptureQueueKey),
      false,
    );
  });
  test(
    'unsafe pre-existing queue bytes stay local and cannot reach HTTP',
    () async {
      SharedPreferences.setMockInitialValues({});
      await CommentTrainingConsent.setEnabled(true, accountId: 'owner');
      final root = await Directory.systemTemp.createTemp(
        'pro11_capture_privacy_',
      );
      final auth = downloadAuth();
      var requests = 0;
      final event = {
        ...commentCaptureEvent(
          actorRef: 'account:owner',
          documentId: commentDocumentId,
          type: 'resolved',
          thread: commentThread(),
        ),
        'creation_context': {
          ...commentThread().creationContext.toJson(),
          'laneRef': '/Users/private/lane',
        },
      };
      await const ProjectCommentsStore().update(
        root,
        (_) => ProjectCommentsState(
          document: commentDocument(),
          device: {
            commentCaptureQueueKey: [
              {
                'owner': 'account:owner',
                'account': 'owner',
                'attempts': 0,
                'event': event,
              },
            ],
          },
        ),
      );
      final delivery = ProjectCommentCaptureDelivery(
        auth: auth,
        directory: () => root,
        isCurrent: () => true,
        baseUrl: 'https://capture.test',
        client: MockClient((_) async {
          requests++;
          return http.Response('{}', 400);
        }),
      );
      try {
        await delivery.drain();
        expect(requests, 0);
        final saved = (await const ProjectCommentsStore().load(root)).state!;
        expect(
          (saved.device[commentCaptureQueueKey] as List).single['paused'],
          true,
        );
        expect(jsonEncode(saved.toJson()), contains('/Users/private/lane'));
      } finally {
        delivery.close();
        auth.dispose();
        await root.delete(recursive: true);
      }
    },
  );
}
