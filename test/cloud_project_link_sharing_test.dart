import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_project_share_capabilities.dart';
import 'package:mixroom/helpers/project_invitation_destination.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/widgets/cloud_project_access_panels.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/cloud_project_link_controls.dart';
import 'package:mixroom/widgets/cloud_project_share_export_panel.dart';

import 'support/cloud_download_fixture.dart';
import 'cloud_project_sharing_service_test.dart' show sharedRow;
import 'cloud_project_direct_access_test.dart' show editRequest;

final token =
    'sl1.${List.filled(43, 'a').join()}.${List.filled(43, 'b').join()}';
final reference = {
  'locator_id': 'cloud_project_share_link#${List.filled(64, 'c').join()}',
  'generation': 1,
};
Map<String, dynamic> settings({
  bool created = false,
  bool enabled = false,
  String mode = 'restricted',
  String version = 'a',
}) => {
  'group_id': 'cp-1',
  'owner_user_id': 'owner',
  'link_version': List.filled(64, version).join(),
  'general_access': mode,
  'enabled': enabled,
  'has_link': created,
  'configured': true,
  'share_url': enabled
      ? 'https://api.test/prod/v1/cloud-projects/share/open?token=$token'
      : null,
};
Map<String, dynamic> requestTarget() => {
  'state': 'access_required',
  'group_id': 'cp-1',
  'project_id': 'cp-1',
  'owner_user_id': 'owner',
  'owner_profile': {
    'user_id': 'owner',
    'username': 'owner',
    'display_name': 'Owner',
  },
  'requestable': true,
  'request': null,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final captureKey = GlobalKey();
  Future<void> capture(WidgetTester tester, String name) async {
    final path = Platform.environment['CLOUD_LINK_UI_SCREENSHOTS'];
    if (path == null) return;
    await tester.runAsync(() async {
      final boundary =
          captureKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(path).create(recursive: true);
        await File('$path/$name.png').writeAsBytes(data!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    });
  }

  setUpAll(() async {
    if (Platform.environment['CLOUD_LINK_UI_SCREENSHOTS'] != null) {
      final fonts = FontLoader('Pretendard')
        ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))
        ..addFont(rootBundle.load('assets/fonts/Pretendard-SemiBold.otf'));
      await fonts.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    final secure = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            final args = call.arguments as Map;
            switch (call.method) {
              case 'read':
                return secure[args['key']];
              case 'write':
                secure[args['key']] = args['value'];
                return null;
              case 'delete':
                secure.remove(args['key']);
                return null;
              default:
                throw StateError('Unexpected secure storage operation');
            }
          },
        );
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          null,
        ),
  );
  CloudProjectService service(
    DownloadTestClient client, {
    bool enabled = true,
  }) => CloudProjectService(
    httpClient: client,
    sharingEnabled: enabled,
    invitationLinksEnabled: enabled,
    authenticatedDownloadsEnabled: true,
    viewerDownloadsEnabled: true,
    editorOpeningEnabled: true,
    sharingApiBaseUrl: 'https://api.test/prod',
    downloadGatewayUrl: 'https://gateway.test',
  );
  CloudDownloadOperation recipient() {
    final auth = downloadAuth()
      ..debugPrimeSession(
        user: downloadUser('recipient'),
        tokens: downloadTokens(session: 'recipient'),
      );
    addTearDown(auth.dispose);
    final op = CloudDownloadOperation(auth);
    addTearDown(op.dispose);
    return op;
  }

  test('link settings validate stage, origin, identity and mode', () {
    final valid = settings(created: true, enabled: true);
    expect(
      CloudProjectLinkSettings.parse(
        valid,
        'owner',
        'cp-1',
        Uri.parse('https://api.test/prod'),
      ).shareUrl,
      isNotNull,
    );
    for (final change in [
      {'owner_user_id': 'recipient'},
      {'group_id': 'another'},
      {'link_version': 'bad'},
      {'general_access': 'editor'},
      {'general_access': 'anyone', 'enabled': false},
      {'enabled': false},
      {'has_link': false},
      {
        'share_url':
            'https://evil.test/prod/v1/cloud-projects/share/open?token=$token',
      },
      {
        'share_url':
            'https://api.test/v1/cloud-projects/share/open?token=$token',
      },
      {'share_url': '${valid['share_url']}&token=$token'},
      {'share_url': '${valid['share_url']}#fragment'},
    ]) {
      expect(
        () => CloudProjectLinkSettings.parse(
          {...valid, ...change},
          'owner',
          'cp-1',
          Uri.parse('https://api.test/prod'),
        ),
        throwsA(isA<CloudSharingException>()),
      );
    }
  });
  test('branded share URL is preferred while the legacy URL remains compatible', () {
    final valid = settings(created: true, enabled: true);
    final branded = 'https://www.mixroom.ai/share#$token';
    final parsed = CloudProjectLinkSettings.parse(
      {...valid, 'branded_share_url': branded},
      'owner', 'cp-1', Uri.parse('https://api.test/prod'),
    );
    expect(parsed.shareUrl.toString(), branded);
    expect(CloudProjectLinkSettings.parse(valid, 'owner', 'cp-1',
      Uri.parse('https://api.test/prod')).shareUrl.toString(), valid['share_url']);
  });
  test('branded share URL cannot redirect or substitute another capability', () {
    final valid = settings(created: true, enabled: true);
    for (final branded in [
      'https://evil.test/share#$token',
      'http://www.mixroom.ai/share#$token',
      'https://www.mixroom.ai.evil.test/share#$token',
      'https://user@www.mixroom.ai/share#$token',
      'https://www.mixroom.ai:444/share#$token',
      'https://www.mixroom.ai/share?extra=true#$token',
      'https://www.mixroom.ai/share#$token#fragment',
      'https://www.mixroom.ai/share#${token.replaceFirst('sl1.a', 'sl1.c')}',
      'https://www.mixroom.ai/share#%73${token.substring(1)}',
      'https://www.mixroom.ai/share/#$token',
      '', 42,
    ]) {
      expect(() => CloudProjectLinkSettings.parse(
        {...valid, 'branded_share_url': branded},
        'owner', 'cp-1', Uri.parse('https://api.test/prod'),
      ), throwsA(isA<CloudSharingException>()));
    }
  });
  test('restricted resolution is minimal and cannot establish an editable descriptor', () {
    final parsed = CloudShareLinkResolution.parse(
      requestTarget(),
      'recipient',
      includeEditor: true,
    );
    expect(parsed.needsAccess, isTrue);
    expect(parsed.project, isNull);
    expect(parsed.reference, isNull);
    for (final change in [
      {'owner_user_id': 'recipient'},
      {'requestable': false},
      {'cloud_project': sharedRow()},
      {'name': 'private'},
      {'document_revision': 9},
      {
        'owner_profile': {'user_id': 'another'},
      },
    ]) {
      expect(
        () => CloudShareLinkResolution.parse(
          {...requestTarget(), ...change},
          'recipient',
          includeEditor: true,
        ),
        throwsA(isA<CloudSharingException>()),
      );
    }
  });
  test('authorized resolution preserves current direct role and rejects unsupported Editor', () {
    final raw = {
      'state': 'authorized',
      'cloud_project': sharedRow(),
      'link_reference': reference,
    };
    expect(
      CloudShareLinkResolution.parse(
        raw,
        'recipient',
        includeEditor: false,
      ).project!.discoveryRole,
      'viewer',
    );
    final editor = {
      ...raw,
      'cloud_project': sharedRow({'role': 'editor'}),
    };
    expect(
      () => CloudShareLinkResolution.parse(
        editor,
        'recipient',
        includeEditor: false,
      ),
      throwsA(isA<CloudSharingException>()),
    );
    expect(
      CloudShareLinkResolution.parse(
        editor,
        'recipient',
        includeEditor: true,
      ).project!.discoveryRole,
      'editor',
    );
    for (final ref in [
      null,
      {},
      {...reference, 'generation': 0},
      {...reference, 'token': token},
    ]) {
      expect(
        () => CloudShareLinkResolution.parse(
          {...raw, 'link_reference': ref},
          'recipient',
          includeEditor: true,
        ),
        throwsA(isA<CloudSharingException>()),
      );
    }
  });
  test(
    'share native URLs stay typed and cannot reach education acceptance',
    () {
      final target = ProjectInvitationDestination.share(token);
      final parsed = IncomingMixroomUrl.parse(target.uri.toString())!;
      expect(parsed.project!.identity, target.identity);
      expect(parsed.educationToken, isNull);
      for (final suffix in ['?role=editor', '#fragment', '/extra']) {
        expect(IncomingMixroomUrl.parse('${target.uri}$suffix'), isNull);
      }
      expect(IncomingMixroomUrl.parse('mixroom://share/invalid'), isNull);
    },
  );
  test('share handoff survives relaunch, deduplicates and expires without entering ordinary preferences', () async {
    var now = DateTime.utc(2026, 10, 12);
    final store = ProjectInvitationDestinations(now: () => now);
    addTearDown(store.dispose);
    final target = ProjectInvitationDestination.share(token);
    await store.accept(target);
    final generation = store.generation;
    await store.accept(ProjectInvitationDestination.share(token));
    expect(store.generation, generation);
    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.get(ProjectInvitationDestinations.preferenceKey),
      isNull,
    );
    final restored = ProjectInvitationDestinations(now: () => now);
    addTearDown(restored.dispose);
    await restored.initialize();
    expect(restored.pending!.identity, target.identity);
    now = now.add(const Duration(hours: 24));
    expect(restored.pending, isNull);
    final expired = ProjectInvitationDestinations(now: () => now);
    addTearDown(expired.dispose);
    await expired.initialize();
    expect(expired.pending, isNull);
  });
  test('a direct destination replaces a retained link; old completion cannot clear it', () async {
    final store = ProjectInvitationDestinations();
    addTearDown(store.dispose);
    final link = ProjectInvitationDestination.share(token);
    await store.accept(link);
    const direct = ProjectInvitationDestination('cp-1', 'cp-1');
    await store.accept(direct);
    await store.clear(link);
    final restored = ProjectInvitationDestinations();
    addTearDown(restored.dispose);
    await restored.initialize();
    expect(restored.pending!.identity, direct.identity);
  });
  test('authenticated resolution retains a bound capability outside content and registry', () async {
    final op = recipient();
    final api = service(
      DownloadTestClient((r) {
        expect(r.method, 'POST');
        expect(r.url.path, '/prod/v1/cloud-projects/share/resolve');
        expect(jsonDecode((r as http.Request).body), {
          'share_token': token,
          'include_editor': true,
        });
        return downloadJson({
          'state': 'authorized',
          'cloud_project': sharedRow(),
          'link_reference': reference,
        });
      }),
    );
    addTearDown(api.close);
    await api.resolveShareLink(operation: op, token: token);
    expect(await api.retainedShareToken(op, downloadProject()), token);
    expect(
      await api.retainedShareToken(
        op,
        downloadProject({
          'project_id': 'frozen-sibling',
          'member_kind': 'frozen',
        }),
      ),
      token,
    );
    expect(
      await api.retainedShareToken(
        op,
        downloadProject({'group_id': 'another-group'}),
      ),
      isNull,
    );
    expect(
      await api.retainedShareToken(
        op,
        downloadProject({'user_id': 'another-owner'}),
      ),
      isNull,
    );
    final owner = CloudDownloadOperation(downloadAuth());
    addTearDown(owner.auth.dispose);
    addTearDown(owner.dispose);
    expect(
      await CloudProjectShareCapabilities.instance.read(
        owner,
        'cp-1',
        'cp-1',
        'owner',
      ),
      isNull,
    );
  });
  test('exact-member resolution uses retained group capability rather than the default member', () async {
    final op = recipient();
    final api = service(
      DownloadTestClient((r) {
        expect(r.method, 'GET');
        expect(
          r.url.path,
          '/prod/v1/cloud-projects/groups/cp-1/members/frozen-sibling',
        );
        expect(r.headers['X-Mixroom-Share-Token'], token);
        return downloadJson({
          'cloud_project': sharedRow({
            'project_id': 'frozen-sibling',
            'member_kind': 'frozen',
          }),
        });
      }),
    );
    addTearDown(api.close);
    final member = await api.resolveInvitation(
      operation: op,
      groupId: 'cp-1',
      projectId: 'frozen-sibling',
      shareToken: token,
    );
    expect(member.projectId, 'frozen-sibling');
    expect(member.memberKind, 'frozen');
  });
  test('logout during resolution prevents capability retention', () async {
    final op = recipient();
    final pending = Completer<http.StreamedResponse>();
    final api = service(DownloadTestClient((r) => pending.future));
    addTearDown(api.close);
    final future = api.resolveShareLink(operation: op, token: token);
    final rejected = expectLater(
      future,
      throwsA(isA<CloudDownloadException>()),
    );
    op.auth.debugPrimeSession(
      user: downloadUser('other'),
      tokens: downloadTokens(session: 'other'),
    );
    pending.complete(
      downloadJson({
        'state': 'authorized',
        'cloud_project': sharedRow(),
        'link_reference': reference,
      }),
    );
    await rejected;
    expect(
      (await SharedPreferences.getInstance()).getKeys().where(
        (k) => k.startsWith('cloud_share_capability'),
      ),
      isEmpty,
    );
  });
  test(
    'entry disable fetches no object and never attempts raw-storage fallback',
    () async {
      final op = recipient();
      var calls = 0;
      final api = service(
        DownloadTestClient((r) {
          calls++;
          throw StateError('No request');
        }),
        enabled: false,
      );
      addTearDown(api.close);
      expect(
        api.resolveShareLink(operation: op, token: token),
        throwsA(isA<CloudSharingException>()),
      );
      expect(calls, 0);
    },
  );
  test('manifest alone receives the retained share header, with pinned verified metadata', () async {
    final op = recipient();
    var calls = 0;
    final api = service(
      DownloadTestClient((r) {
        calls++;
        if (r.url.host == 'api.test') {
          return downloadJson({
            'state': 'authorized',
            'cloud_project': sharedRow(),
            'link_reference': reference,
          });
        }
        expect(r.headers['X-Mixroom-Share-Token'], token);
        expect(r.method, 'POST');
        return downloadJson(
          downloadManifest(
            [1, 2],
            {
              'role': 'viewer',
              'access_source': 'link',
              'link_reference': reference,
            },
          ),
        );
      }),
    );
    addTearDown(api.close);
    await api.resolveShareLink(operation: op, token: token);
    final manifest = await api.authorizeDownload(
      project: downloadProject(),
      operation: op,
    );
    expect(manifest.accessSource, 'link');
    expect(manifest.revision, 5);
    expect(manifest.linkReference, reference);
    expect(calls, 2);
  });
  test('access request sends the same immutable intent and link only in the header', () async {
    final op = recipient();
    final target = CloudShareLinkResolution.parse(
      requestTarget(),
      'recipient',
      includeEditor: true,
    ).target;
    final api = service(
      DownloadTestClient((r) {
        expect(r.headers['X-Mixroom-Share-Token'], token);
        expect(jsonDecode((r as http.Request).body), {
          'operation_id': 'same-intent',
          'kind': 'access',
        });
        return downloadJson({
          'operation_id': 'same-intent',
          'group_id': 'cp-1',
          'request': {...editRequest(), 'kind': 'access'},
          'outcome': 'requested',
          'email_event': {'status': 'pending'},
        });
      }),
    );
    addTearDown(api.close);
    final result = await api.requestProjectAccess(
      operation: op,
      target: target,
      shareToken: token,
      operationId: 'same-intent',
    );
    expect(result.request.kind, 'access');
    expect(result.request.pending, isTrue);
  });
  for (final size in [
    const Size(320, 720),
    const Size(768, 1024),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'no-access request stays protected and confirms Pending at $size',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final op = recipient();
        var pending = false, sends = 0;
        final api = service(
          DownloadTestClient((r) {
            final request = {...editRequest(), 'kind': 'access'};
            if (r.method == 'GET') {
              return downloadJson({
                'group_id': 'cp-1',
                'request': pending ? request : null,
              });
            }
            sends++;
            pending = true;
            return downloadJson({
              'operation_id': jsonDecode(
                (r as http.Request).body,
              )['operation_id'],
              'group_id': 'cp-1',
              'request': request,
              'outcome': 'requested',
              'email_event': {'status': 'pending'},
            });
          }),
        );
        addTearDown(api.close);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: CloudViewerAccessPanel.noAccess(
              auth: op.auth,
              service: api,
              target: CloudShareLinkResolution.parse(
                requestTarget(),
                'recipient',
                includeEditor: true,
              ).target,
              shareToken: token,
              attempt: CloudEditRequestAttempt(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Shared project'), findsOneWidget);
        expect(find.text('Save a copy'), findsNothing);
        await tester.tap(find.byKey(const Key('cloud_request_edit')));
        await tester.pumpAndSettle();
        expect(find.text('Pending…'), findsOneWidget);
        expect(sends, 1);
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'Share | Export selects an action without initiating persistence at $size',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        String? selected;
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    selected = await showDialog<String>(
                      context: context,
                      builder: (_) => const CloudProjectShareExportPanel(),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await capture(tester, 'owner-share-export-${size.width.toInt()}');
        await tester.tap(find.byKey(const Key('daw_owner_share')));
        await tester.pumpAndSettle();
        expect(selected, 'share');
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'first Copy is explicit, creates Restricted link and retries the same intent',
    (tester) async {
      final auth = downloadAuth();
      addTearDown(auth.dispose);
      var current = settings();
      var writes = 0;
      final ids = <String>[];
      String? copied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'];
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final api = service(
        DownloadTestClient((r) {
          if (r.method == 'GET') return downloadJson(current);
          final body = jsonDecode((r as http.Request).body);
          ids.add(body['operation_id']);
          writes++;
          expect(body['general_access'], 'restricted');
          expect(body['enabled'], true);
          if (writes == 1) {
            return downloadJson({
              'error': 'LINK_OUTCOME_UNAVAILABLE',
            }, status: 503);
          }
          current = {
            ...settings(created: true, enabled: true, version: 'b'),
            'branded_share_url': 'https://www.mixroom.ai/share#$token',
          };
          return downloadJson({
            ...current,
            'operation_id': body['operation_id'],
            'outcome': 'changed',
          });
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: CloudProjectLinkControls(
            auth: auth,
            service: api,
            project: downloadProject(),
            attempts: {},
            isCurrent: () => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(writes, 0);
      await tester.tap(find.text('Copy invitation link'));
      await tester.pumpAndSettle();
      expect(copied, isNull);
      expect(writes, 1);
      await tester.tap(find.text('Retry link action'));
      await tester.pumpAndSettle();
      expect(ids[0], ids[1]);
      expect(copied, 'https://www.mixroom.ai/share#$token');
      expect(find.text('Invitation link copied.'), findsOneWidget);
    },
  );
  for (final size in [
    const Size(320, 720),
    const Size(768, 1024),
    const Size(1360, 800),
  ]) {
    testWidgets('production link/request/approval layouts at $size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<void> mount(Widget panel) async {
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: MaterialApp(
              theme: ThemeData.dark().copyWith(
                textTheme: ThemeData.dark().textTheme.apply(
                  fontFamily: 'Pretendard',
                ),
              ),
              home: ColoredBox(
                color: const Color(0xFF090909),
                child: panel is CloudProjectLinkControls
                    ? Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 440),
                          child: Material(
                            color: Colors.transparent,
                            child: MixroomShellSurface(
                              radius: 34,
                              strong: true,
                              liquidGlass: true,
                              padding: const EdgeInsets.all(24),
                              child: SingleChildScrollView(child: panel),
                            ),
                          ),
                        ),
                      )
                    : panel,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      final auth = downloadAuth();
      addTearDown(auth.dispose);
      for (final mode in [
        'restricted',
        'anyone',
        'disabled',
        'unconfigured',
        'error',
      ]) {
        final raw = settings(
          created: true,
          enabled: mode != 'disabled',
          mode: mode == 'anyone' ? 'anyone' : 'restricted',
        );
        if (mode == 'unconfigured') {
          raw['configured'] = false;
          raw['share_url'] = null;
        }
        final api = service(
          DownloadTestClient(
            (r) => mode == 'error'
                ? downloadJson({'code': 'LINK_UNAVAILABLE'}, status: 503)
                : downloadJson(raw),
          ),
        );
        addTearDown(api.close);
        await mount(
          CloudProjectLinkControls(
            key: UniqueKey(),
            auth: auth,
            service: api,
            project: downloadProject(),
            attempts: {},
            isCurrent: () => true,
          ),
        );
        await capture(tester, 'link-$mode-${size.width.toInt()}');
        if (mode == 'restricted' || mode == 'anyone' || mode == 'disabled') {
          final copy = tester.getRect(
            find.byKey(const Key('cloud_copy_invitation_link')),
          );
          final toggle = tester.getRect(
            find.byKey(const Key('cloud_link_toggle')),
          );
          final reset = tester.getRect(
            find.byKey(const Key('cloud_link_reset')),
          );
          expect(copy.height, greaterThanOrEqualTo(48));
          expect(toggle.top - copy.bottom, greaterThanOrEqualTo(12));
          if ((reset.top - toggle.top).abs() < 1) {
            expect(reset.left - toggle.right, greaterThanOrEqualTo(12));
          } else {
            expect(reset.top - toggle.bottom, greaterThanOrEqualTo(12));
          }
          expect(reset.left, greaterThanOrEqualTo(copy.left));
          expect(reset.right, lessThanOrEqualTo(copy.right));
          expect(toggle.height, lessThan(copy.height));
        }
        if (mode == 'restricted') {
          await tester.tap(find.byKey(const Key('cloud_general_access')));
          await tester.pumpAndSettle();
          await capture(tester, 'link-mode-menu-${size.width.toInt()}');
          await mount(
            CloudProjectLinkControls(
              key: UniqueKey(),
              auth: auth,
              service: api,
              project: downloadProject(),
              attempts: {},
              isCurrent: () => true,
            ),
          );
          await tester.tap(find.byKey(const Key('cloud_link_reset')));
          await tester.pumpAndSettle();
          await capture(tester, 'link-reset-confirm-${size.width.toInt()}');
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('cloud_link_toggle')));
          await tester.pumpAndSettle();
          await capture(tester, 'link-disable-confirm-${size.width.toInt()}');
        }
      }
      final op = recipient();
      for (final status in [
        'ready',
        'pending',
        'declined',
        'approved-viewer',
        'approved-editor',
        'error',
      ]) {
        final request = {
          ...editRequest(status.startsWith('approved') ? 'approved' : status),
          'kind': 'access',
          if (status.startsWith('approved'))
            'granted_role': status.endsWith('viewer') ? 'viewer' : 'editor',
        };
        final api = service(
          DownloadTestClient(
            (r) => status == 'error'
                ? downloadJson({'code': 'SHARING_UNAVAILABLE'}, status: 503)
                : downloadJson({
                    'group_id': 'cp-1',
                    'request': status == 'ready' ? null : request,
                  }),
          ),
        );
        addTearDown(api.close);
        await mount(
          CloudViewerAccessPanel.noAccess(
            key: UniqueKey(),
            auth: op.auth,
            service: api,
            target: CloudShareLinkResolution.parse(
              requestTarget(),
              'recipient',
              includeEditor: true,
            ).target,
            shareToken: token,
            attempt: CloudEditRequestAttempt(),
          ),
        );
        await capture(tester, 'access-$status-${size.width.toInt()}');
      }
      final review = service(
        DownloadTestClient(
          (r) => downloadJson({
            'group_id': 'cp-1',
            'requests': [
              {...editRequest(), 'kind': 'access'},
            ],
            'next_cursor': null,
          }),
        ),
      );
      addTearDown(review.close);
      await mount(
        CloudEditRequestsPanel(
          auth: auth,
          service: review,
          project: downloadProject(),
          attempts: {},
        ),
      );
      await capture(tester, 'review-access-${size.width.toInt()}');
      await tester.tap(find.byKey(const Key('cloud_edit_approve_recipient')));
      await tester.pumpAndSettle();
      await capture(tester, 'review-approve-view-${size.width.toInt()}');
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is ChoiceChip && (w.label as Text).data == 'Edit',
        ),
      );
      await tester.pumpAndSettle();
      await capture(tester, 'review-approve-edit-${size.width.toInt()}');
      expect(tester.takeException(), isNull);
    });
  }
}
