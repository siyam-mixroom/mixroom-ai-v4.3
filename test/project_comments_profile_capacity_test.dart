import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_comments_fixture.dart';
import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'full message pages retain 100 author profiles plus the current caller',
    () async {
      SharedPreferences.setMockInitialValues({});
      final auth = downloadAuth();
      final operation = CloudDownloadOperation(auth);
      final entries = cloudCommentEntries();
      entries.first['thread']['creator'] = 'member-0';
      final threadId = entries.first['thread']['id'];
      final prototype = entries.last['message'] as Map;
      entries.removeLast();
      for (var i = 0; i < 199; i++) {
        entries.add({
          'kind': 'message',
          'thread_id': threadId,
          'message': {
            ...prototype,
            'id': 'message-$i',
            'authorRef': 'member-$i',
          },
        });
      }
      final client = DownloadTestClient((request) {
        final start = int.parse(request.url.queryParameters['cursor'] ?? '0');
        final pageEntries = entries.skip(start).take(100).toList();
        return downloadJson({
          ...cloudCommentPage(
            entries: pageEntries,
            cursor: start == 0 ? '100' : null,
          ),
          'author_profiles': {
            'owner': {'displayName': 'Current caller', 'accessLabel': 'Owner'},
            for (final entry in pageEntries)
              if (entry['kind'] == 'message')
                entry['message']['authorRef']: {
                  'displayName': 'Current author',
                  'accessLabel': 'Viewer',
                },
          },
        });
      });
      final service = ProjectCommentsService(
        httpClient: client,
        enabled: true,
        baseUrl: 'https://fixture.test',
      );
      try {
        final snapshot = await service.read(
          operation,
          CloudProjectCommentsTarget.fromProject({
            'cloudProjectId': 'cp-1',
            'cloudAccountId': 'owner',
          }, accountId: 'owner'),
        );
        expect(snapshot.document.threads.single.messages.length, 199);
        expect(snapshot.authorProfiles.length, 200);
        expect(snapshot.authorProfiles['member-198']?['accessLabel'], 'Viewer');
      } finally {
        operation.dispose();
        service.close();
        auth.dispose();
      }
    },
  );
  test('valid maximum discussion remains readable with optional long author photos', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = downloadAuth();
    final operation = CloudDownloadOperation(auth);
    final name = 'N' * 232, username = 'u' * 232;
    final threads = <ProjectCommentThread>[];
    final entries = <Map<String, dynamic>>[];
    for (var i = 0; i < 1000; i++) {
      final messages = [
        for (var j = 0; j < 10; j++)
          ProjectCommentMessage.fromJson({
            ...commentMessageJson(id: 'message-$i-$j', text: 'Feedback'),
            'version': 1,
            'authorRef': 'member-$i-$j',
            'provenance': 'serverVerified',
            'authorDisplaySnapshot': {
              'displayName': name,
              'username': username,
            },
          }),
      ];
      final thread = ProjectCommentThread.fromJson({
        ...commentThreadJson(id: 'thread-$i'),
        'version': 1,
        'creator': messages.first.authorRef,
        'memberRef': 'cp-1',
        'messages': messages.map((m) => m.toJson()).toList(),
      });
      threads.add(thread);
      entries.add({
        'kind': 'thread',
        'thread': {...thread.toJson()}..remove('messages'),
      });
      for (final message in messages) {
        entries.add({
          'kind': 'message',
          'thread_id': thread.id,
          'message': message.toJson(),
        });
      }
    }
    final document = ProjectCommentsDocument(
      documentId: cloudCommentDocumentId('cp-1'),
      threads: threads,
    );
    expect(
      utf8.encode(jsonEncode(document.toJson())).length,
      lessThan(ProjectCommentLimits.documentBytes),
    );
    var wireBytes = 0;
    final client = DownloadTestClient((request) {
      final start = int.parse(request.url.queryParameters['cursor'] ?? '0');
      final pageEntries = entries.skip(start).take(100).toList();
      final page = {
        ...cloudCommentPage(
          entries: pageEntries,
          cursor: start + pageEntries.length < entries.length
              ? '${start + pageEntries.length}'
              : null,
        ),
        'author_profiles': {
          for (final e in pageEntries)
            if (e['kind'] == 'message')
              e['message']['authorRef']: {
                'displayName': name,
                'username': username,
                'accessLabel': 'Viewer',
                'avatarUrl': 'https://photos.test/${'a' * 1980}.png',
              },
        },
      };
      wireBytes += utf8.encode(jsonEncode(page)).length;
      return downloadJson(page);
    });
    final service = ProjectCommentsService(
      httpClient: client,
      enabled: true,
      baseUrl: 'https://fixture.test',
    );
    try {
      final snapshot = await service.read(
        operation,
        CloudProjectCommentsTarget.fromProject({
          'cloudProjectId': 'cp-1',
          'cloudAccountId': 'owner',
        }, accountId: 'owner'),
      );
      expect(snapshot.document.threads.length, 1000);
      expect(snapshot.authorProfiles.length, 10000);
      expect(wireBytes, greaterThan(32 * 1024 * 1024));
    } finally {
      operation.dispose();
      service.close();
      auth.dispose();
    }
  });
}
