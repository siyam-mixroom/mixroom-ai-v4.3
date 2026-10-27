import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_bottom_ui.dart';

String _between(String source, String start, String end) {
  final from = source.indexOf(start);
  expect(from, greaterThanOrEqualTo(0), reason: start);
  final to = source.indexOf(end, from + start.length);
  expect(to, greaterThan(from), reason: end);
  return source.substring(from, to);
}

void main() {
  late String editor;

  setUpAll(() {
    editor = File('lib/screens/audio_editor.dart').readAsStringSync();
  });

  test('playback is paced, recording keeps the full transport rate', () {
    final tick = _between(
      editor,
      '_transportTicker = Ticker((_) {',
      '_setGlobalAudioClock(_estimateTransportClockFromSample());',
    );
    expect(tick, contains('if (!_isPlaying) return;'));
    expect(tick, contains('if (!_isRecording && !_isMidiClipRecording) {'));
    expect(
      tick,
      contains('_transportFramePacer.holdAfterTick(_transportTicker!);'),
    );
    expect(
      editor,
      contains(
        '_transportFramePacer.release(_transportTicker);\n'
        '    _transportTicker?.dispose();',
      ),
    );
    expect(
      '_transportTicker?.stop()'.allMatches(editor),
      hasLength(1),
      reason: 'every stop goes through _stopTransportTicker, which drops the pace timer',
    );
    expect(editor, contains('_transportFramePacer.release(_transportTicker);'));
  });

  test('editor chrome glass shares one backdrop capture per bar', () {
    final dock = _between(
      editor,
      'Widget _buildBottomControlDock(double keyboardLift)',
      'Widget _buildBottomChatAndTransport(',
    );
    expect(dock, contains('BackdropGroup('));
    final topBar = _between(
      editor,
      'child: BackdropGroup(',
      '_buildTimelineHorizontalScrollbarOverlay',
    );
    expect(topBar, contains('_transportClock'));
    expect(topBar, contains('_buildTopBar('));
  });

  testWidgets(
    'grouped dock glass shares one backdrop key',
    (tester) async {
      await tester.runAsync(LightweightLiquidGlass.preWarm);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: BackdropGroup(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const EditorBottomGlassSurface(
                      child: SizedBox(width: 120, height: 48),
                    ),
                    const SizedBox(width: 10),
                    EditorBottomGlassControl(
                      label: 'Mix',
                      onTap: () {},
                      child: const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final keys = <BackdropKey?>[];
      void visit(Layer layer) {
        if (layer is BackdropFilterLayer) keys.add(layer.backdropKey);
        if (layer is ContainerLayer) {
          for (
            Layer? child = layer.firstChild;
            child != null;
            child = child.nextSibling
          ) {
            visit(child);
          }
        }
      }

      visit(tester.binding.renderViews.first.debugLayer!);
      expect(keys, hasLength(2));
      expect(keys.toSet(), hasLength(1));
      expect(keys.first, isNotNull);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'shared dock glass matches separate glass on phone, tablet and desktop',
    (tester) async {
      await tester.runAsync(LightweightLiquidGlass.preWarm);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Future<List<int>> shot({
        required bool grouped,
        required Brightness brightness,
        required Size size,
        required String name,
      }) async {
        Widget dock() => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const EditorBottomGlassSurface(
              child: SizedBox(
                width: 160,
                height: 48,
                child: Center(child: Text('0:12 / 3:40')),
              ),
            ),
            const SizedBox(width: 12),
            EditorBottomGlassControl(
              label: 'Mix',
              onTap: () {},
              child: const SizedBox.shrink(),
            ),
          ],
        );
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness, useMaterial3: true),
            home: Scaffold(
              backgroundColor: brightness == Brightness.dark
                  ? const Color(0xFF101014)
                  : const Color(0xFFE7EEF6),
              body: Center(
                child: RepaintBoundary(
                  key: const ValueKey('glass-shot'),
                  child: SizedBox(
                    width: size.width,
                    height: 140,
                    child: Stack(
                      children: [
                        const Positioned.fill(
                          child: CustomPaint(painter: _StripedBackdrop()),
                        ),
                        Center(
                          child: grouped
                              ? BackdropGroup(child: dock())
                              : dock(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('glass-shot')),
        );
        final bytes = (await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            return data!.buffer.asUint8List().toList();
          } finally {
            image.dispose();
          }
        }))!;
        final dir = Directory('build/playback_glass_preview');
        dir.createSync(recursive: true);
        File('${dir.path}/$name.png').writeAsBytesSync(bytes);
        expect(tester.takeException(), isNull);
        return bytes;
      }

      for (final brightness in [Brightness.light, Brightness.dark]) {
        for (final size in const [
          Size(390, 220),
          Size(1024, 220),
          Size(1440, 220),
        ]) {
          final label = '${brightness.name}_${size.width.toInt()}';
          final separate = await shot(
            grouped: false,
            brightness: brightness,
            size: size,
            name: '${label}_separate',
          );
          final shared = await shot(
            grouped: true,
            brightness: brightness,
            size: size,
            name: '${label}_shared',
          );
          expect(shared, orderedEquals(separate), reason: label);
        }
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );
}

class _StripedBackdrop extends CustomPainter {
  const _StripedBackdrop();

  @override
  void paint(Canvas canvas, Size size) {
    for (var x = 0.0; x < size.width; x += 16) {
      canvas.drawRect(
        Rect.fromLTWH(x, 0, 16, size.height),
        Paint()
          ..color = (x / 16).round().isEven
              ? const Color(0xFF1B6CB0)
              : const Color(0xFF071018),
      );
    }
  }

  @override
  bool shouldRepaint(_StripedBackdrop oldDelegate) => false;
}
