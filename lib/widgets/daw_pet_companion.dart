import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../helpers/daw_pet_controller.dart';
import '../helpers/daw_pet_placement.dart';
import '../l10n/l10n.dart';
import 'editor_overlay_anchor_layout.dart';

/// A pointer-transparent host; only the pet and its bubble receive input.
/// Popup bounds are remeasured after layout, including chat history resizing.
class DawPetOverlay extends StatefulWidget {
  const DawPetOverlay({
    super.key,
    required this.controller,
    required this.obstacles,
    required this.insets,
    required this.onOpenChat,
  });

  final DawPetController controller;
  final List<GlobalKey> obstacles;
  final EdgeInsets insets;
  final VoidCallback onOpenChat;

  @override
  State<DawPetOverlay> createState() => _DawPetOverlayState();
}

class _DawPetOverlayState extends State<DawPetOverlay> {
  final _hostKey = GlobalKey();
  Offset? _preferredAvatarOrigin;

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    key: _hostKey,
    child: EditorOverlayAnchorLayout(
      anchors: [_hostKey, ...widget.obstacles],
      builder: (context) => ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) {
            if (!widget.controller.enabled) return const SizedBox.shrink();
            final host = _hostKey.currentContext?.findRenderObject();
            if (host is! RenderBox || !host.hasSize) {
              return const SizedBox.shrink();
            }
            final blocked = <Rect>[];
            for (final key in widget.obstacles) {
              final box = key.currentContext?.findRenderObject();
              if (box is RenderBox && box.attached && box.hasSize) {
                blocked.add(
                  (box.localToGlobal(Offset.zero) -
                          host.localToGlobal(Offset.zero)) &
                      box.size,
                );
              }
            }
            final bounds = widget.insets.deflateRect(
              Offset.zero & constraints.biggest,
            );
            final scale = math.max(
              1.0,
              MediaQuery.textScalerOf(context).scale(13) / 13,
            );
            final hasMessage = widget.controller.phase != DawPetPhase.idle;
            final expandedSize = Size(264, 112 * scale + 100);
            final expandedRect = hasMessage
                ? dawPetPlacement(
                    bounds: bounds,
                    size: expandedSize,
                    obstacles: blocked,
                    preferredOrigin: _preferredAvatarOrigin == null
                        ? null
                        : _preferredAvatarOrigin! -
                              Offset(
                                expandedSize.width - 88,
                                expandedSize.height - 88,
                              ),
                  )
                : null;
            // In a crowded/small window keep the clickable pet, and leave the
            // full answer in chat instead of covering a popup with a bubble.
            final showBubble = expandedRect != null;
            final rect =
                expandedRect ??
                dawPetPlacement(
                  bounds: bounds,
                  size: const Size(88, 88),
                  obstacles: blocked,
                  preferredOrigin: _preferredAvatarOrigin,
                );
            if (rect == null) return const SizedBox.shrink();
            return Stack(
              children: [
                Positioned.fromRect(
                  rect: rect,
                  child: DawPetCompanion(
                    controller: widget.controller,
                    showBubble: showBubble,
                    onOpenChat: widget.onOpenChat,
                    onDrag: (delta) {
                      setState(
                        () => _preferredAvatarOrigin =
                            rect.bottomRight - const Offset(88, 88) + delta,
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

class DawPetCompanion extends StatelessWidget {
  const DawPetCompanion({
    super.key,
    required this.controller,
    required this.showBubble,
    required this.onOpenChat,
    required this.onDrag,
  });

  final DawPetController controller;
  final bool showBubble;
  final VoidCallback onOpenChat;
  final ValueChanged<Offset> onDrag;

  String get _title => controller.speaking
      ? 'Reading reply…'
      : switch (controller.phase) {
          DawPetPhase.idle => 'AI companion',
          DawPetPhase.thinking => 'Thinking…',
          DawPetPhase.working => 'Applying changes…',
          DawPetPhase.done => 'Reply ready!',
          DawPetPhase.needsInput => 'Waiting for you',
          DawPetPhase.failed => 'Request failed',
          DawPetPhase.stopped => 'Request stopped',
        };

  @override
  Widget build(BuildContext context) {
    final title = L10n.translate(context, _title);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (showBubble) ...[
          Expanded(
            child: Material(
              key: const Key('daw_pet_bubble'),
              color: const Color(0xFF143B57),
              elevation: 6,
              shadowColor: Colors.black26,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(20),
                topRight: Radius.circular(20),
                bottomLeft: Radius.circular(20),
                bottomRight: Radius.circular(6),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'Pretendard',
                                color: Color(0xFF8DD1FF),
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        if (controller.reply.isNotEmpty &&
                            controller.voiceSupported &&
                            !controller.busy)
                          _action(
                            context,
                            label: controller.speaking
                                ? 'Stop reading'
                                : controller.speechUnavailable
                                ? 'Voice is unavailable on this device.'
                                : 'Read this reply',
                            icon: controller.speaking
                                ? Icons.stop_circle_outlined
                                : Icons.volume_up_outlined,
                            onPressed: controller.speaking
                                ? controller.stopSpeaking
                                : () => controller.readReply(),
                          ),
                        _action(
                          context,
                          label: 'Open project chat',
                          icon: Icons.open_in_new_rounded,
                          onPressed: onOpenChat,
                        ),
                        if (!controller.busy)
                          _action(
                            context,
                            label: 'Dismiss pet message',
                            icon: Icons.close_rounded,
                            onPressed: controller.dismiss,
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Expanded(
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: Text(
                          controller.busy
                              ? controller.prompt
                              : controller.reply.isNotEmpty
                              ? dawPetSpeechText(controller.reply)
                              : title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Pretendard',
                            fontSize: 13,
                            height: 1.4,
                            color: Color(0xFFF4F4F4),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Tooltip(
          message:
              '$title\n${L10n.translate(context, 'Drag to move. Click to open chat.')}',
          child: Semantics(
            label: '${L10n.translate(context, 'AI companion')}: $title',
            button: true,
            onTap: onOpenChat,
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: GestureDetector(
                key: const Key('daw_pet_avatar'),
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) => onDrag(details.delta),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: onOpenChat,
                    mouseCursor: SystemMouseCursors.grab,
                    borderRadius: BorderRadius.circular(44),
                    focusColor: const Color(0x33159FFF),
                    hoverColor: const Color(0x11159FFF),
                    child: SizedBox.square(
                      dimension: 88,
                      child: DawAxolotl(
                        busy: controller.busy,
                        speaking: controller.speaking,
                        happy: controller.phase == DawPetPhase.done,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _action(
    BuildContext context, {
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
  }) => IconButton(
    tooltip: L10n.translate(context, label),
    onPressed: onPressed,
    icon: Icon(icon, size: 16, color: const Color(0xFFCCE8FF)),
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 32, height: 32),
    visualDensity: VisualDensity.compact,
  );
}

/// Flutter vector artwork stays crisp at every desktop scale. Only this small
/// repaint boundary animates; the DAW timeline never rebuilds on pet frames.
class DawAxolotl extends StatefulWidget {
  const DawAxolotl({
    super.key,
    this.busy = false,
    this.speaking = false,
    this.happy = false,
  });

  final bool busy, speaking, happy;

  @override
  State<DawAxolotl> createState() => _DawAxolotlState();
}

class _DawAxolotlState extends State<DawAxolotl>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _animation.stop();
      _animation.value = 0;
    } else if (!_animation.isAnimating) {
      _animation.repeat();
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ExcludeSemantics(
      child: CustomPaint(
        painter: _AxolotlPainter(
          animation: _animation,
          busy: widget.busy,
          speaking: widget.speaking,
          happy: widget.happy,
        ),
      ),
    ),
  );
}

class _AxolotlPainter extends CustomPainter {
  _AxolotlPainter({
    required this.animation,
    required this.busy,
    required this.speaking,
    required this.happy,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final bool busy, speaking, happy;
  static const _ink = Color(0xFF555052);
  static const _white = Color(0xFFFFFDFC);
  static const _blue = Color(0xFF159FFF);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    final wave = math.sin(animation.value * math.pi * 2);
    canvas.drawOval(
      const Rect.fromLTWH(15, 90, 72, 6),
      Paint()..color = const Color(0x24000000),
    );
    canvas.translate(0, wave * (busy ? 1.8 : 0.8));
    final outline = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void shape(Path path, Color color) {
      canvas.drawPath(path, Paint()..color = color);
      canvas.drawPath(path, outline);
    }

    // Three soft blue gills on either side of the head, behind the white body.
    shape(
      Path()
        ..moveTo(30, 25)
        ..cubicTo(12, 10, 13, 30, 18, 33)
        ..cubicTo(3, 30, 6, 43, 14, 46)
        ..cubicTo(1, 48, 10, 60, 23, 58)
        ..close(),
      _blue,
    );
    shape(
      Path()
        ..moveTo(72, 25)
        ..cubicTo(88, 11, 91, 29, 83, 33)
        ..cubicTo(100, 31, 98, 44, 86, 47)
        ..cubicTo(100, 49, 94, 62, 79, 59)
        ..close(),
      _blue,
    );
    shape(
      Path()
        ..moveTo(76, 58)
        ..cubicTo(91, 61, 96, 80, 83, 78)
        ..lineTo(75, 74)
        ..close(),
      _white,
    );
    shape(
      Path()
        ..moveTo(24, 40)
        ..cubicTo(28, 13, 54, 5, 72, 18)
        ..cubicTo(83, 27, 85, 46, 82, 65)
        ..cubicTo(81, 76, 76, 79, 73, 88)
        ..cubicTo(70, 96, 63, 94, 61, 88)
        ..cubicTo(59, 84, 43, 84, 39, 88)
        ..cubicTo(34, 98, 27, 93, 25, 87)
        ..cubicTo(18, 75, 19, 55, 24, 40)
        ..close(),
      _white,
    );
    // A small waving arm, like the supplied reference.
    canvas.save();
    canvas.translate(25, 56);
    canvas.rotate(wave * (happy ? 0.16 : 0.045));
    shape(
      Path()
        ..moveTo(1, 8)
        ..cubicTo(-16, -3, -16, -18, -7, -18)
        ..quadraticBezierTo(-3, -18, 6, -10),
      _white,
    );
    canvas.restore();
    final blink = animation.value > .93 && animation.value < .98;
    for (final x in [40.0, 68.0]) {
      if (blink || happy) {
        canvas.drawArc(
          Rect.fromCenter(center: Offset(x, 37), width: 5, height: 4),
          math.pi,
          math.pi,
          false,
          outline..strokeWidth = 2.5,
        );
      } else {
        canvas.drawCircle(Offset(x, 37), 2.5, Paint()..color = _ink);
      }
    }
    canvas.drawOval(
      const Rect.fromLTWH(32, 42, 7, 3),
      Paint()..color = const Color(0x3355B8FF),
    );
    canvas.drawOval(
      const Rect.fromLTWH(70, 42, 7, 3),
      Paint()..color = const Color(0x3355B8FF),
    );
    if (speaking) {
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(54, 48),
          width: 8,
          height: 3 + (wave + 1) * 2,
        ),
        Paint()..color = _ink,
      );
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(38, 47)
          ..cubicTo(41, 51, 49, 49, 54, 49)
          ..cubicTo(60, 50, 69, 52, 72, 47),
        outline..strokeWidth = 2.5,
      );
    }
    if (busy) {
      for (var i = 0; i < 3; i++) {
        final alpha =
            .3 + .7 * ((math.sin(animation.value * math.pi * 4 - i) + 1) / 2);
        canvas.drawCircle(
          Offset(46 + i * 7, 67),
          1.8,
          Paint()..color = _blue.withValues(alpha: alpha),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AxolotlPainter oldDelegate) =>
      oldDelegate.busy != busy ||
      oldDelegate.speaking != speaking ||
      oldDelegate.happy != happy ||
      oldDelegate.animation != animation;
}
