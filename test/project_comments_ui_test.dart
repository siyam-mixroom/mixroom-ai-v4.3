import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/widgets/project_comments_ui.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/project_comments_fixture.dart';
import 'support/project_comment_visual_fonts.dart';
import 'support/cloud_comments_fixture.dart';
import 'support/cloud_download_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ProjectCommentsController controller;
  late FocusNode focus, replyFocus;
  final captureKey = GlobalKey();

  setUpAll(() async {
    final loader = FontLoader('Pretendard')
      ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'));
    loader.addFont(rootBundle.load('assets/fonts/Pretendard-SemiBold.otf'));
    loader.addFont(rootBundle.load('assets/fonts/Pretendard-Bold.otf'));
    await loader.load();
    await loadProjectCommentVisualFallbacks();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mixroom_comments_ui_');
    controller = ProjectCommentsController(
      directory: directory,
      authorRef: 'local-author-1',
      authorDisplaySnapshot: const {'displayName': 'Max'},
      originalLanguage: 'en',
      enabled: true,
    );
    await controller.load();
    focus = FocusNode();
    replyFocus = FocusNode();
  });
  tearDown(() async {
    await controller.flushDrafts();
    controller.dispose();
    focus.dispose();
    replyFocus.dispose();
    await directory.delete(recursive: true);
  });

  void place() {
    final thread = commentThread();
    controller.beginDraft(thread.anchor, thread.creationContext);
  }

  testWidgets('phone list consumes the outside tap and preserves draft and controls', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    place(); controller.composer.text = 'Private draft 한국어'; controller.showList();
    final originalAnchor = controller.pendingAnchor;
    var timelineTaps = 0, composerTaps = 0, transportTaps = 0, navigationTaps = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AnimatedBuilder(
      animation: controller, builder: (_, __) => Stack(fit: StackFit.expand, children: [
        GestureDetector(behavior: HitTestBehavior.opaque,
          onTap: () { timelineTaps++; }, child: const SizedBox.expand()),
        Positioned(left: 0, right: 0, top: 0, height: 80,
          child: GestureDetector(behavior: HitTestBehavior.opaque,
            onTap: () { navigationTaps++; }, child: const SizedBox.expand())),
        Positioned(left: 0, right: 0, top: 744, height: 50,
          child: GestureDetector(behavior: HitTestBehavior.opaque,
            onTap: () { composerTaps++; }, child: const SizedBox.expand())),
        Positioned(left: 0, right: 0, top: 794, bottom: 0,
          child: GestureDetector(behavior: HitTestBehavior.opaque,
            onTap: () { transportTaps++; }, child: const SizedBox.expand())),
        if (controller.surface == CommentSurface.list)
          Positioned.fill(child: ProjectCommentsPhoneOverlay(composerTop: 744,
            dismissTop: 80, onDismiss: controller.closeSurface,
            child: const Material(child: Center(child: Text('List content'))))),
      ])))));
    await tester.pumpAndSettle();
    for (final point in [const Offset(20, 40), const Offset(20, 765), const Offset(20, 815)]) {
      await tester.tapAt(point); await tester.pump();
      expect(controller.surface, CommentSurface.list);
    }
    expect([navigationTaps, composerTaps, transportTaps], [1, 1, 1]);
    await tester.runAsync(() async {
      await tester.tapAt(const Offset(5, 200));
      await controller.flushDrafts();
    });
    await tester.pump();
    expect(controller.surface, CommentSurface.none);
    expect(timelineTaps, 0);
    expect(controller.pendingAnchor, originalAnchor);
    expect(controller.composer.text, 'Private draft 한국어');
    await tester.tapAt(const Offset(5, 200)); await tester.pump();
    expect(timelineTaps, 1);
    await tester.runAsync(controller.flushDrafts);
  });

  Widget harness({
    bool list = false,
    bool dark = false,
    bool card = false,
    bool coordinatedSurfaces = false,
    VoidCallback? onReportIssue,
    AskProjectComment? onAskAI,
    double scale = 1,
    double keyboard = 0,
    Locale locale = const Locale('en'),
  }) => MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('en'), Locale('ko'), Locale('ja')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: ThemeData(
      fontFamily: 'Pretendard',
      brightness: Brightness.dark,
      fontFamilyFallback: projectCommentVisualFallbacks,
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(scale),
        viewInsets: EdgeInsets.only(bottom: keyboard),
      ),
      child: RepaintBoundary(key: captureKey, child: child!),
    ),
    home: Scaffold(
      resizeToAvoidBottomInset: false,
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) => Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomRight,
              colors: [Color(0xFF101317), Color(0xFF134A73)],
            ),
          ),
          child: Stack(
            children: [
              if (coordinatedSurfaces)
                Positioned.fill(
                  right: dark ? 270 : 0,
                  child: ProjectCommentsTimelineOverlay(
                    controller: controller,
                    pins: [
                      for (var i = 0; i < controller.threads.length; i++)
                        CommentPinPlacement(
                          id: controller.threads[i].id,
                          position: Offset(
                            dark ? 300 + i * 100 : 160 + i * 60,
                            100,
                          ),
                          laneHeight: 94,
                          author: controller
                              .threads[i]
                              .messages
                              .first
                              .authorDisplaySnapshot,
                        ),
                    ],
                    replyFocus: replyFocus,
                    location: 'Drums · 0:04.500',
                    keepListOnClose: dark,
                    rightInset: dark ? 32 : 0,
                    onAskAI: onAskAI,
                  ),
                ),
              if (list &&
                  (!coordinatedSurfaces ||
                      dark ||
                      controller.surface == CommentSurface.list))
                Positioned(
                  left: dark && coordinatedSurfaces
                      ? null
                      : dark
                      ? 0
                      : 23,
                  right: dark && coordinatedSurfaces ? 0 : null,
                  top: 32,
                  width: dark ? 270 : 356,
                  height: 488,
                  child: ProjectCommentsList(
                    controller: controller,
                    dark: dark,
                    onReportIssue: onReportIssue,
                    onAskAI: onAskAI,
                    location: (_) => 'Drums · 0:04.500',
                    onLocate: (_) {},
                    onOpen: (thread) => controller.openThread(thread.id),
                    onClose: controller.closeSurface,
                  ),
                ),
              if (card)
                Positioned(
                  left: MediaQuery.sizeOf(context).width < 384 ? 8 : 25,
                  top: 120,
                  width: MediaQuery.sizeOf(context).width < 384
                      ? MediaQuery.sizeOf(context).width - 16
                      : 352,
                  child: ProjectCommentThreadCard(
                    controller: controller,
                    replyFocus: replyFocus,
                    location: 'Drums · 0:04.500',
                    onAskAI: onAskAI,
                    onClose: controller.closeSurface,
                  ),
                ),
              Positioned(
                left: 23,
                bottom: 40,
                width: 294,
                child: ProjectCommentComposer(
                  controller: controller,
                  focusNode: focus,
                  onStartDraft: place,
                  onAll: controller.showList,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Future<void> capture(WidgetTester tester, String name) async {
    const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
    if (output.isEmpty) return;
    await tester.runAsync(() => precacheImage(
      const ResizeImage(AssetImage(ProjectCommentStyle.assistanceAsset), width: 160),
      tester.element(find.byType(MaterialApp).first),
    ));
    final previousShadows = debugDisableShadows;
    debugDisableShadows = false;
    try {
      tester.binding.buildOwner!.reassemble(tester.binding.rootElement!);
      await tester.pump();
      await tester.runAsync(() async {
        final boundary =
            captureKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await Directory(output).create(recursive: true);
        await File('$output/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
      });
    } finally {
      debugDisableShadows = previousShadows;
      tester.binding.buildOwner!.reassemble(tester.binding.rootElement!);
      await tester.pump();
    }
  }

  testWidgets('pin rings enclose the avatar at short and tall timeline heights', (
    tester,
  ) async {
    for (final selected in [false, true]) {
      for (final height in [20.0, 94.0, 180.0]) {
        await tester.pumpWidget(MaterialApp(home: Scaffold(
          backgroundColor: const Color(0xFF182B3D),
          body: RepaintBoundary(key: captureKey, child: Center(
            child: ProjectCommentPin(author: const {'displayName': 'Max'},
              height: height, selected: selected, onTap: () {}),
          )),
        )));
        await tester.pumpAndSettle();
        await capture(tester, 'pin-${selected ? 'selected' : 'resting'}-${height.toInt()}');
        final boundary = captureKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final face = tester.getRect(find.byType(ProjectCommentAvatar));
        final origin = boundary.localToGlobal(Offset.zero);
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          for (final point in [
            Offset(face.center.dx, face.top - 1),
            Offset(face.center.dx, face.bottom + 1),
            Offset(face.left - 1, face.center.dy),
            Offset(face.right + 1, face.center.dy),
          ]) {
            final local = point - origin;
            final offset = (local.dy.floor() * image.width + local.dx.floor()) * 4;
            expect([rgba!.getUint8(offset), rgba.getUint8(offset + 1), rgba.getUint8(offset + 2)],
              everyElement(greaterThan(210)),
              reason: 'The circular ring must surround the whole avatar: selected=$selected height=$height point=$point');
          }
          image.dispose();
        });
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('closed threads use resting pins before another draft is placed', (
    tester,
  ) async {
    place();
    controller.composer.text = 'Existing row comment';
    await tester.runAsync(() => controller.post());
    await tester.runAsync(() async {
      controller.closeSurface();
      await controller.flushDrafts();
    });
    await tester.pumpWidget(harness(coordinatedSurfaces: true));
    await tester.pumpAndSettle();
    final pin = find.byKey(ValueKey('comment_pin_${controller.threads.single.id}'));
    expect(tester.widget<ProjectCommentPin>(pin).selected, isFalse);
    final originalSize = tester.getSize(find.descendant(of: pin,
      matching: find.byType(ProjectCommentAvatar)));
    place();
    await tester.pumpWidget(harness(coordinatedSurfaces: true));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.descendant(of: pin,
      matching: find.byType(ProjectCommentAvatar))), originalSize);
    await tester.runAsync(controller.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('comment bodies and replies have readable app-sized typography', (
    tester,
  ) async {
    place();
    controller.composer.text = 'Readable root comment';
    await tester.runAsync(() => controller.post());
    controller.replyComposer.text = 'Readable reply';
    await tester.runAsync(() => controller.post(reply: true));
    await tester.pumpWidget(harness(card: true, onAskAI: (_, __) {}));
    await tester.pumpAndSettle();
    for (final text in ['Readable root comment', 'Readable reply']) {
      expect(tester.widget<Text>(find.text(text)).style!.fontSize, greaterThanOrEqualTo(14));
    }
    final reply = tester.widget<TextField>(find.byKey(const Key('project_comment_reply')));
    expect(reply.style!.fontSize, greaterThanOrEqualTo(14));
    controller.showList();
    await tester.pumpWidget(harness(list: true, dark: true, onAskAI: (_, __) {}));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text('Readable root comment')).style!.fontSize, greaterThanOrEqualTo(14));
    await tester.runAsync(controller.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pin short drags scroll and long-press drags move without opening', (tester) async {
    var taps = 0, moves = 0, ends = 0, pans = 0;
    Offset? moved;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child:
      ProjectCommentPin(author: const {'displayName': 'Me'}, height: 94,
        selected: false, onTap: () { taps++; },
        onMoveStart: () { moves++; }, onMoveUpdate: (delta) { moved = delta; },
        onMoveEnd: () { ends++; }, onPan: (_) { pans++; },
      ),
    ))));
    final pin = find.byType(ProjectCommentPin);
    await tester.drag(pin, const Offset(60, 20));
    expect(pans, greaterThan(0));
    expect(moves, 0);
    final gesture = await tester.startGesture(tester.getCenter(pin));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(60, 20));
    await gesture.up();
    expect(moves, 1);
    expect(ends, 1);
    expect(moved, const Offset(60, 20));
    expect(taps, 0);
  });

  for (final hold in [false, true]) {
    testWidgets('mouse can pick up a pin from its avatar with hold=$hold', (tester) async {
      var taps = 0, moves = 0, ends = 0, pans = 0;
      Offset? moved;
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child:
        ProjectCommentPin(author: const {'displayName': 'Me'}, height: 94,
          selected: false, onTap: () { taps++; },
          onMoveStart: () { moves++; }, onMoveUpdate: (delta) { moved = delta; },
          onMoveEnd: () { ends++; }, onPan: (_) { pans++; },
        ),
      ))));
      final avatar = find.byType(ProjectCommentAvatar);
      final gesture = await tester.startGesture(tester.getCenter(avatar),
        kind: ui.PointerDeviceKind.mouse);
      await gesture.moveBy(const Offset(4, 2));
      expect(moves, 0);
      if (hold) {
        await tester.pump(const Duration(milliseconds: 600));
        expect(moves, 1);
      }
      await gesture.moveBy(const Offset(60, 20));
      await gesture.up();
      expect(moves, 1);
      expect(ends, 1);
      expect(moved, const Offset(64, 22));
      expect(pans, 0);
      expect(taps, 0);
    });
  }

  for (final laneHeight in [20.0, 94.0]) {
    testWidgets('posting keeps the avatar at its anchor with stem $laneHeight', (tester) async {
      place();
      controller.composer.text = 'Stable timeline location';
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: AnimatedBuilder(
        animation: controller,
        builder: (_, __) => ProjectCommentsTimelineOverlay(
          controller: controller,
          pins: [CommentPinPlacement(
            id: controller.pendingAnchor == null ? controller.threads.single.id : 'draft',
            position: const Offset(160, 100),
            laneHeight: laneHeight,
            author: controller.authorDisplaySnapshot,
            draft: controller.pendingAnchor != null,
          )],
          replyFocus: replyFocus,
          location: '0:04.500',
        ),
      ))));
      await tester.pump();
      Offset face(String id) => tester.getCenter(find.descendant(
        of: find.byKey(ValueKey('comment_pin_$id')),
        matching: find.byType(ProjectCommentAvatar),
      ));
      try {
        final selected = face('draft');
        expect(selected.dy, closeTo(100 - 5 + laneHeight, .1));
        await tester.runAsync(() async {
          expect(await controller.post(), true);
          await controller.flushDrafts();
        });
        controller.closeSurface();
        await tester.pump();
        final resting = face(controller.threads.single.id);
        expect(resting.dx, closeTo(selected.dx, .1));
        expect(resting.dy, closeTo(selected.dy, .1),
          reason: 'Posting changes marker size, never its anchored location.');
        expect(tester.takeException(), isNull);
      } finally {
        await tester.runAsync(controller.flushDrafts);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  }

  testWidgets('composer posts locally and All preserves a separate draft', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 874);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(harness());
    expect(
      tester.getSize(find.byKey(const Key('project_comment_composer'))),
      const Size(294, 48),
    );
    await tester.tap(find.byKey(const Key('project_comment_input')));
    await tester.enterText(
      find.byKey(const Key('project_comment_input')),
      'How about we make the drums hit harder?',
    );
    await tester.runAsync(() => controller.post());
    await tester.pump();
    expect(controller.threads, hasLength(1));
    await tester.enterText(
      find.byKey(const Key('project_comment_input')),
      'Next draft',
    );
    expect(controller.pendingAnchor, isNotNull);
    await tester.tap(find.byTooltip('All Comments'));
    await tester.pump();
    expect(controller.surface, CommentSurface.list);
    expect(controller.composer.text, 'Next draft');
    await tester.runAsync(controller.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('leaving an empty composer releases its spot before later typing', (tester) async {
    var time = 1000000;
    void start() {
      if (controller.pendingAnchor != null) {
        controller.resumeDraft();
        return;
      }
      controller.beginDraft(TimelineCommentAnchor(timeUs: time),
        ProjectCommentCreationContext(timeUs: time, tempo: 120,
          meterNumerator: 4, meterDenominator: 4, musicDigest: 'source'));
    }
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AnimatedBuilder(
      animation: controller,
      builder: (_, __) => ProjectCommentComposer(controller: controller,
        focusNode: focus, onStartDraft: start, onAll: controller.showList),
    ))));
    final input = find.byKey(const Key('project_comment_input'));
    await tester.tap(input); await tester.pump();
    expect((controller.pendingAnchor as TimelineCommentAnchor).timeUs, 1000000);
    focus.unfocus(); await tester.pump();
    expect(controller.pendingAnchor, isNull);
    expect(controller.draftPinVisible, false);
    time = 9000000;
    await tester.tap(input); await tester.pump();
    await tester.enterText(input, 'At the new spot'); await tester.pump();
    expect((controller.pendingAnchor as TimelineCommentAnchor).timeUs, time);
    await tester.runAsync(() => controller.post());
    expect((controller.threads.single.anchor as TimelineCommentAnchor).timeUs, time);
    await tester.runAsync(controller.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('comment posting shortcuts preserve the chosen composer', (
    tester,
  ) async {
    await tester.pumpWidget(harness(card: true));
    await tester.enterText(
      find.byKey(const Key('project_comment_input')),
      'Keyboard root\n한국어',
    );
    await tester.runAsync(() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await controller.flushDrafts();
    });
    await tester.pump();
    expect(
      controller.threads.single.messages.single.originalText,
      'Keyboard root\n한국어',
    );
    expect(controller.composer.text, isEmpty);
    await tester.enterText(
      find.byKey(const Key('project_comment_reply')),
      'Keyboard reply',
    );
    await tester.runAsync(() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await controller.flushDrafts();
    });
    await tester.pump();
    expect(controller.threads.single.messages, hasLength(2));
    expect(
      controller.threads.single.messages.last.originalText,
      'Keyboard reply',
    );
    expect(controller.replyComposer.text, isEmpty);
    expect(controller.composer.text, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final text in ['Visible keyboard text', '한국어 댓글']) {
    testWidgets('explicit Send commits keyboard composition: $text', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(402, 874);
      addTearDown(tester.view.reset);
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      await tester.pumpWidget(harness(card: true));
      final input = find.byKey(const Key('project_comment_input'));
      await tester.showKeyboard(input);
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
        composing: TextRange(start: 0, end: text.length),
      ));
      await tester.pump();
      expect(controller.composer.value.composing.isCollapsed, false);
      // Composition must still protect keyboard shortcuts from posting a
      // candidate before the user explicitly chooses Send.
      await tester.runAsync(() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      });
      await tester.pump();
      expect(controller.threads, isEmpty);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Post comment'));
        await controller.flushDrafts();
      });
      await tester.pumpAndSettle();
      expect(controller.threads, hasLength(1));
      expect(controller.threads.single.messages.single.originalText, text);
      expect(controller.composer.text, isEmpty);

      final reply = '$text reply';
      await tester.showKeyboard(find.byKey(const Key('project_comment_reply')));
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: reply,
        selection: TextSelection.collapsed(offset: reply.length),
        composing: TextRange(start: 0, end: reply.length),
      ));
      await tester.pump();
      expect(controller.replyComposer.value.composing.isCollapsed, false);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('project_comment_reply_send')));
        await controller.flushDrafts();
      });
      await tester.pumpAndSettle();
      expect(controller.threads.single.messages, hasLength(2));
      expect(controller.threads.single.messages.last.originalText, reply);
      expect(controller.replyComposer.text, isEmpty);
      expect(replyFocus.hasFocus, true);
      expect(tester.takeException(), isNull);
      await tester.runAsync(controller.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'comment count follows open discussions and keeps drafts private',
    (tester) async {
      await tester.pumpWidget(harness());
      final count = find.byKey(const Key('project_comment_count'));
      String value() => tester.widget<Text>(count).data!;
      expect(value(), '0');
      expect(find.text('All'), findsNothing);
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('All Comments'))
            .getSemanticsData()
            .value,
        '0',
      );
      place();
      controller.composer.text = 'Root comment';
      await tester.runAsync(() => controller.post());
      await tester.pump();
      final root = controller.threads.single;
      expect(value(), '1');
      controller.replyComposer.text = 'A reply is part of the same discussion';
      await tester.runAsync(() => controller.post(reply: true));
      await tester.pump();
      final reply = controller.threads.single.messages.last;
      expect(value(), '1');
      place();
      controller.composer.text = 'Keep this private draft';
      await tester.pump();
      expect(value(), '1');
      await tester.runAsync(() => controller.setResolved(root.id, true));
      await tester.pump();
      expect(value(), '0');
      await tester.runAsync(() => controller.setResolved(root.id, false));
      await tester.pump();
      expect(value(), '1');
      await tester.runAsync(
        () => controller.editMessage(
          root.id,
          root.messages.first.id,
          '',
          delete: true,
        ),
      );
      await tester.pump();
      expect(
        value(),
        '1',
        reason: 'A surviving reply keeps its discussion open.',
      );
      await tester.runAsync(
        () => controller.editMessage(root.id, reply.id, '', delete: true),
      );
      await tester.pump();
      expect(value(), '0');
      expect(controller.composer.text, 'Keep this private draft');
      await tester.runAsync(controller.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final labels in [
    ('en', 'All Comments', '1 reply', '2 replies', 'Comment actions', 'Edit',
      'Local author', 'Close', 'Delete comment?', 'Cancel'),
    ('ko', '모든 댓글', '답글 1개', '답글 2개', '댓글 메뉴', '편집',
      '로컬 작성자', '닫기', '댓글을 삭제할까요?', '취소'),
    ('ja', 'すべてのコメント', '返信1件', '返信2件', 'コメントの操作', '編集',
      'ローカルの作成者', '閉じる', 'コメントを削除しますか？', 'キャンセル'),
  ]) {
    testWidgets('comment list, profile and dialogs use ${labels.$1} l10n', (
      tester,
    ) async {
      place();
      controller.composer.text = 'Comment actions · 한국어 · 日本語';
      await tester.runAsync(() => controller.post());
      controller.replyComposer.text = 'Original reply';
      await tester.runAsync(() => controller.post(reply: true));
      final root = controller.threads.single;
      final locale = Locale(labels.$1);
      await tester.pumpWidget(harness(list: true, dark: true, locale: locale));
      await tester.pumpAndSettle();
      expect(find.text(labels.$2), findsOneWidget);
      expect(find.text(labels.$3), findsOneWidget);
      expect(find.text('Comment actions · 한국어 · 日本語'), findsOneWidget);
      controller.replyComposer.text = 'Another original reply';
      await tester.runAsync(() => controller.post(reply: true));
      await tester.pumpAndSettle();
      expect(find.text(labels.$4), findsOneWidget);
      await tester.tap(find.byTooltip(labels.$5));
      await tester.pumpAndSettle();
      expect(find.text(labels.$6), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ProjectCommentAvatar).first);
      await tester.pumpAndSettle();
      expect(find.text(labels.$7), findsOneWidget);
      expect(find.text('Max'), findsOneWidget);
      await tester.tap(find.text(labels.$8));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('comment_delete_${root.messages.first.id}')));
      await tester.pumpAndSettle();
      expect(find.text(labels.$9), findsOneWidget);
      await tester.tap(find.text(labels.$10));
      await tester.pumpAndSettle();
      expect(controller.threads.single.messages, hasLength(3));
      controller.publicationHandoffPending();
      await tester.pumpAndSettle();
      expect(find.text(controller.statusMessage),
          labels.$1 == 'en' ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
      await capture(tester, 'localized-comments-${labels.$1}');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'visible trash targets one message and preserves replies and drafts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(402, 874);
      addTearDown(tester.view.reset);
      place();
      controller.composer.text = 'Root comment';
      await tester.runAsync(() => controller.post());
      controller.replyComposer.text = 'Keep this reply 한국어';
      await tester.runAsync(() => controller.post(reply: true));
      final root = controller.threads.single;
      final reply = root.messages.last;
      controller.composer.text = 'Private main draft';
      controller.replyComposer.text = 'Private reply draft';
      await tester.runAsync(controller.flushDrafts);
      for (final (locale, label) in [
        (const Locale('en'), 'Delete comment'),
        (const Locale('ko'), '댓글 삭제'),
        (const Locale('ja'), 'コメントを削除'),
      ]) {
        await tester.pumpWidget(
          harness(card: true, locale: locale, onAskAI: (_, __) {}),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip(label), findsNWidgets(2));
      }
      await tester.pumpWidget(harness(card: true, onAskAI: (_, __) {}));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => precacheImage(
          const ResizeImage(
            AssetImage(ProjectCommentStyle.assistanceAsset),
            width: 160,
          ),
          tester.element(find.byType(ProjectCommentThreadCard)),
        ),
      );
      await tester.pumpAndSettle();
      final rootTrash = find.byKey(
        ValueKey('comment_delete_${root.messages.first.id}'),
      );
      final replyTrash = find.byKey(ValueKey('comment_delete_${reply.id}'));
      expect(rootTrash, findsOneWidget);
      expect(replyTrash, findsOneWidget);
      await capture(tester, 'phone-thread-full-actions');
      await tester.tap(rootTrash);
      await tester.pumpAndSettle();
      expect(find.text('Delete comment?'), findsOneWidget);
      expect(
        find.text('Replies will remain in the discussion.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(controller.threads.single.messages.first.isDeleted, false);
      await tester.tap(rootTrash);
      await tester.pumpAndSettle();
      Future<void> confirmDelete() => tester.runAsync(() async {
        await tester.tap(find.text('Delete'));
        for (var attempt = 0; attempt < 100 && controller.posting; attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await confirmDelete();
      await tester.pumpAndSettle();
      expect(controller.threads.single.messages.first.isDeleted, true);
      expect(
        controller.threads.single.messages.last.originalText,
        'Keep this reply 한국어',
      );
      expect(rootTrash, findsNothing);
      expect(replyTrash, findsOneWidget);
      expect(controller.composer.text, 'Private main draft');
      expect(controller.replyComposer.text, 'Private reply draft');
      await tester.tap(replyTrash);
      await tester.pumpAndSettle();
      await confirmDelete();
      await tester.pumpAndSettle();
      expect(controller.threads, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.runAsync(controller.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final role in ['owner', 'editor', 'viewer']) {
    testWidgets('shared $role trash follows authenticated message permissions', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final auth = downloadAuth()
        ..debugPrimeSession(user: downloadUser(role), tokens: downloadTokens());
      final entries = cloudCommentEntries();
      (entries.last['message'] as Map)['authorRef'] = 'other-member';
      (entries.first['thread'] as Map)['creator'] = 'other-member';
      for (final (id, author, deleted) in [
        ('own-reply', role, false),
        ('foreign-reply', 'another-member', false),
        ('deleted-reply', role, true),
      ]) {
        entries.add({
          'kind': 'message',
          'thread_id': entries.first['thread']['id'],
          'message': {
            ...commentMessageJson(id: id, text: deleted ? '' : '$id 한국어'),
            'version': 1,
            'authorRef': author,
            'provenance': 'serverVerified',
            if (deleted) 'deletedAtUtc': commentCreatedAt,
          },
        });
      }
      final page = cloudCommentPage(
        binding: cloudCommentBinding(account: role, scope: 'shared'),
        entries: entries,
      );
      page['author_profiles'] = {
        role: {
          'displayName': 'Current member',
          'username': 'mixroomdevtest2',
          'accessLabel': {
            'owner': 'Owner',
            'editor': 'Editor',
            'viewer': 'Viewer',
          }[role],
        },
        'other-member': {'displayName': 'Max', 'accessLabel': 'Viewer'},
        'another-member': {'displayName': 'Eunji', 'accessLabel': 'Editor'},
      };
      (page['capabilities'] as Map)['canModerateComments'] = role == 'owner';
      (page['capabilities'] as Map)['canImportComments'] = role == 'owner';
      final client = DownloadTestClient((request) {
        expect(request.method, 'GET');
        return downloadJson(page);
      });
      final service = ProjectCommentsService(
        baseUrl: 'https://api.test/prod',
        enabled: true,
        createThreadsEnabled: true,
        repliesEnabled: true,
        resolutionEnabled: true,
        messageChangesEnabled: true,
        httpClient: client,
      );
      final reader = ProjectCommentsCloudReader(
        library: directory,
        operation: CloudDownloadOperation(auth),
        target: CloudProjectCommentsTarget.fromProject(
          {
            'cloudProjectId': 'cp-1',
            'cloudGroupId': 'cp-1',
            'cloudAccountId': role,
          },
          accountId: role,
          access: role == 'owner'
              ? null
              : DawProjectAccessContext.fromAuthorization(
                  auth: auth,
                  ownerDisplayName: 'Owner',
                  authorization: {
                    'project_id': 'cp-1',
                    'group_id': 'cp-1',
                    'owner_user_id': 'owner',
                    'role': role,
                    'revision': 1,
                    'member_kind': 'original',
                  },
                ),
        ),
        service: service,
      );
      final cloud = ProjectCommentsController(
        directory: Directory('${directory.path}/working'),
        authorRef: role,
        authorDisplaySnapshot: {'displayName': role},
        originalLanguage: 'en',
        enabled: true,
        cloudReader: reader,
      );
      try {
        await tester.runAsync(cloud.load);
        expect(cloud.lastError, isNull);
        expect(cloud.threads, hasLength(1));
        final thread = cloud.threads.single;
        final before = jsonEncode(cloud.document.toJson());
        cloud.openThread(thread.id);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 352,
                  child: AnimatedBuilder(
                    animation: cloud,
                    builder: (_, __) => ProjectCommentThreadCard(
                      controller: cloud,
                      replyFocus: replyFocus,
                      location: 'Drums · 0:04.500',
                      onClose: cloud.closeSurface,
                      onAskAI: (_, __) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final ownHeader = tester.widget<Text>(
          find.byKey(const ValueKey('comment_author_own-reply')),
        );
        expect(
          ownHeader.data,
          'mixroomdevtest2 | ${{'owner': 'Owner', 'editor': 'Editor', 'viewer': 'Viewer'}[role]}',
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  ValueKey('comment_author_${thread.messages.first.id}'),
                ),
              )
              .data,
          'Max | Viewer',
        );
        expect(
          find.byKey(const ValueKey('comment_metadata_own-reply')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('comment_delete_${thread.messages.first.id}')),
          role == 'owner' ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('comment_delete_foreign-reply')),
          role == 'owner' ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('comment_delete_deleted-reply')),
          findsNothing,
        );
        final own = find.byKey(const ValueKey('comment_delete_own-reply'));
        expect(own, findsOneWidget);
        await tester.tap(own);
        await tester.pumpAndSettle();
        expect(find.text('Delete comment?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(jsonEncode(cloud.document.toJson()), before);
        expect(
          client.requests.every((request) => request.method == 'GET'),
          true,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(cloud.flushDrafts);
        cloud.dispose();
        reader.dispose();
        service.close();
        auth.dispose();
      }
    });
  }

  testWidgets(
    'compact replies use usernames, tight headers and a contrasting send action',
    (tester) async {
      await controller.flushDrafts();
      controller.dispose();
      var username = 'mixroomdevtest2';
      controller = ProjectCommentsController(
        directory: directory,
        authorRef: 'local-author-1',
        authorDisplaySnapshot: const {'displayName': 'Email-derived name'},
        currentAuthorProfile: () => {
          'displayName': 'Email-derived name',
          'username': username,
        },
        originalLanguage: 'en', enabled: true,
      );
      await tester.runAsync(controller.load);
      place();
      controller.composer.text = 'Make this louder';
      await tester.runAsync(() => controller.post());
      controller.replyComposer.text = 'Okay dude';
      await tester.runAsync(() => controller.post(reply: true));
      final reply = controller.threads.single.messages.last;
      controller.replyComposer.text = 'A visible reply action';
      await tester.pumpWidget(harness(card: true, onAskAI: (_, __) {}));
      await tester.pumpAndSettle();
      final header = find.byKey(ValueKey('comment_author_${reply.id}'));
      expect(tester.widget<Text>(header).data, 'mixroomdevtest2 | Local author');
      final gap = tester.getRect(find.text('Okay dude')).top - tester.getRect(header).bottom;
      expect(gap, 2, reason: 'Keep a small deliberate gap without adding empty action-row space.');
      final send = find.byKey(const Key('project_comment_reply_send'));
      final sendButton = tester.widget<IconButton>(send);
      expect(sendButton.color, ProjectCommentStyle.blue);
      expect(sendButton.onPressed, isNotNull);
      await capture(tester, 'compact-username-reply-send');
      await tester.runAsync(() async {
        await tester.tap(send);
        await controller.flushDrafts();
      });
      await tester.pumpAndSettle();
      expect(find.text('A visible reply action'), findsOneWidget);
      expect(send, findsNothing);
      username = '   ';
      await tester.pumpWidget(harness(card: true));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(header).data, 'Email-derived name | Local author');
      expect(tester.takeException(), isNull);
      await tester.runAsync(controller.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'author headers keep real labels and metadata readable with long localized names',
    (tester) async {
      await controller.flushDrafts();
      controller.dispose();
      const name = '김민수 · Haruka Yamamoto · Studio Producer';
      controller = ProjectCommentsController(
        directory: directory,
        authorRef: 'local-author-1',
        authorDisplaySnapshot: const {'displayName': 'Max'},
        currentAuthorProfile: () => {
          'displayName': name,
          'accessLabel': 'Owner',
        },
        originalLanguage: 'ko',
        enabled: true,
      );
      await tester.runAsync(controller.load);
      place();
      controller.composer.text = 'Drums 🎵';
      await tester.runAsync(() => controller.post());
      final root = controller.threads.single.messages.first;
      final before = jsonEncode(controller.document.toJson());
      for (final layout in [
        (320.0, 'ko', '로컬 작성자'),
        (402.0, 'en', 'Local author'),
        (768.0, 'ja', 'ローカルの作成者'),
        (1387.0, 'ja', 'ローカルの作成者'),
      ]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(layout.$1, 874);
        await tester.pumpWidget(
          harness(
            card: true,
            onAskAI: (_, __) {},
            locale: Locale(layout.$2),
            scale: 2,
          ),
        );
        await tester.pumpAndSettle();
        final header = find.byKey(ValueKey('comment_author_${root.id}'));
        final cardBounds = tester.getRect(
          find.byType(ProjectCommentThreadCard),
        );
        expect(cardBounds.left, greaterThanOrEqualTo(0));
        expect(cardBounds.right, lessThanOrEqualTo(layout.$1));
        expect(
          tester.widget<Text>(header).data,
          '$name | ${layout.$3}',
          reason: 'A profile field cannot invent local project access',
        );
        final metadata = find.byKey(ValueKey('comment_metadata_${root.id}'));
        expect(tester.widget<Text>(metadata).data, isNotEmpty);
        expect(
          tester.getRect(header).bottom,
          lessThanOrEqualTo(tester.getRect(find.text('Drums 🎵')).top),
        );
        expect(
          tester.getRect(find.text('Drums 🎵')).bottom,
          lessThanOrEqualTo(tester.getRect(metadata).top),
        );
        expect(tester.takeException(), isNull);
        await capture(
          tester,
          'author-header-${layout.$1.toInt()}-${layout.$2}',
        );
      }
      expect(jsonEncode(controller.document.toJson()), before);
      expect(root.authorDisplaySnapshot['displayName'], 'Max');
      addTearDown(tester.view.reset);
      await tester.runAsync(controller.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('avatar accessibility action opens its read-only profile', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ProjectCommentAvatar(
              author: {
                'displayName': 'Max',
                'username': 'max',
                'accessLabel': 'Viewer',
              },
            ),
          ),
        ),
      );
      final node = tester.getSemantics(find.byType(ProjectCommentAvatar));
      expect(node.getSemanticsData().hasAction(ui.SemanticsAction.tap), isTrue);
      tester.binding.performSemanticsAction(
        ui.SemanticsActionEvent(
          type: ui.SemanticsAction.tap,
          viewId: tester.view.viewId,
          nodeId: node.id,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('@max'), findsOneWidget);
      expect(find.text('Viewer'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      var customTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProjectCommentAvatar(
              author: const {'displayName': 'Custom'},
              onTap: () => customTaps++,
            ),
          ),
        ),
      );
      final custom = tester.getSemantics(find.byType(ProjectCommentAvatar));
      tester.binding.performSemanticsAction(
        ui.SemanticsActionEvent(
          type: ui.SemanticsAction.tap,
          viewId: tester.view.viewId,
          nodeId: custom.id,
        ),
      );
      await tester.pumpAndSettle();
      expect(customTaps, 1);
      expect(find.text('Close'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('unknown historical author fields use a safe avatar fallback', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ProjectCommentAvatar(
            author: {'displayName': 7, 'avatarUrl': false},
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Local user'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('overlapping pins let the user choose either discussion', (
    tester,
  ) async {
    for (final text in ['First discussion', 'Second discussion']) {
      place();
      controller.composer.text = text;
      await tester.runAsync(() => controller.post());
    }
    await tester.runAsync(() async {
      controller.closeSurface();
      await controller.flushDrafts();
    });
    controller.selectedThreadId = null;
    final pins = controller.threads
        .map(
          (thread) => CommentPinPlacement(
            id: thread.id,
            position: const Offset(160, 100),
            laneHeight: 94,
            author: thread.messages.first.authorDisplaySnapshot,
          ),
        )
        .toList();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedBuilder(
            animation: controller,
            builder: (_, __) => ProjectCommentsTimelineOverlay(
              controller: controller,
              pins: pins,
              replyFocus: replyFocus,
              location: 'Drums · 0:04.500',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final pin = find.byKey(ValueKey('comment_pin_${pins.last.id}'));
    await tester.tapAt(tester.getBottomLeft(pin) + const Offset(20, -15));
    await tester.pumpAndSettle();
    expect(find.text('First discussion'), findsOneWidget);
    expect(find.text('Second discussion'), findsOneWidget);
    await tester.tap(find.text('First discussion'));
    await tester.pumpAndSettle();
    expect(controller.selectedThreadId, pins.first.id);
    expect(controller.surface, CommentSurface.thread);
    expect(tester.takeException(), isNull);
    await tester.runAsync(controller.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('compact thread reply, resolve and reopen are functional', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 874);
    addTearDown(tester.view.reset);
    place();
    controller.composer.text = 'How about we make the drums hit harder?';
    await tester.runAsync(() => controller.post());
    await tester.pumpWidget(harness(card: true));
    await tester.pumpAndSettle();
    final textRect = tester.getRect(
      find.text('How about we make the drums hit harder?'),
    );
    final cardRect = tester.getRect(find.byType(ProjectCommentThreadCard));
    final replyRect = tester.getRect(
      find.byKey(const Key('project_comment_reply')),
    );
    expect(cardRect.contains(textRect.topLeft), true);
    expect(textRect.bottom, lessThan(replyRect.top));
    expect(
      tester.takeException(),
      isNull,
      reason: 'The new trash action must allow wrapping without overlapping the reply.',
    );
    await capture(tester, 'phone-thread');
    await tester.enterText(
      find.byKey(const Key('project_comment_reply')),
      '좋아요 🎵',
    );
    await tester.runAsync(() => controller.post(reply: true));
    await tester.pumpAndSettle();
    expect(find.text('좋아요 🎵'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Resolve comment'));
      await controller.flushDrafts();
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project_comment_reply')), findsNothing);
    final resolve = tester.widget<SvgPicture>(find.descendant(
      of: find.byTooltip('Reopen comment'), matching: find.byType(SvgPicture)));
    expect(resolve.width, 16);
    expect(resolve.colorFilter, const ColorFilter.mode(Color(0xFF0082FF), BlendMode.srcIn));
    await capture(tester, 'phone-thread-resolved-blue');
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Reopen comment'));
      await controller.flushDrafts();
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project_comment_reply')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(controller.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final dark in [false, true]) {
    testWidgets(
      '${dark ? 'landscape' : 'phone'} list renders real rows and opens a thread',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = dark
            ? const Size(1387, 969)
            : const Size(402, 874);
        addTearDown(tester.view.reset);
        for (final text in [
          'How about we make the drums hit harder?',
          'I want the guitar track to loop from here.',
          'Let’s have some reverbs at the end.',
          'Yes I also agree with Samuel.',
          'I think we could sample this part from here',
          'to here.',
        ]) {
          place();
          controller.composer.text = text;
          await tester.runAsync(() => controller.post());
        }
        controller.showList();
        await tester.pumpWidget(
          harness(list: true, dark: dark, onAskAI: (_, __) {}),
        );
        await tester.pumpAndSettle();
        await capture(tester, dark ? 'landscape-list' : 'phone-list');
        expect(find.text('All Comments'), findsOneWidget);
        if (dark) {
          expect(
            tester.getTopLeft(find.byType(ProjectCommentAvatar).first).dx -
                tester.getTopLeft(find.byType(ProjectCommentsList)).dx,
            10,
          );
        }
        await tester.tap(find.byTooltip('Filter comments'));
        await tester.pumpAndSettle();
        expect(find.byType(EditorPopupSurface), findsOneWidget);
        expect(tester.widget<CheckedPopupMenuItem<String>>(
          find.widgetWithText(CheckedPopupMenuItem<String>, 'Unresolved')).checked, true);
        await capture(tester, dark ? 'landscape-filter-open' : 'phone-filter-open');
        await tester.tap(find.text('Resolved'));
        await tester.pumpAndSettle();
        expect(find.text('No comments here yet.'), findsOneWidget);
        await capture(tester, dark ? 'landscape-empty' : 'phone-empty');
        await tester.tap(find.byTooltip('Filter comments'));
        await tester.pumpAndSettle();
        expect(tester.widget<CheckedPopupMenuItem<String>>(
          find.widgetWithText(CheckedPopupMenuItem<String>, 'Resolved')).checked, true);
        await capture(tester, dark ? 'landscape-filter-resolved' : 'phone-filter-resolved');
        await tester.tap(find.text('All').last);
        await tester.pumpAndSettle();
        expect(find.text('No comments here yet.'), findsNothing);
        expect(
          find.text('How about we make the drums hit harder?'),
          findsOneWidget,
        );
        await tester.tap(find.text('How about we make the drums hit harder?'));
        await tester.pump();
        expect(controller.surface, CommentSurface.listAndThread);
        expect(tester.takeException(), isNull);
        await tester.runAsync(controller.flushDrafts);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('wide sidebar shows a posted thread without opening the list surface',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1387, 969);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(harness(list: true, dark: true, coordinatedSurfaces: true));
      place();
      controller.composer.text = 'Keep this new comment in the sidebar';
      await tester.runAsync(() => controller.post());
      await tester.pumpAndSettle();
      final id = controller.threads.single.id;
      final row = find.byKey(ValueKey('comment_list_thread_$id'));
      expect(controller.surface, CommentSurface.thread);
      expect(find.byType(ProjectCommentThreadCard), findsOneWidget);
      expect(row, findsOneWidget);
      await capture(tester, 'wide-posted-thread-sidebar');

      await tester.runAsync(() async {
        controller.closeThread(keepList: true);
        await controller.flushDrafts();
      });
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
      await tester.runAsync(() async {
        place();
        controller.composer.text = 'Private unposted draft';
        await controller.flushDrafts();
      });
      await tester.pumpAndSettle();
      expect(controller.surface, CommentSurface.none);
      expect(row, findsOneWidget);
      expect(controller.threads.length, 1);
      expect(controller.composer.text, 'Private unposted draft');
      await capture(tester, 'wide-draft-retains-sidebar');
      await tester.pumpWidget(const SizedBox.shrink());
    });

  testWidgets('wide sidebar All filter shows rows while the selected thread stays open',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1387, 969);
      addTearDown(tester.view.reset);
      place();
      controller.composer.text = 'Resolved discussion';
      await tester.runAsync(() => controller.post());
      final resolved = controller.threads.single.id;
      await tester.runAsync(() => controller.setResolved(resolved, true));
      place();
      controller.composer.text = 'New unresolved discussion';
      await tester.runAsync(() => controller.post());
      final open = controller.threads.last.id;
      final document = jsonEncode(controller.document.toJson());
      await tester.pumpWidget(harness(list: true, dark: true, coordinatedSurfaces: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Filter comments'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'All'));
      await tester.pumpAndSettle();
      for (final id in [resolved, open]) {
        expect(find.byKey(ValueKey('comment_list_thread_$id')), findsOneWidget);
      }
      expect(controller.surface, CommentSurface.thread);
      expect(controller.selectedThreadId, open);
      expect(find.byType(ProjectCommentThreadCard), findsOneWidget);
      expect(jsonEncode(controller.document.toJson()), document);
      await capture(tester, 'wide-all-filter-with-thread');
      await tester.runAsync(controller.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
    });

  for (final wide in [true, false]) {
    testWidgets(
      '${wide ? 'wide' : 'phone'} list-to-thread switching retains drafts and close behavior',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = wide
            ? const Size(1387, 969)
            : const Size(402, 874);
        addTearDown(tester.view.reset);
        for (final text in ['First discussion', '두 번째 댓글']) {
          place();
          controller.composer.text = text;
          await tester.runAsync(() => controller.post());
        }
        final first = controller.threads.first.id,
            second = controller.threads.last.id;
        final discussion = jsonEncode(controller.document.toJson());
        Finder rowText(String id) => find.descendant(
          of: find.byKey(ValueKey('comment_list_thread_$id')),
          matching: find.text(controller.threads.firstWhere((t) => t.id == id).messages.first.originalText),
        );
        place();
        controller.composer.text = 'Private main draft';
        controller.showList();
        await tester.runAsync(controller.flushDrafts);
        await tester.pumpWidget(
          harness(
            list: true,
            dark: wide,
            coordinatedSurfaces: true,
            onAskAI: (_, __) {},
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('comment_metadata_${controller.threads.first.messages.first.id}')), findsNothing);
        expect(find.text('Drums · 0:04.500'), findsNothing);
        await tester.tap(rowText(first));
        await tester.pumpAndSettle();
        expect(find.byType(ProjectCommentThreadCard), findsOneWidget);
        expect(
          find.byType(ProjectCommentsList),
          wide ? findsOneWidget : findsNothing,
        );
        if (wide) {
          expect(
            find.byKey(ValueKey('comment_list_thread_$second')),
            findsOneWidget,
          );
          expect(
            tester.getRect(find.byType(ProjectCommentThreadCard)).right,
            lessThanOrEqualTo(
              tester.getRect(find.byType(ProjectCommentsList)).left,
            ),
          );
        }
        await tester.enterText(
          find.byKey(const Key('project_comment_reply')),
          'First private reply',
        );
        await tester.runAsync(controller.flushDrafts);
        if (wide) {
          await tester.tap(rowText(second));
          await tester.pump();
          expect(controller.replyComposer.text, isEmpty);
          await tester.enterText(
            find.byKey(const Key('project_comment_reply')),
            '두 번째 비공개 답장',
          );
          await tester.runAsync(controller.flushDrafts);
          await capture(tester, 'wide-list-and-thread');
        }
        // Escape in the actual reply field uses the same close path as the X.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(ProjectCommentThreadCard), findsNothing);
        expect(
          controller.surface,
          wide ? CommentSurface.list : CommentSurface.none,
        );
        if (!wide) {
          await tester.tap(find.byTooltip('All Comments'));
          await tester.pumpAndSettle();
        }
        await tester.tap(rowText(first));
        await tester.pumpAndSettle();
        expect(controller.replyComposer.text, 'First private reply');
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(
          controller.surface,
          wide ? CommentSurface.list : CommentSurface.none,
        );
        expect(controller.composer.text, 'Private main draft');
        expect(jsonEncode(controller.document.toJson()), discussion);
        if (wide) {
          await capture(tester, 'wide-list-after-close');
          // Rotation keeps the chosen conversation, without stacking the phone list over it.
          await tester.tap(rowText(second));
          await tester.pumpAndSettle();
          tester.view.physicalSize = const Size(402, 874);
          await tester.pumpWidget(
            harness(list: true, coordinatedSurfaces: true),
          );
          await tester.pumpAndSettle();
          expect(find.byType(ProjectCommentsList), findsNothing);
          expect(find.byType(ProjectCommentThreadCard), findsOneWidget);
          expect(controller.replyComposer.text, '두 번째 비공개 답장');
          await capture(tester, 'phone-after-resize');
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
          expect(controller.surface, CommentSurface.none);
        }
        expect(tester.takeException(), isNull);
        await tester.runAsync(controller.flushDrafts);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'wide list keeps its filter and scroll position with a resolved conversation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1387, 969);
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await const ProjectCommentsStore().update(
          directory,
          (_) => ProjectCommentsState(
            document: ProjectCommentsDocument(
              documentId: controller.document.documentId,
              threads: [
                for (var i = 0; i < 20; i++)
                  ProjectCommentThread.fromJson({
                    ...commentThreadJson(id: 'scroll-$i'),
                    if (i == 10) ...{
                      'status': 'resolved',
                      'resolvedBy': 'local-author-1',
                      'resolvedAtUtc': commentCreatedAt,
                    },
                    'anchor': TimelineCommentAnchor(
                      timeUs: i * 1000000,
                      laneRef: 'lane-1',
                    ).toJson(),
                    'creationContext': {
                      ...Map<String, Object?>.from(
                        commentThreadJson()['creationContext'] as Map,
                      ),
                      'timeUs': i * 1000000,
                    },
                  }),
              ],
            ),
          ),
        );
        await controller.load();
      });
      controller.showList();
      await tester.pumpWidget(
        harness(list: true, dark: true, coordinatedSurfaces: true),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Filter comments'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All').last);
      await tester.pumpAndSettle();
      final list = find.byType(ProjectCommentsList);
      final scroll = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );
      final chosen = find.byKey(
        const ValueKey('comment_list_thread_scroll-10'),
      );
      await tester.scrollUntilVisible(chosen, 160, scrollable: scroll);
      await tester.pumpAndSettle();
      final position = tester.state<ScrollableState>(scroll).position;
      final before = position.pixels;
      expect(before, greaterThan(0));
      await tester.tap(find.descendant(of: chosen,
        matching: find.byKey(const ValueKey('comment_author_scroll-10-root'))));
      await tester.pumpAndSettle();
      expect(find.byType(ProjectCommentThreadCard), findsOneWidget);
      expect(find.byKey(const Key('project_comment_reply')), findsNothing);
      expect(
        chosen,
        findsOneWidget,
        reason: 'The All filter must still include the resolved thread',
      );
      expect(position.pixels, before);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(controller.surface, CommentSurface.list);
      expect(position.pixels, before);
      expect(chosen, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.runAsync(controller.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  Future<void> loadLongThreads(WidgetTester tester) async {
    await tester.runAsync(() async {
      await const ProjectCommentsStore().update(directory, (_) => ProjectCommentsState(
        document: ProjectCommentsDocument(documentId: controller.document.documentId,
          threads: [for (final id in ['long-a', 'long-b']) ProjectCommentThread.fromJson({
            ...commentThreadJson(id: id),
            'messages': [for (var i = 0; i < 20; i++)
              commentMessageJson(id: '$id-$i', text: '$id message $i: keep this musical context readable.')],
          })]),
      ));
      await controller.load();
    });
    controller.openThread('long-a');
  }

  testWidgets('a posted reply is revealed in a long discussion', (tester) async {
    await loadLongThreads(tester);
    await tester.pumpWidget(harness(card: true));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('project_comment_reply')), 'My newest reply');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Post reply'));
      await controller.flushDrafts();
    });
    await tester.pumpAndSettle();
    expect(controller.threads.first.messages.last.originalText, 'My newest reply');
    await capture(tester, 'long-thread-after-post');
    expect(find.text('My newest reply').hitTestable(), findsOneWidget,
      reason: 'A successful post must reveal the reply rather than leaving it below the viewport.');
    await tester.runAsync(controller.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('switching long discussions starts at the chosen root', (tester) async {
    await loadLongThreads(tester);
    await tester.pumpWidget(harness(card: true));
    await tester.pumpAndSettle();
    final scroll = find.descendant(of: find.byType(ProjectCommentThreadCard), matching: find.byType(Scrollable)).first;
    await tester.drag(scroll, const Offset(0, -350));
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(scroll).position.pixels, greaterThan(0));
    controller.openThread('long-b');
    await tester.pumpAndSettle();
    await capture(tester, 'long-thread-after-switch');
    expect(tester.state<ScrollableState>(scroll).position.pixels, 0,
      reason: 'Another discussion must not inherit the previous discussion scroll offset.');
    expect(find.text('long-b message 0: keep this musical context readable.').hitTestable(), findsOneWidget);
    await tester.runAsync(controller.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('long Korean comments and large text remain scrollable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 874);
    addTearDown(tester.view.reset);
    place();
    controller.composer.text = '이 부분의 드럼과 기타 소리를 조절해주세요. ' * 15;
    await tester.runAsync(() => controller.post());
    await tester.pumpWidget(harness(card: true, scale: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final scrollable = find
        .descendant(
          of: find.byType(ProjectCommentThreadCard),
          matching: find.byType(Scrollable),
        )
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.drag(scrollable, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    await capture(tester, 'phone-thread-large-text');
    await tester.runAsync(controller.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('narrow large-text composers keep localized actions readable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await const ProjectCommentsStore().update(
        directory,
        (_) => ProjectCommentsState(
          document: ProjectCommentsDocument(
            documentId: commentDocumentId,
            threads: List.generate(1000, (i) => commentThread(id: 'thread-$i')),
          ),
        ),
      );
      await controller.load();
    });
    place();
    controller.composer.text = '이 부분을 조절해주세요';
    await tester.runAsync(controller.flushDrafts);
    for (final locale in [
      const Locale('en'),
      const Locale('ko'),
      const Locale('ja'),
    ]) {
      await tester.pumpWidget(harness(scale: 2, locale: locale));
      await tester.pumpAndSettle();
      final label = find.byKey(const Key('project_comment_count'));
      expect(label, findsOneWidget);
      expect(tester.widget<Text>(label).data, '1000');
      final text = tester.renderObject<RenderParagraph>(label);
      expect(text.didExceedMaxLines, false);
      final labelWidget = tester.widget<Text>(label);
      final natural = TextPainter(
        text: TextSpan(text: labelWidget.data, style: labelWidget.style),
        textDirection: TextDirection.ltr,
        textScaler: const TextScaler.linear(2),
      )..layout();
      expect(text.size.width, greaterThanOrEqualTo(natural.width));
      natural.dispose();
      expect(tester.takeException(), isNull);
    }
    await capture(tester, 'narrow-japanese-composer');
    await tester.runAsync(controller.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'thread cards stay inside phone and tablet edges above the keyboard',
    (tester) async {
      place();
      controller.composer.text = 'How about we make the drums hit harder?';
      await tester.runAsync(() => controller.post());
      for (final (size, keyboard, scale, point) in [
        (const Size(320, 640), 0.0, 1.0, const Offset(12, 420)),
        (const Size(402, 874), 316.0, 1.0, const Offset(390, 450)),
        (const Size(320, 640), 300.0, 2.0, const Offset(310, 400)),
        (const Size(1387, 969), 491.0, 1.0, const Offset(1100, 246)),
        (const Size(1728, 1117), 0.0, 1.0, const Offset(1700, 246)),
      ]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                viewInsets: EdgeInsets.only(bottom: keyboard),
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              body: ProjectCommentsTimelineOverlay(
                controller: controller,
                onAskAI: (_, __) {},
                rightInset: size.width >= 1000 ? 32 : 0,
                pins: [
                  CommentPinPlacement(
                    id: controller.threads.single.id,
                    position: point,
                    laneHeight: 94,
                    author: controller.authorDisplaySnapshot,
                  ),
                ],
                replyFocus: replyFocus,
                location: 'Drums · 0:04.500',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final rect = tester.getRect(find.byType(ProjectCommentThreadCard));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(
          rect.right,
          lessThanOrEqualTo(size.width - (size.width >= 1000 ? 32 : 0)),
        );
        expect(rect.bottom, lessThanOrEqualTo(size.height - keyboard - 72));
        if (point.dx > rect.right) {
          expect(find.byKey(ValueKey('comment_pin_${controller.threads.single.id}')), findsOneWidget,
            reason: 'A clamped bubble must keep its outlying location pin visible');
        }
        expect(tester.takeException(), isNull);
      }
      tester.view.reset();
      await tester.runAsync(controller.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('comment dialogs and menus use the existing app surfaces', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 874);
    addTearDown(tester.view.reset);
    place();
    controller.composer.text = 'How about we make the drums hit harder?';
    await tester.runAsync(() => controller.post());
    await tester.pumpWidget(harness(card: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ProjectCommentAvatar).first);
    await tester.pumpAndSettle();
    await capture(tester, 'profile-preview');
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Close').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Comment actions'));
    await tester.pumpAndSettle();
    expect(find.byType(EditorPopupSurface), findsOneWidget);
    await capture(tester, 'comment-actions');
    await tester.runAsync(() => tester.tap(find.text('Edit')));
    await tester.pumpAndSettle();
    await capture(tester, 'edit-comment');
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Comment actions'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => tester.tap(find.text('Delete')));
    await tester.pumpAndSettle();
    await capture(tester, 'delete-comment');
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Comment help'));
    await tester.pumpAndSettle();
    await capture(tester, 'comment-help');
    await tester.tap(find.text('Close').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.runAsync(controller.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'phone header report action is independent of filtering and deletion',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(402, 874);
      addTearDown(tester.view.reset);
      place();
      controller.composer.text = 'Header target';
      await tester.runAsync(() => controller.post());
      controller.showList();
      var reports = 0;
      await tester.pumpWidget(
        harness(list: true, onReportIssue: () => reports++),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Report issue'));
      await tester.pump();
      expect(reports, 1);
      expect(find.byType(EditorPopupSurface), findsNothing);
      expect(
        tester.getCenter(find.byTooltip('Report issue')).dy,
        tester.getCenter(find.byTooltip('Delete selected comment')).dy,
      );
      expect(
        tester.getCenter(find.byTooltip('Report issue')).dx,
        lessThan(
          tester.getCenter(find.byTooltip('Delete selected comment')).dx,
        ),
      );
      await capture(tester, 'phone-header-report');
      await tester.tap(find.byTooltip('Delete selected comment'));
      await tester.pumpAndSettle();
      expect(find.text('Delete comment?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(controller.threads, hasLength(1));
      expect(reports, 1);
      await tester.runAsync(controller.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'failed edit persistence retains the dialog and replacement text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(402, 874);
      addTearDown(tester.view.reset);
      place();
      controller.composer.text = 'Original text';
      await tester.runAsync(() => controller.post());
      await tester.pumpWidget(harness(card: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Comment actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(EditorGlassAlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, 'Keep this replacement');
      await tester.runAsync(() async {
        await File('${directory.path}/comments.json').delete();
        await Directory('${directory.path}/comments.json').create();
        await tester.tap(find.text('Save'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(find.text('Edit comment'), findsOneWidget);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Keep this replacement',
      );
      expect(
        find.text(
          'Comments could not be saved. Your draft is kept. Try again.',
        ),
        findsOneWidget,
      );
      expect(
        controller.threads.single.messages.single.originalText,
        'Original text',
      );
      await capture(tester, 'phone-edit-save-failure');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.runAsync(
        () => Directory('${directory.path}/comments.json').delete(),
      );
      await tester.runAsync(controller.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final dark in [false, true]) {
    testWidgets(
      'moderation ${dark ? 'landscape' : 'phone'} menu keeps single deletion distinct from whole conversation',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = dark
            ? const Size(1387, 969)
            : const Size(402, 874);
        addTearDown(tester.view.reset);
        final historical = ProjectCommentThread.fromJson({
          ...commentThreadJson(),
          'creator': 'historical-other',
          'messages': [
            {
              ...commentMessageJson(id: 'root'),
              'authorRef': 'historical-other',
              'provenance': 'imported',
            },
            {
              ...commentMessageJson(id: 'reply', text: 'Keep this reply 한국어'),
              'authorRef': 'another-author',
            },
          ],
        });
        await tester.runAsync(() async {
          await const ProjectCommentsStore().update(
            directory,
            (_) => ProjectCommentsState(
              document: ProjectCommentsDocument(
                documentId: commentDocumentId,
                threads: [historical],
              ),
            ),
          );
          await controller.load();
        });
        controller.openThread(historical.id);
        await tester.pumpWidget(harness(list: dark, dark: dark, card: !dark));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Comment actions').first);
        await tester.pumpAndSettle();
        expect(find.text('Edit'), findsNothing);
        expect(find.text('Delete'), findsOneWidget);
        expect(find.text('Delete thread'), findsOneWidget);
        await capture(
          tester,
          dark ? 'landscape-moderation-menu' : 'phone-moderation-menu',
        );
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        expect(find.text('Delete comment?'), findsOneWidget);
        expect(
          find.text('Replies will remain in the discussion.'),
          findsOneWidget,
        );
        await tester.runAsync(() async {
          await tester.tap(find.text('Delete'));
          for (
            var attempt = 0;
            attempt < 100 && controller.posting;
            attempt++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();
        expect(controller.threads.single.messages.first.isDeleted, true);
        expect(
          controller.threads.single.messages.last.originalText,
          'Keep this reply 한국어',
        );
        expect(find.text('Comment deleted'), findsNothing);
        expect(find.text('Keep this reply 한국어'), findsOneWidget);
        await tester.tap(find.byTooltip('Comment actions').first);
        await tester.pumpAndSettle();
        expect(find.text('Delete'), findsOneWidget);
        await tester.tap(find.text('Delete thread'));
        await tester.pumpAndSettle();
        expect(find.text('Delete thread?'), findsOneWidget);
        expect(
          find.text('This will delete the comment and all replies.'),
          findsOneWidget,
        );
        await capture(
          tester,
          dark ? 'landscape-delete-thread' : 'phone-delete-thread',
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(controller.threads, hasLength(1));
        await tester.tap(find.byTooltip('Comment actions').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete thread'));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(find.text('Delete'));
          for (
            var attempt = 0;
            attempt < 100 && controller.posting;
            attempt++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();
        expect(controller.threads, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.runAsync(controller.flushDrafts);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
