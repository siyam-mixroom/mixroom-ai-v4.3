import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/helpers/project_comment_translations.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/widgets/project_comment_translation_text.dart';
import 'package:mixroom/widgets/project_comments_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';
import 'support/project_comment_visual_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final captureKey = GlobalKey();
  setUpAll(() async {
    await loadProjectCommentVisualFallbacks();
    await (FontLoader(
      'Pretendard',
    )..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  Future<void> capture(WidgetTester tester, String name) async {
    const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
    if (output.isEmpty) return;
    await tester.runAsync(() async {
      final boundary =
          captureKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      final picture = await boundary.toImage(pixelRatio: 1);
      final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
      picture.dispose();
      await Directory(output).create(recursive: true);
      await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  testWidgets(
    'automatic translation waits until long-thread replies enter the viewport',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final auth = downloadAuth();
      final service = _RecordingTranslations();
      final requests = service.requests;
      late Directory directory;
      late ProjectCommentsController controller;
      late ProjectCommentTranslations translations;
      final focus = FocusNode();
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp(
          'pro11_translation_viewport_',
        );
        final source = commentDocumentJson();
        (source['threads'] as List).single['messages'] = [
          for (var i = 0; i < 80; i++) commentMessageJson(id: 'message-$i'),
        ];
        await const ProjectCommentsStore().update(
          directory,
          (_) => ProjectCommentsState(
            document: ProjectCommentsDocument.fromJson(source),
          ),
        );
        controller = ProjectCommentsController(
          directory: directory,
          authorRef: 'local-author-1',
          authorDisplaySnapshot: const {'displayName': 'Author'},
          originalLanguage: 'ko',
          enabled: true,
        );
        await controller.load();
        controller.openThread('thread-1');
      });
      translations = ProjectCommentTranslations(
        auth: auth,
        document: () => controller.document,
        isCurrent: () => true,
        isVisible: () => true,
        cache: () async => null,
        service: service,
      );
      controller.translations = translations;
      await translations.configure(language: 'en', auto: false);
      addTearDown(() async {
        controller.dispose();
        focus.dispose();
        service.close();
        auth.dispose();
        await directory.delete(recursive: true);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 352,
                child: ProjectCommentThreadCard(
                  controller: controller,
                  replyFocus: focus,
                  location: 'Drums',
                  onClose: controller.closeSurface,
                  maxHeight: 220,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      expect(find.text('Translate'), findsNothing);
      expect(find.text('Translation settings'), findsNothing);
      await tester.tap(find.byTooltip('Comment actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('comment_translate_message-0')));
      await tester.pumpAndSettle();
      expect(requests, ['message-0']);
      expect(find.text('Translated comment'), findsOneWidget);
      await translations.configure(language: 'en', auto: true);
      await tester.pumpAndSettle();
      expect(requests, contains('message-0'));
      expect(requests.length, lessThan(10));
      expect(requests, isNot(contains('message-79')));
      final beforeScroll = requests.length;
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(requests.length, greaterThan(beforeScroll));
      expect(requests, isNot(contains('message-79')));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final layout in [
    (320.0, 'en'), (768.0, 'en'), (1387.0, 'en'),
    (320.0, 'ko'), (1387.0, 'ko'), (320.0, 'ja'), (1387.0, 'ja'),
  ]) {
    final (width, language) = layout;
    testWidgets('translation options remain reachable at width $width in $language', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final auth = downloadAuth();
      final service = _RecordingTranslations();
      final translations = ProjectCommentTranslations(
        auth: auth,
        document: commentDocument,
        isCurrent: () => true,
        isVisible: () => true,
        cache: () async => null,
        service: service,
      );
      await translations.initialize();
      tester.view.physicalSize = Size(width, 969);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: ThemeData(
            fontFamily: 'Pretendard',
            fontFamilyFallback: projectCommentVisualFallbacks,
          ),
          builder: (_, child) =>
              RepaintBoundary(key: captureKey, child: child!),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 280),
                child: SizedBox(
                  width: 352,
                  child: ProjectCommentTranslationText(
                    translations: translations,
                    threadId: 'thread-1',
                    messageId: 'thread-1-root',
                    original: '한국어 English 日本語 🎵',
                    style: const TextStyle(
                      fontSize: 10,
                      fontFamily: 'Pretendard',
                      fontFamilyFallback: projectCommentVisualFallbacks,
                    ),
                    builder: (text, items, onSelected) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        text,
                        PopupMenuButton<String>(
                          tooltip: 'Comment actions',
                          itemBuilder: (_) => items,
                          onSelected: onSelected,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(ProjectCommentTranslationText));
      String t(String key) => L10n.translate(context, key);
      expect(find.text(t('Translate')), findsNothing);
      expect(find.text(t('Translation settings')), findsNothing);
      await tester.tap(find.byTooltip('Comment actions'));
      await tester.pumpAndSettle();
      expect(find.text(t('Translate')), findsOneWidget);
      expect(find.text(t('Translation settings')), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('comment_translation_options_thread-1-root')),
      );
      await tester.pumpAndSettle();
      await capture(tester, 'translation-options-${width.toInt()}-$language');
      for (final key in ['App language', 'English', 'Korean', 'Japanese',
        'Automatically translate comments', 'Translation uses your AI allowance.']) {
        expect(find.text(t(key)), findsOneWidget);
      }
      expect(
        find
            .byKey(const ValueKey('comment_translation_language_ko'))
            .hitTestable(),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('comment_translation_language_ko')),
      );
      await tester.pumpAndSettle();
      expect(translations.languageOverride, 'ko');
      await tester.tap(find.byTooltip('Comment actions'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('comment_translate_thread-1-root')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Translated comment'), findsOneWidget);
      await capture(tester, 'translation-result-${width.toInt()}-$language');
      await tester.tap(find.byTooltip('Comment actions'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('comment_translate_thread-1-root')),
      );
      await tester.pumpAndSettle();
      expect(find.text('한국어 English 日本語 🎵'), findsOneWidget);
      await tester.tap(find.byTooltip('Comment actions'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('comment_translation_options_thread-1-root')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('comment_translation_auto')));
      await tester.pumpAndSettle();
      await capture(tester, 'translation-auto-confirmation-${width.toInt()}-$language');
      expect(find.text(t('Automatically translate comments')), findsOneWidget);
      expect(find.text(t('Turn on')), findsOneWidget);
      await tester.tap(find.text(t('Cancel')));
      await tester.pumpAndSettle();
      expect(translations.automatic, false);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      translations.dispose();
      service.close();
      auth.dispose();
    });
  }
}

class _RecordingTranslations extends ProjectCommentAssistanceService {
  final requests = <String>[];

  @override
  Future<CommentAssistanceResult> translate(
    CommentAssistanceOperation operation,
  ) async {
    operation.check();
    requests.add(
      (operation.request.toJson()['source'] as Map)['message_id'] as String,
    );
    return CommentAssistanceResult(
      requestId: operation.request.requestId,
      sourceFingerprint: operation.request.sourceFingerprint,
      text: 'Translated comment',
    );
  }
}
