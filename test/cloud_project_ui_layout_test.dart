import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/cloud_project_notice_dialog.dart';
import 'package:mixroom/widgets/cloud_project_access_panels.dart';
import 'package:mixroom/widgets/cloud_project_preparation_panel.dart';
import 'package:mixroom/widgets/cloud_project_share_export_panel.dart';
import 'package:mixroom/widgets/cloud_project_share_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_project_access_management_test.dart' show peoplePage, accessGrant;
import 'cloud_project_direct_access_test.dart' show editRequest;
import 'cloud_project_link_sharing_test.dart' show settings;
import 'support/cloud_download_fixture.dart';

const _longName =
    'A long project name with Original and Frozen mixes for collaboration';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final output = Platform.environment['CLOUD_UI_REVIEW_ARTIFACTS'];
  final reviewLocale = Platform.environment['CLOUD_UI_REVIEW_LOCALE'];
  setUpAll(() async {
    if (output == null) return;
    if (reviewLocale != 'ja') {
      await (FontLoader('Pretendard')
            ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))
            ..addFont(rootBundle.load('assets/fonts/Pretendard-SemiBold.otf'))
            ..addFont(rootBundle.load('assets/fonts/Pretendard-Bold.otf')))
          .load();
    }
    // Widget tests do not use the host's normal system-font fallback. Load the
    // macOS Japanese face for faithful CJK render metrics when taking evidence.
    if (Platform.isMacOS) {
      final japanese = Directory('/System/Library/Fonts')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('W3.ttc') && f.path.contains('角'));
      if (japanese.isNotEmpty) {
        await (FontLoader(reviewLocale == 'ja' ? 'Pretendard' : 'TestJapanese')
              ..addFont(
                japanese.first.readAsBytes().then(
                  (bytes) => ByteData.sublistView(bytes),
                ),
              ))
            .load();
      }
    }
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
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

  for (final language
      in (reviewLocale == null ? ['en', 'ko', 'ja'] : [reviewLocale])) {
    for (final size in [
      const Size(320, 568),
      const Size(640, 360),
      const Size(768, 1024),
      const Size(1280, 800),
    ]) {
      testWidgets(
        'sharing surfaces fit larger text and constrained viewport $language $size',
        (tester) async {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final auth = downloadAuth();
          addTearDown(auth.dispose);
          final root = (await tester.runAsync(
            () => Directory.systemTemp.createTemp('cloud_ui_layout_'),
          ))!;
          ProjectManager.setRootDirectoryForTesting(root);
          addTearDown(() async {
            ProjectManager.setRootDirectoryForTesting(null);
            await root.delete(recursive: true);
          });
          final local = (await tester.runAsync(
            () => ProjectManager.createNewProjectDir(name: _longName),
          ))!;
          final api = CloudProjectService(
            authenticatedDownloadsEnabled: true,
            viewerDownloadsEnabled: true,
            sharingEnabled: true,
            invitationLinksEnabled: true,
            editorOpeningEnabled: true,
            ownerUploadsEnabled: true,
            sharingApiBaseUrl: 'https://api.test/prod',
            downloadGatewayUrl: 'https://gateway.test',
            httpClient: DownloadTestClient((r) {
              if (r.url.path.endsWith('/access')) {
                return downloadJson(
                  peoplePage(
                    grants: [
                      for (var i = 0; i < 25; i++)
                        accessGrant({
                          'recipient': {
                            'user_id': 'person-$i',
                            'username': '',
                            'display_name':
                                'Alexandra Producer with a long public name $i',
                            'available': true,
                          },
                          'role': i.isEven ? 'editor' : 'viewer',
                        }),
                    ],
                  ),
                );
              }
              if (r.url.path.contains('/link')) {
                return downloadJson(settings(created: true, enabled: true));
              }
              if (r.url.path.endsWith('/requests/me')) {
                return downloadJson({'group_id': 'cp-1', 'request': null});
              }
              if (r.url.path.endsWith('/requests')) {
                return downloadJson({
                  'group_id': 'cp-1',
                  'requests': [
                    {
                      ...editRequest(),
                      'requester': {
                        'user_id': 'recipient',
                        'username': 'recipient',
                        'display_name':
                            'Alexandra Producer with a long public name',
                        'available': true,
                      },
                    },
                  ],
                  'next_cursor': null,
                });
              }
              return downloadJson(
                downloadManifest(Uint8List.fromList([1, 2, 3])),
              );
            }),
          );
          addTearDown(api.close);
          final project = downloadProject({'name': _longName});
          final capture = GlobalKey();
          Future<void> saveRender(String name) async {
            if (output != null) {
              await tester.runAsync(() async {
                final image =
                    await (capture.currentContext!.findRenderObject()
                            as RenderRepaintBoundary)
                        .toImage(pixelRatio: 1);
                try {
                  final bytes = await image.toByteData(
                    format: ui.ImageByteFormat.png,
                  );
                  await Directory(output).create(recursive: true);
                  await File(
                    '$output/$language-$name-${size.width.toInt()}.png',
                  ).writeAsBytes(bytes!.buffer.asUint8List());
                } finally {
                  image.dispose();
                }
              });
            }
          }

          Future<void> mount(
            Widget panel,
            String name, {
            double keyboard = 0,
          }) async {
            await tester.pumpWidget(
              RepaintBoundary(
                key: capture,
                child: MaterialApp(
                  locale: Locale(language),
                  supportedLocales: L10n.supportedLocales,
                  localizationsDelegates: const [
                    GlobalMaterialLocalizations.delegate,
                    GlobalWidgetsLocalizations.delegate,
                    GlobalCupertinoLocalizations.delegate,
                  ],
                  debugShowCheckedModeBanner: false,
                  theme: ThemeData(
                    brightness: Brightness.dark,
                    fontFamily: 'Pretendard',
                    fontFamilyFallback: const ['TestJapanese'],
                    colorScheme: ColorScheme.fromSeed(
                      seedColor: const Color(0xFF6B6B6B),
                      brightness: Brightness.dark,
                    ),
                    textButtonTheme: TextButtonThemeData(
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFFB9D4FF),
                      ),
                    ),
                  ),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: TextScaler.linear(1.6),
                      viewInsets: EdgeInsets.only(bottom: keyboard),
                      padding: const EdgeInsets.only(top: 24, bottom: 16),
                    ),
                    child: child!,
                  ),
                  home: ColoredBox(
                    color: const Color(0xFF0C1A32),
                    child: KeyedSubtree(
                      key: ValueKey(name),
                      child: SafeArea(child: panel),
                    ),
                  ),
                ),
              ),
            );
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            for (var i = 0; i < 12; i++) {
              await tester.pump(const Duration(milliseconds: 50));
            }
            expect(tester.takeException(), isNull, reason: name);
            final surface = find.byType(MixroomFeedbackSurface);
            if (surface.evaluate().isNotEmpty) {
              final bounds = tester.getRect(surface.first);
              expect(bounds.left, greaterThanOrEqualTo(12), reason: name);
              expect(
                bounds.right,
                lessThanOrEqualTo(size.width - 12),
                reason: name,
              );
              expect(
                bounds.bottom,
                lessThanOrEqualTo(size.height - keyboard),
                reason: name,
              );
            }
            await saveRender(name);
          }

          await mount(
            const CloudProjectShareExportPanel(),
            'owner-share-export',
          );
          await mount(
            CloudProjectNoticeDialog(
              title: Builder(
                builder: (context) => Text(
                  L10n.translate(context, 'Could not open shared project'),
                ),
              ),
              content: Builder(
                builder: (context) => Text(
                  L10n.cloudProjectMessage(
                    context,
                    'Access could not be verified. Sign in to the invited account or retry. Your device work is kept.',
                  ),
                ),
              ),
              actions: [
                for (final label in ['Cancel', 'Switch account', 'Retry'])
                  AccountGlassAction(
                    primary: {'Retry', 'Open latest'}.contains(label),
                    onPressed: () {},
                    child: Builder(
                      builder: (context) =>
                          Text(L10n.translate(context, label)),
                    ),
                  ),
              ],
            ),
            'opening-error',
          );
          await mount(
            CloudProjectNoticeDialog(
              title: Builder(
                builder: (context) => Text(
                  L10n.translate(context, 'A newer cloud version exists'),
                ),
              ),
              content: Builder(
                builder: (context) => Text(
                  L10n.cloudProjectMessage(
                    context,
                    'Your local work is kept. Open the latest version to compare, or save an independent copy.',
                  ),
                ),
              ),
              actions: [
                for (final label in ['Cancel', 'Save a copy', 'Open latest'])
                  AccountGlassAction(
                    primary: {'Retry', 'Open latest'}.contains(label),
                    onPressed: () {},
                    child: Builder(
                      builder: (context) =>
                          Text(L10n.translate(context, label)),
                    ),
                  ),
              ],
            ),
            'cloud-conflict',
          );

          await mount(
            CloudProjectPreparationPanel(
              auth: auth,
              service: api,
              projectId: 'cp-1',
              directory: local,
              title: _longName,
            ),
            'preparation',
          );
          await mount(
            CloudViewerAccessPanel(
              auth: auth,
              service: api,
              project: project,
              attempt: CloudEditRequestAttempt(),
              onCopy: () async {},
            ),
            'request-edit',
          );
          if (language != 'en') {
            final status = tester
                .widget<Text>(find.byKey(const Key('cloud_request_status')))
                .data!;
            expect(status, isNot(contains('Ask the Owner')));
          }
          expect(
            tester
                .renderObject<RenderParagraph>(
                  find.text(
                    L10n.translate(
                      tester.element(find.byType(CloudViewerAccessPanel)),
                      'Request Edit Access',
                    ),
                  ),
                )
                .didExceedMaxLines,
            false,
          );
          await mount(
            CloudEditRequestsPanel(
              auth: auth,
              service: api,
              project: project,
              attempts: {},
            ),
            'review-requests',
          );
          await mount(
            CloudProjectSharePanel(
              auth: auth,
              service: api,
              project: project,
              attempt: CloudViewerInvitationAttempt(),
              hasPluginPlaybackLimitations: true,
              isEnabled: () => true,
            ),
            'people-long-list',
          );
          await tester.ensureVisible(
            find.byKey(const ValueKey('cloud_person_person-24')),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          final lastRow = tester.getRect(
            find.byKey(const ValueKey('cloud_person_person-24')),
          );
          expect(lastRow.bottom, lessThanOrEqualTo(size.height - 16));
          await saveRender("people-long-list-end");
          if (size.width == 320) {
            await mount(
              CloudProjectSharePanel(
                auth: auth,
                service: api,
                project: project,
                attempt: CloudViewerInvitationAttempt(),
                hasPluginPlaybackLimitations: true,
                isEnabled: () => true,
              ),
              'share-keyboard',
              keyboard: 240,
            );
            await tester.ensureVisible(
              find.byKey(const ValueKey('cloud_share_recipient')),
            );
            await tester.pump();
            expect(tester.takeException(), isNull);
            expect(
              tester
                  .getRect(find.byKey(const ValueKey('cloud_share_recipient')))
                  .bottom,
              lessThanOrEqualTo(size.height - 240),
            );
            await saveRender("share-keyboard-focused");
          }
        },
      );
    }
  }
}
