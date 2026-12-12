import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mixroom/ai/dictation_waveform.dart';
import 'package:mixroom/l10n/l10n.dart';

class ChatDictationStrip extends StatelessWidget {
  const ChatDictationStrip({
    super.key,
    required this.waveform,
    required this.onCancel,
    required this.onStop,
  });

  final DictationWaveform waveform;
  final VoidCallback onCancel;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    Widget control(String label, Widget icon, VoidCallback action) =>
        IconButton(
          tooltip: L10n.translate(context, label),
          onPressed: action,
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          padding: const EdgeInsets.all(5),
          icon: DecoratedBox(
            decoration: const BoxDecoration(
              color: Color(0xFF2E2F30),
              shape: BoxShape.circle,
            ),
            child: SizedBox.square(dimension: 34, child: Center(child: icon)),
          ),
        );
    return Row(
      children: [
        control(
          'Cancel dictation',
          const Icon(Icons.close, size: 17, color: Color(0xFFC2C2C2)),
          onCancel,
        ),
        Expanded(
          child: RepaintBoundary(
            child: SizedBox(
              height: 28,
              child: CustomPaint(painter: _VoicePainter(waveform)),
            ),
          ),
        ),
        control(
          'Stop dictation',
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: const Color(0xFFC4C4C4),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          onStop,
        ),
      ],
    );
  }
}

class _VoicePainter extends CustomPainter {
  _VoicePainter(this.waveform) : super(repaint: waveform);
  final DictationWaveform waveform;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 2) return;
    const spacing = 5.0;
    final bars = math.min(waveform.capacity, (size.width / spacing).floor());
    final paint = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final mid = size.height / 2;
    for (var i = 0; i < bars; i++) {
      final level = waveform.recent(bars - 1 - i);
      final x = (i + 0.5) * size.width / bars;
      final fade = (math.min(x, size.width - x) / 14).clamp(0.2, 1.0);
      paint.color = Color.fromRGBO(196, 197, 198, (0.48 + 0.48 * level) * fade);
      final height = level * (mid - 1);
      if (height < 0.5) {
        canvas.drawCircle(Offset(x, mid), 1, paint);
      } else {
        canvas.drawLine(
          Offset(x, mid - height),
          Offset(x, mid + height),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_VoicePainter oldDelegate) =>
      oldDelegate.waveform != waveform;
}
