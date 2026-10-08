import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Flat working surfaces from the tablet editor reference. These deliberately
/// avoid per-track blur/glass layers: musical data repaints independently.
abstract final class EditorTimelineStyle {
  static const ruler = Colors.black;
  // Figma's 20% #F4F4F4 lane fill composited over its black working surface.
  static const lane = Color(0xFF313131);
  static const divider = Colors.black;
  static const dividerHeight = 5.0;
  static final waveform = const Color(0xFFF4F7FA).withValues(alpha: 0.78);
  static final groupWaveform = Colors.white.withValues(alpha: 0.78);
  static const midiNote = Color(0xFFA8E4B2);

  static Color midiNoteColor(double velocity) =>
      midiNote.withAlpha((140 + velocity.clamp(0.0, 1.0) * 90).round());

  static const playhead = Color(0xFFFF9D47);
  static const playheadWidth = 2.0;
  static const headWidth = 11.8398;
  static const headHeight = 18.7904;
  static const majorTickHeight = 11.433;
  static const minorTickHeight = 5.468;
  static const rulerText = TextStyle(
    fontFamily: 'Pretendard',
    fontSize: 12,
    fontWeight: FontWeight.w400,
    color: Color.fromRGBO(244, 244, 244, 0.7),
  );

  static double laneHeight(double rowHeight) =>
      (rowHeight - dividerHeight).clamp(0.0, double.infinity);

  static double clipHeight(double rowHeight) =>
      (laneHeight(rowHeight) - 4).clamp(0.0, double.infinity);
}

/// The exact Figma vector, rotated into its screen orientation. Its exported
/// root dimensions are retained rather than stretching the pointer silhouette.
class EditorTimelinePlayheadHead extends StatelessWidget {
  const EditorTimelinePlayheadHead({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RotatedBox(
      quarterTurns: 1,
      child: SvgPicture.asset(
        'assets/daw/editor_playhead.svg',
        width: EditorTimelineStyle.headHeight,
        height: EditorTimelineStyle.headWidth,
      ),
    ),
  );
}
