import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/widgets/cloud_project_share_panel.dart';
import 'package:mixroom/widgets/cloud_project_link_controls.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_project_sharing_service_test.dart' show receipt;
import 'support/cloud_download_fixture.dart';

class _AvatarNetwork extends HttpOverrides {}

final accessVersion = List.filled(64, 'a').join();
Map<String, dynamic> accessGrant([Map<String, dynamic> changes = const {}]) => {
  'recipient': {
    'user_id': 'recipient',
    'username': 'recipient',
    'display_name': 'Recipient',
    'available': true,
  },
  'role': 'viewer',
  'grant_version': accessVersion,
  ...changes,
};
Map<String, dynamic> peoplePage({
  List<Map<String, dynamic>>? grants,
  String? cursor,
}) => {
  'group_id': 'cp-1',
  'owner_user_id': 'owner',
  'owner_profile': {
    'user_id': 'owner',
    'username': 'owner',
    'display_name': 'Owner',
    'available': true,
  },
  'grants': grants ?? [accessGrant()],
  'next_cursor': cursor,
};
Map<String, dynamic> removalResult([Map<String, dynamic> changes = const {}]) =>
    {
      'removal_id': 'cloud_project_removal#${List.filled(64, 'b').join()}',
      'group_id': 'cp-1',
      'owner_user_id': 'owner',
      'recipient_user_id': 'recipient',
      'expected_grant_version': accessVersion,
      'outcome': 'removed',
      'email_event': {'status': 'pending'},
      ...changes,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AuthService auth;
  late CloudDownloadOperation operation;
  final project = downloadProject({'document_upload_session_id': receipt});
  final screenshotDirectory =
      Platform.environment['CLOUD_ACCESS_UI_SCREENSHOTS'];
  setUpAll(() async {
    if (screenshotDirectory != null) {
      final font = FontLoader('Pretendard')
        ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))
        ..addFont(rootBundle.load('assets/fonts/Pretendard-SemiBold.otf'));
      await font.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = downloadAuth();
    operation = CloudDownloadOperation(auth);
  });
  tearDown(() {
    operation.dispose();
    auth.dispose();
  });
  CloudProjectService service(
    DownloadTestClient client, {
    bool enabled = true,
  }) {
    final value = CloudProjectService(
      httpClient: client,
      sharingEnabled: enabled,
      authenticatedDownloadsEnabled: true,
      viewerDownloadsEnabled: true,
      editorOpeningEnabled: false,
      invitationLinksEnabled: false,
      sharingApiBaseUrl: 'https://api.test',
      downloadGatewayUrl: 'https://gateway.test',
    );
    addTearDown(value.close);
    return value;
  }

  Matcher failure(String code) =>
      throwsA(isA<CloudSharingException>().having((e) => e.code, 'code', code));

  test('people list uses current owner account without publication readiness or content fetch', () async {
    final client = DownloadTestClient((r) {
      expect(r.method, 'GET');
      expect(r.url.path, '/v1/cloud-projects/groups/cp-1/access');
      expect(r.url.queryParameters, {'limit': '25', 'cursor': 'opaque'});
      expect(r.followRedirects, false);
      expect(r.headers['Authorization'], 'Bearer access');
      return downloadJson(peoplePage());
    });
    final page = await service(client).listProjectAccess(
      operation: operation,
      project: downloadProject(),
      cursor: 'opaque',
    );
    expect(page.owner.userId, 'owner');
    expect(page.grants.single.version, accessVersion);
    expect(page.grants.single.role, 'viewer');
    expect(client.requests, hasLength(1));
  });
  test('removal sends exact version and operation ID without reauthorizing storage', () async {
    final client = DownloadTestClient((r) {
      expect(r.method, 'DELETE');
      expect(r.url.path, '/v1/cloud-projects/groups/cp-1/grants/recipient');
      expect(r.followRedirects, false);
      expect(jsonDecode((r as http.Request).body), {
        'operation_id': 'one-removal',
        'expected_grant_version': accessVersion,
      });
      return downloadJson(removalResult());
    });
    final result = await service(client).removeViewer(
      operation: operation,
      project: downloadProject(),
      recipientId: 'recipient',
      operationId: 'one-removal',
      expectedGrantVersion: accessVersion,
    );
    expect(result.outcome, 'removed');
    expect(result.emailStatus, 'pending');
    expect(client.requests, hasLength(1));
  });
  test(
    'people data supports unavailable accounts and read-only Editor rows only',
    () {
      final page = CloudProjectPeoplePage.parse(
        peoplePage(
          grants: [
            accessGrant({
              'role': 'editor',
              'recipient': {
                'user_id': 'recipient',
                'username': '',
                'display_name': '',
                'available': false,
              },
            }),
          ],
        ),
        accountId: 'owner',
        groupId: 'cp-1',
      );
      expect(page.grants.single.role, 'editor');
      expect(page.grants.single.label, 'Unavailable account');
    },
  );
  test('public profile avatars are optional and malformed URLs retain initials', () {
    for (final value in [null, '', 42, 'file:///private/avatar.png', 'data:image/png;base64,abc',
      'https://', 'https://user:secret@images.example/a.png', 'https://images.example/a b.png',
      'https://images.example/${'x' * 2049}']) {
      expect(CloudProjectUserSummary.fromJson({'avatar_url': value}).avatarUrl, isNull);
    }
    for (final url in ['https://images.example/avatar.png', 'http://images.example/avatar.png',
      'https://images.example/avatar.jpg?signature=${'a' * 600}']) {
      expect(CloudProjectUserSummary.fromJson({'avatar_url': ' $url '}).avatarUrl, url);
    }
    expect(CloudProjectUserSummary.fromJson({
      'avatar_url': 'https://images.example/avatar.png', 'available': false,
    }).avatarUrl, isNull);
  });
  for (final field in [
    'group_id',
    'owner_user_id',
    'owner_profile',
    'grants',
    'next_cursor',
  ]) {
    test(
      'rejects malformed people $field without permission defaults',
      () async {
        final page = peoplePage();
        page[field] = field == 'owner_profile'
            ? {'user_id': 'other'}
            : field == 'next_cursor'
            ? '\nsecret'
            : 'wrong';
        final value = service(DownloadTestClient((_) => downloadJson(page)));
        await expectLater(
          value.listProjectAccess(operation: operation, project: project),
          failure('INVALID_RESPONSE'),
        );
      },
    );
  }
  test('rejects invalid grants and duplicate identities', () {
    for (final row in [
      accessGrant({'role': 'owner'}),
      accessGrant({'grant_version': 'wrong'}),
      accessGrant({
        'recipient': {
          'user_id': 'owner',
          'username': 'owner',
          'display_name': 'Owner',
          'available': true,
        },
      }),
    ]) {
      expect(
        () => CloudProjectPeoplePage.parse(
          peoplePage(grants: [row]),
          accountId: 'owner',
          groupId: 'cp-1',
        ),
        failure('INVALID_RESPONSE'),
      );
    }
    expect(
      () => CloudProjectPeoplePage.parse(
        peoplePage(grants: [accessGrant(), accessGrant()]),
        accountId: 'owner',
        groupId: 'cp-1',
      ),
      failure('INVALID_RESPONSE'),
    );
  });
  test('removal receipts reject another recipient version or owner and accept durable no-op', () {
    for (final field in [
      'owner_user_id',
      'group_id',
      'recipient_user_id',
      'expected_grant_version',
      'removal_id',
      'outcome',
    ]) {
      expect(
        () => CloudViewerRemovalResult.parse(
          removalResult({field: 'wrong'}),
          accountId: 'owner',
          groupId: 'cp-1',
          recipientId: 'recipient',
          expectedVersion: accessVersion,
        ),
        failure('INVALID_RESPONSE'),
      );
    }
    final result = CloudViewerRemovalResult.parse(
      removalResult({
        'outcome': 'already_removed',
        'email_event': {'status': 'not_queued'},
      }),
      accountId: 'owner',
      groupId: 'cp-1',
      recipientId: 'recipient',
      expectedVersion: accessVersion,
    );
    expect(result.outcome, 'already_removed');
  });
  test('disabled entries and Owner removal are rejected before HTTP', () async {
    final client = DownloadTestClient(
      (_) => throw StateError('No request expected'),
    );
    await expectLater(
      service(
        client,
        enabled: false,
      ).listProjectAccess(operation: operation, project: project),
      failure('SHARING_DISABLED'),
    );
    await expectLater(
      service(client).removeViewer(
        operation: operation,
        project: project,
        recipientId: 'owner',
        operationId: 'self',
        expectedGrantVersion: accessVersion,
      ),
      failure('OWNER_GRANT_FIXED'),
    );
    expect(client.requests, isEmpty);
  });
  test('structured conflict is safe and preserves retry inputs', () async {
    final client = DownloadTestClient(
      (_) => downloadJson({
        'code': 'ACCESS_CHANGED',
        'error': 'secret raw body',
      }, status: 409),
    );
    try {
      await service(client).removeViewer(
        operation: operation,
        project: project,
        recipientId: 'recipient',
        operationId: 'same',
        expectedGrantVersion: accessVersion,
      );
      fail('Expected conflict');
    } on CloudSharingException catch (error) {
      expect(error.code, 'ACCESS_CHANGED');
      expect(error.statusCode, 409);
      expect(error.message, isNot(contains('secret')));
    }
  });
  test('redirected people response is rejected without fallback', () async {
    final client = DownloadTestClient(
      (_) => http.StreamedResponse(
        Stream.value([]),
        302,
        headers: {'location': 'https://objects.example'},
      ),
    );
    await expectLater(
      service(client).listProjectAccess(operation: operation, project: project),
      failure('SHARING_UNAVAILABLE'),
    );
    expect(client.requests, hasLength(1));
  });
  test('account changes cancel a pending people response', () async {
    final pending = Completer<http.StreamedResponse>();
    final value = service(DownloadTestClient((_) => pending.future));
    final response = value.listProjectAccess(
      operation: operation,
      project: project,
    );
    final assertion = expectLater(
      response,
      throwsA(isA<CloudDownloadException>()),
    );
    auth.debugPrimeSession(
      user: downloadUser('other'),
      tokens: downloadTokens(session: 'other'),
    );
    pending.complete(downloadJson(peoplePage()));
    await assertion;
  });

  Future<void> frames(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  final captureKey = GlobalKey();
  Future<void> pumpPanel(
    WidgetTester tester,
    CloudProjectService value, {
    Map<String, CloudViewerRemovalAttempt>? attempts,
    CloudProjectAccessItem? scopedProject,
    Size size = const Size(1180, 800),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Pretendard'),
        home: RepaintBoundary(
          key: captureKey,
          child: CloudProjectSharePanel(
            auth: auth,
            service: value,
            project: scopedProject ?? project,
            attempt: CloudViewerInvitationAttempt(),
            removalAttempts: attempts,
            isEnabled: () => true,
          ),
        ),
      ),
    );
    await frames(tester);
  }

  Future<void> confirm(WidgetTester tester) async {
    final menu = find.byKey(const ValueKey('cloud_person_menu_recipient'));
    await tester.ensureVisible(menu);
    await tester.tap(menu);
    await frames(tester);
    await tester.tap(find.byKey(const ValueKey('cloud_remove_menu_recipient')));
    await frames(tester);
    await tester.ensureVisible(
      find.byKey(const ValueKey('cloud_remove_confirm')),
    );
  }

  testWidgets('workspace admin keeps familiar Share while verification runs and never sees public links', (tester) async {
    final pending = Completer<http.StreamedResponse>();
    final scope = {'workspace_id': 'class-1', 'organization_id': 'school-1'};
    final scoped = downloadProject({...scope, 'user_id': 'student',
      'owner_user_id': 'student', 'can_manage_access': true,
      'document_upload_session_id': receipt});
    final people = peoplePage();
    people['owner_user_id'] = 'student';
    people['owner_profile'] = {'user_id': 'student', 'username': 'student', 'display_name': 'Student'};
    final client = DownloadTestClient((request) => request.url.host == 'gateway.test'
      ? pending.future : downloadJson(people));
    final value = CloudProjectService(httpClient: client, downloadGatewayUrl: 'https://gateway.test',
      sharingApiBaseUrl: 'https://api.test', authenticatedDownloadsEnabled: true,
      sharingEnabled: true, viewerDownloadsEnabled: true, editorOpeningEnabled: true,
      invitationLinksEnabled: true);
    addTearDown(value.close);
    await pumpPanel(tester, value, scopedProject: scoped);
    expect(find.byKey(const ValueKey('cloud_share_recipient')), findsOneWidget);
    expect(find.byType(CloudProjectLinkControls), findsNothing);
    expect(find.byKey(const Key('cloud_review_requests')), findsNothing);
    pending.complete(downloadJson(downloadManifest([1, 2], {...scope,
      'owner_user_id': 'student', 'role': 'editor', 'can_manage_access': true, 'workspace_can_write': true})));
    await frames(tester);
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('cloud_share_send'))).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  for (final withPhotos in [false, true]) {
    testWidgets('People icons use profile photos=$withPhotos and preserve existing initials fallback', (tester) async {
      final page = peoplePage();
      if (withPhotos) {
        (page['owner_profile'] as Map)['avatar_url'] = 'https://images.example/owner.png';
        ((page['grants'] as List).single['recipient'] as Map)['avatar_url'] = 'https://images.example/recipient.png';
      }
      final value = service(DownloadTestClient((request) => downloadJson(
        request.url.host == 'gateway.test' ? downloadManifest([1, 2]) : page)));
      await pumpPanel(tester, value);
      for (final person in ['owner', 'recipient']) {
        final finder = find.byKey(ValueKey('cloud_person_avatar_$person'));
        await tester.ensureVisible(finder);
        final avatar = tester.widget<CircleAvatar>(finder);
        expect(avatar.radius, 14);
        expect((avatar.child as Text).data, person == 'owner' ? 'O' : 'R');
        if (withPhotos) {
          expect((avatar.foregroundImage as NetworkImage).url, 'https://images.example/$person.png');
          expect((avatar.foregroundImage as NetworkImage).headers, isNull);
          expect(avatar.onForegroundImageError, isNotNull);
          // Also exercise a failed fetch: the existing colored initial remains.
          avatar.onForegroundImageError!(const SocketException('unavailable'), StackTrace.current);
        } else {
          expect(avatar.foregroundImage, isNull);
          expect(avatar.onForegroundImageError, isNull);
        }
      }
      await frames(tester);
      expect(find.text('@owner'), findsOneWidget);
      expect(find.text('@recipient'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('People avatar loads and decodes a photo without account credentials', (tester) async {
    late HttpServer server;
    late HttpClient imageClient;
    final requests = <HttpRequest>[];
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      imageClient = _AvatarNetwork().createHttpClient(null);
      server.listen((request) async {
        requests.add(request);
        request.response.persistentConnection = false;
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNQaHjwHwAExAKAc00zmAAAAABJRU5ErkJggg=='));
        await request.response.close();
      });
    });
    final previous = debugNetworkImageHttpClientProvider;
    debugNetworkImageHttpClientProvider = () => imageClient;
    addTearDown(() async {
      debugNetworkImageHttpClientProvider = previous;
      imageClient.close(force: true);
      await server.close(force: true);
    });
    final page = peoplePage();
    (page['owner_profile'] as Map)['avatar_url'] = 'http://127.0.0.1:${server.port}/owner.png';
    final value = service(DownloadTestClient((request) => downloadJson(
      request.url.host == 'gateway.test' ? downloadManifest([1, 2]) : page)));
    await pumpPanel(tester, value);
    final avatar = tester.widget<CircleAvatar>(find.byKey(const ValueKey('cloud_person_avatar_owner')));
    final stream = avatar.foregroundImage!.resolve(ImageConfiguration.empty);
    ImageInfo? decoded;
    Object? imageError;
    final listener = ImageStreamListener((info, _) => decoded = info,
      onError: (error, _) => imageError = error);
    stream.addListener(listener);
    addTearDown(() => stream.removeListener(listener));
    for (var i = 0; i < 50 && decoded == null && imageError == null; i++) {
      await frames(tester);
    }
    expect(imageError, isNull);
    expect(decoded, isNotNull);
    expect(decoded!.image.width, 1);
    expect(requests, hasLength(1));
    expect(requests.single.headers.value(HttpHeaders.authorizationHeader), isNull);
    expect(requests.single.headers.value(HttpHeaders.cookieHeader), isNull);
    expect(tester.takeException(), isNull);
    if (screenshotDirectory != null) {
      await tester.runAsync(() async {
        final boundary = captureKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(screenshotDirectory).create(recursive: true);
        await File('$screenshotDirectory/profile-avatar-and-initials.png').writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
    stream.removeListener(listener);
    decoded?.dispose();
    // Flutter checks debug globals before registered test teardowns run.
    debugNetworkImageHttpClientProvider = previous;
    imageClient.close(force: true);
    await tester.runAsync(() => server.close(force: true));
  });

  testWidgets(
    'Owner fixed row and Viewer confirmation cancellation perform no removal',
    (tester) async {
      var deletes = 0;
      final value = service(
        DownloadTestClient((r) {
          if (r.method == 'DELETE') deletes++;
          return downloadJson(
            r.url.host == 'gateway.test'
                ? downloadManifest([1, 2])
                : peoplePage(),
          );
        }),
      );
      await pumpPanel(tester, value);
      expect(find.text('Owner'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cloud_person_menu_owner')),
        findsNothing,
      );
      await confirm(tester);
      expect(find.textContaining('Previously downloaded'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cloud_remove_cancel')));
      await frames(tester);
      expect(deletes, 0);
      expect(
        find.byKey(const ValueKey('cloud_remove_confirmation')),
        findsNothing,
      );
    },
  );
  testWidgets(
    'confirmed removal blocks duplicate clicks and refreshes real listing response',
    (tester) async {
      final pending = Completer<http.StreamedResponse>();
      var deletes = 0, removed = false;
      final value = service(
        DownloadTestClient((r) {
          if (r.method == 'DELETE') {
            deletes++;
            return pending.future;
          }
          return downloadJson(
            r.url.host == 'gateway.test'
                ? downloadManifest([1, 2])
                : peoplePage(grants: removed ? [] : null),
          );
        }),
      );
      await pumpPanel(tester, value);
      await confirm(tester);
      await tester.tap(find.byKey(const ValueKey('cloud_remove_confirm')));
      await tester.pump();
      expect(find.byKey(const ValueKey('cloud_remove_confirm')), findsNothing);
      expect(deletes, 1);
      removed = true;
      pending.complete(downloadJson(removalResult()));
      await frames(tester);
      expect(find.text('Removal confirmed.'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cloud_person_recipient')),
        findsNothing,
      );
      expect(find.textContaining('email sent'), findsNothing);
    },
  );
  testWidgets(
    'uncertain close reopen retry retains operation ID and exact old grant version',
    (tester) async {
      final attempts = <String, CloudViewerRemovalAttempt>{};
      final bodies = <Map<String, dynamic>>[];
      var removed = false;
      final value = service(
        DownloadTestClient((r) {
          if (r.method == 'DELETE') {
            bodies.add(jsonDecode((r as http.Request).body));
            removed = true;
            if (bodies.length == 1) throw const SocketException('lost result');
            return downloadJson(removalResult());
          }
          return downloadJson(
            r.url.host == 'gateway.test'
                ? downloadManifest([1, 2])
                : peoplePage(grants: removed ? [] : null),
          );
        }),
      );
      await pumpPanel(tester, value, attempts: attempts);
      await confirm(tester);
      await tester.tap(find.byKey(const ValueKey('cloud_remove_confirm')));
      await frames(tester);
      expect(bodies, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await pumpPanel(tester, value, attempts: attempts);
      await tester.ensureVisible(
        find.byKey(const ValueKey('cloud_remove_retry_recipient')),
      );
      await tester.tap(
        find.byKey(const ValueKey('cloud_remove_retry_recipient')),
      );
      await frames(tester);
      expect(bodies, hasLength(2));
      expect(bodies[0], bodies[1]);
      expect(
        find.text(
          'Previous removal confirmed. Current access may have changed.',
        ),
        findsOneWidget,
      );
    },
  );
  for (final accountChange in [false, true]) {
    testWidgets(
      'late removal response after ${accountChange ? 'session change' : 'dismissal'} cannot update panel state',
      (tester) async {
        final pending = Completer<http.StreamedResponse>();
        final attempts = <String, CloudViewerRemovalAttempt>{};
        var deletes = 0;
        final value = service(
          DownloadTestClient((r) {
            if (r.method == 'DELETE') {
              deletes++;
              return pending.future;
            }
            return downloadJson(
              r.url.host == 'gateway.test'
                  ? downloadManifest([1, 2])
                  : peoplePage(),
            );
          }),
        );
        await pumpPanel(tester, value, attempts: attempts);
        await confirm(tester);
        await tester.tap(find.byKey(const ValueKey('cloud_remove_confirm')));
        await tester.pump();
        expect(deletes, 1);
        if (accountChange) {
          auth.debugPrimeSession(
            user: downloadUser('other'),
            tokens: downloadTokens(session: 'other'),
          );
        } else {
          await tester.pumpWidget(const SizedBox());
        }
        pending.complete(downloadJson(removalResult()));
        await frames(tester);
        expect(find.text('Removal confirmed.'), findsNothing);
        expect(deletes, 1);
        if (accountChange) {
          expect(attempts, isEmpty);
        } else {
          expect(attempts.values.single.result, isNull);
          expect(attempts.values.single.submitted, true);
        }
      },
    );
  }
  testWidgets('access conflict refreshes and requires a new confirmation', (
    tester,
  ) async {
    var deletes = 0;
    final next = List.filled(64, 'c').join();
    final value = service(
      DownloadTestClient((r) {
        if (r.method == 'DELETE') {
          deletes++;
          return downloadJson({'code': 'ACCESS_CHANGED'}, status: 409);
        }
        return downloadJson(
          r.url.host == 'gateway.test'
              ? downloadManifest([1, 2])
              : peoplePage(
                  grants: [
                    accessGrant({
                      'grant_version': deletes == 0 ? accessVersion : next,
                    }),
                  ],
                ),
        );
      }),
    );
    await pumpPanel(tester, value);
    await confirm(tester);
    await tester.tap(find.byKey(const ValueKey('cloud_remove_confirm')));
    await frames(tester);
    expect(
      find.byKey(const ValueKey('cloud_remove_retry_recipient')),
      findsNothing,
    );
    expect(deletes, 1);
    await confirm(tester);
    expect(
      find.byKey(const ValueKey('cloud_remove_confirmation')),
      findsOneWidget,
    );
    expect(deletes, 1);
  });
  testWidgets('storage readiness failure cannot prevent Owner removal', (
    tester,
  ) async {
    var removed = false;
    final value = service(
      DownloadTestClient((r) {
        if (r.url.host == 'gateway.test') {
          return downloadJson({'code': 'DOWNLOAD_UNAVAILABLE'}, status: 503);
        }
        if (r.method == 'DELETE') {
          removed = true;
          return downloadJson(removalResult());
        }
        return downloadJson(peoplePage(grants: removed ? [] : null));
      }),
    );
    await pumpPanel(tester, value);
    expect(find.byKey(const ValueKey('cloud_share_recipient')), findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('cloud_share_send'))).onPressed, isNull);
    await confirm(tester);
    await tester.tap(find.byKey(const ValueKey('cloud_remove_confirm')));
    await frames(tester);
    expect(removed, true);
  });
  for (final size in [
    const Size(320, 720),
    const Size(768, 1024),
    const Size(1280, 800),
  ]) {
    testWidgets('Editor removal without Editor entry fits $size', (
      tester,
    ) async {
      var removed = false;
      final value = service(
        DownloadTestClient((r) {
          if (r.method == 'DELETE') {
            removed = true;
            return downloadJson(removalResult());
          }
          return downloadJson(
            r.url.host == 'gateway.test'
                ? downloadManifest([1, 2])
                : peoplePage(
                    grants: removed
                        ? []
                        : [
                            accessGrant({'role': 'editor'}),
                          ],
                  ),
          );
        }),
      );
      await pumpPanel(tester, value, size: size);
      expect(find.text('Edit'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cloud_person_menu_recipient')),
        findsOneWidget,
      );
      expect(value.editorEntryEnabled, false);
      await confirm(tester);
      expect(find.text('Remove Edit access for @recipient?'), findsOneWidget);
      if (screenshotDirectory != null) {
        await tester.runAsync(() async {
          final boundary =
              captureKey.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(screenshotDirectory).create(recursive: true);
          await File(
            '$screenshotDirectory/editor-remove-confirm-${size.width.toInt()}.png',
          ).writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        });
      }
      expect(
        tester
            .getRect(find.byKey(const ValueKey('cloud_remove_confirm')))
            .right,
        lessThanOrEqualTo(size.width),
      );
      await tester.tap(find.byKey(const ValueKey('cloud_remove_confirm')));
      await frames(tester);
      expect(removed, true);
      expect(find.text('Edit'), findsNothing);
    });
  }
  testWidgets(
    'account replacement cancels confirmation and retains no removal attempt',
    (tester) async {
      var deletes = 0;
      final attempts = <String, CloudViewerRemovalAttempt>{};
      final value = service(
        DownloadTestClient((r) {
          if (r.method == 'DELETE') deletes++;
          return downloadJson(
            r.url.host == 'gateway.test'
                ? downloadManifest([1, 2])
                : peoplePage(),
          );
        }),
      );
      await pumpPanel(tester, value, attempts: attempts);
      await confirm(tester);
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(session: 'other'),
      );
      await tester.pump();
      final button = find.byKey(const ValueKey('cloud_remove_confirm'));
      if (button.evaluate().isNotEmpty) await tester.tap(button);
      await frames(tester);
      expect(deletes, 0);
      expect(attempts, isEmpty);
    },
  );
  testWidgets(
    'people pagination retains rows on failure and expired retry restarts page one',
    (tester) async {
      final cursors = <String?>[];
      final value = service(
        DownloadTestClient((r) {
          if (r.url.host == 'gateway.test') {
            return downloadJson(downloadManifest([1, 2]));
          }
          final cursor = r.url.queryParameters['cursor'];
          cursors.add(cursor);
          if (cursor != null) {
            return downloadJson({'code': 'INVALID_CURSOR'}, status: 400);
          }
          return downloadJson(peoplePage(cursor: 'first'));
        }),
      );
      await pumpPanel(tester, value);
      await tester.ensureVisible(
        find.byKey(const ValueKey('cloud_people_more')),
      );
      await tester.tap(find.byKey(const ValueKey('cloud_people_more')));
      await frames(tester);
      expect(
        find.byKey(const ValueKey('cloud_person_recipient')),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('cloud_people_retry')),
      );
      await tester.tap(find.byKey(const ValueKey('cloud_people_retry')));
      await frames(tester);
      expect(cursors, [null, 'first', null]);
      expect(
        find.byKey(const ValueKey('cloud_person_recipient')),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'empty people pages retain cursor and partial retries deduplicate current grants',
    (tester) async {
      final cursors = <String?>[];
      var failed = false;
      final newerVersion = List.filled(64, 'c').join();
      Map<String, dynamic>? removedBody;
      final value = service(
        DownloadTestClient((r) {
          if (r.url.host == 'gateway.test') {
            return downloadJson(downloadManifest([1, 2]));
          }
          if (r.method == 'DELETE') {
            removedBody = jsonDecode((r as http.Request).body);
            return downloadJson(
              removalResult({'expected_grant_version': newerVersion}),
            );
          }
          final cursor = r.url.queryParameters['cursor'];
          cursors.add(cursor);
          if (cursor == null) {
            return downloadJson(peoplePage(grants: [], cursor: 'one'));
          }
          if (cursor == 'one') return downloadJson(peoplePage(cursor: 'two'));
          if (!failed) {
            failed = true;
            return downloadJson({'code': 'SHARING_UNAVAILABLE'}, status: 503);
          }
          return downloadJson(
            peoplePage(
              grants: [
                accessGrant({'grant_version': newerVersion}),
              ],
            ),
          );
        }),
      );
      await pumpPanel(tester, value);
      expect(
        find.byKey(const ValueKey('cloud_person_recipient')),
        findsNothing,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('cloud_people_more')),
      );
      await tester.tap(find.byKey(const ValueKey('cloud_people_more')));
      await frames(tester);
      expect(
        find.byKey(const ValueKey('cloud_person_recipient')),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('cloud_people_more')),
      );
      await tester.tap(find.byKey(const ValueKey('cloud_people_more')));
      await frames(tester);
      expect(
        find.byKey(const ValueKey('cloud_person_recipient')),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('cloud_people_retry')),
      );
      await tester.tap(find.byKey(const ValueKey('cloud_people_retry')));
      await frames(tester);
      expect(cursors, [null, 'one', 'two', 'two']);
      expect(
        find.byKey(const ValueKey('cloud_person_recipient')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('cloud_people_more')), findsNothing);
      await confirm(tester);
      await tester.tap(find.byKey(const ValueKey('cloud_remove_confirm')));
      await frames(tester);
      expect(removedBody!['expected_grant_version'], newerVersion);
    },
  );
  testWidgets('long people list brings removal confirmation into view', (
    tester,
  ) async {
    final value = service(
      DownloadTestClient(
        (r) => downloadJson(
          r.url.host == 'gateway.test'
              ? downloadManifest([1, 2])
              : peoplePage(
                  grants: [
                    accessGrant(),
                    for (var i = 0; i < 24; i++)
                      accessGrant({
                        'recipient': {
                          'user_id': 'person-$i',
                          'username': 'person$i',
                          'display_name': 'Person $i',
                          'available': true,
                        },
                      }),
                  ],
                ),
        ),
      ),
    );
    await pumpPanel(tester, value, size: const Size(320, 720));
    final menu = find.byKey(const ValueKey('cloud_person_menu_recipient'));
    await tester.ensureVisible(menu);
    await tester.tap(menu);
    await frames(tester);
    await tester.tap(find.byKey(const ValueKey('cloud_remove_menu_recipient')));
    await frames(tester);
    final bounds = tester.getRect(
      find.byKey(const ValueKey('cloud_remove_confirm')),
    );
    expect(bounds.top, greaterThanOrEqualTo(0));
    expect(bounds.bottom, lessThanOrEqualTo(720));
    expect(tester.takeException(), isNull);
  });

  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1180, 800),
  ]) {
    testWidgets('people and removal controls fit $size', (tester) async {
      final value = service(
        DownloadTestClient(
          (r) => downloadJson(
            r.url.host == 'gateway.test'
                ? downloadManifest([1, 2])
                : peoplePage(),
          ),
        ),
      );
      await pumpPanel(tester, value, size: size);
      await tester.ensureVisible(
        find.byKey(const ValueKey('cloud_person_menu_recipient')),
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('cloud_person_menu_recipient')))
            .right,
        lessThanOrEqualTo(size.width),
      );
      if (screenshotDirectory != null) {
        await tester.runAsync(() async {
          final boundary =
              captureKey.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(screenshotDirectory).create(recursive: true);
          await File('$screenshotDirectory/people-${size.width.toInt()}.png')
              .writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        });
      }
      await confirm(tester);
      expect(tester.takeException(), isNull);
      final bounds = tester.getRect(
        find.byKey(const ValueKey('cloud_remove_confirm')),
      );
      expect(bounds.right, lessThanOrEqualTo(size.width));
      expect(bounds.bottom, lessThanOrEqualTo(size.height));
    });
  }
}
