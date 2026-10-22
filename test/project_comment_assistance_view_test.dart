import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cognito_auth_client.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/helpers/project_comment_assistance_cache.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/models/project_comment_suggestion.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/widgets/project_comment_assistance_view.dart';
import 'package:mixroom/widgets/project_comments_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';
import 'support/cloud_comments_fixture.dart';
import 'support/project_comments_fixture.dart';
import 'support/project_comment_visual_fonts.dart';

class _NoRefresh extends CognitoAuthClient {
  @override
  Future<CognitoSession> refreshSession({
    required String refreshToken,
    required String fallbackIdToken,
  }) async => throw const CognitoApiException(
    code: 'synthetic-expired',
    message: 'Synthetic session expired',
  );
}

class _Cache extends ProjectCommentAssistanceCache {
  _Cache()
    : super.local(
        library: Directory('/unused-fixture'),
        accountId: 'owner',
        projectId: 'project',
        documentId: commentDocumentId,
      );
  CommentAssistanceCacheLookup response = const CommentAssistanceCacheLookup(
    CommentAssistanceCacheStatus.missing,
  );
  Completer<CommentAssistanceCacheLookup>? held;
  bool saveSucceeds = true;
  int saves = 0;
  @override
  Future<CommentAssistanceCacheLookup> lookup(
    CommentAssistanceRequest request,
    CommentAssistanceOperation operation,
  ) async => held == null ? response : await held!.future;
  @override
  Future<bool> save(
    CommentAssistanceRequest request,
    CommentAssistanceResult result,
    AuthService auth,
  ) async {
    saves++;
    return saveSucceeds;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ProjectCommentsController comments;
  late AuthService auth;
  late ProjectCommentAssistanceService service;
  late ProjectCommentsDocument document;
  late FocusNode replyFocus;
  var opening = true, visible = true, locationAvailable = true;
  var closes = 0;
  var language = 'en', musicDigest = 'current-music';
  var clips = <CommentAssistanceClipSnapshot>[];
  void Function(CommentAssistanceRequest, CommentAssistanceResult)? continueInChat;
  Future<CommentSuggestionUseResult> Function(CommentAssistanceRequest, CommentAssistanceResult)? useSuggestion;
  VoidCallback? resumeInChat, cancelUse;
  List<CommentSuggestionAccessAction> accessActions = [];
  Future<ProjectCommentAssistanceCache> Function()? openCache;
  final requests = <Map<String, dynamic>>[];
  final accepted = <CommentAssistanceResult>[];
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

  http.Response success(http.Request request) => http.Response(
    jsonEncode({
      'schema_version': 1,
      'task': 'suggest',
      'request_id': jsonDecode(request.body)['request_id'],
      'text': 'Compare with a slightly lower drum level. 드럼을 비교해 보세요。',
    }),
    200,
    headers: {'content-type': 'application/json'},
  );

  void network(FutureOr<http.Response> Function(http.Request) send) {
    service = ProjectCommentAssistanceService(
      baseUrl: 'https://proxy.test/prod',
      httpClient: MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        return await send(request);
      }),
    );
  }

  CommentAssistanceRequest capture() => CommentAssistanceRequest.capture(
    document: document,
    threadId: 'thread-1',
    messageId: 'thread-1-root',
    canLocate: locationAvailable,
    outputLanguage: language,
    project: CommentAssistanceProjectSnapshot(
      tempo: 120,
      meterNumerator: 4,
      meterDenominator: 4,
      musicDigest: musicDigest,
      laneLabels: const {'lane-1': 'Drums'},
      clips: clips,
    ),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('pro11_assistance_view_');
    await const ProjectCommentsStore().update(
      directory,
      (_) => ProjectCommentsState(document: commentDocument()),
    );
    comments = ProjectCommentsController(
      directory: directory,
      authorRef: 'local-author-1',
      authorDisplaySnapshot: const {'displayName': 'Max'},
      originalLanguage: 'en',
      enabled: true,
    );
    await comments.load();
    comments.openThread('thread-1');
    comments.composer.text = 'PRIVATE ROOT DRAFT';
    comments.replyComposer.text = 'PRIVATE REPLY DRAFT';
    await comments.flushDrafts();
    document = comments.document;
    auth = AuthService(
      cognitoClient: _NoRefresh(),
      restoreSessionOnInit: false,
    )..debugPrimeSession(user: downloadUser('owner'), tokens: downloadTokens());
    replyFocus = FocusNode();
    opening = visible = true;
    closes = 0;
    language = 'en';
    musicDigest = 'current-music';
    clips = [];
    continueInChat = null; useSuggestion = null; resumeInChat = cancelUse = null;
    locationAvailable = true;
    accessActions = [];
    openCache = null;
    requests.clear();
    accepted.clear();
    network(success);
  });

  tearDown(() async {
    service.close();
    comments.dispose();
    auth.dispose();
    replyFocus.dispose();
    await directory.delete(recursive: true);
  });

  Widget host({
    double width = 402,
    double height = 874,
    double scale = 1,
    Locale locale = const Locale('en'),
    CommentAssistanceResult? cached,
  }) => MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('en'), Locale('ko'), Locale('ja')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: ThemeData(
      brightness: Brightness.dark,
      platform: width > 600 ? TargetPlatform.macOS : TargetPlatform.android,
      fontFamily: 'Pretendard',
      fontFamilyFallback: projectCommentVisualFallbacks,
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: RepaintBoundary(key: captureKey, child: child!),
    ),
    home: StatefulBuilder(
      builder: (context, setState) => Scaffold(
        backgroundColor: const Color(0xFF15334B),
        body: Center(
          child: SizedBox(
            width: width - 32,
            height: height > 500 ? 500 : height - 24,
            child: visible
                ? ProjectCommentAssistanceView(
                    auth: auth,
                    comments: comments,
                    service: service,
                    capture: capture,
                    isOpeningCurrent: () => opening,
                    sourceText:
                        document.threads.first.messages.first.originalText,
                    location: 'Drums · 0:04.500',
                    cachedResult: cached,
                    onContinueInChat: continueInChat,
                    onUseSuggestion: useSuggestion, onResumeInChat: resumeInChat,
                    onCancelUse: cancelUse,
                    suggestionAccessActions: accessActions,
                    openCache: openCache,
                    onClose: () => setState(() {
                      visible = false;
                      closes++;
                    }),
                    onResult: accepted.add,
                  )
                : const Text('Comment / All'),
          ),
        ),
      ),
    ),
  );

  Future<void> wait(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 80; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (done()) return;
    }
    fail('Assistance state did not settle');
  }

  Future<void> screenshot(WidgetTester tester, String name) async {
    const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
    if (output.isEmpty) return;
    await tester.runAsync(() => precacheImage(
      const ResizeImage(AssetImage(ProjectCommentStyle.assistanceAsset), width: 160),
      captureKey.currentContext!));
    await tester.pump();
    await tester.runAsync(() async {
      final boundary =
          captureKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await Directory(output).create(recursive: true);
      await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  testWidgets(
    'chosen suggestion is private and Back preserves comments, composers and annotation bytes',
    (tester) async {
      final before = File('${directory.path}/comments.json').readAsBytesSync();
      await tester.pumpWidget(host());
      await wait(tester, () => accepted.isNotEmpty);
      expect(
        find.byKey(const Key('comment_assistance_suggestion')),
        findsOneWidget,
      );
      expect(find.text('Private chat'), findsOneWidget);
      expect(find.byKey(const Key('comment_assistance_context')), findsOneWidget);
      expect(find.byKey(const Key('comment_assistance_reply')), findsOneWidget);
      expect(find.text('Drums · 0:04.500'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(requests, hasLength(1));
      expect(requests.single['source']['message_id'], 'thread-1-root');
      expect(jsonEncode(requests), isNot(contains('PRIVATE')));
      expect(File('${directory.path}/comments.json').readAsBytesSync(), before);
      await screenshot(tester, 'phone-assistance');
      await tester.tap(find.byTooltip('Back to comments'));
      await tester.pump();
      expect(closes, 1);
      expect(find.text('Comment / All'), findsOneWidget);
      expect(comments.enabled, isTrue);
      expect(comments.selectedThreadId, 'thread-1');
      expect(comments.surface, CommentSurface.thread);
      expect(comments.composer.text, 'PRIVATE ROOT DRAFT');
      expect(comments.replyComposer.text, 'PRIVATE REPLY DRAFT');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('long forwarded context reveals the automatic reply without altering drafts', (tester) async {
    final raw = commentDocumentJson();
    ((raw['threads'] as List).first as Map)['messages'] = [
      commentMessageJson(id: 'thread-1-root', text: List.filled(50, '드럼을 비교해 주세요。').join('\n')),
    ];
    document = ProjectCommentsDocument.fromJson(raw);
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final before = File('${directory.path}/comments.json').readAsBytesSync();
    await tester.pumpWidget(host(width: 320, height: 700, locale: const Locale('ko')));
    await wait(tester, () => accepted.isNotEmpty);
    await tester.pump();
    expect(find.byKey(const Key('comment_assistance_suggestion')).hitTestable(), findsOneWidget);
    expect(requests, hasLength(1));
    expect(comments.replyComposer.text, 'PRIVATE REPLY DRAFT');
    expect(File('${directory.path}/comments.json').readAsBytesSync(), before);
    await screenshot(tester, 'long-context-reply');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(closes, 1);
    expect(comments.surface, CommentSurface.thread);
    expect(comments.composer.text, 'PRIVATE ROOT DRAFT');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Escape closes cached assistance opened from a focused button', (
    tester,
  ) async {
    final launcher = FocusNode();
    addTearDown(launcher.dispose);
    var shown = false;
    final request = capture();
    final cached = CommentAssistanceResult(
      requestId: request.requestId,
      sourceFingerprint: request.sourceFingerprint,
      text: 'A private saved suggestion',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Stack(
              children: [
                TextButton(
                  focusNode: launcher,
                  onPressed: () => setState(() => shown = true),
                  child: const Text('Open assistance'),
                ),
                if (shown)
                  Center(
                    child: SizedBox(
                      width: 402,
                      height: 500,
                      child: ProjectCommentAssistanceView(
                        auth: auth,
                        comments: comments,
                        service: service,
                        capture: capture,
                        isOpeningCurrent: () => opening,
                        sourceText:
                            document.threads.first.messages.first.originalText,
                        location: 'Drums · 0:04.500',
                        cachedResult: cached,
                        onClose: () => setState(() => shown = false),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    launcher.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('A private saved suggestion'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(ProjectCommentAssistanceView), findsNothing);
    expect(requests, isEmpty);
    expect(comments.composer.text, 'PRIVATE ROOT DRAFT');
    expect(comments.replyComposer.text, 'PRIVATE REPLY DRAFT');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Escape closes a pending exchange and drops its late answer', (tester) async {
    final held = Completer<http.Response>();
    late http.Request sent;
    service.close();
    network((request) { sent = request; return held.future; });
    comments.showList();
    comments.openThread('thread-1');
    final surface = comments.surface;
    await tester.pumpWidget(host());
    await wait(tester, () => requests.isNotEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    held.complete(success(sent));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
    expect(closes, 1);
    expect(accepted, isEmpty);
    expect(requests, hasLength(1));
    expect(comments.surface, surface);
    expect(comments.selectedThreadId, 'thread-1');
    expect(comments.replyComposer.text, 'PRIVATE REPLY DRAFT');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('explicit regeneration displays the moved clip location, preserving its original anchor', (tester) async {
    final raw = commentDocumentJson();
    final thread = (raw['threads'] as List).first as Map;
    thread['anchor'] = ClipCommentAnchor.audio(clipRef: 'audio', sourceTimeUs: 4500000).toJson();
    (thread['creationContext'] as Map)['clipRef'] = 'audio';
    document = ProjectCommentsDocument.fromJson(raw);
    CommentAssistanceClipSnapshot clip(int start) => CommentAssistanceClipSnapshot(
      geometry: CommentClipGeometry(clipRef: 'audio', laneRef: 'lane-1',
        startUs: start, durationUs: 8000000, sourceStartUs: 0, sourceEndUs: 8000000));
    clips = [clip(0)];
    await tester.pumpWidget(host());
    await wait(tester, () => accepted.isNotEmpty);
    expect(find.text('Drums · 0:04.500'), findsOneWidget);
    clips = [clip(5000000)];
    comments.showList();
    await tester.pump();
    expect(find.byKey(const Key('comment_assistance_suggestion')), findsNothing);
    await tester.ensureVisible(find.text('Ask again'));
    await tester.tap(find.text('Ask again'));
    await wait(tester, () => accepted.length == 2);
    expect(find.text('Drums · 0:09.500'), findsOneWidget);
    expect(requests.last['current_context']['target']['timeUs'], 9500000);
    expect(requests.last['source']['anchor']['sourcePosition']['value'], 4500000);
    expect(requests, hasLength(2));
    clips = [];
    comments.showList();
    await tester.pump();
    await tester.ensureVisible(find.text('Ask again'));
    await tester.tap(find.text('Ask again'));
    await wait(tester, () => accepted.length == 3);
    expect(find.text('Location unavailable · Drums · 0:04.500'), findsOneWidget);
    expect(requests.last['current_context']['target']['kind'], 'unavailable');
    expect(requests.last['source']['creation_context']['timeUs'], 4500000);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('retry after a moved comment rejection sends fresh current state', (tester) async {
    final raw = jsonDecode(jsonEncode(document.toJson())) as Map<String, dynamic>;
    ((raw['threads'] as List).first as Map)['locationAnchor'] =
        TimelineCommentAnchor(timeUs: 9000000, laneRef: 'lane-1').toJson();
    document = ProjectCommentsDocument.fromJson(raw);
    service.close();
    network((request) => requests.length <= 2
        ? http.Response('{"error":{"code":"invalid_request"}}', 400)
        : success(request));
    await tester.pumpWidget(host());
    await wait(tester, () => find.text('Try again').evaluate().isNotEmpty);
    expect(find.text('This comment is unavailable for AI assistance.'), findsOneWidget);
    expect(requests, hasLength(1));
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await wait(tester, () => requests.length == 2 && find.text('Try again').evaluate().isNotEmpty);
    expect(accepted, isEmpty);

    // Another explicit retry succeeds once the backend accepts moved attachments.
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await wait(tester, () => accepted.isNotEmpty);
    expect(requests, hasLength(3));
    expect(requests.map((r) => r['request_id']).toSet(), hasLength(3));
    for (final request in requests) {
      expect(request['source']['anchor']['timeUs'], 9000000);
      expect(request['current_context']['target']['timeUs'], 9000000);
      expect(request['source']['creation_context']['timeUs'], 4500000);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reopening the same private result avoids another generation', (
    tester,
  ) async {
    final req = capture();
    final cached = CommentAssistanceResult(
      requestId: req.requestId,
      sourceFingerprint: req.sourceFingerprint,
      text: 'Already private',
    );
    await tester.pumpWidget(host(cached: cached));
    await tester.pump();
    expect(find.text('Already private'), findsOneWidget);
    expect(requests, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'cancel discards a held answer; explicit retry generates a fresh request ID',
    (tester) async {
      final held = Completer<http.Response>();
      late http.Request first;
      service.close();
      network((request) {
        if (requests.length == 1) {
          first = request;
          return held.future;
        }
        return success(request);
      });
      await tester.pumpWidget(host());
      await wait(tester, () => requests.isNotEmpty);
      await screenshot(tester, 'assistance-thinking');
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(find.text('Request cancelled.'), findsOneWidget);
      await screenshot(tester, 'assistance-cancelled');
      await tester.tap(find.text('Try again'));
      await wait(tester, () => accepted.isNotEmpty);
      held.complete(success(first));
      await tester.pump();
      expect(requests, hasLength(2));
      expect(requests.first['request_id'], isNot(requests.last['request_id']));
      expect(accepted, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final status in [401, 429, 503, 504]) {
    testWidgets('HTTP $status remains a recoverable private status', (
      tester,
    ) async {
      service.close();
      network((_) => http.Response('{}', status));
      await tester.pumpWidget(host());
      await wait(
        tester,
        () =>
            find
                .byKey(const Key('comment_assistance_status'))
                .evaluate()
                .isNotEmpty &&
            find.text('Thinking…').evaluate().isEmpty,
      );
      expect(accepted, isEmpty);
      expect(find.text('Try again'), findsOneWidget);
      if (status == 429) {
        expect(find.textContaining('allowance'), findsOneWidget);
      }
      expect(comments.composer.text, 'PRIVATE ROOT DRAFT');
      await screenshot(tester, 'assistance-http-$status');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final labels in [
    ('ko', '다시 시도', 'AI 지원을 사용할 수 없습니다. 연결 상태를 확인한 후 다시 시도하세요.'),
    ('ja', '再試行', 'AIへの相談を利用できません。接続を確認してもう一度お試しください。'),
  ]) {
    testWidgets('private AI failure and explicit retry use ${labels.$1} l10n', (
      tester,
    ) async {
      service.close();
      network((_) => http.Response('{}', 503));
      await tester.pumpWidget(host(locale: Locale(labels.$1)));
      await wait(tester, () => find.text(labels.$3).evaluate().isNotEmpty);
      expect(find.text(labels.$2), findsOneWidget);
      expect(requests, hasLength(1));
      expect(find.text('Try again'), findsNothing);
      expect(comments.composer.text, 'PRIVATE ROOT DRAFT');
      expect(comments.replyComposer.text, 'PRIVATE REPLY DRAFT');
      await screenshot(tester, 'assistance-localized-error-${labels.$1}');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final change in [
    'account',
    'session',
    'opening',
    'comments-off',
    'source',
  ]) {
    testWidgets('$change discards pending work without automatic replay', (
      tester,
    ) async {
      final held = Completer<http.Response>();
      late http.Request sent;
      service.close();
      network((request) {
        sent = request;
        return held.future;
      });
      await tester.pumpWidget(host());
      await wait(tester, () => requests.isNotEmpty);
      switch (change) {
        case 'account':
          auth.debugPrimeSession(
            user: downloadUser('another'),
            tokens: downloadTokens(session: 'another'),
          );
        case 'session':
          auth.debugPrimeSession(
            user: downloadUser('owner'),
            tokens: downloadTokens(session: 'new-session'),
          );
        case 'opening':
          opening = false;
          comments.showList();
        case 'comments-off':
          comments.setEnabled(false);
        case 'source':
          final raw = commentDocumentJson();
          (((raw['threads'] as List).first as Map)['messages'] as List)
                  .first['originalText'] =
              'Changed';
          document = ProjectCommentsDocument.fromJson(raw);
          comments.showList();
      }
      await tester.pump();
      held.complete(success(sent));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      expect(accepted, isEmpty);
      expect(requests, hasLength(1));
      if (change == 'source') {
        expect(
          find.text('The comment or project changed. Ask AI again.'),
          findsOneWidget,
        );
      } else {
        expect(closes, 1);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'signed-out commenting stays intact and AI asks for sign-in without networking',
    (tester) async {
      auth.debugPrimeSession();
      await tester.pumpWidget(host());
      await tester.pump();
      expect(
        find.text('Sign in to ask AI about this comment.'),
        findsOneWidget,
      );
      expect(requests, isEmpty);
      expect(comments.canPost, isTrue);
      await screenshot(tester, 'assistance-sign-in');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'saved answer from a fresh helper restores offline without HTTP or quota metadata',
    (tester) async {
      final cache = ProjectCommentAssistanceCache.local(
        library: directory,
        accountId: 'owner',
        projectId: 'project',
        documentId: document.documentId,
      );
      await tester.runAsync(() async {
        final r = capture();
        expect(
          await cache.save(
            r,
            CommentAssistanceResult(
              requestId: r.requestId,
              sourceFingerprint: r.sourceFingerprint,
              text: 'Saved private answer',
            ),
            auth,
          ),
          isTrue,
        );
      });
      openCache = () async => ProjectCommentAssistanceCache.local(
        library: directory,
        accountId: 'owner',
        projectId: 'project',
        documentId: document.documentId,
      );
      network((_) => throw const SocketException('offline'));
      await tester.pumpWidget(host());
      await wait(tester, () => accepted.isNotEmpty);
      expect(find.text('Saved private answer'), findsOneWidget);
      expect(requests, isEmpty);
      expect(comments.composer.text, 'PRIVATE ROOT DRAFT');
      expect(comments.replyComposer.text, 'PRIVATE REPLY DRAFT');
      await screenshot(tester, 'saved-assistance');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final status in [
    CommentAssistanceCacheStatus.stale,
    CommentAssistanceCacheStatus.unavailable,
  ]) {
    testWidgets(
      '$status requires explicit regeneration without an automatic AI request',
      (tester) async {
        final cache = _Cache()..response = CommentAssistanceCacheLookup(status);
        openCache = () async => cache;
        await tester.pumpWidget(host());
        await tester.pumpAndSettle();
        expect(requests, isEmpty);
        expect(accepted, isEmpty);
        expect(find.text('Ask again'), findsOneWidget);
        await screenshot(
          tester,
          status == CommentAssistanceCacheStatus.stale
              ? 'stale-assistance'
              : 'unreadable-assistance',
        );
        await tester.tap(find.text('Ask again'));
        await wait(tester, () => accepted.isNotEmpty);
        expect(requests, hasLength(1));
        expect(cache.saves, 1);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'cache write failure leaves the answer and discussion intact without regeneration',
    (tester) async {
      final cache = _Cache()..saveSucceeds = false;
      openCache = () async => cache;
      final before = File('${directory.path}/comments.json').readAsBytesSync();
      await tester.pumpWidget(host());
      await wait(
        tester,
        () => find
            .byKey(const Key('comment_assistance_save_status'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.byKey(const Key('comment_assistance_suggestion')),
        findsOneWidget,
      );
      expect(requests, hasLength(1));
      expect(cache.saves, 1);
      expect(File('${directory.path}/comments.json').readAsBytesSync(), before);
      await screenshot(tester, 'save-failed-assistance');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'unavailable storage factory needs explicit generation and never hides a successful answer',
    (tester) async {
      openCache = () async =>
          throw const FileSystemException('Synthetic unavailable disk');
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      await tester.tap(find.text('Ask again'));
      await wait(
        tester,
        () => find
            .byKey(const Key('comment_assistance_save_status'))
            .evaluate()
            .isNotEmpty,
      );
      expect(requests, hasLength(1));
      expect(
        find.byKey(const Key('comment_assistance_suggestion')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final change in ['close', 'account', 'opening', 'source']) {
    testWidgets(
      'late saved lookup after $change cannot display, generate or save',
      (tester) async {
        final r = capture();
        final cache = _Cache()
          ..held = Completer<CommentAssistanceCacheLookup>();
        openCache = () async => cache;
        await tester.pumpWidget(host());
        await tester.pump();
        switch (change) {
          case 'close':
            await tester.tap(find.byTooltip('Close'));
          case 'account':
            auth.debugPrimeSession(
              user: downloadUser('other'),
              tokens: downloadTokens(),
            );
          case 'opening':
            opening = false;
          case 'source':
            final raw = jsonDecode(
              jsonEncode(document.toJson()),
            ) as Map<String, Object?>;
            (((raw['threads'] as List).first as Map)['messages'] as List)
                    .first['originalText'] =
                'Changed source';
            document = ProjectCommentsDocument.fromJson(raw);
        }
        cache.held!.complete(
          CommentAssistanceCacheLookup(
            CommentAssistanceCacheStatus.hit,
            CommentAssistanceResult(
              requestId: r.requestId,
              sourceFingerprint: r.sourceFingerprint,
              text: 'LATE PRIVATE ANSWER',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('LATE PRIVATE ANSWER'), findsNothing);
        expect(requests, isEmpty);
        expect(cache.saves, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final layout in [
    (402.0, 874.0, 1.0, 'en'),
    (1100.0, 800.0, 1.0, 'ko'),
    (320.0, 480.0, 2.0, 'ja'),
  ]) {
    testWidgets(
      'assistance layout ${layout.$1} ${layout.$4} scale ${layout.$3} has accessible actions and no overflow',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(layout.$1, layout.$2);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        language = layout.$4;
        await tester.pumpWidget(
          host(
            width: layout.$1,
            height: layout.$2,
            scale: layout.$3,
            locale: Locale(layout.$4),
          ),
        );
        await wait(tester, () => accepted.isNotEmpty);
        expect(requests.single['output_language'], layout.$4);
        expect(tester.takeException(), isNull);
        await screenshot(
          tester,
          'assistance-${layout.$1.toInt()}-${layout.$4}',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'Figma actions target each readable root/reply; deleted root has no action',
    (tester) async {
      final raw = commentDocumentJson();
      final thread = (raw['threads'] as List).first as Map;
      (thread['messages'] as List).add(
        commentMessageJson(id: 'reply', text: 'Surviving reply'),
      );
      ((thread['messages'] as List).first as Map)['deletedAtUtc'] =
          commentCreatedAt;
      await tester.runAsync(() async {
        comments.dispose();
        await const ProjectCommentsStore().update(
          directory,
          (_) => ProjectCommentsState(
            document: ProjectCommentsDocument.fromJson(raw),
          ),
        );
        comments = ProjectCommentsController(
          directory: directory,
          authorRef: 'viewer',
          authorDisplaySnapshot: const {},
          originalLanguage: 'en',
          enabled: true,
        );
        await comments.load();
        comments.openThread('thread-1');
      });
      String? chosen;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'Pretendard', fontFamilyFallback: projectCommentVisualFallbacks),
          builder: (context, child) =>
              RepaintBoundary(key: captureKey, child: child!),
          home: Scaffold(
            backgroundColor: const Color(0xFF15334B),
            body: Center(
              child: SizedBox(
                width: 352,
                child: ProjectCommentThreadCard(
                  controller: comments,
                  replyFocus: replyFocus,
                  location: 'Drums',
                  onClose: () {},
                  onAskAI: (thread, message) {
                    chosen = message.id;
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('comment_ask_ai_thread-1-root')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('comment_ask_ai_reply')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('comment_ask_ai_reply')));
      expect(chosen, 'reply');
      expect(tester.takeException(), isNull);
      await screenshot(tester, 'waveform-reply-card');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final role in ['viewer', 'editor', 'workspace']) {
    testWidgets(
      '$role can ask about a readable cloud message without owning it',
      (tester) async {
        final apiClient = DownloadTestClient((_) {
          final page = cloudCommentPage(
            binding: cloudCommentBinding(
              account: 'member',
              scope: role == 'workspace' ? 'workspace' : 'shared',
            ),
          );
          (page['capabilities'] as Map)['canImportComments'] = false;
          (page['capabilities'] as Map)['canModerateComments'] = false;
          return downloadJson(page);
        });
        final api = ProjectCommentsService(
          baseUrl: 'https://comments.test',
          httpClient: apiClient,
          enabled: true,
        );
        addTearDown(api.close);
        await tester.runAsync(() async {
          auth.debugPrimeSession(
            user: downloadUser('member'),
            tokens: downloadTokens(session: 'member'),
          );
          comments.dispose();
          final access = role == 'workspace'
              ? null
              : DawProjectAccessContext.fromAuthorization(
                  auth: auth,
                  authorization: {
                    'owner_user_id': 'owner',
                    'group_id': 'cp-1',
                    'project_id': 'cp-1',
                    'revision': 1,
                    'role': role,
                  },
                  ownerDisplayName: 'Owner',
                );
          comments = ProjectCommentsController(
            directory: Directory('${directory.path}/cloud'),
            authorRef: 'member',
            authorDisplaySnapshot: const {'displayName': 'Member'},
            originalLanguage: 'en',
            enabled: true,
            cloudReader: ProjectCommentsCloudReader(
              library: directory,
              operation: CloudDownloadOperation(auth),
              service: api,
              target: CloudProjectCommentsTarget.fromProject(
                {
                  'cloudProjectId': 'cp-1',
                  'cloudAccountId': 'member',
                  if (role != 'workspace') 'cloudGroupId': 'cp-1',
                  if (role == 'workspace') ...{
                    'cloudWorkspaceId': 'ws-1',
                    'cloudOrganizationId': 'org-1',
                  },
                },
                accountId: 'member',
                access: access,
              ),
            ),
          );
          await comments.load();
        });
        expect(comments.threads, hasLength(1));
        final thread = comments.threads.single;
        expect(comments.canEditMessage(thread, thread.messages.first), isFalse);
        comments.showList();
        final selection = comments.selectedThreadId;
        String? asked;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(fontFamily: 'Pretendard', fontFamilyFallback: projectCommentVisualFallbacks),
            builder: (context, child) =>
                RepaintBoundary(key: captureKey, child: child!),
            home: Scaffold(
              backgroundColor: const Color(0xFF15334B),
              body: SizedBox(
                width: role == 'viewer' ? 356 : 270,
                height: 488,
                child: ProjectCommentsList(
                  controller: comments,
                  dark: role != 'viewer',
                  location: (_) => 'Drums',
                  onLocate: (_) {},
                  onOpen: (thread) => comments.openThread(thread.id),
                  onClose: () {},
                  onAskAI: (_, message) {
                    asked = message.id;
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Ask AI'));
        expect(asked, thread.messages.first.id);
        expect(comments.surface, CommentSurface.list);
        expect(comments.selectedThreadId, selection);
        expect(apiClient.requests, hasLength(1));
        expect(tester.takeException(), isNull);
        await screenshot(tester, 'waveform-$role-list');
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets('Use suggestion finishes an action in place and keeps the completion after music changes', (tester) async {
    var continued = 0, uses = 0;
    continueInChat = (_, __) { continued++; };
    useSuggestion = (request, answer) async {
      uses++;
      musicDigest = 'after-verified-action';
      final raw = jsonDecode(jsonEncode(document.toJson())) as Map<String, dynamic>;
      ((raw['threads'] as List).first as Map)['locationAnchor'] =
          {'type': 'timeline', 'timeUs': 9000000, 'laneRef': 'lane-1'};
      document = ProjectCommentsDocument.fromJson(raw);
      return const CommentSuggestionUseResult(applied: true,
        message: 'Lowered the commented track by 2 dB.', inChat: true);
    };
    await tester.pumpWidget(host());
    await wait(tester, () => accepted.length == 1);
    expect(find.byKey(const Key('comment_suggestion_continue_chat')), findsNothing);
    final use = find.byKey(const Key('comment_suggestion_use'));
    await tester.ensureVisible(use); await tester.tap(use); await tester.pumpAndSettle();
    expect(uses, 1); expect(continued, 0);
    expect(find.text('Lowered the commented track by 2 dB.'), findsOneWidget);
    expect(find.byKey(const Key('comment_suggestion_use')), findsNothing);
    expect(find.byKey(const Key('comment_suggestion_continue_chat')), findsNothing);
    expect(comments.composer.text, 'PRIVATE ROOT DRAFT');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a non-action result offers Continue and resumes without resubmitting the suggestion', (tester) async {
    var forwarded = 0, resumed = 0, uses = 0;
    continueInChat = (_, __) { forwarded++; };
    resumeInChat = () { resumed++; };
    useSuggestion = (_, __) async {
      uses++;
      return const CommentSuggestionUseResult(applied: false,
        message: 'Which track should I change?', inChat: true);
    };
    await tester.pumpWidget(host(width: 320, scale: 2, locale: const Locale('ko')));
    await wait(tester, () => accepted.length == 1);
    final use = find.byKey(const Key('comment_suggestion_use'));
    await tester.ensureVisible(use); await tester.tap(use); await tester.pumpAndSettle();
    expect(find.text('Which track should I change?'), findsOneWidget);
    expect(find.byKey(const Key('comment_suggestion_use')), findsNothing);
    final next = find.byKey(const Key('comment_suggestion_continue_chat'));
    await tester.ensureVisible(next); await tester.tap(next);
    expect(uses, 1); expect(resumed, 1); expect(forwarded, 0);
    expect(requests, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an unavailable attachment goes to chat instead of directly applying', (tester) async {
    var uses = 0, continued = 0;
    locationAvailable = false;
    continueInChat = (_, __) { continued++; };
    useSuggestion = (_, __) async {
      uses++;
      return const CommentSuggestionUseResult(applied: true, message: 'Must not run');
    };
    await tester.pumpWidget(host());
    await wait(tester, () => accepted.length == 1);
    expect(find.byKey(const Key('comment_suggestion_use')), findsNothing);
    final next = find.byKey(const Key('comment_suggestion_continue_chat'));
    await tester.ensureVisible(next); await tester.tap(next);
    expect(uses, 0); expect(continued, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('closing an in-progress Use cancels it and ignores its late result', (tester) async {
    final held = Completer<CommentSuggestionUseResult>();
    var cancelled = 0, uses = 0;
    continueInChat = (_, __) {};
    cancelUse = () { cancelled++; };
    useSuggestion = (_, __) { uses++; return held.future; };
    await tester.pumpWidget(host());
    await wait(tester, () => accepted.length == 1);
    final use = find.byKey(const Key('comment_suggestion_use'));
    await tester.ensureVisible(use); await tester.tap(use); await tester.pump();
    expect(uses, 1);
    await tester.tap(find.byTooltip('Back to comments')); await tester.pump();
    expect(cancelled, 1);
    held.complete(const CommentSuggestionUseResult(applied: false, message: 'Late reply', inChat: true));
    await tester.pumpAndSettle();
    expect(find.text('Late reply'), findsNothing);
    expect(find.byType(ProjectCommentAssistanceView), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('editing the source during Use cancels it instead of applying stale advice', (tester) async {
    final held = Completer<CommentSuggestionUseResult>();
    var cancelled = 0;
    continueInChat = (_, __) {};
    cancelUse = () { cancelled++; };
    useSuggestion = (_, __) => held.future;
    await tester.pumpWidget(host());
    await wait(tester, () => accepted.length == 1);
    final use = find.byKey(const Key('comment_suggestion_use'));
    await tester.ensureVisible(use); await tester.tap(use); await tester.pump();
    final raw = jsonDecode(jsonEncode(document.toJson())) as Map<String, dynamic>;
    final message = (((raw['threads'] as List).first as Map)['messages'] as List).first as Map;
    message['originalText'] = 'Changed request';
    message['version'] = 1;
    document = ProjectCommentsDocument.fromJson(raw);
    await tester.pumpWidget(host()); await tester.pump();
    expect(cancelled, 1);
    held.complete(const CommentSuggestionUseResult(applied: false, message: 'Cancelled'));
    await tester.pumpAndSettle();
    expect(find.byType(ProjectCommentAssistanceView), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Continue forwards the chosen source and advice without changing comments', (tester) async {
    CommentAssistanceRequest? forwarded;
    CommentAssistanceResult? advice;
    continueInChat = (request, answer) { forwarded = request; advice = answer; };
    await tester.pumpWidget(host());
    await wait(tester, () => accepted.length == 1);
    await tester.ensureVisible(find.byKey(const Key('comment_suggestion_continue_chat')));
    await tester.tap(find.byKey(const Key('comment_suggestion_continue_chat')));
    expect(forwarded!.sourceFingerprint, capture().sourceFingerprint);
    expect(advice!.text, accepted.single.text);
    expect(comments.enabled, isTrue);
    expect(comments.composer.text, 'PRIVATE ROOT DRAFT');
    expect(comments.replyComposer.text, 'PRIVATE REPLY DRAFT');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final layout in [(320.0, 2.0, const Locale('ja')), (1100.0, 1.0, const Locale('ko'))]) {
    testWidgets('Continue fits ${layout.$1} ${layout.$3} text scale ${layout.$2}', (tester) async {
      var continued = 0;
      continueInChat = (_, __) { continued++; };
      await tester.pumpWidget(host(width: layout.$1, scale: layout.$2, locale: layout.$3));
      await wait(tester, () => accepted.length == 1);
      final action = find.byKey(const Key('comment_suggestion_continue_chat'));
      await tester.ensureVisible(action);
      expect(action.hitTestable(), findsOneWidget);
      await tester.tap(action);
      expect(continued, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Viewer alternatives replace Continue in a narrow localized view', (tester) async {
    var copies = 0, requestsForEdit = 0, continued = 0;
    continueInChat = (_, __) { continued++; };
    accessActions = [CommentSuggestionAccessAction('Request edit access', Icons.edit_outlined, () { requestsForEdit++; }),
      CommentSuggestionAccessAction('Save a copy', Icons.copy_rounded, () { copies++; })];
    await tester.pumpWidget(host(width: 360, scale: 1.5, locale: const Locale('ko')));
    await wait(tester, () => accepted.length == 1);
    expect(find.byKey(const Key('comment_suggestion_continue_chat')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('comment_suggestion_Save a copy')));
    await tester.tap(find.byKey(const Key('comment_suggestion_Save a copy')));
    await tester.ensureVisible(find.byKey(const Key('comment_suggestion_Request edit access')));
    await tester.tap(find.byKey(const Key('comment_suggestion_Request edit access')));
    expect(copies, 1); expect(requestsForEdit, 1); expect(continued, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
