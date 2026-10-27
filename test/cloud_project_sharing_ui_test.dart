import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/project_invitation_destination.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/entitlement_service.dart';
import 'package:mixroom/models/app_user_models.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_recent_history.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/helpers/shared_cloud_draft_recovery.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/providers/locale_provider.dart';
import 'package:mixroom/screens/projects.dart';
import 'package:mixroom/screens/auth_gate.dart';
import 'package:mixroom/widgets/cloud_project_share_panel.dart';
import 'package:mixroom/widgets/cloud_project_preparation_panel.dart';
import 'package:mixroom/widgets/cloud_project_share_entry.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_project_sharing_service_test.dart'
    show receipt, sharedRow, inviteResult;
import 'support/cloud_download_fixture.dart';
import 'support/cloud_bundle_fixture.dart' show cloudToneWav;
import 'support/shared_asset_read_gate.dart';
import '../integration_test/test_harness.dart'
    show IntegrationTestAppUserService, buildIntegrationTestApp;

class _BusyDestinationAuth extends AuthService {
  _BusyDestinationAuth() : super(restoreSessionOnInit: false);
  bool busy = true;
  @override
  bool get isBusy => busy;
  void finishAuthentication() {
    busy = false;
    notifyListeners();
  }
}

class _DestinationProfile extends IntegrationTestAppUserService {
  _DestinationProfile(AuthUserProfile user)
    : snapshot = AppUserSnapshot.fromJson({
        ...AppUserSnapshot.fromAuthUser(user).toJson(),
        'username': null,
        'onboarding_state': 'signup_incomplete',
      });
  AppUserSnapshot snapshot;
  @override
  AppUserSnapshot? get current => snapshot;
  @override
  bool get supportsRemoteProfileEdits => true;
  void completeProfile() {
    snapshot = AppUserSnapshot.fromJson({
      ...snapshot.toJson(),
      'username': 'recipient',
      'onboarding_state': AppUserSnapshot.welcomeSeenState,
    });
    notifyListeners();
  }
}

class _Service extends CloudProjectService {
  _Service(
    http.Client client, {
    bool sharing = true,
    bool invitationLinks = false,
    bool editor = false,
    bool uploads = false,
    this.ownerProjects = const [],
  }) : super(
         httpClient: _AccessFixtureClient(client),
         sharingEnabled: sharing,
         ownerUploadsEnabled: uploads,
         invitationLinksEnabled: invitationLinks,
         editorOpeningEnabled: editor,
         authenticatedDownloadsEnabled: true,
         viewerDownloadsEnabled: true,
         downloadGatewayUrl: 'https://gateway.test',
         sharingApiBaseUrl: 'https://api.test',
       );
  final List<CloudProjectAccessItem> ownerProjects;
  Completer<void>? peopleGate;
  @override
  Future<CloudProjectPeoplePage> listProjectAccess({
    required CloudDownloadOperation operation,
    required CloudProjectAccessItem project,
    String? cursor,
  }) async {
    await peopleGate?.future;
    operation.check();
    return super.listProjectAccess(operation: operation, project: project, cursor: cursor);
  }
  Completer<void>? listingGate;
  bool listingRequested = false;
  @override
  Future<CloudProjectAccessSnapshot> listProjects({
    required AuthService auth,
  }) async {
    listingRequested = true;
    await listingGate?.future;
    return CloudProjectAccessSnapshot(
    cloudProjects: ownerProjects,
    summary: const CollaborationAccessSummary(
      organizationCount: 0,
      workspaceCount: 0,
      cloudProjectCount: 0,
    ),
    configurable: false,
    storage: CloudProjectStorageSummary.fromJson({}),
    );
  }
}

/// Existing invitation/discovery fixtures have no collaborator-list behavior.
/// Supply that new HTTP response here; native verification uses the real API.
class _AccessFixtureClient extends http.BaseClient {
  _AccessFixtureClient(this.client);
  final http.Client client;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/access')) {
      return downloadJson({
        'group_id': 'cp-1',
        'owner_user_id': 'owner',
        'owner_profile': {
          'user_id': 'owner',
          'username': 'owner',
          'display_name': 'Owner',
        },
        'grants': [],
        'next_cursor': null,
      });
    }
    return client.send(request);
  }

  @override
  void close() => client.close();
}

class _FreeEntitlement extends EntitlementService {
  _FreeEntitlement({this.cloudEnabled = true});
  final bool cloudEnabled;
  @override
  bool get areCloudProjectsEnabled => cloudEnabled;
  @override
  bool get isEnforcementEnabled => true;
  @override
  bool canUseCapability(String capability) => false;
  @override
  Future<void> refreshAccountSurface({bool force = false}) async {}
}

Future<void> frames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Finder sharedTabLabel() => find.text('Shared').evaluate().isNotEmpty
    ? find.text('Shared') : find.text('Shared with Me');

Future<void> showTab(WidgetTester tester) async {
  await tester.ensureVisible(sharedTabLabel());
  await tester.tap(sharedTabLabel());
  await frames(tester);
}

void main() {
  final captureKey = GlobalKey();
  final capturePath = Platform.environment['CLOUD_SHARING_UI_SCREENSHOTS'];
  final captureLocale = Platform.environment['CLOUD_SHARING_UI_LOCALE'];
  late Directory root;
  late AuthService auth;
  late _FreeEntitlement entitlement;
  late LocaleProvider locale;
  setUpAll(() async {
    // Real font metrics are essential to narrow-layout hit targets. The
    // default widget-test font can wrap a card underneath the floating footer.
    if (captureLocale == 'ja' && Platform.isMacOS) {
      final font = Directory('/System/Library/Fonts').listSync().whereType<File>()
          .firstWhere((file) => file.path.endsWith('W3.ttc') && file.path.contains('角'));
      await (FontLoader('Pretendard')..addFont(font.readAsBytes().then((bytes) => ByteData.sublistView(bytes)))).load();
    } else {
      final fonts = FontLoader('Pretendard');
      fonts.addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'));
      fonts.addFont(rootBundle.load('assets/fonts/Pretendard-SemiBold.otf'));
      fonts.addFont(rootBundle.load('assets/fonts/Pretendard-Bold.otf'));
      await fonts.load();
    }
    final icons = FontLoader('MaterialIcons');
    icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  Future<void> screenshot(WidgetTester tester, String name) async {
    if (capturePath == null) return;
    await tester.pump();
    await tester.runAsync(() async {
      final boundary =
          captureKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(capturePath).create(recursive: true);
      await File('$capturePath/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    final secure=<String,String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (call) async {
        final args=call.arguments as Map;
        switch(call.method){
          case 'read':return secure[args['key']];
          case 'write':secure[args['key']]=args['value'];return null;
          case 'delete':secure.remove(args['key']);return null;
          default:throw StateError('Unexpected secure-storage operation');
        }
      });
    root = await Directory.systemTemp.createTemp('mixroom_sharing_ui_');
    ProjectManager.setRootDirectoryForTesting(root);
    auth = downloadAuth();
    entitlement = _FreeEntitlement();
    locale = LocaleProvider();
  });
  tearDown(() async {
    final handoff = ProjectInvitationDestinations.instance;
    if (handoff.pending != null) await handoff.clear(handoff.pending!);
    ProjectManager.setRootDirectoryForTesting(null);
    auth.dispose();
    entitlement.dispose();
    locale.dispose();
    await root.delete(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),null);
  });
  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    Size size = const Size(1180, 800),
    TextScaler? textScaler,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthService>.value(value: auth),
          ChangeNotifierProvider<EntitlementService>.value(value: entitlement),
          ChangeNotifierProvider<LocaleProvider>.value(value: locale),
        ],
        child: RepaintBoundary(key: captureKey, child: MaterialApp(
          locale: locale.locale,
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          debugShowCheckedModeBanner: false,
          builder: textScaler == null ? null : (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: textScaler), child: child!),
          theme: ThemeData(
            brightness: Brightness.dark,
            fontFamily: 'Pretendard',
          ),
          home: home,
        )),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await frames(tester);
  }

  Future<void> waitForWidget(WidgetTester tester,Finder finder) async {
    for(var attempt=0;attempt<60 && finder.evaluate().isEmpty;attempt++) {
      await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:20)));
      await frames(tester,2);
    }
    expect(finder,findsWidgets);
  }

  Future<void> waitForCloudIdle(WidgetTester tester, String projectId) async {
    var idle = false;
    unawaited(CloudProjectOperations.waitForIdle('owner', projectId).then((_) => idle = true));
    for (var attempt = 0; attempt < 60 && !idle; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await frames(tester, 2);
    }
    expect(idle, true);
  }

  Widget projects(
    _Service service, {
    bool demos = false,
    bool demoOnly = false,
    bool navigation = false,
  }) => ProjectsScreen(
    cloudProjectService: service,
    hideDemoProjects: !demos,
    demoOnly: demoOnly,
    showBackground: capturePath != null,
    libraryNavigationEnabled: navigation,
  );
  void recipient() => auth.debugPrimeSession(
    user: downloadUser('recipient'),
    tokens: downloadTokens(),
  );

  final ownerProject = downloadProject({'document_upload_session_id': receipt});

  Map<String, dynamic> familyRow([Map<String, dynamic> values = const {}]) =>
      sharedRow({'member_version': List.filled(64, 'c').join(), ...values});

  Map<String, dynamic> familyGroup(Map<String, dynamic> original) => {
    'group_id': 'cp-1', 'original_project_id': 'cp-1', 'default_project_id': 'cp-1',
    'owner_user_id': 'owner', 'role': original['role'], 'status': 'active',
    'name': 'Shared family', 'published_member_count': 2,
    'group_version': List.filled(64, 'e').join(),
    'preparation_complete': true, 'cloud_project': original,
  };

  testWidgets('removing a shared project hides it without deleting access', (tester) async {
    recipient();
    var hidden = false;
    final row = familyRow();
    final service = _Service(DownloadTestClient((request) {
      if (request.url.path.endsWith('/visibility')) {
        expect(request.method, 'PUT');
        hidden = true;
        return downloadJson({'group_id': 'cp-1', 'hidden': true});
      }
      return downloadJson({'cloud_projects': hidden ? [] : [row],
        'hidden_group_ids': hidden ? ['cp-1'] : [], 'next_cursor': null});
    }));
    addTearDown(service.close);
    await pump(tester, projects(service));
    await showTab(tester);
    final menu = find.byKey(const ValueKey('shared_project_menu_cp-1'));
    await waitForWidget(tester, menu);
    await tester.tap(menu);
    await frames(tester);
    await tester.tap(find.text('Remove from view'));
    await frames(tester);
    expect(hidden, isTrue);
    expect(find.byKey(const ValueKey('shared_project_cp-1')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('removing a shared family hides the entire group', (tester) async {
    recipient();
    final row = familyRow();
    var hidden = false;
    final service = _Service(DownloadTestClient((request) {
      if (request.url.path.endsWith('/visibility')) {
        hidden = true;
        return downloadJson({'group_id': 'cp-1', 'hidden': true});
      }
      return downloadJson({'cloud_projects': [row], 'cloud_groups': [familyGroup(row)], 'next_cursor': null});
    }));
    addTearDown(service.close);
    await pump(tester, projects(service, navigation: true));
    await showTab(tester);
    final menu = find.byKey(const ValueKey('cloud_group_menu_cp-1'));
    await waitForWidget(tester, menu);
    await tester.tap(menu);
    await frames(tester);
    await tester.tap(find.text('Remove from view'));
    await frames(tester);
    expect(hidden, isTrue);
    expect(find.byKey(const ValueKey('cloud_group_cp-1')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('device library displays shared projects without hashing audio', (tester) async {
      recipient();
      late File asset;
      await tester.runAsync(() async {
        await ProjectManager.createNewProjectDir(name: 'Available local mix');
        final dir = Directory('${SharedCloudCachePaths.accountRoot(root, 'recipient').path}/held-editor');
        await Directory('${dir.path}/audio').create(recursive: true);
        asset = File('${dir.path}/audio/tone.wav');
        await asset.writeAsBytes(cloudToneWav());
        final document = <String, dynamic>{'version': 1, 'projectId': 'held-editor',
          'name': 'Verified shared mix', 'tracks': [], 'tempoBpm': 120,
          'cloudAccountId': 'recipient', 'cloudGroupId': 'cp-1',
          'cloudProjectId': 'cp-1', 'cloudDocumentRevision': 4};
        await File('${dir.path}/project.json').writeAsString(jsonEncode(document));
        final record = SharedCloudCacheRecord(VerifiedCloudDownload(accountId: 'recipient',
          ownerId: 'owner', groupId: 'cp-1', projectId: 'cp-1', role: 'editor', revision: 4,
          sizeBytes: 4, contentMd5: '1B2M2Y8AsgTpgAmY7PhCfg==', etag: '"verified"'),
          dir, 'held-editor', ProjectCompatibilityService.cloudChangeFingerprint(document),
          'Owner', DateTime.now().toUtc().toIso8601String(), accessRole: 'editor',
          accessVerifiedAt: DateTime.now().toUtc().toIso8601String(),
          baselineTitle: document['name'] as String,
          assetsFingerprint: await cloudProjectAssetsFingerprint(dir, includeCompatibility: true));
        final store = SharedCloudCacheStore(root);
        await store.prepare(record);
        await store.complete(record);
        expect(await (await store.readFor(dir, 'recipient')).hasLocalChanges(), false);
      });
      final service = _Service(DownloadTestClient((_) => downloadJson({
        'cloud_projects': [], 'next_cursor': null,
      })), sharing: false);
      addTearDown(service.close);
      final gate = SharedAssetReadGate(asset);
      final originalIO = IOOverrides.current;
      IOOverrides.global = gate;
      try {
        await pump(tester, projects(service));
        await waitForWidget(tester, find.text('Verified shared mix'));
        expect(find.text('Available local mix'), findsOneWidget);
        expect(find.text('Can Edit'), findsOneWidget);
        expect(gate.entered.isCompleted, false,
          reason: 'Library listing uses main’s metadata check instead of reading every asset.');
        final search = find.byKey(const ValueKey('project_library_search_field'));
        await tester.enterText(search, 'Available local mix');
        await frames(tester);
        expect(find.text('Verified shared mix'), findsNothing);
        expect(find.text('Available local mix'), findsWidgets);
        expect(tester.takeException(), isNull);
      } finally {
        gate.release();
        await tester.pumpWidget(const SizedBox.shrink());
        IOOverrides.global = originalIO;
      }
  });

  for (final width in [320.0, 768.0, 1280.0]) {
    for (final editor in ['owner', 'named-editor', 'unavailable-editor']) {
      testWidgets('Shared Project Info resolves Last edited for $editor at $width', (tester) async {
        recipient();
        final row = familyRow({
          'updated_by_user_id': editor == 'owner' ? 'owner' : 'a8bf3091-192a-4b4c-8861-05d37072909a',
          if (editor == 'named-editor') 'updated_by_profile': {
            'user_id': 'a8bf3091-192a-4b4c-8861-05d37072909a',
            'username': 'mixengineer', 'display_name': 'Mix Engineer',
          },
          'updated_at': '2024-03-06T00:00:00Z',
        });
        final service = _Service(DownloadTestClient((_) => downloadJson({
          'cloud_projects': [row], 'next_cursor': null,
        })));
        addTearDown(service.close);
        await pump(tester, projects(service), size: Size(width, 800));
        await showTab(tester);
        final menu = find.byKey(const ValueKey('shared_project_menu_cp-1'));
        await waitForWidget(tester, menu);
        await tester.tap(menu); await frames(tester);
        await tester.tap(find.text('Project Info')); await frames(tester);
        final label = editor == 'owner' ? '@owner' : editor == 'named-editor' ? '@mixengineer' : 'Unknown member';
        expect(find.textContaining('$label • '), findsOneWidget);
        expect(find.textContaining('a8bf3091'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('Browse Cloud offers Rename for an owned ungrouped project at $width', (tester) async {
      var row = <String, dynamic>{
        'project_id': 'legacy-project', 'user_id': 'owner', 'name': 'Older cloud project',
        'status': 'active', 'storage_mode': 'blob_mixroom', 'can_write': true,
        'document_revision': 4, 'document_size_bytes': 2048,
      };
      final owned = [CloudProjectAccessItem.fromJson(row)];
      var renames = 0;
      final service = _Service(DownloadTestClient((request) {
        expect(request.method, 'PUT');
        expect(request.url.path, '/v1/cloud-projects/legacy-project');
        expect(jsonDecode((request as http.Request).body), {
          'name': 'Renamed older project', 'expected_revision': 4, 'expected_name': 'Older cloud project',
        });
        renames++;
        row = {...row, 'name': 'Renamed older project'};
        owned[0] = CloudProjectAccessItem.fromJson(row);
        return downloadJson({'cloud_project': row});
      }), sharing: false, ownerProjects: owned);
      addTearDown(service.close);
      await pump(tester, projects(service, navigation: true), size: Size(width, 800));
      await tester.tap(find.text('Browse')); await frames(tester);
      await waitForWidget(tester, find.text('Older cloud project'));
      final menu = find.byWidgetPredicate((widget) => widget is GlassMenu && widget.key is GlobalObjectKey);
      await tester.tap(menu); await frames(tester);
      expect(find.text('Rename'), findsOneWidget);
      await tester.tap(find.text('Rename')); await frames(tester);
      await tester.enterText(find.byKey(const ValueKey('projects_rename_field')), 'Renamed older project');
      await tester.tap(find.byKey(const ValueKey('projects_rename_save'))); await frames(tester);
      await waitForWidget(tester, find.text('Renamed older project'));
      await waitForCloudIdle(tester, 'legacy-project');
      expect(renames, 1);
      expect(find.text('Older cloud project'), findsNothing);
      expect(tester.takeException(), isNull);
      await frames(tester);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Project Info shows owner, project size and creation date at $width', (tester) async {
      late Directory directory;
      await tester.runAsync(() async {
        directory = await ProjectManager.createNewProjectDir(name: 'Device project');
        final document = await ProjectManager.readProjectJson(directory);
        document['createdAt'] = DateTime.utc(2024, 3, 5).millisecondsSinceEpoch;
        await ProjectManager.writeProjectJson(directory, document);
        await File('${directory.path}/media.wav').writeAsBytes(List.filled(1024, 1));
      });
      final service = _Service(DownloadTestClient((_) => downloadJson({'cloud_projects': [], 'next_cursor': null})));
      addTearDown(service.close);
      await pump(tester, projects(service), size: Size(width, 800));
      await waitForWidget(tester, find.text('Device project'));
      final menu = find.byWidgetPredicate((widget) => widget is GlassMenu && widget.key is GlobalObjectKey);
      await tester.tap(menu); await frames(tester);
      await tester.tap(find.text('Project Info')); await frames(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await frames(tester);
      await waitForWidget(tester, find.text('Project size'));
      await frames(tester);
      expect(find.text('Project size'), findsOneWidget);
      expect(find.text('Owner'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.textContaining('2024'), findsOneWidget);
      expect(find.text('Unavailable'), findsNothing);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'project-info-device-${width.toInt()}');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('cloud Project Info and owner Rename use metadata only at $width', (tester) async {
      var original = familyRow({'role': 'owner', 'created_at': '2024-03-05T00:00:00Z', 'updated_at': '2024-03-06T00:00:00Z'});
      var title = 'Cloud project';
      var renames = 0;
      final service = _Service(DownloadTestClient((request) {
        expect(request.url.path.contains('download') || request.url.path.contains('upload'), false);
        if (request.method == 'PATCH') {
          expect(request.url.path, '/v1/cloud-projects/groups/cp-1/members/cp-1');
          expect(jsonDecode((request as http.Request).body)['name'], 'Renamed cloud project');
          renames++;
          title = 'Renamed cloud project';
          original = {...original, 'display_name': title, 'member_version': 'd' * 64};
          return downloadJson({'cloud_project': original});
        }
        return downloadJson({'cloud_projects': [original], 'cloud_groups': [{
          ...familyGroup(original), 'name': title, 'published_member_count': 1, 'published_bytes': 2048,
        }], 'next_cursor': null});
      }), ownerProjects: [CloudProjectAccessItem.fromJson(original)]);
      addTearDown(service.close);
      await pump(tester, projects(service, navigation: true), size: Size(width, 800));
      await tester.tap(find.text('Browse')); await frames(tester);
      final menu = find.byKey(const ValueKey('cloud_group_menu_cp-1'));
      await waitForWidget(tester, menu);
      await tester.tap(menu); await frames(tester);
      await tester.tap(find.text('Project Info')); await frames(tester);
      expect(find.text('@owner'), findsOneWidget);
      expect(find.text('Project size'), findsOneWidget);
      expect(find.text('2.0 KB'), findsOneWidget);
      await screenshot(tester, 'project-info-cloud-${width.toInt()}');
      await tester.tap(find.byIcon(Icons.close_rounded).last); await frames(tester);
      await tester.tap(menu); await frames(tester);
      await tester.tap(find.text('Rename')); await frames(tester);
      await tester.enterText(find.byKey(const ValueKey('projects_rename_field')), 'Renamed cloud project');
      await tester.tap(find.byKey(const ValueKey('projects_rename_save')));
      await frames(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await frames(tester);
      await waitForWidget(tester, find.text('Renamed cloud project'));
      await waitForCloudIdle(tester, 'cp-1');
      expect(renames, 1);
      expect(find.text('Renamed cloud project'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'project-renamed-cloud-${width.toInt()}');
      await frames(tester, 10);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final role in ['owner', 'viewer', 'editor']) {
    for (final width in [320.0, 768.0, 1280.0]) {
      testWidgets('single-mix $role family is one compact project at width $width', (tester) async {
        if (role != 'owner') recipient();
        final original = familyRow({'role': role, 'name': 'Untitled Project #38'});
        final group = {...familyGroup(original), 'name': original['name'], 'published_member_count': 1};
        final requests = <Uri>[];
        final service = _Service(DownloadTestClient((request) {
          requests.add(request.url);
          if (request.url.path.endsWith('/requests/me')) return downloadJson({'request': null});
          if (request.url.path.endsWith('/members')) {
            return downloadJson({'group_id': 'cp-1', 'cloud_projects': [original], 'next_cursor': null});
          }
          return downloadJson({'cloud_projects': [original], 'cloud_groups': [group], 'next_cursor': null});
        }), ownerProjects: role == 'owner' ? [CloudProjectAccessItem.fromJson(original)] : [],
          invitationLinks: role == 'editor', editor: role == 'editor');
        addTearDown(service.close);
        await pump(tester, projects(service, navigation: true), size: Size(width, 800));
        if (role == 'owner') {
          await tester.tap(find.text('Browse')); await frames(tester);
        }
        else { await showTab(tester); }
        final card = find.byKey(const ValueKey('cloud_group_cp-1'));
        await waitForWidget(tester, card);
        // Capture the reported expansion on the old implementation, then assert
        // that a single project has no redundant family-expansion interaction.
        final expander = find.byKey(const ValueKey('cloud_group_expand_cp-1'));
        if (expander.evaluate().isNotEmpty) {
          await tester.tap(expander); await frames(tester);
        }
        await screenshot(tester, 'single-mix-$role-${width.toInt()}');
        expect(find.text('Untitled Project #38'), findsOneWidget);
        expect(find.text('Owned by Owner'), findsOneWidget);
        expect(expander, findsNothing);
        expect(tester.getSize(card).height, lessThan(210));
        if (role != 'owner') expect(find.text(role == 'editor' ? 'Can Edit' : 'View Only'), findsOneWidget);
        expect(requests.where((uri) => uri.path.endsWith('/members')), isEmpty);
        expect(requests.where((uri) => uri.path.contains('download') || uri.path.contains('upload')), isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets('Owner ordinary local member is not labelled absent from device', (tester) async {
    await tester.runAsync(() async {
      final dir = await ProjectManager.createNewProjectDir(name: 'Owner device work');
      final json = await ProjectManager.readProjectJson(dir);
      json.addAll({'cloudProjectId': 'cp-1', 'cloudAccountId': 'owner',
        'cloudGroupId': 'cp-1', 'cloudDocumentRevision': 4});
      await ProjectManager.writeProjectJson(dir, json);
    });
    final original = familyRow({'role': 'owner'});
    final service = _Service(DownloadTestClient((request) {
      if (request.url.path.endsWith('/members')) return downloadJson({'group_id': 'cp-1', 'cloud_projects': [original], 'next_cursor': null});
      return downloadJson({'cloud_projects': [original], 'cloud_groups': [{...familyGroup(original), 'published_member_count': 1}], 'next_cursor': null});
    }), ownerProjects: [CloudProjectAccessItem.fromJson(original)]);
    addTearDown(service.close);
    await pump(tester, projects(service));
    await tester.tap(find.text('Cloud')); await frames(tester);
    await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_cp-1')));
    final expander = find.byKey(const ValueKey('cloud_group_expand_cp-1'));
    if (expander.evaluate().isNotEmpty) { await tester.tap(expander); await frames(tester); }
    await screenshot(tester, 'owner-local-member');
    expect(find.text('Not on device'), findsNothing);
    expect(find.text('Available in cloud'), findsNothing);
    expect(find.text('Saved on this device'), findsOneWidget,
      reason: 'An unverified cloud baseline must not claim that local work is synced.');
    final menuFinder = find.byKey(const ValueKey('cloud_group_menu_cp-1'));
    await tester.tap(menuFinder); await frames(tester);
    for (final label in ['Duplicate', 'Version History', 'Save (.mixroom)',
        'Share (.mixroom)', 'Export to Audio']) {
      expect(find.text(label), findsOneWidget);
    }
    final delete = tester.widget<GlassMenu>(menuFinder).items.whereType<GlassMenuItem>().last;
    expect(delete.title, 'Delete Project');
    expect(delete.isDestructive, true);
    expect(delete.titleStyle?.color, const Color(0xFFFF9B9B));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape); await frames(tester);
    expect(tester.takeException(), isNull);
  });

  for (final owned in [true, false]) {
    testWidgets('single surviving Frozen member preserves group identity and ${owned ? 'Owner' : 'Viewer'} actions', (tester) async {
      if (!owned) recipient();
      final frozen = familyRow({'role': owned ? 'owner' : 'viewer', 'project_id': 'frozen',
        'member_kind': 'frozen', 'name': 'Custom final mix'});
      final group = {...familyGroup(frozen), 'default_project_id': 'frozen', 'published_member_count': 1};
      var deletions = 0;
      final service = _Service(DownloadTestClient((request) {
        if (request.method == 'DELETE') deletions++;
        if (request.url.path.endsWith('/requests/me')) return downloadJson({'request': null});
        return downloadJson({'cloud_projects': [frozen], 'cloud_groups': [group], 'next_cursor': null});
      }), ownerProjects: owned ? [CloudProjectAccessItem.fromJson(frozen)] : []);
      addTearDown(service.close);
      await pump(tester, projects(service, navigation: true), size: const Size(320, 800),
        textScaler: const TextScaler.linear(1.6));
      if (owned) {
        await tester.tap(find.text('Browse')); await frames(tester);
      } else { await showTab(tester); }
      await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_cp-1')));
      expect(find.text('Shared family'), findsOneWidget);
      expect(find.text('Custom final mix'), findsOneWidget);
      expect(find.text('Frozen mix'), findsOneWidget);
      expect(find.text('Owned by Owner'), findsOneWidget);
      expect(find.byKey(const ValueKey('cloud_group_expand_cp-1')), findsNothing);
      await screenshot(tester, 'single-frozen-${owned ? 'owner' : 'viewer'}-large-text');
      if (owned) {
        await tester.tap(find.byKey(const ValueKey('cloud_group_menu_cp-1'))); await frames(tester);
        expect(find.text('Open'), findsOneWidget);
        expect(find.text('Delete this mix'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('cloud_delete_group_cp-1'))); await frames(tester);
        expect(find.text('Delete project?'), findsOneWidget);
        expect(tester.widget<AccountGlassAction>(find.ancestor(of: find.text('Delete'),
          matching: find.byType(AccountGlassAction))).danger, isTrue);
        await screenshot(tester, 'single-frozen-delete-confirmation');
        await tester.tap(find.text('Cancel')); await frames(tester);
      } else {
        await tester.tap(find.byKey(const ValueKey('shared_project_menu_frozen'))); await frames(tester);
        expect(find.text('Delete Project'), findsNothing);
        expect(find.text('Share project'), findsNothing);
      }
      expect(deletions, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('single Owner member Open menu preserves local-cloud conflict choice', (tester) async {
    late Directory directory;
    late String before;
    await tester.runAsync(() async {
      directory = await ProjectManager.createNewProjectDir(name: 'Owner edited title');
      final json = await ProjectManager.readProjectJson(directory);
      final baseline = ProjectCompatibilityService.cloudChangeFingerprint(json);
      json.addAll({'cloudProjectId': 'cp-1', 'cloudAccountId': 'owner', 'cloudGroupId': 'cp-1',
        'cloudDocumentRevision': 3, 'cloudChangeFingerprint': baseline, 'tempoBpm': 126});
      await ProjectManager.writeProjectJson(directory, json);
      before = await File('${directory.path}/project.json').readAsString();
    });
    final original = familyRow({'role': 'owner'});
    var downloads = 0;
    final service = _Service(DownloadTestClient((request) {
      if (request.url.path.contains('download')) downloads++;
      return downloadJson({'cloud_projects': [original],
        'cloud_groups': [{...familyGroup(original), 'published_member_count': 1}], 'next_cursor': null});
    }), ownerProjects: [CloudProjectAccessItem.fromJson(original)]);
    addTearDown(service.close);
    await pump(tester, projects(service));
    await tester.tap(find.text('Cloud')); await frames(tester);
    await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_cp-1')));
    await tester.tap(find.byKey(const ValueKey('cloud_group_menu_cp-1'))); await frames(tester);
    await tester.tap(find.text('Open'));
    await waitForWidget(tester, find.text('Project versions differ'));
    await frames(tester);
    expect(downloads, 0);
    expect(await tester.runAsync(() => File('${directory.path}/project.json').readAsString()), before);
    await screenshot(tester, 'single-owner-menu-conflict');
    await tester.tap(find.text('Cancel')); await frames(tester);
  });

  Map<String, dynamic> ownedFamily(int index) {
    final project = familyRow({'role': 'owner', 'group_id': 'group-$index',
      'project_id': 'project-$index', 'name': 'Family $index'});
    return {...familyGroup(project), 'group_id': 'group-$index',
      'original_project_id': 'project-$index', 'default_project_id': 'project-$index',
      'name': 'Family $index'};
  }

  for (final width in [320.0, 768.0, 1280.0]) {
  testWidgets('Owner cloud list loads near the bottom without a storage-panel button at width $width', (tester) async {
    final cursors = <String?>[];
    final next = Completer<http.StreamedResponse>();
    final service = _Service(DownloadTestClient((request) {
      final cursor = request.url.queryParameters['cursor'];
      cursors.add(cursor);
      if (cursor != null) return next.future;
      return downloadJson({'cloud_groups': [for (var i = 0; i < 12; i++) ownedFamily(i)],
        'next_cursor': 'next'});
    }));
    addTearDown(service.close);
    addTearDown(() { if (!next.isCompleted) next.complete(downloadJson({'cloud_groups': [], 'next_cursor': null})); });
    await pump(tester, projects(service, navigation: true), size: Size(width, 800));
    await tester.tap(find.text('Browse')); await frames(tester);
    await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_group-0')));
    expect(cursors.whereType<String>(), isEmpty);
    expect(find.text('Load more songs'), findsNothing);
    expect(find.text('Load more'), findsNothing);
    final list = find.byKey(const ValueKey('projects_list_yourProjects'));
    await tester.drag(list, const Offset(0, -4000)); await frames(tester);
    for (var i = 0; i < 30 && !cursors.contains('next'); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await frames(tester, 2);
    }
    expect(cursors.where((v) => v == 'next'), hasLength(1));
    expect(find.byKey(const ValueKey('owned_projects_loading')), findsOneWidget);
    next.complete(downloadJson({'cloud_groups': [ownedFamily(12)], 'next_cursor': null}));
    await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_group-12')));
    expect(find.byKey(const ValueKey('owned_projects_load_more')), findsNothing);
    expect(tester.takeException(), isNull);
    await screenshot(tester, 'owner-cloud-list-pagination-${width.toInt()}');
    await tester.pumpWidget(const SizedBox());
  });

  }
  for (final failure in ['unavailable', 'repeated-cursor', 'timeout']) {
    testWidgets('Owner pagination $failure keeps rows and retries from the same footer cursor', (tester) async {
      final cursors = <String?>[];
      var fail = true;
      final stalled = Completer<http.StreamedResponse>();
      addTearDown(() { if (!stalled.isCompleted) stalled.complete(downloadJson({})); });
      final service = _Service(DownloadTestClient((request) {
        final cursor = request.url.queryParameters['cursor']; cursors.add(cursor);
        if (cursor == null) return downloadJson({'cloud_groups': [ownedFamily(0)], 'next_cursor': 'next'});
        if (fail && failure == 'timeout') return stalled.future;
        if (fail && failure == 'unavailable') return downloadJson({'code': 'SHARING_UNAVAILABLE'}, status: 503);
        return downloadJson({'cloud_groups': [ownedFamily(1)], 'next_cursor': fail ? 'next' : null});
      }));
      addTearDown(service.close);
      await pump(tester, projects(service));
      await tester.tap(find.text('Cloud')); await frames(tester);
      if (failure == 'timeout') {
        for (var i = 0; i < 30 && !cursors.contains('next'); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await frames(tester, 2);
        }
        expect(cursors, contains('next'));
        await tester.pump(const Duration(seconds: 21));
      }
      await waitForWidget(tester, find.byKey(const ValueKey('owned_projects_retry')));
      expect(find.byKey(const ValueKey('cloud_group_group-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('cloud_group_group-1')), findsNothing);
      expect(cursors.where((value) => value == 'next'), hasLength(1));
      await frames(tester, 20);
      expect(cursors.where((value) => value == 'next'), hasLength(1));
      await screenshot(tester, 'owner-cloud-footer-$failure');
      fail = false;
      await tester.tap(find.byKey(const ValueKey('owned_projects_retry')));
      await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_group-1')));
      expect(cursors.where((value) => value == 'next'), hasLength(2));
      expect(find.byKey(const ValueKey('owned_projects_error')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('sparse Owner pages are bounded and retain a footer continuation', (tester) async {
    var pages = 0;
    final service = _Service(DownloadTestClient((request) {
      pages++;
      return downloadJson({'cloud_groups': pages > 4 ? [ownedFamily(0)] : [],
        'next_cursor': pages > 4 ? null : 'page-$pages'});
    }));
    addTearDown(service.close);
    await pump(tester, projects(service));
    await tester.tap(find.text('Cloud')); await frames(tester);
    await waitForWidget(tester, find.byKey(const ValueKey('owned_projects_load_more')));
    expect(pages, 4);
    await frames(tester, 20); expect(pages, 4);
    await tester.tap(find.byKey(const ValueKey('owned_projects_load_more')));
    await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_group-0')));
    expect(pages, 5);
    expect(find.text('Load more songs'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField).first, query);
    await frames(tester);
  }

  testWidgets('Recent stays loading until its first history read finishes', (tester) async {
    await tester.runAsync(() async {
      final directory = await ProjectManager.createNewProjectDir(name: 'History still loading');
      final json = await ProjectManager.readProjectJson(directory);
      json['createdAt'] = DateTime.utc(2020).millisecondsSinceEpoch;
      json['lastOpenedAt'] = DateTime.utc(2025).millisecondsSinceEpoch;
      await ProjectManager.writeProjectJson(directory, json);
    });
    late Completer<void> release;
    late Future<void> held;
    await tester.runAsync(() async {
      release = Completer<void>();
      final entered = Completer<void>();
      held = ProjectFileOperations.exclusive(Directory('${root.path}/.project-library'), () async {
        entered.complete();
        await release.future;
      });
      await entered.future;
    });
    addTearDown(() async {
      await tester.runAsync(() async {
        if (!release.isCompleted) release.complete();
        await held;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
    });
    final service = _Service(DownloadTestClient((_) => downloadJson({'cloud_projects': [], 'next_cursor': null})));
    addTearDown(service.close);
    await pump(tester, projects(service, navigation: true));
    await tester.tap(find.text('Browse'));
    await waitForWidget(tester, find.text('History still loading'));
    expect(find.text('History still loading'), findsOneWidget);
    await tester.ensureVisible(find.text('Recent')); await tester.tap(find.text('Recent'));
    await frames(tester);
    expect(find.text('Projects you open on this device appear here.'), findsNothing);
    expect(find.text('Loading projects…'), findsOneWidget);
    await tester.runAsync(() async {
      release.complete();
      await held;
    });
    await waitForWidget(tester, find.text('History still loading'));
    expect(find.text('History still loading'), findsOneWidget);
    expect(find.text('Loading projects…'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Recent shows device projects while the cloud listing is pending', (tester) async {
    recipient();
    await tester.runAsync(() async {
      final directory = await ProjectManager.createNewProjectDir(name: 'Device song before cloud response');
      final json = await ProjectManager.readProjectJson(directory);
      json['createdAt'] = DateTime.utc(2020).millisecondsSinceEpoch;
      json['lastOpenedAt'] = DateTime.utc(2025).millisecondsSinceEpoch;
      await ProjectManager.writeProjectJson(directory, json);
    });
    final gate = Completer<void>();
    final service = _Service(DownloadTestClient((_) => downloadJson({'cloud_projects': [], 'next_cursor': null})))
      ..listingGate = gate;
    addTearDown(service.close);
    addTearDown(() { if (!gate.isCompleted) gate.complete(); });
    await pump(tester, projects(service, navigation: true));
    await tester.ensureVisible(find.text('Recent')); await tester.tap(find.text('Recent')); await frames(tester);
    for (var i = 0; i < 60 && !service.listingRequested; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await frames(tester, 2);
    }
    expect(service.listingRequested, true);
    expect(gate.isCompleted, false);
    expect(find.text('Device song before cloud response'), findsOneWidget);
    await screenshot(tester, 'recent-local-before-cloud-response');
    gate.complete();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await frames(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final side in ['left', 'right', 'top', 'bottom']) {
    testWidgets('shared family $side padding opens the project', (tester) async {
      recipient();
      var manifests = 0;
      final original = familyRow();
      final service = _Service(DownloadTestClient((request) {
        if (request.url.path.endsWith('/downloads')) {
          manifests++;
          return downloadJson({'code': 'ACCESS_DENIED', 'error': 'Test opening denied'}, status: 403);
        }
        return downloadJson({'cloud_projects': [original], 'cloud_groups': [familyGroup(original)], 'next_cursor': null});
      }));
      addTearDown(service.close);
      await pump(tester, projects(service));
      await showTab(tester);
      await waitForWidget(tester, find.text('Shared family'));
      final surface = find.ancestor(of: find.text('Shared family'),
          matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ProjectTileGlassSurface')).first;
      final rect = tester.getRect(surface);
      final point = switch (side) {
        'left' => rect.centerLeft + const Offset(4, 0),
        'right' => rect.centerRight - const Offset(4, 0),
        'top' => rect.topCenter + const Offset(0, 4),
        _ => rect.bottomCenter - const Offset(0, 4),
      };
      await tester.tapAt(point);
      await frames(tester);
      for (var i = 0; i < 20 && manifests == 0; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await frames(tester, 2);
      }
      expect(manifests, 1);
      await frames(tester);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    });
  }

  testWidgets('shared family shows an active save and explains why reopening waits', (tester) async {
    recipient();
    var manifests = 0;
    final original = familyRow();
    final service = _Service(DownloadTestClient((request) {
      if (request.url.path.endsWith('/downloads')) manifests++;
      return downloadJson({'cloud_projects': [original], 'cloud_groups': [familyGroup(original)], 'next_cursor': null});
    }));
    addTearDown(service.close);
    await pump(tester, projects(service));
    await showTab(tester);
    await waitForWidget(tester, find.text('Shared family'));
    ProjectManager.beginCloudProjectSync('cp-1');
    addTearDown(() => ProjectManager.endCloudProjectSync('cp-1'));
    await frames(tester);
    expect(find.textContaining('Saving to cloud…'), findsOneWidget);
    await screenshot(tester, 'shared-family-save-in-progress');
    await tester.tap(find.text('Shared family'));
    await frames(tester);
    expect(manifests, 0);
    expect(find.textContaining('A cloud save is finishing.'), findsOneWidget);
    await screenshot(tester, 'shared-family-opening-waits-for-save');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final owned in [false, true]) {
    testWidgets('collapsed ${owned ? 'Owner' : 'shared'} family search follows empty member pages without bundles', (tester) async {
      if (!owned) recipient();
      final original = familyRow({'role': owned ? 'owner' : 'viewer'});
      final frozen = familyRow({'role': owned ? 'owner' : 'viewer',
        'project_id': 'frozen', 'member_kind': 'frozen', 'name': 'A separately named mix'});
      final cursors = <String?>[];
      final requests = <Uri>[];
      final service = _Service(DownloadTestClient((request) async {
        requests.add(request.url);
        if (request.url.path.endsWith('/members')) {
          final cursor = request.url.queryParameters['cursor'];
          cursors.add(cursor);
          return downloadJson({'group_id': 'cp-1',
            'cloud_projects': cursor == 'last' ? [frozen] : cursor == 'empty' ? [original] : [],
            'next_cursor': cursor == null ? 'empty' : cursor == 'empty' ? 'last' : null});
        }
        if (request.url.path.endsWith('/requests/me')) return downloadJson({'request': null});
        return downloadJson({'cloud_projects': [original], 'cloud_groups': [familyGroup(original)], 'next_cursor': null});
      }), ownerProjects: owned ? [CloudProjectAccessItem.fromJson(original)] : []);
      addTearDown(service.close);
      await pump(tester, projects(service));
      if (owned) {
        await tester.tap(find.text('Cloud')); await frames(tester);
      } else {
        await showTab(tester);
      }
      await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_cp-1')));
      expect(find.text('Owned by Owner'), findsOneWidget);
      expect(cursors, isEmpty);
      await search(tester, 'separately');
      await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_cp-1')));
      expect(cursors, [null, 'empty', 'last']);
      expect(find.byKey(const ValueKey('shared_project_frozen')), findsNothing);
      expect(find.byKey(const ValueKey('cloud_family_search_progress')), findsNothing);
      expect(requests.every((uri) => !uri.path.contains('download') && !uri.path.contains('content')), isTrue);
      await search(tester, 'owner');
      expect(find.byKey(const ValueKey('cloud_group_cp-1')), findsOneWidget);
      expect(cursors.length, 3); // Account-scoped metadata is reused.
    });
  }

  testWidgets('family search keeps matches through pagination failure and retries metadata', (tester) async {
    recipient();
    final original = familyRow();
    final frozen = familyRow({'project_id': 'frozen', 'member_kind': 'frozen', 'name': 'Matching mix'});
    var fail = true;
    final service = _Service(DownloadTestClient((request) async {
      if (request.url.path.endsWith('/members')) {
        if (request.url.queryParameters['cursor'] != null && fail) {
          return downloadJson({'code': 'DEPENDENCY_UNAVAILABLE', 'error': 'Retry'}, status: 503);
        }
        return downloadJson({'group_id': 'cp-1', 'cloud_projects': request.url.queryParameters['cursor'] == null ? [frozen] : [original],
          'next_cursor': request.url.queryParameters['cursor'] == null ? 'next' : null});
      }
      if (request.url.path.endsWith('/requests/me')) return downloadJson({'request': null});
      return downloadJson({'cloud_projects': [original], 'cloud_groups': [familyGroup(original)], 'next_cursor': null});
    }));
    addTearDown(service.close);
    await pump(tester, projects(service)); await showTab(tester);
    await search(tester, 'matching');
    await waitForWidget(tester, find.byKey(const ValueKey('cloud_family_search_retry')));
    expect(find.byKey(const ValueKey('cloud_group_cp-1')), findsOneWidget);
    expect(find.text('No shared projects match this search.'), findsNothing);
    fail = false;
    await tester.tap(find.byKey(const ValueKey('cloud_family_search_retry'))); await frames(tester);
    expect(find.byKey(const ValueKey('cloud_family_search_error')), findsNothing);
    expect(find.byKey(const ValueKey('cloud_group_cp-1')), findsOneWidget);
  });

  testWidgets('incomplete indexed family metadata shows Retry instead of a definitive no-match', (tester) async {
    recipient();
    final original = familyRow();
    final frozen = familyRow({'project_id': 'frozen', 'member_kind': 'frozen', 'name': 'Delayed Frozen mix'});
    var complete = false;
    final service = _Service(DownloadTestClient((request) async {
      if (request.url.path.endsWith('/members')) {
        return downloadJson({'group_id': 'cp-1', 'cloud_projects': [original, if (complete) frozen], 'next_cursor': null});
      }
      if (request.url.path.endsWith('/requests/me')) return downloadJson({'request': null});
      return downloadJson({'cloud_projects': [original], 'cloud_groups': [familyGroup(original)], 'next_cursor': null});
    }));
    addTearDown(service.close);
    await pump(tester, projects(service)); await showTab(tester); await search(tester, 'delayed');
    expect(find.byKey(const ValueKey('cloud_family_search_retry')), findsOneWidget);
    expect(find.text('No shared projects match this search.'), findsNothing);
    for (final width in [320.0, 768.0, 1280.0]) {
      await tester.binding.setSurfaceSize(Size(width, 800)); await frames(tester, 2);
      await tester.ensureVisible(sharedTabLabel()); await frames(tester, 2);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'corrections-search-incomplete-${width.toInt()}');
    }
    complete = true;
    await tester.tap(find.byKey(const ValueKey('cloud_family_search_retry'))); await frames(tester);
    expect(find.byKey(const ValueKey('cloud_group_cp-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('cloud_family_search_error')), findsNothing);
  });

  testWidgets('search and expansion coalesce and canceled search cannot apply late metadata', (tester) async {
    recipient();
    final original = familyRow();
    final delayed = Completer<http.StreamedResponse>();
    var memberCalls = 0;
    final service = _Service(DownloadTestClient((request) async {
      if (request.url.path.endsWith('/members')) {
        memberCalls++;
        if (memberCalls == 1) return delayed.future;
        return downloadJson({'group_id': 'cp-1', 'cloud_projects': [original], 'next_cursor': null});
      }
      if (request.url.path.endsWith('/requests/me')) return downloadJson({'request': null});
      return downloadJson({'cloud_projects': [original], 'cloud_groups': [familyGroup(original)], 'next_cursor': null});
    }));
    addTearDown(service.close);
    await pump(tester, projects(service)); await showTab(tester);
    await search(tester, 'shared');
    expect(memberCalls, 1);
    await tester.tap(find.byKey(const ValueKey('cloud_group_expand_cp-1'))); await frames(tester);
    expect(memberCalls, 1);
    await tester.tap(find.byKey(const ValueKey('cloud_group_expand_cp-1'))); await frames(tester);
    await search(tester, 'other');
    expect(memberCalls, 2);
    delayed.complete(downloadJson({'group_id': 'cp-1', 'cloud_projects': [familyRow({
      'project_id': 'stale', 'member_kind': 'frozen', 'name': 'Other stale mix'})], 'next_cursor': null}));
    await frames(tester);
    expect(find.byKey(const ValueKey('cloud_group_cp-1')), findsNothing);
    expect(find.byKey(const ValueKey('shared_project_stale')), findsNothing);
    auth.debugPrimeSession(user: downloadUser('different'), tokens: downloadTokens());
    await frames(tester);
    expect(tester.takeException(), isNull);
  });

  for (final language in ['ko', 'ja']) {
    testWidgets('unified library navigation uses $language', (tester) async {
      await locale.setLocale(Locale(language));
      final service = _Service(DownloadTestClient((r) async =>
        downloadJson({'cloud_projects': [], 'next_cursor': null})));
      addTearDown(service.close);
      await pump(tester, projects(service, demos: true, navigation: true));
      final context = tester.element(find.byType(ProjectsScreen));
      expect(find.text(L10n.translate(context, 'Recent')), findsOneWidget);
      await tester.tap(find.text(L10n.translate(context, 'Browse')));
      await frames(tester);
      await frames(tester);
      expect(find.text(L10n.translate(context, 'Browse')), findsOneWidget);
      expect(find.byKey(const ValueKey('browse_source_menu')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [320.0, 390.0, 412.0, 768.0, 1280.0]) {
    testWidgets('library header keeps each destination reachable on one line at width $width', (tester) async {
      recipient();
      final service = _Service(DownloadTestClient((_) => downloadJson({'cloud_projects': [], 'next_cursor': null})));
      addTearDown(service.close);
      await pump(tester, projects(service, navigation: true), size: Size(width, 900));
      final sharedLabel = width < 600 ? 'Shared' : 'Shared with Me';
      final tabStrip = find.byKey(const ValueKey('library_navigation_tabs'));
      expect(find.descendant(of: tabStrip, matching: find.byType(SingleChildScrollView)), findsNothing);
      final initialBounds = tester.getRect(tabStrip);
      for (final selected in ['Recent', 'Browse', sharedLabel]) {
        await tester.ensureVisible(find.text(selected));
        await frames(tester, 2);
        await tester.tap(find.text(selected).hitTestable().first);
        await frames(tester);
        final tabs = tester.getRect(find.byKey(const ValueKey('library_navigation_tabs')));
        final leading = tester.getRect(find.byKey(const ValueKey('project-tools-button')));
        final trailing = tester.getRect(find.byKey(ValueKey(selected == 'Recent'
            ? 'recent_projects_refresh' : selected == sharedLabel
            ? 'shared_projects_refresh' : 'projects_selection_toggle')));
        expect(leading.top, closeTo(tabs.top, 1));
        expect(trailing.top, closeTo(tabs.top, 1));
        expect(leading.right, lessThanOrEqualTo(tabs.left));
        expect(tabs.right, lessThanOrEqualTo(trailing.left));
        expect(tabs.height, lessThanOrEqualTo(64), reason: 'Ordinary phone tabs stay compact');
        expect(tabs, initialBounds, reason: 'Selecting a tab must not move or resize the fixed tab strip');
        for (final label in ['Recent', 'Browse', sharedLabel]) {
          final finder = find.text(label).hitTestable();
          expect(finder, findsOneWidget);
          final bounds = tester.getRect(finder);
          expect(bounds.left, greaterThanOrEqualTo(tabs.left));
          expect(bounds.right, lessThanOrEqualTo(tabs.right));
        }
        expect(tester.takeException(), isNull);
        await screenshot(tester, 'library-header-${width.toInt()}-${selected.replaceAll(' ', '-')}');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final language in ['en', 'ko', 'ja']) {
    for (final scale in [1.0, 1.6, 2.0]) {
      testWidgets('library header stays readable in $language at text scale $scale', (tester) async {
        recipient();
        await locale.setLocale(Locale(language));
        final service = _Service(DownloadTestClient((_) => downloadJson({'cloud_projects': [], 'next_cursor': null})));
        addTearDown(service.close);
        await pump(tester, projects(service, navigation: true), size: const Size(320, 900), textScaler: TextScaler.linear(scale));
        final context = tester.element(find.byType(ProjectsScreen));
        for (final selected in ['Recent', 'Browse', 'Shared']) {
          await tester.ensureVisible(find.text(L10n.translate(context, selected)));
          await frames(tester, 2);
          await tester.tap(find.text(L10n.translate(context, selected)).hitTestable().first);
          await frames(tester);
          final tabs = find.byKey(const ValueKey('library_navigation_tabs'));
          final bounds = tester.getRect(tabs);
          if (scale == 1) expect(bounds.height, lessThanOrEqualTo(64));
          final leading = tester.getRect(find.byKey(const ValueKey('project-tools-button')));
          expect(leading.top, closeTo(bounds.top, 1), reason: 'Corner actions stay on the first row');
          expect(find.text(L10n.translate(context, selected)).hitTestable(), findsWidgets);
          for (final element in find.descendant(of: tabs, matching: find.byType(RichText)).evaluate()) {
            final finder = find.byElementPredicate((e) => identical(e, element));
            final paragraph = tester.renderObject<RenderParagraph>(finder);
            expect(paragraph.didExceedMaxLines, false);
            if (paragraph.text.toPlainText().isNotEmpty) {
              final measured = TextPainter(text: paragraph.text, textDirection: TextDirection.ltr,
                textScaler: paragraph.textScaler)..layout(maxWidth: paragraph.size.width);
              expect(measured.computeLineMetrics(), hasLength(1), reason: 'Keep the full navigation label on one line');
              measured.dispose();
            }
            final rect = tester.getRect(finder);
            if (paragraph.text.toPlainText() == L10n.translate(context, selected)) {
              expect(rect.center.dx, inInclusiveRange(bounds.left, bounds.right));
            }
            expect(rect.top, greaterThanOrEqualTo(bounds.top));
            expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
          }
          final field = find.byKey(const ValueKey('project_library_search_field'));
          final editable = tester.state<EditableTextState>(find.descendant(of: field, matching: find.byType(EditableText)));
          expect(tester.getSize(field).height, greaterThanOrEqualTo(editable.renderEditable.preferredLineHeight));
          expect(tester.takeException(), isNull);
          await screenshot(tester, 'library-header-$language-${scale.toInt()}-${selected.replaceAll(' ', '-')}');
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  for (final cloudEnabled in [true, false]) {
    for (final width in [320.0, 768.0, 1280.0]) {
      testWidgets('Browse opens first and needs no source choice at $width with cloud $cloudEnabled', (tester) async {
        entitlement.dispose(); entitlement = _FreeEntitlement(cloudEnabled: cloudEnabled);
        final requests = <Uri>[];
        final service = _Service(DownloadTestClient((request) {
          requests.add(request.url);
          return downloadJson({'cloud_projects': [], 'next_cursor': null});
        }));
        addTearDown(service.close);
        await pump(tester, projects(service, navigation: true), size: Size(width, 800));
        final controller = tester.widget<PageView>(find.byType(PageView)).controller!;
        expect(controller.initialPage, 1);
        expect(controller.page, 1);
        expect(find.byKey(const ValueKey('browse_source_menu')), findsNothing);
        expect(find.text('Browse').hitTestable(), findsOneWidget);
        if (cloudEnabled) await waitForWidget(tester, find.byKey(const ValueKey('library_storage_usage')));
        expect(service.listingRequested, cloudEnabled);
        if (!cloudEnabled) expect(requests, isEmpty);
        await screenshot(tester, 'browse-default-${cloudEnabled ? 'cloud' : 'local'}-${width.toInt()}');
        await tester.ensureVisible(find.text('Recent')); await tester.tap(find.text('Recent')); await frames(tester);
        expect(controller.page, 0);
        await tester.drag(find.byType(PageView), Offset(-width * .8, 0)); await frames(tester);
        expect(controller.page, 1);
        expect(find.text('Browse').hitTestable(), findsOneWidget);
        if (cloudEnabled) {
          await showTab(tester);
          expect(controller.page, 2);
        } else {
          expect(find.text('Shared with Me'), findsNothing);
          expect(requests, isEmpty);
        }
        expect(await tester.runAsync(() => ProjectRecentHistory(root).list('owner')), isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets('unified navigation keeps storage choices out of the library', (tester) async {
    final service = _Service(DownloadTestClient((_) async =>
      downloadJson({'cloud_projects': [], 'cloud_groups': [], 'next_cursor': null})));
    addTearDown(service.close);
    await pump(tester, projects(service, demos: true, navigation: true));
    expect(tester.widget<PageView>(find.byType(PageView)).controller!.page, 1);
    expect(find.text('Recent'), findsOneWidget);
    await tester.tap(find.text('Browse')); await frames(tester);
    expect(find.byKey(const ValueKey('browse_source_menu')), findsNothing);
    expect(find.text('On Device'), findsNothing);
    expect(find.text('My Cloud'), findsNothing);
    expect(find.text('Demo Projects'), findsNothing);
    await screenshot(tester, 'unified-my-projects-desktop');
    expect(tester.takeException(), isNull);
  });

  testWidgets('flag-off navigation and demo-only constraints retain their existing routes',(tester) async {
    final service=_Service(DownloadTestClient((r) async => downloadJson({'cloud_projects':[],'next_cursor':null})));
    addTearDown(service.close);
    await pump(tester,projects(service,demos:true));
    expect(find.text('Recent'),findsNothing);expect(find.text('Browse'),findsNothing);
    expect(find.text('On Device'),findsOneWidget);expect(find.text('Cloud'),findsOneWidget);
    await pump(tester,projects(service,demos:true,demoOnly:true,navigation:true));
    expect(find.text('Recent'),findsNothing);expect(find.text('Browse'),findsNothing);
    expect(find.text('Shared with Me'),findsNothing);
  });

  for (final size in [const Size(320, 720), const Size(768, 1024), const Size(1280, 800)]) {
    testWidgets('collapsed family Owner label and search remain readable at $size', (tester) async {
      recipient();
      final original = familyRow({'name': 'A long default project name for keyboard-safe search',
        'owner_profile': {'user_id': 'owner', 'username': 'owner',
          'display_name': 'An Owner with a deliberately long public display name'}});
      final frozen = familyRow({'project_id': 'frozen', 'member_kind': 'frozen', 'name': 'Uniquely named Frozen mix'});
      final service = _Service(DownloadTestClient((request) async {
        if (request.url.path.endsWith('/members')) {
          return downloadJson({'group_id': 'cp-1', 'cloud_projects': [original, frozen], 'next_cursor': null});
        }
        if (request.url.path.endsWith('/requests/me')) return downloadJson({'request': null});
        return downloadJson({'cloud_projects': [original], 'cloud_groups': [familyGroup(original)], 'next_cursor': null});
      }));
      addTearDown(service.close);
      await pump(tester, projects(service, navigation: true), size: size); await showTab(tester);
      await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_owner_cp-1')));
      await screenshot(tester, 'corrections-collapsed-owner-${size.width.toInt()}');
      await search(tester, 'uniquely');
      expect(find.byKey(const ValueKey('cloud_group_cp-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('shared_project_frozen')), findsNothing);
      // Simulated mobile keyboard and larger text are layout evidence only.
      final context = tester.element(find.byType(ProjectsScreen));
      final inherited = MediaQuery.of(context);
      final parent = tester.widget<MaterialApp>(find.byType(MaterialApp));
      await tester.pumpWidget(MultiProvider(providers: [
        ChangeNotifierProvider<AuthService>.value(value: auth),
        ChangeNotifierProvider<EntitlementService>.value(value: entitlement),
        ChangeNotifierProvider<LocaleProvider>.value(value: locale),
      ], child: RepaintBoundary(key: captureKey, child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: parent.theme, home: MediaQuery(data: inherited.copyWith(
          textScaler: const TextScaler.linear(1.3), viewInsets: const EdgeInsets.only(bottom: 260)),
          child: projects(service, navigation: true))))));
      await frames(tester); await showTab(tester); await search(tester, 'uniquely');
      expect(find.byKey(const ValueKey('cloud_group_owner_cp-1')), findsOneWidget);
      final tabLabel = tester.renderObject<RenderParagraph>(sharedTabLabel());
      expect(tabLabel.didExceedMaxLines, false);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'corrections-family-search-keyboard-${size.width.toInt()}');
    });
    testWidgets('verified family expansion labels Original and Frozen members at $size', (tester) async {
      auth.debugPrimeSession(user: downloadUser('recipient'), tokens: downloadTokens());
      final original = sharedRow({'member_version': List.filled(64, 'c').join()});
      final frozen = sharedRow({'project_id': 'frozen', 'member_kind': 'frozen', 'name': 'A separately named mix',
          'member_version': List.filled(64, 'd').join()});
      final group = {'group_id': 'cp-1', 'original_project_id': 'cp-1', 'default_project_id': 'cp-1',
          'owner_user_id': 'owner', 'role': 'viewer', 'status': 'active', 'name': 'Shared family',
          'published_member_count': 2, 'group_version': List.filled(64, 'e').join(),
          'preparation_complete': true, 'cloud_project': original};
      final service = _Service(DownloadTestClient((request) async {
        if (request.url.path.endsWith('/members')) {
          return downloadJson({'group_id': 'cp-1', 'cloud_projects': [original, frozen], 'next_cursor': null});
        }
        if (request.url.path.endsWith('/requests/me')) return downloadJson({'request': null});
        return downloadJson({'cloud_projects': [original], 'cloud_groups': [group], 'next_cursor': null});
      }));
      addTearDown(service.close);
      await pump(tester, projects(service, navigation: true), size: size);
      await showTab(tester);
      await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_cp-1')));
      await tester.tap(find.byKey(const ValueKey('cloud_group_expand_cp-1')));
      await waitForWidget(tester, find.byKey(const ValueKey('shared_project_frozen')));
      expect(find.text('Frozen mix'), findsOneWidget);
      expect(find.text('Owned by Owner'), findsOneWidget);
      expect(find.text('View Only'), findsOneWidget);
      expect(find.text('Delete Project'), findsNothing);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'family-expanded-${size.width.toInt()}');
    });
  }

  for (final width in [320.0, 1280.0]) {
    testWidgets('Owner family menus distinguish member/group deletion at width $width', (tester) async {
      final original = sharedRow({'role': 'owner', 'member_version': List.filled(64, 'c').join()});
      final frozen = sharedRow({'role': 'owner', 'project_id': 'frozen', 'member_kind': 'frozen', 'name': 'Alternate Frozen mix',
        'member_version': List.filled(64, 'd').join()});
      final group = {'group_id': 'cp-1', 'original_project_id': 'cp-1', 'default_project_id': 'cp-1',
        'owner_user_id': 'owner', 'role': 'owner', 'status': 'active', 'name': 'Owner family',
        'published_member_count': 2, 'group_version': List.filled(64, 'e').join(),
        'preparation_complete': true, 'cloud_project': original};
      var deletionRequests = 0;
      final service = _Service(DownloadTestClient((request) {
        if (request.method == 'DELETE') deletionRequests++;
        if (request.url.path.endsWith('/members')) {
          return downloadJson({'group_id': 'cp-1', 'cloud_projects': [original, frozen], 'next_cursor': null});
        }
        return downloadJson({'cloud_projects': [original], 'cloud_groups': [group], 'next_cursor': null});
      }), ownerProjects: [CloudProjectAccessItem.fromJson(original)]);
      addTearDown(service.close);
      await pump(tester, projects(service, navigation: true), size: Size(width, 800));
      await tester.ensureVisible(find.text('Browse'));
      await tester.tap(find.text('Browse')); await frames(tester);
      await waitForWidget(tester, find.byKey(const ValueKey('cloud_group_cp-1')));
      expect(find.text('Delete Project'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('cloud_group_menu_cp-1'))); await frames(tester);
      await screenshot(tester, 'owner-family-menu-${width.toInt()}');
      await tester.tap(find.byKey(const ValueKey('cloud_delete_group_cp-1'))); await frames(tester);
      expect(find.text('Delete project?'), findsOneWidget);
      expect(tester.widget<AccountGlassAction>(find.ancestor(of: find.text('Delete'), matching: find.byType(AccountGlassAction))).danger, isTrue);
      await screenshot(tester, 'owner-delete-group-confirmation-${width.toInt()}');
      await tester.tap(find.text('Cancel')); await frames(tester);
      await tester.tap(find.byKey(const ValueKey('cloud_group_expand_cp-1')));
      await waitForWidget(tester, find.byKey(const ValueKey('shared_project_frozen')));
      await tester.ensureVisible(find.byKey(const ValueKey('shared_project_menu_frozen')));
      await tester.tap(find.byKey(const ValueKey('shared_project_menu_frozen'))); await frames(tester);
      await screenshot(tester, 'owner-member-menu-${width.toInt()}');
      await tester.tap(find.byKey(const ValueKey('cloud_delete_member_frozen'))); await frames(tester);
      expect(find.text('Delete this mix?'), findsOneWidget);
      expect(tester.widget<AccountGlassAction>(find.ancestor(of: find.text('Delete'), matching: find.byType(AccountGlassAction))).danger, isTrue);
      await screenshot(tester, 'owner-delete-member-confirmation-${width.toInt()}');
      await tester.tap(find.text('Cancel')); await frames(tester);
      expect(deletionRequests, 0);
      expect(find.byKey(const ValueKey('shared_project_frozen')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('disabled cloud and sharing make no discovery requests in final navigation',(tester) async {
    entitlement.dispose();entitlement=_FreeEntitlement(cloudEnabled:false);
    var requests=0;
    final service=_Service(DownloadTestClient((r) async {requests++;return downloadJson({});}),sharing:false);
    addTearDown(service.close);
    await pump(tester,projects(service,navigation:true));
    expect(find.text('Shared with Me'),findsNothing);
    await tester.tap(find.text('Browse'));await frames(tester);
    expect(find.text('My Cloud'),findsNothing);expect(find.text('Demos'),findsNothing);
    expect(requests,0);
  });

  testWidgets('Recent renders current names and no mixed-source selection on narrow layouts',(tester) async {
    final json=(await tester.runAsync(() async {
      final directory=await ProjectManager.createNewProjectDir(name:'A previously opened local Original');
      final json=await ProjectManager.readProjectJson(directory);
      await ProjectRecentHistory(root).recordOpened(RecentProjectReference(kind:'local',localProjectId:json['projectId'],
        directory:directory.absolute.path,openedAt:DateTime.utc(2026,10,13)));
      return json;
    }))!;
    final service=_Service(DownloadTestClient((r) async => downloadJson({'cloud_projects':[],'cloud_groups':[],'next_cursor':null})));
    addTearDown(service.close);
    for(final width in [320.0,768.0,1280.0]) {
      await pump(tester,projects(service,navigation:true),size:Size(width,900));
      await tester.ensureVisible(find.text('Recent')); await tester.tap(find.text('Recent')); await frames(tester);
      await waitForWidget(tester,find.byKey(ValueKey('recent_project_${json['projectId']}')));
      expect(find.byKey(ValueKey('recent_project_${json['projectId']}')),findsOneWidget);
      expect(find.text('A previously opened local Original'),findsOneWidget);
      expect(find.byKey(const ValueKey('recent_projects_refresh')),findsOneWidget);
      expect(find.byKey(const ValueKey('project-selection-enter')),findsNothing);
      expect(tester.takeException(),isNull);
      await screenshot(tester,'device-final-recent-${width.toInt()}');
      await tester.ensureVisible(find.text('Browse'));await frames(tester);
      await tester.tap(find.text('Browse'));await frames(tester);
      expect(find.text('Browse').hitTestable(),findsOneWidget);
      await screenshot(tester,'device-final-browse-${width.toInt()}');
      await tester.ensureVisible(sharedTabLabel());await frames(tester);
      await tester.tap(sharedTabLabel());await frames(tester);
      expect(find.byKey(const ValueKey('projects_list_sharedWithMe')),findsOneWidget);
      await screenshot(tester,'device-final-shared-${width.toInt()}');
      await tester.ensureVisible(find.text('Recent'));await frames(tester);
      await tester.ensureVisible(find.text('Recent')); await tester.tap(find.text('Recent'));await frames(tester);
    }
  });

  testWidgets('Recent corruption leaves Browse usable and navigation disable preserves history',(tester) async {
    final file=File('${root.path}/.project-library/recent-v1.json');
    final directory=(await tester.runAsync(() async {
      await file.parent.create();await file.writeAsString('{broken');
      return ProjectManager.createNewProjectDir(name:'Local work');
    }))!;
    final service=_Service(DownloadTestClient((r) async => downloadJson({'cloud_projects':[],'next_cursor':null})));
    addTearDown(service.close);
    await pump(tester,projects(service,navigation:true));
    await tester.ensureVisible(find.text('Recent')); await tester.tap(find.text('Recent')); await frames(tester);
    await waitForWidget(tester,find.text('Recent history is unavailable. Your projects are available in Browse.'));
    expect(find.text('Recent history is unavailable. Your projects are available in Browse.'),findsOneWidget);
    await tester.tap(find.text('Browse'));await frames(tester);
    expect(find.text('Local work'),findsWidgets);
    await pump(tester,projects(service));
    expect(await tester.runAsync(file.readAsString),'{broken');expect(await tester.runAsync(directory.exists),true);
  });

  for (final width in [320.0, 768.0, 1280.0]) {
    testWidgets('Share is visible while authorization waits at width $width', (tester) async {
      final gate = Completer<CloudProjectAccessItem?>();
      var preparations = 0;
      await pump(tester, Scaffold(backgroundColor: Colors.black, body: CloudProjectShareEntry(
        auth: auth, isEnabled: () => true, resolve: (_) => gate.future,
        prepare: (_) { preparations++; return const Text('Preparation'); },
        share: (_, _, _) => const Text('Invitation controls'),
      )), size: Size(width, 800));
      expect(find.text('Share project'), findsOneWidget);
      expect(find.text('Checking access…'), findsOneWidget);
      expect(preparations, 0);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'share-entry-loading-${width.toInt()}');
      gate.complete(ownerProject);
      await frames(tester);
      expect(find.text('Invitation controls'), findsOneWidget);
      expect(preparations, 0);
    });
  }

  for (final width in [320.0, 768.0, 1280.0]) {
    testWidgets('published Share controls render and retain input while access waits at $width', (tester) async {
      final destination = Completer<CloudProjectAccessItem?>();
      final manifest = Completer<http.StreamedResponse>();
      var authorizations = 0;
      final service = _Service(DownloadTestClient((request) {
        authorizations++;
        return manifest.future;
      }));
      addTearDown(service.close);
      final attempt = CloudViewerInvitationAttempt();
      await pump(tester, Scaffold(body: CloudProjectShareEntry(
        auth: auth, isEnabled: () => true, initialProject: ownerProject,
        resolve: (_) => destination.future,
        prepare: (_) => throw StateError('Already published'),
        share: (project, limitations, accessReady) => CloudProjectSharePanel(
          auth: auth, service: service, project: project, attempt: attempt,
          accessReady: accessReady, isEnabled: () => true,
        ),
      )), size: Size(width, 900));
      final input = find.byKey(const ValueKey('cloud_share_recipient'));
      expect(input, findsOneWidget);
      expect(find.text('Checking access…'), findsNothing);
      expect(find.text('People in this Project'), findsOneWidget);
      await tester.enterText(input, 'friend@example.com');
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('cloud_share_send'))).onPressed, isNull);
      expect(authorizations, 0, reason: 'Destination checks must finish before authorization.');
      destination.complete(ownerProject);
      await frames(tester);
      expect(authorizations, 1);
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('cloud_share_send'))).onPressed, isNull);
      await tester.runAsync(() async {
        manifest.complete(downloadJson(downloadManifest([1, 2])));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await frames(tester);
      expect(tester.widget<TextField>(input).controller!.text, 'friend@example.com');
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('cloud_share_send'))).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'share-controls-ready-${width.toInt()}');
    });
  }

  testWidgets('Share reopens with cached people and refreshes without trusting another session', (tester) async {
    final service = _Service(DownloadTestClient((_) => downloadJson(downloadManifest([1, 2]))));
    addTearDown(service.close);
    final attempt = CloudViewerInvitationAttempt();
    Widget panel() => CloudProjectSharePanel(auth: auth, service: service,
      project: ownerProject, attempt: attempt, isEnabled: () => true);
    await pump(tester, panel());
    expect(attempt.cachedPeople, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
    final gate = Completer<void>();
    service.peopleGate = gate;
    await pump(tester, panel());
    expect(find.byKey(const ValueKey('cloud_person_owner')), findsOneWidget);
    expect(tester.widget<AccountGlassAction>(find.byKey(const Key('cloud_review_requests'))).onPressed, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    auth.debugPrimeSession(user: downloadUser('owner'), tokens: downloadTokens(session: 'new-login'));
    await pump(tester, panel());
    expect(find.byKey(const ValueKey('cloud_person_owner')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    gate.complete();
    await frames(tester);
    expect(tester.takeException(), isNull);
  });

  for (final info in [
    (mixes: 1, total: null, expected: '2.0 KB'),
    (mixes: 2, total: null, expected: 'Unavailable'),
    (mixes: 2, total: 4096, expected: '4.0 KB'),
  ]) {
    testWidgets('cloud Project Info size respects ${info.mixes} mixes and aggregate ${info.total}', (tester) async {
      final original = familyRow({'role': 'owner', 'document_size_bytes': 2048});
      final service = _Service(DownloadTestClient((_) => downloadJson({
        'cloud_projects': [original],
        'cloud_groups': [{
          ...familyGroup(original), 'name': 'Cloud project',
          'published_member_count': info.mixes,
          if (info.total != null) 'published_bytes': info.total,
        }], 'next_cursor': null,
      })), ownerProjects: [CloudProjectAccessItem.fromJson(original)]);
      addTearDown(service.close);
      await pump(tester, projects(service, navigation: true));
      await tester.tap(find.text('Browse'));
      await frames(tester);
      final menu = find.byKey(const ValueKey('cloud_group_menu_cp-1'));
      await waitForWidget(tester, menu);
      await tester.tap(menu);
      await frames(tester);
      await tester.tap(find.text('Project Info'));
      await frames(tester);
      expect(find.text('Project size'), findsOneWidget);
      expect(find.text(info.expected), findsOneWidget);
      if (info.expected != 'Unavailable') expect(find.text('Unavailable'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Share resolution retries visibly without starting preparation', (tester) async {
    var calls = 0;
    await pump(tester, Scaffold(backgroundColor: Colors.black, body: CloudProjectShareEntry(
      auth: auth, isEnabled: () => true,
      resolve: (_) async {
        if (++calls == 1) throw const CloudSharingException('DOWNLOAD_UNAVAILABLE', 'Project access is unavailable. Please retry.');
        return ownerProject;
      },
      prepare: (_) => throw StateError('Published projects must not prepare again'),
      share: (_, _, _) => const Text('Invitation controls'),
    )));
    expect(find.text('Retry'), findsOneWidget);
    await screenshot(tester, 'share-entry-unavailable');
    await tester.tap(find.text('Retry')); await frames(tester);
    expect(calls, 2);
    expect(find.text('Invitation controls'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final closeBy in ['close', 'back', 'session', 'disable']) {
    testWidgets('late Share resolution cannot continue after $closeBy', (tester) async {
      final gate = Completer<CloudProjectAccessItem?>();
      var enabled = true, opened = 0;
      CloudDownloadOperation? pending;
      await pump(tester, Builder(builder: (context) => TextButton(
        onPressed: () => showDialog<void>(context: context, builder: (_) => CloudProjectShareEntry(
          auth: auth, isEnabled: () => enabled,
          resolve: (operation) { pending = operation; return gate.future; },
          prepare: (_) => throw StateError('Unexpected preparation'),
          share: (_, _, _) { opened++; return const Text('Invitation controls'); },
        )), child: const Text('Open Share'),
      )));
      await tester.tap(find.text('Open Share')); await frames(tester);
      expect(find.text('Checking access…'), findsOneWidget);
      if (closeBy == 'close') {
        await tester.tap(find.text('Close')); await frames(tester);
      } else if (closeBy == 'back') {
        await tester.binding.handlePopRoute(); await frames(tester);
      } else if (closeBy == 'session') {
        auth.debugPrimeSession(user: downloadUser('different'), tokens: downloadTokens());
        await frames(tester);
      } else {
        enabled = false;
      }
      gate.complete(ownerProject); await frames(tester);
      expect(opened, 0);
      expect(find.text('Invitation controls'), findsNothing);
      expect(() => pending!.check(), throwsA(isA<CloudDownloadException>()));
      if (closeBy == 'disable') expect(find.text('Retry'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  Widget preparationSurface(Widget child) => Theme(
    data: ThemeData(fontFamily: 'Pretendard', brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6B6B6B), brightness: Brightness.dark)),
    child: Scaffold(backgroundColor: const Color(0xFF0C1A32), body: child),
  );

  testWidgets('an already prepared project refreshes portable audio before uploading updates', (tester) async {
    final directory = (await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Portable update')))!;
    final document = (await tester.runAsync(() => ProjectManager.readProjectJson(directory)))!;
    var preparedAudio = false;
    final client = DownloadTestClient((_) => throw StateError('Failed preparation must not upload'));
    final service = _Service(client, uploads: true);
    addTearDown(service.close);
    await pump(tester, preparationSurface(CloudProjectPreparationPanel(
      auth: auth, service: service,
      projectId: personalCloudProjectId('owner', document['projectId']), directory: directory,
      title: document['name'], createOriginal: true, prepared: true, startImmediately: true,
      prepareAudio: (_, operation, _) async {
        operation.check();
        preparedAudio = true;
        throw const CloudSharingException('UPLOAD_UNAVAILABLE', 'Cloud save is unavailable. Try again later.');
      },
    )));
    await waitForWidget(tester, find.byKey(const ValueKey('cloud_preparation_error')));
    expect(preparedAudio, true);
    expect(client.requests, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final language in ['en', 'ko', 'ja']) {
    for (final width in [320.0, 768.0, 1280.0]) {
      testWidgets('sharing progress is concise in $language at width $width', (tester) async {
        await locale.setLocale(Locale(language));
        final directory = (await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Evening mix — a deliberately long project title')))!;
        final document = (await tester.runAsync(() => ProjectManager.readProjectJson(directory)))!;
        final before = (await tester.runAsync(() => File('${directory.path}/project.json').readAsString()))!;
        final gate = Completer<void>();
        var entered = false;
        void Function(String)? updateProgress;
        addTearDown(() { if (!gate.isCompleted) gate.complete(); });
        final client = DownloadTestClient((_) => throw StateError('Presentation must not initialize an upload'));
        final service = _Service(client, uploads: true);
        addTearDown(service.close);
        await pump(tester, preparationSurface(CloudProjectPreparationPanel(auth: auth, service: service,
          projectId: personalCloudProjectId('owner', document['projectId']), directory: directory,
          title: document['name'], createOriginal: true, startImmediately: true,
          prepareAudio: (_, operation, progress) async {
            updateProgress = progress;
            progress('Preparing a verified snapshot…');
            entered = true;
            await gate.future;
            operation.check();
            throw const CloudSharingException('UPLOAD_UNAVAILABLE', 'Cloud save is unavailable. Try again later.');
          })), size: Size(width, width == 768 ? 1024 : 800),
          textScaler: TextScaler.linear(width == 320 ? 1.6 : 1));
        for (var attempt = 0; attempt < 100 && !entered; attempt++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(entered, true);
        final panel = find.byType(CloudProjectPreparationPanel);
        final context = tester.element(panel);
        expect(find.text(L10n.translate(context, 'Preparing to share…')), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(find.text(document['name']), findsOneWidget);
        expect(find.text(L10n.translate(context, 'Cancel upload')), findsOneWidget);
        expect(find.descendant(of: panel, matching: find.byType(Text)), findsNWidgets(3));
        final height = tester.getSize(panel).height;
        updateProgress!('Publishing mix 2 of 3: Uploading verified snapshot…');
        await frames(tester, 2);
        expect(find.textContaining('verified snapshot'), findsNothing);
        expect(tester.getSize(panel).height, height);
        expect(client.requests, isEmpty);
        expect(tester.takeException(), isNull);
        await screenshot(tester, 'sharing-progress-$language-${width.toInt()}');
        gate.complete();
        await waitForWidget(tester, find.byKey(const ValueKey('cloud_preparation_error')));
        expect(find.byKey(const ValueKey('cloud_preparation_retained_progress')), findsOneWidget);
        expect(find.text(L10n.translate(context, 'Retry')), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(await tester.runAsync(() => File('${directory.path}/project.json').readAsString()), before);
        expect(client.requests, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets('published save progress keeps the same concise layout', (tester) async {
    final directory = (await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Published mix')))!;
    final gate = Completer<void>();
    var entered = false;
    addTearDown(() { if (!gate.isCompleted) gate.complete(); });
    final client = DownloadTestClient((_) => throw StateError('No transfer before snapshot preparation'));
    final service = _Service(client, uploads: true);
    addTearDown(service.close);
    await pump(tester, preparationSurface(CloudProjectPreparationPanel(auth: auth, service: service,
      projectId: 'cp-1', directory: directory, title: 'Published mix', prepared: true,
      startImmediately: true, flush: () async {
        entered = true; await gate.future;
        throw const CloudSharingException('UPLOAD_UNAVAILABLE', 'Cloud save is unavailable. Try again later.');
      })));
    for (var attempt = 0; attempt < 100 && !entered; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(entered, true);
    expect(find.text('Saving to cloud…'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.descendant(of: find.byType(CloudProjectPreparationPanel), matching: find.byType(Text)), findsNWidgets(3));
    expect(client.requests, isEmpty);
    gate.complete();
    await waitForWidget(tester, find.byKey(const ValueKey('cloud_preparation_error')));
    expect(find.text('Retry'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final width in [320.0, 768.0, 1280.0]) {
    testWidgets('family preparation keeps readable progress and Retry after failure at width $width', (tester) async {
      final directory = (await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Local family')))!;
      final local = (await tester.runAsync(() => ProjectManager.readProjectJson(directory)))!;
      final service = _Service(DownloadTestClient((request) => downloadJson(
          {'code': 'UPLOAD_UNAVAILABLE'}, status: 503)), uploads: true);
      addTearDown(service.close);
      await pump(tester, CloudProjectPreparationPanel(auth: auth, service: service,
          projectId: personalCloudProjectId('owner', local['projectId']),
          directory: directory, title: 'Local family', createOriginal: true),
          size: Size(width, width == 768 ? 1024 : 800));
      expect(find.textContaining('saved Frozen mixes'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cloud_prepare_publish')));
      for (var i = 0; i < 500 && find.byKey(const ValueKey('cloud_preparation_error')).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byKey(const ValueKey('cloud_preparation_error')), findsOneWidget);
      expect(find.byKey(const ValueKey('cloud_preparation_retained_progress')), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'family-preparation-failure-${width.toInt()}');
      await tester.tap(find.byKey(const ValueKey('cloud_prepare_cancel')));
      await frames(tester);
    });
  }
  testWidgets('explicit local Share starts preparation without a second publish click',(tester) async {
    var requests=0;
    final directory=(await tester.runAsync(()=>ProjectManager.createNewProjectDir(name:'Device Original')))!;
    final json=(await tester.runAsync(()=>ProjectManager.readProjectJson(directory)))!;
    final service=_Service(DownloadTestClient((r) async {requests++;return downloadJson({});}),uploads:true);
    addTearDown(service.close);
    await pump(tester,projects(service,navigation:true));
    await tester.tap(find.text('Browse'));await frames(tester);
    await waitForWidget(tester, find.byKey(const ValueKey('library_storage_usage')));
    final card=find.byWidgetPredicate((widget)=>widget is Semantics &&
      widget.properties.identifier=='device_project_${json['projectId']}');
    expect(card,findsOneWidget);
    final menu=find.descendant(of:card,matching:find.byType(IconButton)).first;
    await tester.tap(menu);await frames(tester);
    expect(requests, 1, reason: 'Browse discovers owned cloud projects before opening Share.');
    await tester.tap(find.text('Share project'));await frames(tester);
    await waitForWidget(tester, find.byKey(const ValueKey('cloud_preparation_progress')));
    expect(find.text('Cancel upload'), findsOneWidget);
    expect(find.text('Prepare for sharing'), findsNothing);
    expect(find.byType(CloudProjectPreparationPanel), findsOneWidget);
    await screenshot(tester,'device-first-publication-prepare');
    await tester.tap(find.byKey(const ValueKey('cloud_prepare_cancel')));await frames(tester);
    expect((await tester.runAsync(()=>ProjectManager.readProjectJson(directory)))!['cloudProjectId'],isNull);
  });

  for (final entry in {
    'exact': const ProjectInvitationDestination('cp-1', 'cp-1'),
    'group': const ProjectInvitationDestination.group('cp-1'),
    'share': ProjectInvitationDestination.share('sl1.${'A' * 43}.${'B' * 43}'),
  }.entries) {
    testWidgets('unsupported endpoint retains the ${entry.key} invitation for Retry', (tester) async {
      recipient();
      var resolves = 0;
      final service = _Service(DownloadTestClient((request) {
        resolves++;
        expect(request.url.path.contains('/downloads'), false);
        return downloadJson({'code': 'NOT_FOUND'}, status: 404);
      }), invitationLinks: true);
      addTearDown(service.close);
      final handoff = ProjectInvitationDestinations.instance;
      await handoff.accept(entry.value);
      await pump(tester, projects(service));
      await waitForWidget(tester, find.text('Could not open shared project'));
      expect(handoff.pending?.identity, entry.value.identity);
      expect(find.text('This action is unavailable on this server. An update may be required.'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await frames(tester);
      await waitForWidget(tester, find.text('Could not open shared project'));
      expect(resolves, 2);
      expect(handoff.pending?.identity, entry.value.identity);
      await tester.tap(find.text('Cancel'));
      await frames(tester);
      expect(handoff.pending, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'invitation destination cancels late work, retries, switches accounts and handles disposal',
    (tester) async {
      {
        recipient();
        final oldResponse = Completer<http.StreamedResponse>();
        final requests = <String>[];
        final client = DownloadTestClient((r) {
          requests.add(r.url.path);
          if (r.url.path.contains('/cp-1/')) return oldResponse.future;
          return downloadJson({
            'code': 'ACCESS_DENIED',
            'error': 'This account cannot access the project.',
          }, status: 403);
        });
        final service = _Service(client, invitationLinks: true);
        addTearDown(service.close);
        final handoff = ProjectInvitationDestinations.instance;
        await handoff.accept(
          const ProjectInvitationDestination('cp-1', 'cp-1'),
        );
        await pump(tester, projects(service));
        await handoff.accept(
          const ProjectInvitationDestination('cp-2', 'cp-2'),
        );
        oldResponse.complete(downloadJson({'cloud_project': sharedRow()}));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await frames(tester, 50);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await frames(tester);
        expect(requests.where((p) => p.contains('/downloads')), isEmpty);
        expect(
          find.text('Could not open shared project'),
          findsOneWidget,
          reason:
              'Requests: $requests; Text: ${tester.widgetList<Text>(find.byType(Text)).map((w) => w.data).join(" / ")}',
        );
        expect(handoff.pending!.groupId, 'cp-2');
        await tester.tap(find.text('Cancel'));
        await frames(tester);
        expect(handoff.pending, isNull);
        var persisted = false;
        unawaited(handoff.persistence.then((_) => persisted = true));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await frames(tester);
        expect(persisted, true);
        await tester.pumpWidget(const SizedBox.shrink());
      }
      {
        recipient();
        var resolves = 0;
        final service = _Service(
          DownloadTestClient((r) {
            resolves++;
            return downloadJson({
              'code': 'ACCESS_DENIED',
              'error': 'Denied',
            }, status: 403);
          }),
          invitationLinks: true,
        );
        addTearDown(service.close);
        final handoff = ProjectInvitationDestinations.instance;
        await handoff.accept(
          const ProjectInvitationDestination('cp-1', 'cp-1'),
        );
        await pump(tester, projects(service));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await frames(tester);
        await tester.tap(find.text('Retry'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await frames(tester);
        expect(resolves, 2);
        await tester.tap(find.text('Switch account'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await frames(tester);
        expect(auth.isSignedIn, false);
        expect(handoff.pending!.groupId, 'cp-1');
        await tester.pumpWidget(const SizedBox.shrink());
        await handoff.clear(handoff.pending!);
      }
      {
        recipient();
        final response = Completer<http.StreamedResponse>();
        var requests = 0;
        final service = _Service(
          DownloadTestClient((r) {
            requests++;
            return response.future;
          }),
          invitationLinks: true,
        );
        addTearDown(service.close);
        final handoff = ProjectInvitationDestinations.instance;
        await handoff.accept(
          const ProjectInvitationDestination('cp-1', 'cp-1'),
        );
        await pump(tester, projects(service));
        await tester.pumpWidget(const SizedBox.shrink());
        response.complete(downloadJson({'cloud_project': sharedRow()}));
        await frames(tester);
        expect(requests, 1);
        expect(handoff.pending, isNotNull);
        await handoff.clear(handoff.pending!);
      }
      {
        auth.dispose();
        final busyAuth = _BusyDestinationAuth()
          ..debugPrimeSession(
            user: downloadUser('recipient'),
            tokens: downloadTokens(),
          );
        auth = busyAuth;
        var requests = 0;
        final service = _Service(
          DownloadTestClient((_) {
            requests++;
            return downloadJson({
              'code': 'ACCESS_DENIED',
              'error': 'Denied',
            }, status: 403);
          }),
          invitationLinks: true,
        );
        addTearDown(service.close);
        final handoff = ProjectInvitationDestinations.instance;
        await handoff.accept(
          const ProjectInvitationDestination('cp-1', 'cp-1'),
        );
        await pump(tester, projects(service));
        expect(requests, 0);
        busyAuth.finishAuthentication();
        await frames(tester);
        expect(requests, 1);
        await tester.tap(find.text('Cancel'));
        await frames(tester);
        await tester.pumpWidget(const SizedBox.shrink());
      }
      {
        final profile = _DestinationProfile(downloadUser('recipient'));
        addTearDown(profile.dispose);
        var requests = 0;
        final service = _Service(
          DownloadTestClient((_) {
            requests++;
            return downloadJson({
              'code': 'ACCESS_DENIED',
              'error': 'Denied',
            }, status: 403);
          }),
          invitationLinks: true,
        );
        addTearDown(service.close);
        final handoff = ProjectInvitationDestinations.instance;
        await handoff.accept(
          const ProjectInvitationDestination('cp-1', 'cp-1'),
        );
        await tester.pumpWidget(
          Provider<CloudProjectService>.value(
            value: service,
            child: buildIntegrationTestApp(
              home: const AuthGate(),
              authServiceOverride: auth,
              appUserServiceOverride: profile,
              entitlementServiceOverride: entitlement,
            ),
          ),
        );
        await frames(tester);
        expect(find.byType(ProjectsScreen), findsNothing);
        expect(requests, 0);
        expect(handoff.pending, isNotNull);
        profile.completeProfile();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await frames(tester);
        expect(find.byType(ProjectsScreen), findsOneWidget);
        expect(requests, 1);
        await tester.tap(find.text('Cancel'));
        await frames(tester);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'invitation verifies readiness without fetching bytes and prevents duplicate clicks',
    (tester) async {
      final response = Completer<http.StreamedResponse>();
      final requests = <http.BaseRequest>[];
      final client = DownloadTestClient((r) {
        requests.add(r);
        if (r.url.host == 'gateway.test') {
          return downloadJson(downloadManifest([1, 2]));
        }
        return response.future;
      });
      final service = _Service(client);
      addTearDown(service.close);
      final attempt = CloudViewerInvitationAttempt();
      await pump(
        tester,
        CloudProjectSharePanel(
          auth: auth,
          service: service,
          project: ownerProject,
          attempt: attempt,
          isEnabled: () => true,
        ),
      );
      expect(requests, hasLength(1));
      await screenshot(tester, 'invite-ready');
      expect(requests.single.method, 'POST');
      expect(requests.single.url.host, 'gateway.test');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await frames(tester);
      expect(
        find.byKey(const ValueKey('cloud_share_recipient')),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data)
            .join(' / '),
      );
      await tester.enterText(
        find.byKey(const ValueKey('cloud_share_recipient')),
        '@recipient',
      );
      await tester.tap(find.byKey(const ValueKey('cloud_share_send')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('cloud_share_send')));
      await tester.pump();
      expect(requests, hasLength(2));
      expect(
        jsonDecode((requests.last as http.Request).body)['operation_id'],
        attempt.operationId,
      );
      response.complete(downloadJson(inviteResult()));
      await frames(tester);
      expect(find.text('View access granted.'), findsOneWidget);
      expect(find.textContaining('email sent'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('invitation role is part of the retained intent identity', () {
    final attempt = CloudViewerInvitationAttempt();
    expect(attempt.role, 'viewer');
    final original = attempt.operationId;
    attempt.setRole('editor');
    final editor = attempt.operationId;
    expect(editor, isNot(original));
    attempt.setRole('editor');
    expect(attempt.operationId, editor);
    attempt.setRecipient('@Recipient');
    expect(attempt.operationId, isNot(editor));
  });

  for (final size in [const Size(320, 720), const Size(768, 1024), const Size(1280, 800)]) {
    testWidgets('Editor submission freezes inputs and explains different-role conflict at $size', (tester) async {
      final pending = Completer<http.StreamedResponse>();
      final sent = <Map<String, dynamic>>[];
      final service = _Service(DownloadTestClient((request) {
        if (request.url.host == 'gateway.test') return downloadJson(downloadManifest([1, 2]));
        sent.add(jsonDecode((request as http.Request).body) as Map<String, dynamic>);
        return pending.future;
      }), invitationLinks: true, editor: true);
      addTearDown(service.close);
      final attempt = CloudViewerInvitationAttempt()..setRole('editor');
      await pump(tester, CloudProjectSharePanel(auth: auth, service: service, project: ownerProject,
        attempt: attempt, isEnabled: () => true), size: size);
      await tester.enterText(find.byKey(const ValueKey('cloud_share_recipient')), '@Recipient');
      await tester.tap(find.byKey(const ValueKey('cloud_share_send'))); await frames(tester);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('cloud_share_recipient'))).enabled, false);
      expect(tester.widget<TextButton>(find.byKey(const ValueKey('cloud_share_role'))).onPressed, isNull);
      await screenshot(tester, 'editor-invitation-submitting-${size.width.toInt()}');
      await tester.tap(find.byKey(const ValueKey('cloud_share_send'))); await frames(tester);
      expect(sent, hasLength(1)); expect(sent.single['role'], 'editor');
      pending.complete(downloadJson({'code': 'EXISTING_ACCESS_DIFFERS',
        'error': 'This account already has View access. To change it, remove access and send a new invitation.'}, status: 409));
      await frames(tester);
      expect(find.textContaining('Change it in People in this Project'), findsOneWidget);
      expect(attempt.role, 'editor'); expect(attempt.result, isNull);
      expect(sent, hasLength(1));
      await screenshot(tester, 'editor-invitation-role-conflict-${size.width.toInt()}');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
    testWidgets('Editor selection and uncertain Retry retain role and ID at $size', (tester) async {
      final requests = <Map<String, dynamic>>[];
      final client = DownloadTestClient((request) {
        if (request.url.host == 'gateway.test') return downloadJson(downloadManifest([1, 2]));
        requests.add(jsonDecode((request as http.Request).body) as Map<String, dynamic>);
        return requests.length == 1
          ? downloadJson({'code': 'SHARING_UNAVAILABLE', 'error': 'Please retry.'}, status: 503)
          : downloadJson(inviteResult({'role': 'editor'}));
      });
      final service = _Service(client, invitationLinks: true, editor: true);
      addTearDown(service.close);
      final attempt = CloudViewerInvitationAttempt();
      Widget panel() => CloudProjectSharePanel(auth: auth, service: service, project: ownerProject,
        attempt: attempt, isEnabled: () => true);
      await pump(tester, panel(), size: size);
      expect(attempt.role, 'viewer');
      await tester.tap(find.byKey(const ValueKey('cloud_share_role'))); await frames(tester);
      expect(find.byKey(const ValueKey('cloud_share_role_editor')), findsOneWidget);
      await screenshot(tester, 'editor-role-menu-${size.width.toInt()}');
      await tester.tap(find.byKey(const ValueKey('cloud_share_role_editor'))); await frames(tester);
      await tester.enterText(find.byKey(const ValueKey('cloud_share_recipient')), '@Recipient');
      expect(tester.getRect(find.byKey(const ValueKey('cloud_share_recipient'))).width, greaterThanOrEqualTo(80));
      final operationId = attempt.operationId;
      await tester.tap(find.byKey(const ValueKey('cloud_share_send'))); await frames(tester);
      expect(find.byKey(const ValueKey('cloud_share_error')), findsOneWidget);
      await screenshot(tester, 'editor-invitation-retry-${size.width.toInt()}');
      await tester.pumpWidget(const SizedBox.shrink()); await frames(tester);
      await pump(tester, panel(), size: size);
      expect(attempt.role, 'editor'); expect(attempt.operationId, operationId);
      await tester.tap(find.byKey(const ValueKey('cloud_share_send'))); await frames(tester);
      expect(find.text('Invitation confirmed. Current access may have changed since this invitation.'), findsOneWidget);
      expect(requests.map((row) => row['operation_id']).toSet(), {operationId});
      expect(requests.every((row) => row['role'] == 'editor'), true);
      await screenshot(tester, 'editor-invitation-confirmed-${size.width.toInt()}');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'lost response and panel reopening retain the intent; changed input gets a new ID',
    (tester) async {
      final ids = <String>[];
      final service = _Service(
        DownloadTestClient((r) {
          if (r.url.host == 'gateway.test') {
            return downloadJson(downloadManifest([1, 2]));
          }
          ids.add(
            jsonDecode((r as http.Request).body)['operation_id'] as String,
          );
          if (ids.length == 1) {
            throw const SocketException('lost successful response');
          }
          return downloadJson(inviteResult());
        }),
      );
      addTearDown(service.close);
      final attempt = CloudViewerInvitationAttempt();
      Widget panel() => CloudProjectSharePanel(
        auth: auth,
        service: service,
        project: ownerProject,
        attempt: attempt,
        isEnabled: () => true,
      );
      await pump(tester, panel());
      expect(
        find.byKey(const ValueKey('cloud_share_recipient')),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data)
            .join(' / '),
      );
      await tester.enterText(
        find.byKey(const ValueKey('cloud_share_recipient')),
        'recipient',
      );
      await tester.tap(find.byKey(const ValueKey('cloud_share_send')));
      await frames(tester);
      expect(find.byKey(const ValueKey('cloud_share_error')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, panel());
      await tester.tap(find.byKey(const ValueKey('cloud_share_send')));
      await frames(tester);
      expect(ids, [ids.first, ids.first]);
      expect(
        find.textContaining('Current access may have changed'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('cloud_share_recipient')),
        'another',
      );
      expect(attempt.operationId, isNot(ids.first));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'reopening an already-had-access receipt does not claim current access',
    (tester) async {
      final service = _Service(
        DownloadTestClient(
          (r) => r.url.host == 'gateway.test'
              ? downloadJson(downloadManifest([1, 2]))
              : downloadJson(
                  inviteResult({
                    'outcome': 'already_has_access',
                    'email_event': {'status': 'not_queued'},
                  }),
                ),
        ),
      );
      addTearDown(service.close);
      final attempt = CloudViewerInvitationAttempt();
      Widget panel() => CloudProjectSharePanel(
        auth: auth,
        service: service,
        project: ownerProject,
        attempt: attempt,
        isEnabled: () => true,
      );
      await pump(tester, panel());
      await tester.enterText(
        find.byKey(const ValueKey('cloud_share_recipient')),
        'recipient',
      );
      await tester.tap(find.byKey(const ValueKey('cloud_share_send')));
      await frames(tester);
      expect(
        find.text('This account already has View access.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
      await pump(tester, panel());
      expect(find.text('This account already has View access.'), findsNothing);
      expect(
        find.textContaining('Current access may have changed'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1180, 800),
  ]) {
    testWidgets(
      'Shared tab is reachable and readable for Free accounts at $size',
      (tester) async {
        recipient();
        final service = _Service(
          DownloadTestClient(
            (r) => downloadJson({
              'cloud_projects': [sharedRow()],
              'next_cursor': null,
            }),
          ),
        );
        addTearDown(service.close);
        await pump(tester, projects(service, demos: true), size: size);
        await showTab(tester);
        await screenshot(tester, 'shared-${size.width.toInt()}');
        expect(find.text('View Only'), findsOneWidget);
        expect(find.text('Owned by Owner'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('projects_selection_toggle')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('shared_projects_refresh')),
          findsOneWidget,
        );
        expect(find.textContaining('Last opened'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1180, 800),
  ]) {
    testWidgets('invitation input and close/send controls fit $size', (
      tester,
    ) async {
      final service = _Service(
        DownloadTestClient((r) => downloadJson(downloadManifest([1, 2]))),
      );
      addTearDown(service.close);
      await pump(
        tester,
        CloudProjectSharePanel(
          auth: auth,
          service: service,
          project: ownerProject,
          attempt: CloudViewerInvitationAttempt(),
          isEnabled: () => true,
        ),
        size: size,
      );
      expect(
        find.byKey(const ValueKey('cloud_share_recipient')),
        findsOneWidget,
      );
      expect(find.text('View'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('cloud_share_send'))).width,
        greaterThanOrEqualTo(40),
      );
      await screenshot(tester, 'invite-${size.width.toInt()}');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'pagination follows empty pages, deduplicates and retains rows on failure',
    (tester) async {
      recipient();
      var calls = 0;
      final service = _Service(
        DownloadTestClient((r) {
          calls++;
          if (calls == 1) {
            return downloadJson({
              'cloud_projects': [],
              'next_cursor': 'page-two',
            });
          }
          if (calls == 2) {
            return downloadJson({
              'cloud_projects': [sharedRow()],
              'next_cursor': 'page-three',
            });
          }
          if (calls == 3) {
            return downloadJson({'code': 'SHARING_UNAVAILABLE'}, status: 503);
          }
          expect(r.url.queryParameters['cursor'], 'page-three');
          return downloadJson({
            'cloud_projects': [
              sharedRow(),
              sharedRow({'project_id': 'cp-2', 'name': 'Second'}),
            ],
            'next_cursor': null,
          });
        }),
      );
      addTearDown(service.close);
      await pump(tester, projects(service));
      await showTab(tester);
      await tester.tap(find.byKey(const ValueKey('shared_projects_load_more')));
      await frames(tester);
      expect(find.text('Original'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('shared_projects_load_more')));
      await frames(tester);
      expect(find.text('Original'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shared_projects_error')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('shared_projects_retry')));
      await frames(tester);
      expect(find.text('Original'), findsOneWidget);
      expect(find.text('Second'), findsOneWidget);
      expect(calls, 4);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('expired pagination retains rows and Retry starts a fresh page', (
    tester,
  ) async {
    recipient();
    var calls = 0;
    final service = _Service(
      DownloadTestClient((r) {
        calls++;
        if (calls == 2) {
          expect(r.url.queryParameters['cursor'], 'expired');
          return downloadJson({'code': 'INVALID_CURSOR'}, status: 400);
        }
        expect(r.url.queryParameters.containsKey('cursor'), false);
        return downloadJson({
          'cloud_projects': [
            sharedRow({
              'name': calls == 1 ? 'Before refresh' : 'After refresh',
            }),
          ],
          'next_cursor': calls == 1 ? 'expired' : null,
        });
      }),
    );
    addTearDown(service.close);
    await pump(tester, projects(service));
    await showTab(tester);
    await tester.tap(find.byKey(const ValueKey('shared_projects_load_more')));
    await frames(tester);
    expect(find.text('Before refresh'), findsOneWidget);
    expect(find.textContaining('list expired'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('shared_projects_retry')));
    await frames(tester);
    expect(calls, 3);
    expect(find.text('After refresh'), findsOneWidget);
    expect(find.text('Before refresh'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'account replacement clears rows and ignores a pending old response',
    (tester) async {
      recipient();
      final pending = Completer<http.StreamedResponse>();
      var calls = 0;
      final service = _Service(
        DownloadTestClient((r) {
          if (++calls == 1) {
            return downloadJson({
              'cloud_projects': [sharedRow()],
              'next_cursor': null,
            });
          }
          if (calls == 2) return pending.future;
          return downloadJson({'cloud_projects': [], 'next_cursor': null});
        }),
      );
      addTearDown(service.close);
      await pump(tester, projects(service));
      await showTab(tester);
      await tester.tap(find.byKey(const ValueKey('shared_projects_refresh')));
      await tester.pump();
      auth.debugPrimeSession(
        user: downloadUser('different'),
        tokens: downloadTokens(),
      );
      await frames(tester);
      expect(find.text('Original'), findsNothing);
      await tester.pump();
      pending.complete(
        downloadJson({
          'cloud_projects': [sharedRow()],
          'next_cursor': null,
        }),
      );
      await frames(tester);
      expect(find.text('Original'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 21));
    },
  );

  testWidgets(
    'Share project is distinct from bundle sharing for an exact associated Owner cache',
    (tester) async {
      late Directory ownerDirectory;
      await tester.runAsync(() async {
        final directory = await ProjectManager.createNewProjectDir(
          name: 'Owner cache',
        );
        ownerDirectory = directory;
        final json = await ProjectManager.readProjectJson(directory);
        json.addAll({
          'cloudProjectId': 'cp-1',
          'cloudAccountId': 'owner',
          'cloudGroupId': 'cp-1',
          'cloudDocumentRevision': 4,
        });
        await ProjectManager.writeProjectJson(directory, json);
      });
      final service = _Service(
        DownloadTestClient((r) => downloadJson(downloadManifest([1, 2]))),
        ownerProjects: [ownerProject],
        uploads: true,
      );
      addTearDown(service.close);
      await pump(tester, projects(service));
      final local = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            (w.properties.label ?? '').startsWith('Open project Owner cache,'),
      );
      expect(local, findsOneWidget);
      await tester.tap(
        find.descendant(of: local, matching: find.byType(IconButton)).first,
      );
      await frames(tester);
      expect(find.text('Share project'), findsOneWidget);
      expect(find.text('Share (.mixroom)'), findsOneWidget);
      // A pending device checkpoint must not delay access management. Missing
      // published fingerprints also deliberately describe unpublished local work.
      late Completer<void> release;
      late Future<void> locked;
      await tester.runAsync(() async {
        release = Completer<void>();
        final entered = Completer<void>();
        locked = ProjectFileOperations.exclusive(ownerDirectory, () async {
          entered.complete();
          await release.future;
        });
        await entered.future;
      });
      addTearDown(() async { await tester.runAsync(() async { if (!release.isCompleted) release.complete(); await locked; }); });
      await tester.tap(find.text('Share project'));
      await frames(tester);
      await waitForWidget(tester, find.byKey(const ValueKey('cloud_share_recipient')));
      expect(find.byType(CloudProjectPreparationPanel), findsNothing);
      expect(find.text('Upload latest changes'), findsNothing);
      await tester.runAsync(() async { release.complete(); await locked; });
      await tester.tap(find.byKey(const ValueKey('cloud_share_close')));
      await frames(tester);
      await tester.tap(find.text('Cloud'));
      await frames(tester);
      final cloud = find.byKey(const ValueKey('cloud_project_card_cp-1'));
      await tester.tap(
        find.descendant(of: cloud, matching: find.byType(IconButton)).first,
      );
      await frames(tester);
      expect(find.text('Share project'), findsOneWidget);
      expect(find.text('Delete from Cloud'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'session changes close only the invitation panel even with repeated notifications',
    (tester) async {
      final service = _Service(
        DownloadTestClient((r) => downloadJson(downloadManifest([1, 2]))),
        ownerProjects: [ownerProject],
      );
      addTearDown(service.close);
      await pump(tester, projects(service));
      await tester.tap(find.text('Cloud'));
      await frames(tester);
      final card = find.byKey(const ValueKey('cloud_project_card_cp-1'));
      await tester.tap(
        find.descendant(of: card, matching: find.byType(IconButton)).first,
      );
      await frames(tester);
      await tester.tap(find.text('Share project'));
      await frames(tester);
      auth.debugPrimeSession(
        user: downloadUser('different'),
        tokens: downloadTokens(),
      );
      auth.debugPrimeSession(
        user: downloadUser('different'),
        tokens: downloadTokens(),
      );
      await frames(tester);
      expect(find.byType(CloudProjectSharePanel), findsNothing);
      expect(find.byType(ProjectsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'dismissal cancels a pending invitation without applying its late receipt',
    (tester) async {
      final pending = Completer<http.StreamedResponse>();
      final service = _Service(
        DownloadTestClient(
          (r) => r.url.host == 'gateway.test'
              ? downloadJson(downloadManifest([1, 2]))
              : pending.future,
        ),
      );
      addTearDown(service.close);
      final attempt = CloudViewerInvitationAttempt();
      await pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => CloudProjectSharePanel(
                auth: auth,
                service: service,
                project: ownerProject,
                attempt: attempt,
                isEnabled: () => true,
              ),
            ),
            child: const Text('Show invitation'),
          ),
        ),
      );
      await tester.tap(find.text('Show invitation'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await frames(tester);
      expect(
        find.byKey(const ValueKey('cloud_share_recipient')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('cloud_share_recipient')),
        'recipient',
      );
      await tester.tap(find.byKey(const ValueKey('cloud_share_send')));
      await tester.pump();
      expect(attempt.submitted, true);
      final operationId = attempt.operationId;
      Navigator.of(tester.element(find.byType(CloudProjectSharePanel))).pop();
      pending.complete(downloadJson(inviteResult()));
      await frames(tester);
      expect(attempt.result, isNull);
      expect(attempt.operationId, operationId);
      expect(find.byType(CloudProjectSharePanel), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final error in [
    'RECIPIENT_NOT_FOUND',
    'RECIPIENT_AMBIGUOUS',
    'PUBLICATION_NOT_READY',
    'RATE_LIMITED',
    'SHARING_DISABLED',
    'OPERATION_ID_CONFLICT',
    'SHARING_UNAVAILABLE',
  ]) {
    testWidgets(
      'invitation safely displays $error and retains Retry identity',
      (tester) async {
        final service = _Service(
          DownloadTestClient((r) {
            if (r.url.host == 'gateway.test') {
              return downloadJson(downloadManifest([1, 2]));
            }
            return downloadJson({
              'code': error,
              'error': 'private backend details',
            }, status: 409);
          }),
        );
        addTearDown(service.close);
        final attempt = CloudViewerInvitationAttempt();
        await pump(
          tester,
          CloudProjectSharePanel(
            auth: auth,
            service: service,
            project: ownerProject,
            attempt: attempt,
            isEnabled: () => true,
          ),
        );
        await tester.enterText(
          find.byKey(const ValueKey('cloud_share_recipient')),
          '@Recipient',
        );
        final id = attempt.operationId;
        await tester.tap(find.byKey(const ValueKey('cloud_share_send')));
        await frames(tester);
        expect(find.byKey(const ValueKey('cloud_share_error')), findsOneWidget);
        expect(find.textContaining('private backend details'), findsNothing);
        expect(attempt.operationId, id);
        expect(attempt.result, isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('invalid input and stale ownership cannot issue an invitation', (
    tester,
  ) async {
    final client = DownloadTestClient(
      (r) => downloadJson(downloadManifest([1, 2])),
    );
    final service = _Service(client);
    addTearDown(service.close);
    await pump(
      tester,
      CloudProjectSharePanel(
        auth: auth,
        service: service,
        project: ownerProject,
        attempt: CloudViewerInvitationAttempt(),
        isEnabled: () => true,
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('cloud_share_recipient')),
      'bad email@',
    );
    await tester.tap(find.byKey(const ValueKey('cloud_share_send')));
    await frames(tester);
    expect(find.text('Enter a username or email address.'), findsOneWidget);
    expect(client.requests, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    final denied = _Service(
      DownloadTestClient(
        (r) => downloadJson({'code': 'ACCESS_DENIED'}, status: 403),
      ),
    );
    addTearDown(denied.close);
    await pump(
      tester,
      CloudProjectSharePanel(
        auth: auth,
        service: denied,
        project: ownerProject,
        attempt: CloudViewerInvitationAttempt(),
        isEnabled: () => true,
      ),
    );
    expect(find.byKey(const ValueKey('cloud_share_recipient')), findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('cloud_share_send'))).onPressed, isNull);
    expect(find.text('Retry'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shared search and tab refresh never use upload entitlements', (
    tester,
  ) async {
    recipient();
    var calls = 0;
    final service = _Service(
      DownloadTestClient((r) {
        calls++;
        return downloadJson({
          'cloud_projects': [
            sharedRow(),
            sharedRow({'project_id': 'cp-2', 'name': 'Second'}),
          ],
          'next_cursor': null,
        });
      }),
    );
    addTearDown(service.close);
    await pump(tester, projects(service));
    await showTab(tester);
    final search = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == 'Search',
    );
    expect(search, findsOneWidget);
    await tester.enterText(search, 'Second');
    await frames(tester);
    expect(find.text('Original'), findsNothing);
    expect(find.byKey(const ValueKey('shared_project_cp-2')), findsOneWidget);
    await tester.enterText(search, '');
    await frames(tester);
    await tester.tap(find.text('On Device'));
    await frames(tester);
    await showTab(tester);
    expect(calls, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'global cloud disable and demoOnly use the same visible page list',
    (tester) async {
      final service = _Service(
        DownloadTestClient((r) => throw StateError('unexpected request')),
      );
      addTearDown(service.close);
      entitlement.dispose();
      entitlement = _FreeEntitlement(cloudEnabled: false);
      await pump(tester, projects(service, demos: true));
      expect(find.text('Cloud'), findsNothing);
      expect(find.text('Shared with Me'), findsNothing);
      await tester.tap(find.text('Demo Projects'));
      await frames(tester);
      final pages = tester.widget<PageView>(find.byType(PageView));
      expect(pages.controller!.page, 1);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, projects(service, demos: true, demoOnly: true));
      expect(find.text('Shared with Me'), findsNothing);
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        0,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('signed-out discovery and disabled sharing expose no requests', (
    tester,
  ) async {
    auth.debugPrimeSession(user: null, tokens: null);
    final client = DownloadTestClient(
      (r) => throw StateError('unexpected request'),
    );
    final service = _Service(client);
    addTearDown(service.close);
    await pump(tester, projects(service));
    await showTab(tester);
    expect(
      find.text('Sign in to see projects shared with you.'),
      findsOneWidget,
    );
    expect(client.requests, isEmpty);
    await tester.pumpWidget(const SizedBox());
    final disabled = _Service(client, sharing: false);
    addTearDown(disabled.close);
    await pump(tester, projects(disabled));
    expect(find.text('Shared with Me'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  for (final size in [const Size(402, 874), const Size(768, 1024), const Size(1280, 800)]) {
    testWidgets('Figma reference Recent cards separate ownership permission and opening time at $size', (tester) async {
      recipient();
      await tester.runAsync(() async {
        final local = await ProjectManager.createNewProjectDir(name: 'Mix in my mixroom');
        final document = await ProjectManager.readProjectJson(local);
        final history = ProjectRecentHistory(root);
        await history.recordOpened(RecentProjectReference(kind: 'local',
          localProjectId: document['projectId'], directory: local.absolute.path,
          openedAt: DateTime.utc(2026, 3, 30, 7, 5)));
        for (final item in [
          (id: 'reference-editor', role: 'editor', name: 'EDM mix Lesssgo!', owner: 'Samuel'),
          (id: 'reference-viewer', role: 'viewer', name: 'Project 505', owner: '50dash Records'),
        ]) {
          final dir = Directory('${SharedCloudCachePaths.accountRoot(root, 'recipient').path}/${item.id}');
          await dir.create(recursive: true);
          final json = <String, dynamic>{'version': 1, 'projectId': item.id, 'name': item.name,
            'tracks': [], 'tempoBpm': 120, 'cloudAccountId': 'recipient', 'cloudGroupId': item.id,
            'cloudProjectId': item.id, 'cloudDocumentRevision': 4};
          await File('${dir.path}/project.json').writeAsString(jsonEncode(json));
          final record = SharedCloudCacheRecord(VerifiedCloudDownload(accountId: 'recipient', ownerId: 'owner',
            groupId: item.id, projectId: item.id, role: item.role, revision: 4, sizeBytes: 4,
            contentMd5: '1B2M2Y8AsgTpgAmY7PhCfg==', etag: '"verified"'), dir, item.id,
            ProjectCompatibilityService.cloudChangeFingerprint(json), item.owner, DateTime.now().toUtc().toIso8601String(),
            accessRole: item.role, accessVerifiedAt: DateTime.now().toUtc().toIso8601String(), baselineTitle: item.name,
            assetsFingerprint: await cloudProjectAssetsFingerprint(dir, includeCompatibility: true));
          final store = SharedCloudCacheStore(root); await store.prepare(record); await store.complete(record);
          await history.recordOpened(RecentProjectReference(kind: 'shared', localProjectId: item.id,
            directory: dir.absolute.path, openedAt: DateTime.utc(2026, 2, item.role == 'editor' ? 25 : 24, 2, 35),
            accountId: 'recipient', cloudProjectId: item.id, groupId: item.id));
        }
      });
      final service = _Service(DownloadTestClient((_) => downloadJson({'cloud_projects': [], 'next_cursor': null})));
      addTearDown(service.close);
      await pump(tester, projects(service, navigation: true), size: size);
      await tester.ensureVisible(find.text('Recent')); await tester.tap(find.text('Recent')); await frames(tester);
      await waitForWidget(tester, find.text('Owned by Samuel'));
      expect(find.text('Owned by Samuel'), findsOneWidget);
      expect(find.text('Owned by 50dash Records'), findsOneWidget);
      expect(find.text('Can Edit'), findsOneWidget);
      expect(find.text('View Only'), findsOneWidget);
      expect(find.text('Downloaded on this device'), findsNothing);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'figma-reference-cards-${size.width.toInt()}');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final size in [const Size(320, 720), const Size(768, 1024), const Size(1280, 800)]) {
    testWidgets('Shared Editor draft status stays distinct from cloud revision at $size', (tester) async {
      recipient();
      await tester.runAsync(() async {
        final directory = Directory('${SharedCloudCachePaths.accountRoot(root, 'recipient').path}/editor-ui');
        await directory.create(recursive: true);
        final document = <String, dynamic>{'version': 1, 'projectId': 'editor-ui', 'name': 'Original',
          'tracks': [], 'tempoBpm': 120, 'cloudAccountId': 'recipient', 'cloudGroupId': 'cp-1',
          'cloudProjectId': 'cp-1', 'cloudDocumentRevision': 4};
        await File('${directory.path}/project.json').writeAsString(jsonEncode(document));
        final verified = VerifiedCloudDownload(accountId: 'recipient', ownerId: 'owner', groupId: 'cp-1',
          projectId: 'cp-1', role: 'editor', revision: 4, sizeBytes: 4,
          contentMd5: '1B2M2Y8AsgTpgAmY7PhCfg==', etag: '"verified"');
        final record = SharedCloudCacheRecord(verified, directory, 'editor-ui',
          ProjectCompatibilityService.cloudChangeFingerprint(document), 'Owner', DateTime.now().toUtc().toIso8601String(),
          accessRole: 'editor', accessVerifiedAt: DateTime.now().toUtc().toIso8601String(),
          baselineTitle: 'Original', assetsFingerprint: await cloudProjectAssetsFingerprint(directory, includeCompatibility: true));
        final store = SharedCloudCacheStore(root);
        await store.prepare(record); await store.complete(record);
        await ProjectRecentHistory(root).recordOpened(RecentProjectReference(
          kind: 'shared', localProjectId: 'editor-ui', directory: directory.absolute.path,
          openedAt: DateTime.utc(2026, 10, 13), accountId: 'recipient', groupId: 'cp-1', cloudProjectId: 'cp-1'));
        document['tempoBpm'] = 126;
        await File('${directory.path}/project.json').writeAsString(jsonEncode(document));
      });
      final service = _Service(DownloadTestClient((request) {
        expect(request.url.queryParameters['include_editor'], 'true');
        return downloadJson({'cloud_projects': [sharedRow({'role': 'editor'})], 'next_cursor': null});
      }), invitationLinks: true, editor: true);
      addTearDown(service.close);
      await pump(tester, projects(service), size: size);
      await showTab(tester);
      for (var attempt = 0; attempt < 20 && find.text('Saved on this device').evaluate().isEmpty; attempt++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await frames(tester);
      }
      expect(find.text('Can Edit'), findsOneWidget);
      expect(find.text('Saved on this device'), findsOneWidget);
      expect(find.text('On device · No newer cloud version'), findsOneWidget);
      expect(find.text('On device · Up to date'), findsNothing);
      final card = find.byKey(const ValueKey('shared_project_cp-1'));
      final ownerBounds = tester.getRect(find.descendant(of: card, matching: find.text('Owned by Owner')));
      final badgeBounds = tester.getRect(find.descendant(of: card, matching: find.text('Can Edit')));
      expect(badgeBounds.left, greaterThan(ownerBounds.right));
      expect((badgeBounds.center.dy - ownerBounds.center.dy).abs(), lessThan(2));
      await screenshot(tester, 'editor-shared-draft-${size.width.toInt()}');
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('On Device')); await frames(tester);
      await tester.tap(find.text('On Device')); await frames(tester);
      await waitForWidget(tester, find.text('Can Edit'));
      expect(find.text('Owned by Owner'), findsOneWidget);
      expect(find.text('Saved on this device'), findsOneWidget);
      expect(find.text('Downloaded on this device'), findsNothing);
      expect(find.textContaining('1970.01.01'), findsNothing);
      expect(find.text('Shared Cloud'), findsNothing);
      await screenshot(tester, 'editor-device-draft-${size.width.toInt()}');
      final menu = find.byWidgetPredicate((widget) => widget is GlassMenu && widget.key is GlobalObjectKey);
      await tester.tap(menu); await frames(tester);
      await tester.tap(find.text('Project Info')); await frames(tester);
      await waitForWidget(tester, find.text('Project size'));
      await frames(tester);
      expect(find.text('Owner'), findsNWidgets(2));
      expect(find.text('You'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byIcon(Icons.close_rounded).last); await frames(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await pump(tester, projects(service, navigation: true), size: size);
      await tester.ensureVisible(find.text('Recent')); await tester.tap(find.text('Recent')); await frames(tester);
      await waitForWidget(tester, find.byKey(const ValueKey('recent_project_editor-ui')));
      await waitForWidget(tester, find.text('Saved on this device'));
      expect(find.text('Owned by Owner'), findsOneWidget);
      expect(find.text('Can Edit'), findsOneWidget);
      expect(find.text('Saved on this device'), findsOneWidget);
      await screenshot(tester, 'editor-recent-draft-${size.width.toInt()}');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final size in [const Size(320, 720), const Size(768, 1024), const Size(1280, 800)]) {
    testWidgets('removed device draft recovery remains readable at $size', (tester) async {
      recipient();
      await tester.runAsync(() async {
        final dir = Directory('${SharedCloudCachePaths.accountRoot(root, 'recipient').path}/removed');
        await dir.create(recursive: true);
        final json = <String, dynamic>{'version': 1, 'projectId': 'removed-local',
          'name': 'A long Frozen mix name with preserved device changes', 'tracks': [], 'tempoBpm': 126,
          'cloudAccountId': 'recipient', 'cloudGroupId': 'cp-1', 'cloudProjectId': 'frozen-one',
          'cloudDocumentRevision': 4};
        await File('${dir.path}/project.json').writeAsString(jsonEncode(json));
        final record = SharedCloudCacheRecord(VerifiedCloudDownload(accountId: 'recipient', ownerId: 'owner',
          groupId: 'cp-1', projectId: 'frozen-one', role: 'editor', revision: 4, sizeBytes: 4,
          contentMd5: '1B2M2Y8AsgTpgAmY7PhCfg==', etag: '"v"'), dir, 'removed-local',
          ProjectCompatibilityService.cloudChangeFingerprint(json), 'Owner', DateTime.now().toUtc().toIso8601String(),
          accessRole: 'editor', accessVerifiedAt: DateTime.now().toUtc().toIso8601String(),
          baselineTitle: json['name'] as String,
          assetsFingerprint: await cloudProjectAssetsFingerprint(dir, includeCompatibility: true));
        final store = SharedCloudCacheStore(root); await store.prepare(record); await store.complete(record);
        await SharedCloudDraftRecovery.preserve(record);
        await ProjectManager.deleteProject(dir); await store.removeDeleted(dir, 'recipient');
      });
      final service = _Service(DownloadTestClient((_) => downloadJson({'cloud_projects': [], 'next_cursor': null})), sharing: false);
      addTearDown(service.close);
      await pump(tester, projects(service), size: size);
      await waitForWidget(tester, find.text('Recover device drafts'));
      await screenshot(tester, 'audit-recover-device-entry-${size.width.toInt()}');
      await tester.tap(find.text('Recover device drafts'));
      await waitForWidget(tester, find.textContaining('A long Frozen mix name'));
      await frames(tester, 16);
      expect(find.text('Cancel'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'audit-recover-device-dialog-${size.width.toInt()}');
      await tester.tap(find.text('Cancel')); await frames(tester);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('broken Editor assets do not hide ordinary local projects', (tester) async {
    recipient();
    await tester.runAsync(() async {
      await ProjectManager.createNewProjectDir(name: 'Unaffected local project');
      final dir=Directory('${SharedCloudCachePaths.accountRoot(root,'recipient').path}/broken-assets');
      await dir.create(recursive:true);
      final json=<String,dynamic>{'version':1,'projectId':'broken-assets','name':'Broken Editor cache','tracks':[],
        'tempoBpm':120,'cloudAccountId':'recipient','cloudGroupId':'cp-1','cloudProjectId':'cp-1','cloudDocumentRevision':4};
      await File('${dir.path}/project.json').writeAsString(jsonEncode(json));
      final record=SharedCloudCacheRecord(VerifiedCloudDownload(accountId:'recipient',ownerId:'owner',groupId:'cp-1',projectId:'cp-1',role:'editor',revision:4,sizeBytes:4,
        contentMd5:'1B2M2Y8AsgTpgAmY7PhCfg==',etag:'"v"'),dir,'broken-assets',ProjectCompatibilityService.cloudChangeFingerprint(json),'Owner',DateTime.now().toUtc().toIso8601String(),
        accessRole:'editor',accessVerifiedAt:DateTime.now().toUtc().toIso8601String(),baselineTitle:'Broken Editor cache',assetsFingerprint:await cloudProjectAssetsFingerprint(dir,includeCompatibility:true));
      final store=SharedCloudCacheStore(root);await store.prepare(record);await store.complete(record);
      final target=File('${root.path}/external.wav');await target.writeAsBytes([1,2,3]);
      await Directory('${dir.path}/audio').create();await Link('${dir.path}/audio/broken.wav').create(target.path);
    });
    final service=_Service(DownloadTestClient((_)=>downloadJson({'cloud_projects':[],'next_cursor':null})),sharing:false);
    addTearDown(service.close);
    await pump(tester,projects(service));
    for(var i=0;i<30;i++){await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:20)));await frames(tester,2);}
    expect(find.text('Unaffected local project'),findsWidgets,reason:'An invalid shared asset must not make ordinary Browse projects disappear');
    expect(find.text('Device copy needs recovery'), findsOneWidget);
  });
  testWidgets('confirmed deleted group is removed from uncached Recent', (tester) async {
    recipient();
    await tester.runAsync(() async {
      await ProjectRecentHistory(root).recordOpened(RecentProjectReference(kind:'shared',localProjectId:'deleted-local',directory:'${root.path}/missing-cache',
        openedAt:DateTime.now().toUtc(),accountId:'recipient',cloudProjectId:'deleted-member',groupId:'deleted-group'));
    });
    var resolves=0;
    final service=_Service(DownloadTestClient((r){
      if(r.url.path.contains('/members/')){resolves++;return downloadJson({'code':'GROUP_NOT_FOUND','error':'The group was deleted.'},status:404);}
      return downloadJson({'cloud_projects':[],'next_cursor':null});
    }),invitationLinks:true,editor:true);
    addTearDown(service.close);
    await pump(tester,projects(service,navigation:true));
    await tester.ensureVisible(find.text('Recent')); await tester.tap(find.text('Recent')); await frames(tester);
    final tile=find.byKey(const ValueKey('recent_project_deleted-local'));
    await waitForWidget(tester,tile);await tester.tap(tile);
    for(var i=0;i<25;i++){await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:20)));await frames(tester,2);}
    expect(resolves,1);
    final rows=await tester.runAsync(()=>ProjectRecentHistory(root).list('recipient'));
    expect(rows,isEmpty,reason:'A confirmed group tombstone must remove its cloud Recent reference');
  });
  testWidgets('published Owner Frozen menus hide routine manual sync', (tester) async {
    final directory = (await tester.runAsync(() => ProjectManager.createNewProjectDir(name: 'Published Frozen')))!;
    final json = (await tester.runAsync(() => ProjectManager.readProjectJson(directory)))!;
    json.addAll({'mixKind':'frozen','cloudMemberKind':'frozen', 'cloudProjectId':'frozen-one',
      'cloudGroupId':'cp-1','cloudAccountId':'owner','cloudDocumentRevision':1});
    await tester.runAsync(() => ProjectManager.writeProjectJson(directory,json));
    var uploadRequests=0;
    final service=_Service(DownloadTestClient((request){
      if(request.url.path.contains('upload-sessions'))uploadRequests++;
      return downloadJson({'cloud_projects':[],'cloud_groups':[],'next_cursor':null});
    }),uploads:true);
    addTearDown(service.close);
    await pump(tester,projects(service));
    await waitForWidget(tester,find.text('Published Frozen'));
    final key='project_actions_${Uri.encodeComponent('Published Frozen_${json['projectId']}')}';
    await tester.tap(find.byWidgetPredicate((w) => w.key is GlobalObjectKey && (w.key as GlobalObjectKey).value == key)); await frames(tester);
    expect(find.text('Sync Now'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(uploadRequests,0);

  });
}
