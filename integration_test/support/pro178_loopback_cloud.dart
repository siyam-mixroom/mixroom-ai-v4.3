import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/models/entitlement_models.dart';

/// Real streaming HTTP with server-side ZIP verification off the UI isolate.
/// Production validators still see HTTPS origins; only this client redirects
/// the two fixture hosts to a loopback socket. Unexpected traffic fails closed.
class Pro178LoopbackCloud {
  Pro178LoopbackCloud._(this._isolate, this._events, this._commands, int port)
    : service = _Service(_LoopbackClient(port));
  final Isolate _isolate;
  final ReceivePort _events;
  final SendPort _commands;
  final CloudProjectService service;
  final uploads = <Map<String, dynamic>>[];
  final failures = <String>[];
  int initialized = 0, completed = 0, aborted = 0, unexpected = 0;
  final unexpectedRequests = <Map<String, dynamic>>[];

  static Future<Pro178LoopbackCloud> start(Directory root) async {
    final events = ReceivePort();
    final ready = Completer<Pro178LoopbackCloud>();
    Pro178LoopbackCloud? cloud;
    final isolate = await Isolate.spawn(_serve, [events.sendPort, root.path]);
    events.listen((dynamic event) {
      final row = Map<String, dynamic>.from(event as Map);
      if (row['kind'] == 'ready') {
        cloud = Pro178LoopbackCloud._(
          isolate,
          events,
          row['commands'] as SendPort,
          row['port'] as int,
        );
        ready.complete(cloud);
        return;
      }
      final current = cloud!;
      switch (row['kind']) {
        case 'uploaded':
          current.uploads.add(row);
        case 'initialized':
          current.initialized++;
        case 'completed':
          current.completed++;
        case 'aborted':
          current.aborted++;
        case 'unexpected':
          current.unexpected++;
          current.unexpectedRequests.add(row);
        case 'failure':
          current.failures.add(row['error'] as String);
      }
    });
    return ready.future.timeout(const Duration(seconds: 10));
  }

  void releaseUploads() => _commands.send('release');
  Future<void> close() async {
    service.close();
    _commands.send('release');
    _isolate.kill(priority: Isolate.immediate);
    _events.close();
  }
}

class _Service extends CloudProjectService {
  _Service(http.Client client)
    : super(
        httpClient: client,
        authenticatedDownloadsEnabled: true,
        viewerDownloadsEnabled: true,
        sharingEnabled: true,
        invitationLinksEnabled: true,
        ownerUploadsEnabled: true,
        uploadStorageOrigins: 'https://objects.pro178.test',
        sharingApiBaseUrl: 'https://api.pro178.test',
        downloadGatewayUrl: 'https://api.pro178.test',
      );
  @override
  bool get invitationEntryEnabled => true;
  // Discovery is unrelated to the publication under test. Local library,
  // preparation, authorization and access-management widgets remain real.
  @override
  Future<CloudProjectAccessSnapshot> listProjects({
    required AuthService auth,
  }) async => CloudProjectAccessSnapshot(
    cloudProjects: const [],
    summary: const CollaborationAccessSummary(
      organizationCount: 0,
      workspaceCount: 0,
      cloudProjectCount: 0,
    ),
    configurable: false,
    storage: CloudProjectStorageSummary.fromJson({}),
  );
}

class _LoopbackClient extends http.BaseClient {
  _LoopbackClient(this.port);
  final int port;
  final IOClient _client = IOClient();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (!{
      'api.pro178.test',
      'objects.pro178.test',
    }.contains(request.url.host)) {
      throw StateError(
        'Unexpected verification HTTP destination: ${request.url}',
      );
    }
    final forwarded = _ForwardedRequest(
      request,
      request.url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
    return _client.send(forwarded);
  }

  @override
  void close() => _client.close();
}

class _ForwardedRequest extends http.BaseRequest with http.Abortable {
  _ForwardedRequest(this.source, Uri url) : super(source.method, url) {
    headers.addAll(source.headers);
    followRedirects = false;
    contentLength = source.contentLength;
  }
  final http.BaseRequest source;
  @override
  Future<void>? get abortTrigger =>
      source is http.Abortable ? (source as http.Abortable).abortTrigger : null;
  @override
  http.ByteStream finalize() {
    super.finalize();
    return source.finalize();
  }
}

Future<void> _serve(List<dynamic> args) async {
  final parent = args[0] as SendPort;
  final root = Directory(args[1] as String);
  final commands = ReceivePort();
  final release = Completer<void>();
  commands.listen((dynamic command) {
    if (command == 'release' && !release.isCompleted) release.complete();
  });
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final sessions = <String, Map<String, dynamic>>{};
  Map<String, dynamic>? published;
  var uploadCount = 0;
  parent.send({
    'kind': 'ready',
    'port': server.port,
    'commands': commands.sendPort,
  });
  void event(String kind, [Map<String, dynamic> fields = const {}]) =>
      parent.send({'kind': kind, ...fields});
  Future<void> reply(
    HttpRequest request,
    Map<String, dynamic> body, {
    int code = 200,
  }) async {
    request.response.statusCode = code;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(body));
    await request.response.close();
  }

  server.listen((request) async {
    try {
      final path = request.uri.path;
      if (request.method == 'PUT' && path.startsWith('/staging/')) {
        final operation = path.split('/').last;
        final session = sessions[operation]!;
        final file = File('${root.path}/uploaded-${++uploadCount}.zip');
        final sink = file.openWrite();
        try {
          await sink.addStream(request);
        } finally {
          await sink.close();
        }
        final bytes = await file.readAsBytes();
        final digest = base64Encode(md5.convert(bytes).bytes);
        if (digest != session['content_md5'] ||
            bytes.length != session['size_bytes']) {
          throw StateError('Uploaded size/MD5 mismatch');
        }
        final archive = ZipDecoder().decodeBytes(bytes);
        final audio = <String, String>{};
        for (final entry in archive.files) {
          if (entry.isFile && entry.name.endsWith('.wav')) {
            audio[entry.name] = sha256
                .convert(entry.content as List<int>)
                .toString();
          }
        }
        final meta = jsonDecode(
          utf8.decode(archive.findFile('project.json')!.content as List<int>),
        );
        event('uploaded', {
          'operation_id': operation,
          'bytes': bytes.length,
          'content_md5': digest,
          'audio_sha256': audio,
          'project': meta,
          'path': file.path,
        });
        // The first PUT is deliberately held to test real cancellation.
        await release.future;
        request.response.statusCode = 200;
        await request.response.close();
        return;
      }
      if (request.method == 'GET' && path == '/v1/cloud-projects/groups/me') {
        await reply(request, {
          'cloud_projects': [],
          'groups': [],
          'next_cursor': null,
        });
        return;
      }
      if (request.method == 'GET' && path.endsWith('/link')) {
        await reply(request, {
          'group_id': published!['group_id'],
          'owner_user_id': 'owner',
          'link_version': 'a' * 64,
          'general_access': 'restricted',
          'enabled': false,
          'has_link': false,
          'configured': true,
        });
        return;
      }
      if (request.method == 'GET' && path.endsWith('/access')) {
        await reply(request, {
          'group_id': published!['group_id'],
          'owner_user_id': 'owner',
          'owner_profile': {
            'user_id': 'owner',
            'username': 'owner',
            'display_name': 'Owner',
          },
          'grants': [],
          'next_cursor': null,
        });
        return;
      }
      if (request.method == 'POST' && path.endsWith('/downloads')) {
        final session = sessions.values.lastWhere(
          (s) => s['status'] == 'completed',
        );
        await reply(request, {
          'project_id': published!['project_id'],
          'group_id': published!['group_id'],
          'owner_user_id': 'owner',
          'role': 'owner',
          'revision': published!['document_revision'],
          'size_bytes': session['size_bytes'],
          'content_md5': session['content_md5'],
          'etag': '"loopback-object"',
          'expires_at_epoch': 2000000000,
          'download_path': '/v1/cloud-projects/downloads/content',
          'transfer_token': 'fixture-token',
        });
        return;
      }
      if (request.method == 'GET' && path.contains('/members/')) {
        await reply(request, {
          'cloud_project': {
            ...published!,
            'storage_mode': 'blob_mixroom',
            'can_write': false,
            'owner_profile': {
              'user_id': 'owner',
              'username': 'owner',
              'display_name': 'Owner',
            },
          },
        });
        return;
      }
      if (path.contains('/upload-sessions')) {
        final parts = path.split('/');
        final index = parts.indexOf('upload-sessions');
        final project = parts[index - 1];
        if (parts.length == index + 1 && request.method == 'POST') {
          final body = jsonDecode(
            await utf8.decoder.bind(request).join(),
          ) as Map<String, dynamic>;
          final operation = body['operation_id'] as String;
          final session = sessions.putIfAbsent(
            operation,
            () => {
              'status': 'pending',
              'operation_id': operation,
              'owner_user_id': 'owner',
              'project_id': project,
              'group_id': project,
              if (body.containsKey('source_mode'))
                'source_mode': body['source_mode'],
              if (body.containsKey('local_project_id'))
                'local_project_id': body['local_project_id'],
              'base_revision': body['expected_revision'],
              'name': body['name'],
              'size_bytes': body['size_bytes'],
              'content_md5': body['content_md5'],
              'expires_at_epoch': 2000000000,
            },
          );
          event('initialized');
          await reply(request, {
            ...session,
            'upload_url': 'https://objects.pro178.test/staging/$operation',
            'upload_headers': {
              'content-type': 'application/octet-stream',
              'content-md5': session['content_md5'],
            },
          });
          return;
        }
        final operation = parts[index + 1];
        final session = sessions[operation];
        if (session == null) {
          await reply(request, {'code': 'SESSION_NOT_FOUND'}, code: 404);
          return;
        }
        if (request.method == 'POST' && path.endsWith('/abort')) {
          if (session['status'] == 'pending') {
            session['status'] = 'aborted';
            event('aborted');
          }
        } else if (request.method == 'POST' && path.endsWith('/complete')) {
          if (session['status'] != 'pending') {
            throw StateError('Completing a cancelled session');
          }
          session['status'] = 'completed';
          final revision = (session['base_revision'] as int) + 1;
          final receipt = 'cloud_project_upload#${'a' * 64}';
          session['publication'] = {
            'revision': revision,
            'size_bytes': session['size_bytes'],
            'content_md5': session['content_md5'],
            'etag': '"loopback-object"',
            'publication_id': receipt,
          };
          published = {
            'project_id': project,
            'user_id': 'owner',
            'owner_user_id': 'owner',
            'role': 'owner',
            'group_id': project,
            'member_kind': 'original',
            'status': 'active',
            'storage_mode': 's3_mixroom',
            'name': session['name'],
            'document_revision': revision,
            'document_size_bytes': session['size_bytes'],
            'document_upload_session_id': receipt,
            if (session['source_mode'] == 'create_original')
              'local_project_id': session['local_project_id'],
          };
          session['cloud_project'] = published;
          event('completed');
        }
        await reply(request, session);
        return;
      }
      event('unexpected', {'method': request.method, 'path': path});
      await reply(request, {'code': 'UNEXPECTED_REQUEST'}, code: 500);
    } catch (error, stack) {
      event('failure', {'error': '$error\n$stack'});
      try {
        await reply(request, {'code': 'FIXTURE_FAILURE'}, code: 500);
      } catch (_) {}
    }
  });
}
