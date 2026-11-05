import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/daw_pet_controller.dart';
import 'package:mixroom/widgets/daw_pet_companion.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader('Pretendard')
      ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'));
    await loader.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  testWidgets(
    'pet status follows replies, stays clear of chat and can be dragged',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1180, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final pet = DawPetController();
      addTearDown(pet.dispose);
      final chatKey = GlobalKey();
      final previewKey = GlobalKey();
      var opened = 0;
      var backgroundTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(
            backgroundColor: const Color(0xFF0A2438),
            body: RepaintBoundary(
              key: previewKey,
              child: ColoredBox(
                color: const Color(0xFF0A2438),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => backgroundTaps++,
                      ),
                    ),
                    Positioned(
                      left: 180,
                      top: 130,
                      width: 600,
                      height: 480,
                      child: Container(
                        key: chatKey,
                        color: const Color(0xFF1D405A),
                      ),
                    ),
                    Positioned.fill(
                      child: DawPetOverlay(
                        controller: pet,
                        obstacles: [chatKey],
                        insets: const EdgeInsets.fromLTRB(12, 80, 12, 80),
                        onOpenChat: () => opened++,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('daw_pet_avatar')), findsOneWidget);
      expect(find.byKey(const Key('daw_pet_bubble')), findsNothing);
      await tester.tapAt(const Offset(20, 20));
      expect(backgroundTaps, 1);

      pet.begin(1, 'Make the vocals a little brighter.');
      await tester.pumpAndSettle();
      expect(find.text('Thinking…'), findsOneWidget);
      final bubble = tester.getRect(find.byKey(const Key('daw_pet_bubble')));
      expect(bubble.overlaps(tester.getRect(find.byKey(chatKey))), isFalse);
      await tester.tap(find.byKey(const Key('daw_pet_avatar')));
      expect(opened, 1);
      final before = tester.getRect(find.byKey(const Key('daw_pet_avatar')));
      await tester.drag(
        find.byKey(const Key('daw_pet_avatar')),
        const Offset(0, -120),
      );
      await tester.pumpAndSettle();
      final after = tester.getRect(find.byKey(const Key('daw_pet_avatar')));
      expect(after.top, lessThan(before.top));

      pet.complete(
        1,
        text: 'Done! The vocals are brighter and sit clearly in the mix.',
        language: 'en',
      );
      await tester.pumpAndSettle();
      expect(find.text('Reply ready!'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Optional visual QA artifact; normal test runs do not write images.
      final previewDir = Platform.environment['DAW_PET_PREVIEW_DIR'];
      if (previewDir != null) {
        await tester.runAsync(() async {
          final boundary =
              previewKey.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final petBounds = tester.getRect(find.byType(DawPetCompanion));
          final layer = boundary.debugLayer! as OffsetLayer;
          final image = await layer.toImage(
            petBounds.inflate(16),
            pixelRatio: 3,
          );
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$previewDir/mixroom-pro128-pet.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      pet.dismiss();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('daw_pet_bubble')), findsNothing);
      pet.configure(enabled: false, readRepliesAloud: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('daw_pet_avatar')), findsNothing);
    },
  );

  testWidgets('long translated replies remain usable with large text', (
    tester,
  ) async {
    final pet = DawPetController();
    addTearDown(pet.dispose);
    pet.begin(1, '보컬을 더 또렷하게 해줘');
    pet.complete(1, text: '보컬을 더 또렷하게 조정했어요. ' * 100, language: 'ko');
    for (final scale in [1.0, 2.0]) {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          home: MediaQuery(
            data: MediaQueryData(
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 264,
                  height: 112 * scale + 100,
                  child: DawPetCompanion(
                    controller: pet,
                    showBubble: true,
                    onOpenChat: () {},
                    onDrag: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Open project chat'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
