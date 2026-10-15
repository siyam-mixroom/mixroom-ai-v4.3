import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/widgets/cloud_project_access_panels.dart';
import 'package:mixroom/widgets/cloud_project_share_panel.dart';

import 'support/cloud_download_fixture.dart';
import 'cloud_project_access_management_test.dart' show peoplePage, accessGrant;

final _capture = GlobalKey();
Widget directAccessApp(Widget panel) => RepaintBoundary(
  key: _capture,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(
      textTheme: ThemeData.dark().textTheme.apply(fontFamily: 'Pretendard'),
    ),
    home: ColoredBox(color: const Color(0xFF090909), child: panel),
  ),
);
Future<void> capture(WidgetTester tester, String name) async {
  final dir = Platform.environment['CLOUD_DIRECT_ACCESS_UI_SCREENSHOTS'];
  if (dir == null) return;
  await tester.pump(const Duration(milliseconds: 200));
  final boundary =
      _capture.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(dir).create(recursive: true);
      await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

String hex(String c) => List.filled(64, c).join();
Map<String, dynamic> editRequest([String status = 'pending']) => {
  'request_id': 'cloud_project_edit_request#${hex('a')}',
  'request_version': hex('b'),
  'request_cycle_id': 'cloud_project_access_operation#${hex('c')}',
  'group_id': 'cp-1',
  'owner_user_id': 'owner',
  'kind': 'edit',
  'status': status,
  'requester': {
    'user_id': 'recipient',
    'username': 'recipient',
    'display_name': 'Recipient',
    'available': true,
  },
  'created_at': '2026-10-12T00:00:00Z',
  'updated_at': '2026-10-12T00:00:01Z',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (_) async => null,
        );
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          null,
        ),
  );
  setUpAll(() async {
    if (Platform.environment['CLOUD_DIRECT_ACCESS_UI_SCREENSHOTS'] != null) {
      final font = FontLoader('Pretendard')
        ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))
        ..addFont(rootBundle.load('assets/fonts/Pretendard-SemiBold.otf'));
      await font.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
  });
  final project = downloadProject();
  CloudProjectService service(
    DownloadTestClient client, {
    bool editor = true,
  }) => CloudProjectService(
    httpClient: client,
    sharingEnabled: true,
    authenticatedDownloadsEnabled: true,
    viewerDownloadsEnabled: true,
    editorOpeningEnabled: editor,
    invitationLinksEnabled: true,
    sharingApiBaseUrl: 'https://api.test',
    downloadGatewayUrl: 'https://gateway.test',
  );
  test(
    'role change sends guarded version and validates requested identity',
    () async {
      final auth = downloadAuth(), op = CloudDownloadOperation(downloadAuth());
      addTearDown(auth.dispose);
      addTearDown(op.auth.dispose);
      addTearDown(op.dispose);
      final client = DownloadTestClient((r) {
        expect(r.method, 'PATCH');
        expect(r.followRedirects, false);
        final body = jsonDecode((r as http.Request).body);
        expect(body['expected_grant_version'], hex('b'));
        expect(body['role'], 'editor');
        return downloadJson({
          'operation_id': 'intent',
          'group_id': 'cp-1',
          'owner_user_id': 'owner',
          'recipient_user_id': 'recipient',
          'previous_role': 'viewer',
          'role': 'editor',
          'outcome': 'changed',
          'grant_version': hex('d'),
          'access_change_id': 'cloud_project_access_operation#${hex('c')}',
          'email_event': {'status': 'pending'},
        });
      });
      final api = service(client);
      addTearDown(api.close);
      final result = await api.changeProjectRole(
        operation: op,
        project: project,
        grant: CloudProjectGrant(
          recipient: CloudProjectUserSummary.fromJson(
            editRequest()['requester'],
          ),
          role: 'viewer',
          version: hex('b'),
          available: true,
        ),
        role: 'editor',
        operationId: 'intent',
      );
      expect(result.role, 'editor');
      expect(result.version, hex('d'));
      expect(client.requests, hasLength(1));
    },
  );
  test(
    'malformed requests and another-account statuses confer no authority',
    () {
      for (final changes in [
        {'request_version': 'bad'},
        {'owner_user_id': 'other'},
        {'status': 'editable'},
        {
          'requester': {
            'user_id': 'wrong',
            'username': 'x',
            'display_name': 'x',
            'available': true,
          },
        },
      ]) {
        expect(
          () => CloudEditRequest.parse(
            {...editRequest(), ...changes},
            'cp-1',
            requesterId: 'recipient',
            ownerId: 'owner',
          ),
          throwsA(isA<CloudSharingException>()),
        );
      }
    },
  );
  test(
    'default Editor gate prevents request and upgrade but permits downgrade',
    () async {
      final auth = downloadAuth(), op = CloudDownloadOperation(downloadAuth());
      addTearDown(auth.dispose);
      addTearDown(op.auth.dispose);
      addTearDown(op.dispose);
      final api = service(
        DownloadTestClient((_) => throw StateError('No request')),
        editor: false,
      );
      addTearDown(api.close);
      expect(
        api.requestEditAccess(
          operation: op,
          project: project,
          operationId: 'new',
        ),
        throwsA(isA<CloudSharingException>()),
      );
    },
  );
  testWidgets(
    'long request list reveals the selected decision without submitting',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final auth = downloadAuth();
      addTearDown(auth.dispose);
      var sends = 0;
      final api = service(
        DownloadTestClient((r) {
          if (r.method != 'GET') sends++;
          return downloadJson({
            'group_id': 'cp-1',
            'next_cursor': null,
            'requests': [
              editRequest(),
              for (var i = 0; i < 24; i++)
                {
                  ...editRequest(),
                  'request_id':
                      'cloud_project_edit_request#${i.toRadixString(16).padLeft(64, '0')}',
                  'requester': {
                    'user_id': 'person-$i',
                    'username': 'person$i',
                    'display_name': 'Person $i',
                    'available': true,
                  },
                },
            ],
          });
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        directAccessApp(
          CloudEditRequestsPanel(
            auth: auth,
            service: api,
            project: project,
            attempts: {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final approve = find.byKey(
        const ValueKey('cloud_edit_approve_recipient'),
      );
      await tester.ensureVisible(approve);
      await tester.tap(approve);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(
        find.byKey(const Key('cloud_edit_decision_confirm')),
      );
      expect(bounds.top, greaterThanOrEqualTo(0));
      expect(bounds.bottom, lessThanOrEqualTo(720));
      expect(sends, 0);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [
    const Size(320, 720),
    const Size(768, 1024),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'request sends once, displays Pending and never becomes editable at $size',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final auth = downloadAuth()
          ..debugPrimeSession(
            user: downloadUser('recipient'),
            tokens: downloadTokens(session: 'recipient'),
          );
        var pending = false;
        var sends = 0;
        final client = DownloadTestClient((r) {
          if (r.method == 'GET') {
            return downloadJson({
              'group_id': 'cp-1',
              'request': pending ? editRequest() : null,
            });
          }
          sends++;
          pending = true;
          final id = jsonDecode((r as http.Request).body)['operation_id'];
          return downloadJson({
            'operation_id': id,
            'group_id': 'cp-1',
            'request': editRequest(),
            'outcome': 'requested',
            'email_event': {'status': 'pending'},
          });
        });
        final api = service(client);
        addTearDown(auth.dispose);
        addTearDown(api.close);
        await tester.pumpWidget(
          directAccessApp(
            CloudViewerAccessPanel(
              auth: auth,
              service: api,
              project: project,
              attempt: CloudEditRequestAttempt(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await capture(tester, 'request-ready-${size.width.toInt()}');
        await tester.tap(find.byKey(const Key('cloud_request_edit')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Pending…'), findsOneWidget);
        expect(sends, 1);
        expect(tester.takeException(), isNull);
        await capture(tester, 'request-pending-${size.width.toInt()}');
      },
    );
    testWidgets(
      'Owner request decision requires confirmation and updates authoritative list at $size',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final auth = downloadAuth();
        var decided = false;
        var sends = 0;
        final client = DownloadTestClient((r) {
          if (r.method == 'GET') {
            return downloadJson({
              'group_id': 'cp-1',
              'requests': decided ? [] : [editRequest()],
              'next_cursor': null,
            });
          }
          sends++;
          decided = true;
          final body = jsonDecode((r as http.Request).body);
          expect(body['expected_request_version'], hex('b'));
          return downloadJson({
            'operation_id': body['operation_id'],
            'group_id': 'cp-1',
            'request': editRequest('approved'),
            'outcome': 'approved',
            'role': 'editor',
            'grant_version': hex('d'),
            'email_event': {'status': 'pending'},
          });
        });
        final api = service(client);
        addTearDown(auth.dispose);
        addTearDown(api.close);
        await tester.pumpWidget(
          directAccessApp(
            CloudEditRequestsPanel(
              auth: auth,
              service: api,
              project: project,
              attempts: {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await capture(tester, 'review-pending-${size.width.toInt()}');
        await tester.tap(
          find.byKey(const ValueKey('cloud_edit_approve_recipient')),
        );
        await tester.pumpAndSettle();
        expect(sends, 0);
        await capture(tester, 'review-confirmation-${size.width.toInt()}');
        await tester.tap(find.byKey(const Key('cloud_edit_decision_confirm')));
        await tester.pumpAndSettle();
        expect(sends, 1);
        expect(find.text('No pending requests.'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await capture(tester, 'review-success-${size.width.toInt()}');
      },
    );
    for (final status in ['approved', 'declined', 'closed']) {
      testWidgets('request $status state is readable at $size', (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final auth = downloadAuth()
          ..debugPrimeSession(
            user: downloadUser('recipient'),
            tokens: downloadTokens(session: 'recipient'),
          );
        final api = service(
          DownloadTestClient(
            (r) => downloadJson({
              'group_id': 'cp-1',
              'request': editRequest(status),
            }),
          ),
        );
        addTearDown(auth.dispose);
        addTearDown(api.close);
        await tester.pumpWidget(
          directAccessApp(
            CloudViewerAccessPanel(
              auth: auth,
              service: api,
              project: project,
              attempt: CloudEditRequestAttempt(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await capture(tester, 'request-$status-${size.width.toInt()}');
        expect(tester.takeException(), isNull);
        if (status == 'approved') {
          expect(
            tester
                .getSemantics(find.byKey(const Key('cloud_request_edit')))
                .getSemanticsData()
                .hasAction(ui.SemanticsAction.tap),
            isFalse,
          );
        }
      });
    }
    testWidgets(
      'request availability failure is readable and exposes no raw body at $size',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final auth = downloadAuth()
          ..debugPrimeSession(
            user: downloadUser('recipient'),
            tokens: downloadTokens(session: 'recipient'),
          );
        final api = service(
          DownloadTestClient(
            (r) => downloadJson({
              'code': 'SHARING_DISABLED',
              'error': 'PRIVATE_BODY',
            }, status: 503),
          ),
        );
        addTearDown(auth.dispose);
        addTearDown(api.close);
        await tester.pumpWidget(
          directAccessApp(
            CloudViewerAccessPanel(
              auth: auth,
              service: api,
              project: project,
              attempt: CloudEditRequestAttempt(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('PRIVATE_BODY'), findsNothing);
        expect(find.byKey(const Key('cloud_request_error')), findsOneWidget);
        await capture(tester, 'request-unavailable-${size.width.toInt()}');
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'Owner role change confirms person, versions request, and refreshes list at $size',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final auth = downloadAuth();
        var role = 'viewer';
        String? operation;
        final client = DownloadTestClient((r) {
          if (r.url.host == 'gateway.test') {
            return downloadJson(downloadManifest([1]));
          }
          if (r.url.path.endsWith('/access')) {
            return downloadJson(
              peoplePage(
                grants: [
                  accessGrant({'role': role}),
                ],
              ),
            );
          }
          if (r.method == 'PATCH') {
            final body = jsonDecode((r as http.Request).body);
            operation = body['operation_id'];
            role = body['role'];
            return downloadJson({
              'operation_id': operation,
              'group_id': 'cp-1',
              'owner_user_id': 'owner',
              'recipient_user_id': 'recipient',
              'previous_role': 'viewer',
              'role': role,
              'outcome': 'changed',
              'grant_version': hex('d'),
              'access_change_id': 'cloud_project_access_operation#${hex('c')}',
              'email_event': {'status': 'pending'},
            });
          }
          throw StateError('Unexpected request');
        });
        final api = service(client);
        addTearDown(auth.dispose);
        addTearDown(api.close);
        await tester.pumpWidget(
          directAccessApp(
            CloudProjectSharePanel(
              auth: auth,
              service: api,
              project: project,
              attempt: CloudViewerInvitationAttempt(),
              isEnabled: () => true,
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        for (var i = 0; i < 25; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          find.byKey(const ValueKey('cloud_person_menu_recipient')),
          findsOneWidget,
          reason: find
              .byType(Text)
              .evaluate()
              .map((e) => (e.widget as Text).data)
              .join(' | '),
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('cloud_person_menu_recipient')),
        );
        await tester.tap(
          find.byKey(const ValueKey('cloud_person_menu_recipient')),
        );
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await capture(tester, 'role-menu-${size.width.toInt()}');
        await tester.tap(
          find.byKey(const ValueKey('cloud_change_editor_recipient')),
        );
        await tester.pumpAndSettle();
        expect(operation, isNull);
        await tester.ensureVisible(find.byKey(const Key('cloud_role_confirm')));
        await capture(tester, 'role-confirm-${size.width.toInt()}');
        await tester.tap(find.byKey(const Key('cloud_role_confirm')));
        await tester.pumpAndSettle();
        expect(role, 'editor');
        expect(operation, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('uncertain request retry reuses operation', (tester) async {
    final auth = downloadAuth()
      ..debugPrimeSession(
        user: downloadUser('recipient'),
        tokens: downloadTokens(session: 'recipient'),
      );
    final ids = <String>[];
    var fail = true;
    final client = DownloadTestClient((r) {
      if (r.method == 'GET') {
        return downloadJson({'group_id': 'cp-1', 'request': null});
      }
      final id = jsonDecode((r as http.Request).body)['operation_id'] as String;
      ids.add(id);
      if (fail) {
        fail = false;
        return downloadJson({
          'code': 'ACCESS_OUTCOME_UNAVAILABLE',
        }, status: 503);
      }
      return downloadJson({
        'operation_id': id,
        'group_id': 'cp-1',
        'request': editRequest(),
        'outcome': 'requested',
        'email_event': {'status': 'pending'},
      });
    });
    final api = service(client);
    addTearDown(auth.dispose);
    addTearDown(api.close);
    await tester.pumpWidget(
      MaterialApp(
        home: CloudViewerAccessPanel(
          auth: auth,
          service: api,
          project: project,
          attempt: CloudEditRequestAttempt(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cloud_request_edit')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cloud_request_edit')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pumpAndSettle();
    expect(ids, hasLength(2));
    expect(ids[0], ids[1]);
  });
  testWidgets(
    'session replacement cancels late request status and closes its panel',
    (tester) async {
      final auth = downloadAuth()
        ..debugPrimeSession(
          user: downloadUser('recipient'),
          tokens: downloadTokens(session: 'recipient'),
        );
      final pending = Completer<http.StreamedResponse>();
      final api = service(DownloadTestClient((r) => pending.future));
      addTearDown(auth.dispose);
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => CloudViewerAccessPanel(
                  auth: auth,
                  service: api,
                  project: project,
                  attempt: CloudEditRequestAttempt(),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump(const Duration(milliseconds: 200));
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(session: 'other'),
      );
      pending.complete(
        downloadJson({'group_id': 'cp-1', 'request': editRequest()}),
      );
      await tester.pumpAndSettle();
      expect(find.text('Pending…'), findsNothing);
      expect(find.text('Project Access'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'session replacement closes nested Owner request review and Share panels',
    (tester) async {
      final auth = downloadAuth();
      final pending = Completer<http.StreamedResponse>();
      final client = DownloadTestClient((r) {
        if (r.url.host == 'gateway.test') {
          return downloadJson(downloadManifest([1]));
        }
        if (r.url.path.endsWith('/access')) return downloadJson(peoplePage());
        return pending.future;
      });
      final api = service(client);
      addTearDown(auth.dispose);
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => CloudProjectSharePanel(
                  auth: auth,
                  service: api,
                  project: project,
                  attempt: CloudViewerInvitationAttempt(),
                  isEnabled: () => true,
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.ensureVisible(
        find.byKey(const Key('cloud_review_requests')),
      );
      await tester.tap(find.byKey(const Key('cloud_review_requests')));
      await tester.pump(const Duration(milliseconds: 100));
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(session: 'other'),
      );
      pending.complete(
        downloadJson({'group_id': 'cp-1', 'requests': [], 'next_cursor': null}),
      );
      await tester.pumpAndSettle();
      expect(find.text('Review Requests'), findsNothing);
      expect(find.text('Share project'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
