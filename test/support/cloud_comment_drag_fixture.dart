import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/models/cloud_project_comments.dart';

import 'cloud_comments_fixture.dart';
import 'cloud_download_fixture.dart';

/// Real cloud reader/outbox/persistence with an in-memory HTTP boundary.
class CloudCommentDragFixture {
  CloudCommentDragFixture(
    this.library, {
    this.author = 'owner',
    this.canMove = true,
    this.imported = false,
  });

  final Directory library;
  final String author;
  final bool canMove;
  final bool imported;
  final AuthService auth = downloadAuth();
  final moves = <Map<String, dynamic>>[];
  final controllers = <ProjectCommentsController>[];
  late final client = DownloadTestClient((request) async {
    if (request.method == 'GET') {
      final page = cloudCommentPage(entries: entries, revision: version);
      final capabilities = page['capabilities'] as Map;
      capabilities['canMoveThread'] = canMove;
      if (canMove) (capabilities['operations'] as List).add('move_thread');
      return downloadJson(page);
    }
    expect(request.method, 'POST');
    final payload =
        jsonDecode((request as http.Request).body) as Map<String, dynamic>;
    expect(payload['type'], 'move_thread');
    expect(payload['expected_thread_version'], version);
    expect(author, 'owner');
    expect(canMove, true);
    moves.add(payload);
    location = Map<String, dynamic>.from(payload['location_anchor'] as Map);
    version++;
    return downloadJson({
      'acknowledgement': {
        'operation_id': payload['operation_id'],
        'type': 'move_thread',
        'document_id': cloudCommentDocumentId('cp-1'),
        'thread_id': payload['thread_id'],
        'thread_version': version,
        'revision': version,
        'server_created_at_utc': '2026-10-16T00:00:00.000Z',
      },
      'entries': entries.take(1).toList(),
    });
  });
  int version = 1;
  Map<String, dynamic>? location;

  List<Map<String, dynamic>> get entries {
    final result = cloudCommentEntries();
    final thread = result.first['thread'] as Map;
    thread['anchor'] = {'type': 'timeline', 'timeUs': 1000000, 'laneRef': '1'};
    (thread['creationContext'] as Map)['timeUs'] = 1000000;
    (thread['creationContext'] as Map)['laneRef'] = '1';
    thread['creator'] = imported ? 'account:$author' : author;
    thread['version'] = version;
    if (location != null) thread['locationAnchor'] = location;
    (result.last['message'] as Map)['authorRef'] = imported ? 'account:$author' : author;
    if (imported) (result.last['message'] as Map)['provenance'] = 'imported';
    return result;
  }

  Future<ProjectCommentsController> open() async {
    final reader = ProjectCommentsCloudReader(
      library: library,
      operation: CloudDownloadOperation(auth),
      target: CloudProjectCommentsTarget.fromProject({
        'cloudAccountId': 'owner',
        'cloudProjectId': 'cp-1',
      }, accountId: 'owner'),
      service: ProjectCommentsService(
        baseUrl: 'https://api.test/prod',
        enabled: true,
        createThreadsEnabled: true,
        messageChangesEnabled: true,
        httpClient: client,
      ),
    );
    final controller = ProjectCommentsController(
      directory: Directory('${library.path}/replaceable'),
      authorRef: 'owner',
      authorDisplaySnapshot: const {'displayName': 'Owner'},
      originalLanguage: 'ko',
      cloudReader: reader,
      enabled: true,
    );
    controllers.add(controller);
    await controller.load();
    expect(controller.lastError, isNull);
    expect(controller.threads, hasLength(1));
    return controller;
  }

  Future<void> dispose() async {
    for (final controller in controllers) {
      controller.dispose();
    }
    client.close();
    auth.dispose();
    await library.delete(recursive: true);
  }
}
