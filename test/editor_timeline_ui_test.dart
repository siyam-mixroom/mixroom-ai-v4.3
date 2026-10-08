import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/editor_timeline_ui.dart';

void main() {
  test('timeline tokens match the inspected Figma working surfaces', () {
    expect(EditorTimelineStyle.ruler, Colors.black);
    expect(EditorTimelineStyle.lane, const Color(0xFF313131));
    expect(EditorTimelineStyle.dividerHeight, 5);
    expect(EditorTimelineStyle.waveform,
        const Color(0xFFF4F7FA).withValues(alpha: 0.78));
    expect(EditorTimelineStyle.groupWaveform,
        Colors.white.withValues(alpha: 0.78));
    expect(EditorTimelineStyle.playhead, const Color(0xFFFF9D47));
    expect(EditorTimelineStyle.playheadWidth, 2);
    expect(EditorTimelineStyle.rulerText.fontFamily, 'Pretendard');
    expect(EditorTimelineStyle.rulerText.fontSize, 12);
    expect(EditorTimelineStyle.rulerText.fontWeight, FontWeight.w400);
    for (final rowHeight in [63.24, 80.0, 102.0, 153.0]) {
      expect(EditorTimelineStyle.laneHeight(rowHeight), rowHeight - 5);
      expect(
        EditorTimelineStyle.clipHeight(rowHeight) + 4,
        EditorTimelineStyle.laneHeight(rowHeight),
      );
    }
  });

  test('MIDI previews use the original green and retain velocity shading', () {
    expect(EditorTimelineStyle.midiNote, const Color(0xFFA8E4B2));
    for (final velocity in [-1.0, 0.0, 0.5, 1.0, 2.0]) {
      expect(EditorTimelineStyle.midiNoteColor(velocity),
          const Color(0xFFA8E4B2).withAlpha(
              (140 + velocity.clamp(0.0, 1.0) * 90).round()));
    }
  });

  testWidgets('playhead uses the exact vector with its screen orientation', (
    tester,
  ) async {
    final svg = await rootBundle.loadString('assets/daw/editor_playhead.svg');
    expect(svg, contains('width="18.7904" height="11.8398"'));
    expect(svg, contains('fill="#FF9D47"'));
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: EditorTimelinePlayheadHead())),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(EditorTimelinePlayheadHead)).width,
      closeTo(11.8398, 0.001),
    );
    expect(
      tester.getSize(find.byType(EditorTimelinePlayheadHead)).height,
      closeTo(18.7904, 0.001),
    );
    expect(tester.widget<RotatedBox>(find.byType(RotatedBox)).quarterTurns, 1);
    expect(tester.takeException(), isNull);
  });
}
