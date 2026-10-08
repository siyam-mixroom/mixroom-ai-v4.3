import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/editor_window_drag_exclusion.dart';

void main() {
  const channel = MethodChannel('mixroom/editor_window_controls');

  testWidgets(
    'shared round controls preserve geometry and protect upper clicks',
    (tester) async {
      final calls = <MethodCall>[];
      var taps = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            children: [
              Positioned(
                left: 120,
                top: 8,
                child: MixroomShellRoundButton(
                  key: const ValueKey('shared-back'),
                  icon: const Icon(Icons.arrow_back),
                  liquidGlass: true,
                  onTap: () => taps++,
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls.last.method, 'dragExclusions');
      expect(calls.last.arguments, [
        {'x': 120.0, 'y': 8.0, 'width': 48.0, 'height': 48.0},
      ]);
      expect(
        tester.getRect(find.byKey(const ValueKey('shared-back'))),
        const Rect.fromLTWH(120, 8, 48, 48),
      );
      await tester.tapAt(const Offset(144, 12));
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'reports transformed hit bounds, updates resize and clears on exit',
    (tester) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      });
      var taps = 0;
      Widget host(double x) => MaterialApp(
        home: Stack(
          children: [
            Positioned(
              left: x,
              top: 12,
              child: Transform.scale(
                scale: .5,
                alignment: Alignment.topLeft,
                child: EditorWindowDragExclusion(
                  child: SizedBox(
                    width: 96,
                    height: 96,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => taps++,
                      child: const Text('Settings'),
                    ),
                  ),
                ),
              ),
            ),
            const Positioned(
              left: 80,
              top: 80,
              child: EditorWindowDragExclusion(
                child: SizedBox(width: 50, height: 50),
              ),
            ),
          ],
        ),
      );
      await tester.pumpWidget(host(40));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'dragExclusions');
      expect(calls.last.arguments, [
        {'x': 40.0, 'y': 12.0, 'width': 48.0, 'height': 48.0},
      ]);
      await tester.tapAt(const Offset(60, 24));
      await tester.pumpAndSettle();
      expect(taps, 1);
      final before = calls.length;
      await tester.pumpWidget(host(40));
      await tester.pumpAndSettle();
      expect(
        calls.length,
        before,
        reason: 'No channel traffic for unchanged geometry',
      );
      await tester.pumpWidget(host(70));
      await tester.pumpAndSettle();
      expect((calls.last.arguments as List).single['x'], 70.0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(calls.last.arguments, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('non-macOS layouts do not publish native drag regions', (
    tester,
  ) async {
    var calls = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      _,
    ) async {
      calls++;
      return null;
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: EditorWindowDragExclusion(
          child: SizedBox(width: 48, height: 48),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  if (Platform.isMacOS) {
    test('native automatic dragging stays disabled and only empty presses start a drag', () async {
      final source = File('macos/Runner/MainFlutterWindow.swift')
          .readAsStringSync();
      final handlers = source.substring(
        source.indexOf('  override func sendEvent(_ event: NSEvent)'),
        source.indexOf('  private func isInTitleBarDragRegion('),
      );
      final process = await Process.start('swift', ['-']);
      final output = process.stdout
          .transform(const SystemEncoding().decoder)
          .join();
      final errors = process.stderr
          .transform(const SystemEncoding().decoder)
          .join();
      process.stdin.write('''import Cocoa
class EventSink {
  var isMovable = false
  var isMovableByWindowBackground = false
  var received: [(Bool, Bool)] = []
  var zooms = 0
  var drags = 0
  func sendEvent(_ event: NSEvent) {
    received.append((isMovable, isMovableByWindowBackground))
  }
  func performZoom(_ sender: Any?) { zooms += 1 }
  func performDrag(with event: NSEvent) { drags += 1 }
}
class DragWindow: EventSink {
  var inEmptySpace = false
  private func isInTitleBarDragRegion(_ location: NSPoint) -> Bool { inEmptySpace }
$handlers
}
func event(_ type: NSEvent.EventType, clicks: Int = 1) -> NSEvent {
  let mouseType: CGEventType
  switch type {
  case .leftMouseDown: mouseType = .leftMouseDown
  case .leftMouseDragged: mouseType = .leftMouseDragged
  case .leftMouseUp: mouseType = .leftMouseUp
  case .rightMouseUp: mouseType = .rightMouseUp
  default: fatalError("Unexpected test event")
  }
  let cg = CGEvent(mouseEventSource:nil, mouseType:mouseType,
    mouseCursorPosition:CGPoint(x:238,y:20),
    mouseButton:type == .rightMouseUp ? .right : .left)!
  cg.setIntegerValueField(.mouseEventClickState, value:Int64(clicks))
  return NSEvent(cgEvent:cg)!
}
let window = DragWindow()
window.sendEvent(event(.leftMouseDown))
assert(!window.isMovable && !window.isMovableByWindowBackground)
// Moving the pointer out of the control must not turn it into a window drag.
window.inEmptySpace = true
window.sendEvent(event(.leftMouseDragged))
assert(!window.isMovable && !window.isMovableByWindowBackground)
window.sendEvent(event(.rightMouseUp))
assert(!window.isMovable && !window.isMovableByWindowBackground)
window.sendEvent(event(.leftMouseUp))
assert(window.received.allSatisfy { flags in !flags.0 && !flags.1 })
assert(window.drags == 0)
let delivered = window.received.count
window.sendEvent(event(.leftMouseDown))
assert(window.drags == 1 && window.received.count == delivered)
window.sendEvent(event(.leftMouseDragged))
window.sendEvent(event(.leftMouseUp))
assert(window.received.allSatisfy { flags in !flags.0 && !flags.1 })
window.sendEvent(event(.leftMouseDown, clicks:2))
assert(window.zooms == 1)
window.inEmptySpace = false
window.sendEvent(event(.leftMouseDown, clicks:2))
assert(window.zooms == 1 && window.drags == 1)
assert(!window.isMovable && !window.isMovableByWindowBackground)
print("Native gesture lifecycle passed")
''');
      await process.stdin.close();
      final code = await process.exitCode;
      expect(code, 0, reason: await errors);
      expect(await output, contains('Native gesture lifecycle passed'));
      expect(source, contains('self.isMovable = false'));
      expect(source, contains('self.isMovableByWindowBackground = false'));
      expect(source, isNot(contains('self.isMovable = true')));
      expect(
        source,
        isNot(contains('self.isMovableByWindowBackground = true')),
      );
    });

    test('native drag policy permits only empty titlebar space', () async {
      final source = File('macos/Runner/MainFlutterWindow.swift')
          .readAsStringSync();
      final policy = source.substring(
        source.indexOf('struct MixroomTitleBarDragPolicy'),
        source.indexOf('/// Transparent overlay'),
      );
      final process = await Process.start('swift', ['-']);
      final output = process.stdout
          .transform(const SystemEncoding().decoder)
          .join();
      final errors = process.stderr
          .transform(const SystemEncoding().decoder)
          .join();
      process.stdin.write('''import Cocoa
$policy
let controls = [NSRect(x: 38, y: 12, width: 224, height: 48),
                NSRect(x: 282, y: 12, width: 292, height: 48)]
func canDrag(_ x: CGFloat, _ y: CGFloat) -> Bool {
  MixroomTitleBarDragPolicy.allowsDrag(at: NSPoint(x:x, y:y), height:34, exclusions:controls)
}
assert(!canDrag(238, 20)) // Settings: small press drift cannot move the window.
assert(!canDrag(55, 15)) // Back.
assert(!canDrag(420, 25)) // Tempo.
assert(!canDrag(263, 20)) // Two-pixel safety margin.
assert(canDrag(272, 20)) // Empty gap between groups.
assert(canDrag(238, 5)) // Empty space above controls.
assert(!canDrag(272, 40)) // Below the native titlebar band.
assert(!canDrag(272, -1)) // Outside the window.
assert(MixroomTitleBarDragPolicy.allowsDrag(at:NSPoint(x:238,y:20), height:34, exclusions:[]))
print("Native drag policy passed")
''');
      await process.stdin.close();
      final code = await process.exitCode;
      expect(code, 0, reason: await errors);
      expect(await output, contains('Native drag policy passed'));
      // Explicit native dragging and double-click zoom share the same policy.
      expect(source, contains('self.performDrag(with: event)'));
      expect(
        source,
        contains('event.type == .leftMouseDown && isInTitleBarDragRegion'),
      );
    });
  }
}
