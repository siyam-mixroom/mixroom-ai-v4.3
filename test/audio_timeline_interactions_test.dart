import 'package:mixroom/widgets/project_comments_ui.dart';
import 'dart:io';
import 'dart:async';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/models/project_comments.dart';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/control_finders.dart';
import 'support/cloud_comment_drag_fixture.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mixroom/ai/ai_gain_units.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/helpers/mix_change_highlighter.dart';
import 'package:mixroom/helpers/app_popup.dart';
import 'package:mixroom/helpers/instrument_icons.dart';
import 'package:mixroom/helpers/instrument_picker_categories.dart';
import 'package:mixroom/helpers/tablet_daw_panel_layout.dart';
import 'package:mixroom/helpers/timeline_grid_policy.dart';
import 'package:mixroom/helpers/trackpad_touch_count.dart';
import 'package:mixroom/helpers/waveform_detail.dart';
import 'package:mixroom/helpers/waveform_drawing_cache.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';
import 'package:mixroom/widgets/effects_panel.dart';
import 'package:mixroom/widgets/editor_track_ui.dart';
import 'package:mixroom/widgets/editor_timeline_ui.dart';
import 'package:mixroom/widgets/editor_left_panel_ui.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';
import 'package:mixroom/widgets/sample_browser_panel.dart';

const double _kTestTimelineWidth = 800.0;
const double _kTestTimelineHeight = 600.0;
const double _kHeaderWidth = 80.0;
const double _kRulerHeight = 40.0;
const double _kInitialPixelsPerMs = 0.1;
const double _kClipDurationMs = 2000.0;
const int _kClipDurationMsInt = 2000;
const double _kTrimHandleWidthPx = 14.0;
const double _kTrimHandleGapPx = 8.0;

void _setTestTargetPlatform(TargetPlatform? platform) {
  debugDefaultTargetPlatformOverride = platform;
  PlatformCapabilities.debugResetForCurrentPlatform();
}

Future<AudioTrack> _buildClip({
  int durationMs = _kClipDurationMsInt,
  int row = 0,
  int rowId = 1,
  int engineClipId = 1,
}) {
  return AudioTrack.create(
    file: File('test_audio.wav'),
    originalFile: File('test_audio.wav'),
    audioDuration: Duration(milliseconds: durationMs),
    trimStart: Duration.zero,
    trimEnd: Duration(milliseconds: durationMs),
    offset: 0.0,
    rowIndex: row,
    rowId: rowId,
    engineClipId: engineClipId,
    label: 'Fixture Clip',
  );
}

Future<AudioTrack> _buildSamplerClip({
  int durationMs = _kClipDurationMsInt,
  int row = 0,
  int rowId = 1,
}) {
  return AudioTrack.create(
    file: File('test_sampler_render.wav'),
    originalFile: File('test_sampler_source.wav'),
    audioDuration: Duration(milliseconds: durationMs),
    trimStart: Duration.zero,
    trimEnd: Duration(milliseconds: durationMs),
    offset: 0.0,
    rowIndex: row,
    rowId: rowId,
    engineClipId: 2,
    label: 'Kick Sampler',
    clipKind: ClipKind.midi,
    instrumentId: 'sfz_asset:/tmp/kick.sfz',
    instrumentName: 'Kick Sampler',
    instrumentParams: const <String, double>{
      'sampleStartNorm': 0.0,
      'sampleEndNorm': 1.0,
    },
    midiNotes: <MidiNote>[
      MidiNote(
        id: 'sampler_note_test',
        pitch: 60,
        startBeat: 0.0,
        lengthBeats: 4.0,
        velocity: 0.92,
      ),
    ],
  );
}

Future<AudioTrack> _buildMidiClip({
  int durationMs = _kClipDurationMsInt,
  int row = 0,
  int rowId = 1,
}) {
  return AudioTrack.create(
    file: File('test_midi_render.wav'),
    originalFile: File('test_midi_render.wav'),
    audioDuration: Duration(milliseconds: durationMs),
    trimStart: Duration.zero,
    trimEnd: Duration(milliseconds: durationMs),
    offset: 0.0,
    rowIndex: row,
    rowId: rowId,
    engineClipId: 3,
    label: 'MIDI Clip',
    clipKind: ClipKind.midi,
    instrumentId: 'sfz.vsco.upright_piano',
    instrumentName: 'Upright Piano',
    midiNotes: <MidiNote>[
      MidiNote(
        id: 'midi_note_test',
        pitch: 60,
        startBeat: 0.0,
        lengthBeats: 4.0,
        velocity: 0.9,
      ),
    ],
  );
}

Offset _clipCenter(
  WidgetTester tester, {
  double additionalDx = 0.0,
  double clipDurationMs = _kClipDurationMs,
  int row = 0,
  double rowHeight = 80.0,
}) {
  final topLeft = tester.getTopLeft(find.byType(AudioCanvasTimeline));
  final playheadPx = (_kTestTimelineWidth / 2.0) - _kHeaderWidth;
  final clipWidthPx = clipDurationMs * _kInitialPixelsPerMs;
  return topLeft +
      Offset(
        _kHeaderWidth + playheadPx + (clipWidthPx / 2.0) + additionalDx,
        _kRulerHeight + (row * rowHeight) + (rowHeight / 2.0),
      );
}

Offset _visibleClipCenter(
  WidgetTester tester, {
  double additionalDx = 0.0,
  double clipDurationMs = _kClipDurationMs,
  int row = 0,
  double rowHeight = 80.0,
}) {
  return _clipCenter(
        tester,
        additionalDx: additionalDx,
        clipDurationMs: clipDurationMs,
        row: row,
        rowHeight: rowHeight,
      ) -
      Offset(0, _timelineVerticalScrollController(tester).offset);
}

Offset _clipLeftHandle(WidgetTester tester, {double additionalDx = 0.0}) {
  final topLeft = tester.getTopLeft(find.byType(AudioCanvasTimeline));
  final playheadPx = (_kTestTimelineWidth / 2.0) - _kHeaderWidth;
  return topLeft +
      Offset(
        _kHeaderWidth +
            playheadPx -
            _kTrimHandleGapPx -
            (_kTrimHandleWidthPx / 2.0) +
            additionalDx,
        _kRulerHeight + 40.0,
      );
}

Offset _laneCenter(WidgetTester tester, {int row = 0}) {
  final topLeft = tester.getTopLeft(find.byType(AudioCanvasTimeline));
  return topLeft +
      Offset(_kHeaderWidth + 240.0, _kRulerHeight + (row * 80.0) + 40.0);
}

Offset _magnetButtonCenter(WidgetTester tester) {
  final topLeft = tester.getTopLeft(find.byType(AudioCanvasTimeline));
  return topLeft + const Offset(21.0, 20.0);
}

Future<void> _sendTrackpadPanZoomUpdate(
  WidgetTester tester, {
  required Offset position,
  required Offset panDelta,
  int pointer = 99,
}) async {
  final gesture = await tester.createGesture(
    pointer: pointer,
    kind: PointerDeviceKind.trackpad,
  );
  await gesture.panZoomStart(position);
  await tester.pump();
  await gesture.panZoomUpdate(position, pan: panDelta);
  await tester.pump();
  await gesture.panZoomEnd();
  await tester.pump();
}

Future<void> _openRowHeaderMenu(WidgetTester tester, int row) async {
  final headerRect = tester.getRect(_rowHeaderFinder(row));
  final position = headerRect.centerLeft + const Offset(22, 0);
  if (PlatformCapabilities.current.isDesktop) {
    final gesture = await tester.startGesture(
      position,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.up();
  } else {
    await tester.longPressAt(position);
  }
  await tester.pumpAndSettle();
}

List<TimelineRow> _namedTrackRows(int count) {
  return List<TimelineRow>.generate(
    count,
    (index) =>
        TimelineRow(rowId: index + 1, name: 'Track ${index + 1}', iconId: 0),
  );
}

/// Resolves the row header key for whichever header layout is mounted.
Finder _rowHeaderFinder(int row) {
  final tablet = find.byKey(ValueKey('timeline_tablet_row_header_$row'));
  if (tablet.evaluate().isNotEmpty) return tablet;
  return find.byKey(ValueKey('timeline_row_header_$row'));
}

bool _rowHeaderIsSelected(WidgetTester tester, int row) {
  final semantics = tester.getSemantics(_rowHeaderFinder(row));
  return semantics.hasFlag(SemanticsFlag.isSelected);
}

Future<void> _tapTimelineOutsideRows(WidgetTester tester) async {
  final rect = tester.getRect(find.byType(AudioCanvasTimeline));
  // The time ruler sits above every track panel.
  await tester.tapAt(Offset(rect.right - 16, rect.top + 10));
  await tester.pumpAndSettle();
}

Future<void> _tapRowHeader(WidgetTester tester, int row) async {
  await tester.tap(_rowHeaderFinder(row));
  await tester.pumpAndSettle();
}

Future<void> _tapRowHeaderWithModifier(
  WidgetTester tester, {
  required int row,
  required LogicalKeyboardKey modifier,
}) async {
  await tester.sendKeyDownEvent(modifier);
  await tester.tap(_rowHeaderFinder(row));
  await tester.pump();
  await tester.sendKeyUpEvent(modifier);
  await tester.pumpAndSettle();
}

CustomPainter _timelineClipPainter(WidgetTester tester) {
  for (final customPaint in tester.widgetList<CustomPaint>(
    find.descendant(
      of: find.byType(AudioCanvasTimeline),
      matching: find.byType(CustomPaint),
    ),
  )) {
    final painter = customPaint.painter;
    if (painter == null) continue;
    try {
      final indices = (painter as dynamic).visibleClipIndices;
      if (indices is List<int>) return painter;
    } on NoSuchMethodError {
      // Other timeline painters do not expose clip visibility.
    }
  }
  fail('Timeline painter with visible clip indices was not found.');
}

CustomPainter _timelineForegroundPainter(WidgetTester tester) {
  for (final customPaint in tester.widgetList<CustomPaint>(
    find.descendant(
      of: find.byType(AudioCanvasTimeline),
      matching: find.byType(CustomPaint),
    ),
  )) {
    final painter = customPaint.painter;
    if (painter == null) continue;
    try {
      final indices = (painter as dynamic).visibleClipIndices;
      final leftExtension = (painter as dynamic).leftVisibleExtensionPx;
      if (indices is List<int> && leftExtension == 0.0) return painter;
    } on NoSuchMethodError {
      // Other timeline painters do not expose clip visibility.
    }
  }
  fail('Foreground timeline painter was not found.');
}

class _TimelinePaintSnapshot {
  const _TimelinePaintSnapshot({
    required this.bytes,
    required this.width,
    required this.height,
  });

  final ByteData bytes;
  final int width;
  final int height;

  List<int> pixelAt(int x, int y) {
    assert(x >= 0 && x < width);
    assert(y >= 0 && y < height);
    final offset = ((y * width) + x) * 4;
    return <int>[
      bytes.getUint8(offset),
      bytes.getUint8(offset + 1),
      bytes.getUint8(offset + 2),
      bytes.getUint8(offset + 3),
    ];
  }

  Uint8List get rgbaBytes =>
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
}

class _CountingWaveformDetail extends ChangeNotifier
    implements WaveformDetailLookup {
  var reads = 0;
  double peak = 0.25;

  @override
  double? peakForSourceRange(String path, double startMs, double endMs) {
    reads++;
    return peak;
  }
}

Future<_TimelinePaintSnapshot> _renderTimelineForeground(
  WidgetTester tester, {
  double rasterScale = 1.0,
  double? paintHeight,
}) async {
  final dynamic painter = _timelineForegroundPainter(tester);
  final width = (painter.viewportWidth as double).ceil();
  final rowHeight = painter.rowHeight as double;
  final rows = painter.rows as List;
  final height = (paintHeight ?? rowHeight * rows.length)
      .ceil()
      .clamp(1, paintHeight == null ? 600 : 1200)
      .toInt();
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.scale(rasterScale);
  painter.paint(canvas, ui.Size(width.toDouble(), height.toDouble()));
  final playhead = tester.widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((widget) => widget.painter)
      .whereType<CustomPainter>()
      .singleWhere((painter) =>
          painter.runtimeType.toString() == '_TimelinePlayheadPainter');
  playhead.paint(canvas, ui.Size(width.toDouble(), height.toDouble()));
  final picture = recorder.endRecording();
  final bytes = await tester.runAsync(() async {
    final image = await picture.toImage(
      (width * rasterScale).ceil(),
      (height * rasterScale).ceil(),
    );
    picture.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (data == null) {
      throw StateError('Timeline painter did not produce RGBA pixels.');
    }
    return data;
  });
  if (bytes == null) fail('Timeline painter did not produce RGBA pixels.');
  return _TimelinePaintSnapshot(
    bytes: bytes,
    width: (width * rasterScale).ceil(),
    height: (height * rasterScale).ceil(),
  );
}

List<int> _paintedTimelineClipIndices(WidgetTester tester) {
  final indices = (_timelineClipPainter(tester) as dynamic).visibleClipIndices;
  return List<int>.of(indices as List<int>);
}

List<int> _paintedTimelineRows(WidgetTester tester) {
  final layouts =
      (_timelineClipPainter(tester) as dynamic).visibleRowLayouts as List;
  return <int>[for (final layout in layouts) (layout as dynamic).row as int];
}

int _mountedTimelineRowHeaderCount(WidgetTester tester) {
  return find
      .byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> &&
            key.value.startsWith('timeline_row_header_');
      })
      .evaluate()
      .length;
}

double _paintedTimelineVerticalScrollOffset(WidgetTester tester) {
  for (final customPaint in tester.widgetList<CustomPaint>(
    find.descendant(
      of: find.byType(AudioCanvasTimeline),
      matching: find.byType(CustomPaint),
    ),
  )) {
    final painter = customPaint.painter;
    if (painter == null) continue;
    try {
      final offset = (painter as dynamic).verticalScrollOffset;
      if (offset is double) return offset;
    } on NoSuchMethodError {
      // Other timeline painters do not expose vertical scroll state.
    }
  }
  fail('Timeline painter with vertical scroll state was not found.');
}

double _paintedTimelineHorizontalScrollOffset(WidgetTester tester) {
  final offset = (_timelineClipPainter(tester) as dynamic).scrollOffsetMs;
  return offset as double;
}

Future<void> _jumpTimelineHorizontallyTo(
  WidgetTester tester,
  AudioCanvasTimelineController controller,
  double targetScrollMs,
) async {
  var low = 0.0;
  var high = controller.horizontalScrollbarState.viewportWidth;
  for (var iteration = 0; iteration < 16; iteration++) {
    final middle = (low + high) / 2.0;
    controller.jumpHorizontalScrollbarTo(middle);
    await tester.pump();
    if (_paintedTimelineHorizontalScrollOffset(tester) < targetScrollMs) {
      low = middle;
    } else {
      high = middle;
    }
  }
}

ScrollController _timelineVerticalScrollController(WidgetTester tester) {
  final candidates = tester
      .widgetList<SingleChildScrollView>(
        find.descendant(
          of: find.byType(AudioCanvasTimeline),
          matching: find.byType(SingleChildScrollView),
        ),
      )
      .where(
        (scrollView) =>
            scrollView.scrollDirection == Axis.vertical &&
            scrollView.controller?.hasClients == true,
      )
      .map((scrollView) => scrollView.controller!)
      .toList(growable: false);
  if (candidates.isEmpty) {
    fail('Timeline vertical scroll controller was not found.');
  }
  candidates.sort(
    (a, b) => b.position.maxScrollExtent.compareTo(a.position.maxScrollExtent),
  );
  return candidates.first;
}

double _instrumentLanePopupOpacity(WidgetTester tester) {
  return tester
      .widget<AnimatedOpacity>(
        find.byKey(const ValueKey('instrument_lane_region_popup')),
      )
      .opacity;
}

Future<void> _openInstrumentLaneMenu(
  WidgetTester tester,
  Offset position,
) async {
  final gesture = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.down(position);
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

Future<void> _desktopDoubleTapAt(WidgetTester tester, Offset position) async {
  await tester.tapAt(position);
  await tester.pump(kDoubleTapMinTime);
  await tester.tapAt(position);
  await tester.pumpAndSettle();
}

Offset _desktopClipCenter(WidgetTester tester) {
  final timelineFinder = find.byType(AudioCanvasTimeline);
  final topLeft = tester.getTopLeft(timelineFinder);
  final timeline = tester.widget<AudioCanvasTimeline>(timelineFinder);
  final headerWidth = timeline.useTabletDawLayout
      ? (timeline.tabletSidePanelWidth ??
            TabletDawPanelLayout.leftExpandedWidth)
      : _kHeaderWidth;
  final clipWidthPx = _kClipDurationMs * _kInitialPixelsPerMs;
  return topLeft +
      Offset(headerWidth + (clipWidthPx / 2.0), _kRulerHeight + 40.0);
}

Offset _tabletHeaderGainPoint(WidgetTester tester, int row) {
  final rect = tester.getRect(
    find.byKey(ValueKey('timeline_tablet_row_gain_$row')),
  );
  return rect.centerRight - const Offset(6, 0);
}

/// Drags a tablet header gain slider from its centre to [fraction] of the
/// slider's usable track width.
Future<void> _dragTabletHeaderGainTo(
  WidgetTester tester, {
  required int row,
  required double fraction,
}) async {
  final rect = tester.getRect(
    find.byKey(ValueKey('timeline_tablet_row_gain_$row')),
  );
  // Matches the knob inset the slider reserves at both ends.
  const inset = 11.0;
  final usable = (rect.width - (inset * 2)).clamp(1.0, double.infinity);
  final target = Offset(
    rect.left + inset + (usable * fraction),
    rect.center.dy,
  );
  final gesture = await tester.startGesture(rect.center);
  await tester.pump(const Duration(milliseconds: 30));
  // The first move only wins the gesture arena; a second one is needed before
  // the recognizer reports a drag update.
  await gesture.moveTo(target);
  await tester.pump(const Duration(milliseconds: 30));
  await gesture.moveTo(target);
  await tester.pump(const Duration(milliseconds: 30));
  await gesture.up();
  await tester.pumpAndSettle();
}

Widget _buildHarness({
  required List<AudioTrack> clips,
  required Future<void> Function(int clipIndex, double newStartMs, int newRow)
  onMoveClipCommit,
  AudioCanvasTimelineController? controller,
  List<TimelineRow>? rowsOverride,
  List<TrackGroup>? trackGroupsOverride,
  void Function(
    int clipIndex,
    double newTrimStartMs,
    double newTrimEndMs,
    double oldTrimStartMs,
    double oldTrimEndMs,
    double originalStartMs, {
    double? newStartMs,
  })?
  onTrimClipCommit,
  void Function(int row)? onSelectRow,
  void Function(
    List<int> selectedClipIndices,
    int primaryClipIndex,
    TimelineSelectionChangeOrigin origin,
  )?
  onSelectionChanged,
  List<String> rowEffects = const <String>[],
  List<Map<String, dynamic>> automationTargets = const <Map<String, dynamic>>[],
  Map<String, List<AutomationClipSnapshot>> initialAutomationClipsByTarget =
      const <String, List<AutomationClipSnapshot>>{},
  String initialSelectedAutomationTargetId = 'volume',
  VoidCallback? onCopyRowEffects,
  Future<void> Function(int row)? onPasteRowEffects,
  Future<void> Function(int row)? onClearRowEffects,
  Future<void> Function(int clipIndex)? onCreateSamplerFromClip,
  Future<void> Function(int clipIndex)? onDeleteClip,
  Future<void> Function(int clipIndex, double cutTimeMs)? onCutClipAt,
  Future<void> Function(int row)? onDeleteRow,
  Future<void> Function(List<int> rows)? onDeleteRows,
  Future<void> Function(int clipIndex, double startMs)? onStartClipLoopPreview,
  Future<void> Function(int clipIndex, double startMs)? onSeekClipLoopPreview,
  Future<void> Function()? onStopClipLoopPreview,
  Future<void> Function()? onAddInstrumentLane,
  Future<void> Function()? onOpenCaptureDeck,
  Future<void> Function()? onGroupRowsPressed,
  VoidCallback? onCancelRowGroupingPressed,
  Future<void> Function(int row)? onChangeInstrumentLane,
  Future<void> Function(int row)? onAddAudioToRow,
  Future<void> Function(int row, double timeMs)?
  onCreateMidiClipInInstrumentLane,
  Future<void> Function(int row)? onOpenInstrumentUi,
  bool Function(int row)? canOpenInstrumentUi,
  IconData Function(TimelineRow row)? instrumentIconForRow,
  void Function(int clipIndex)? onOpenMidiClip,
  void Function(int clipIndex)? onOpenAudioClipOptionsPanel,
  void Function(int clipIndex)? onCopyClip,
  void Function(List<int> clipIndices)? onCopyClips,
  Future<bool> Function(int row, double timeMs)? onPasteClipAt,
  Future<bool> Function(List<int> clipIndices, double pasteStartMs)?
  onStepDuplicateClips,
  VoidCallback? onClearCopiedClip,
  Future<void> Function(int row, bool muted)? onMuteRow,
  Future<void> Function(int row, bool soloed)? onSoloRow,
  List<bool>? rowMutedOverride,
  List<bool>? rowSoloedOverride,
  Future<void> Function(int row, double gain)? onSetRowGain,
  void Function(int row, double oldGain, double newGain)? onRowGainCommit,
  List<double>? rowGainOverride,
  Future<void> Function(int fromIndex, int toIndex)? onMoveRow,
  Future<void> Function(List<int> rows, int delta)? onMoveRows,
  Future<void> Function(List<int> rows)? onDuplicateRows,
  Future<void> Function(int row, double pan)? onSetRowPan,
  void Function(int row, double oldPan, double newPan)? onRowPanCommit,
  Future<void> Function(int row, int color)? onSetRowColor,
  Future<void> Function(int row, String pathOrName)? onInsertRowEffect,
  Future<void> Function(
    int row,
    int effectIndex,
    String name,
    bool applyingPreset,
  )?
  onRemoveRowEffect,
  Future<void> Function(int row, int from, int to)? onReorderRowEffects,
  Future<void> Function(int row, int effectIndex, bool bypass)?
  onSetRowEffectBypassed,
  Future<void> Function(
    int row,
    int effectIndex,
    String paramId,
    dynamic value,
  )?
  onSetRowEffectParam,
  Future<void> Function(
    int row,
    int effectIndex,
    String paramId,
    dynamic oldValue,
    dynamic newValue,
  )?
  onPluginParamCommit,
  void Function(int row, int effectIndex)? onRowEffectSelected,
  Future<void> Function(List<int> rows)? onCreateRowGroup,
  Future<void> Function(int row)? onRemoveRowFromGroup,
  Future<void> Function(String groupId)? onToggleRowGroupCollapsed,
  Future<void> Function(String groupId, String name)? onRenameRowGroup,
  bool rowGroupingSelectionMode = false,
  Set<int> groupingSelectedRows = const <int>{},
  void Function(int row)? onToggleGroupingRowSelection,
  bool useTabletDawLayout = false,
  double bottomDockInset = 0,
  EdgeInsets horizontalScrollbarInsets = const EdgeInsets.only(
    left: 10,
    right: 16,
  ),
  bool allowMultipleExpandedRows = true,
  bool expandRowsOnTrackSelect = true,
  bool suspendOutsideRowDismiss = false,
  int clipTopologyRevision = -1,
  int clipVisualRevision = -1,
  VoidCallback? onReadPeaks,
  List<double> Function(AudioTrack)? getPeaksOverride,
  double Function(AudioTrack)? getTimelineDurationOverride,
  WaveformDetailLookup? waveformDetailLookup,
  int selectedClipIndex = -1,
  List<int> selectedClipIndices = const <int>[],
  bool Function(int clipIndex)? canReplaceSamplerSource,
  Future<void> Function(int clipIndex)? onReplaceSamplerSource,
  bool hasCopiedClip = false,
  bool Function(int row)? canPasteClipAtRow,
  bool hasCopiedRowEffects = false,
  void Function(
    bool magnetEnabled,
    TimelineGridMode gridMode,
    int fixedQuantizeDivisionsPerBar,
  )?
  onSnapSettingsChanged,
  ValueNotifier<Duration>? transportClockListenable,
  void Function(double ms)? onScrubRequested,
  bool isPlaying = false,
  bool isRecording = false,
  int? recordingRowIndex,
  double recordingStartMs = 0.0,
  List<double> recordingPeaks = const <double>[],
  List<double> recordingPeakTimesMs = const <double>[],
  bool loopEnabled = false,
  int loopStartMs = 0,
  int loopEndMs = 0,
  void Function(int loopStartMs, int loopEndMs)? onLoopRegionChanged,
  void Function(bool enabled)? onLoopToggle,
  double bpm = 120.0,
  int beatsPerBar = 4,
  MixChangeHighlighter? tutorialHighlighter,
  VoidCallback? onTutorialTimelineScrolled,
  VoidCallback? onTutorialTimelineZoomed,
  ValueChanged<WaveformDetailViewport>? onWaveformDetailViewportSettled,
  Future<void> Function(SampleDragData data, int row, double timeMs)?
  onExternalSampleDrop,
  Future<void> Function(SampleDragData data, double timeMs)?
  onExternalSampleDropToNewRow,
  VoidCallback? onExternalSampleNewRowUnavailable,
  bool canCreateRowFromSampleDrop = false,
  ValueListenable<bool>? externalSampleDragPassThrough,
  Widget? sampleDragSource,
  bool Function()? canEdit,
  ProjectCommentsController? comments,
  FocusNode? commentReplyFocus,
  CommentClipGeometry Function(AudioTrack)? commentGeometry,
  void Function(int, int?, int?)? onCommentPlacement,
}) {
  final rows =
      rowsOverride ??
      <TimelineRow>[TimelineRow(rowId: 1, name: 'Track 1', iconId: 0)];
  final rowGain = rowGainOverride ?? List<double>.filled(rows.length, 1.0);
  final rowPan = List<double>.filled(rows.length, 0.5);
  final rowMuted = rowMutedOverride ?? List<bool>.filled(rows.length, false);
  final rowSoloed = rowSoloedOverride ?? List<bool>.filled(rows.length, false);
  final rowVolumeAutomation = List<List<AutomationPoint>>.generate(
    rows.length,
    (_) => <AutomationPoint>[
      AutomationPoint(x: 0.0, volume: 1.0),
      AutomationPoint(x: 2000.0, volume: 1.0),
    ],
  );
  String selectedAutomationTargetId = initialSelectedAutomationTargetId;
  final automationPointsByTarget = <String, List<AutomationPoint>>{};
  final automationClipsByTarget = <String, List<AutomationClipSnapshot>>{
    for (final entry in initialAutomationClipsByTarget.entries)
      entry.key: entry.value
          .map((clip) => clip.copyWith())
          .toList(growable: false),
  };

  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: _kTestTimelineWidth,
        height: _kTestTimelineHeight,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            AudioCanvasTimeline(
              canEdit: canEdit,
              comments: comments,
              commentReplyFocus: commentReplyFocus,
              commentGeometry: commentGeometry,
              onCommentPlacement: onCommentPlacement,
              controller: controller,
              allowMultipleExpandedRows: allowMultipleExpandedRows,
              expandRowsOnTrackSelect: expandRowsOnTrackSelect,
              suspendOutsideRowDismiss: suspendOutsideRowDismiss,
              rows: rows,
              trackGroups: trackGroupsOverride ?? const <TrackGroup>[],
              clips: clips,
              clipTopologyRevision: clipTopologyRevision,
              clipVisualRevision: clipVisualRevision,
              clipOverlapMode: 'off',
              rowGain: rowGain,
              rowPan: rowPan,
              rowMuted: rowMuted,
              rowSoloed: rowSoloed,
              rowVolumeAutomation: rowVolumeAutomation,
              getAutomationTargetsForRow: (_) => automationTargets,
              getSelectedAutomationTargetId: (_) => selectedAutomationTargetId,
              setSelectedAutomationTargetId: (_, targetId) {
                selectedAutomationTargetId = targetId;
              },
              getAutomationPointsForTarget: (_, targetId) =>
                  automationPointsByTarget[targetId] ??
                  const <AutomationPoint>[],
              setAutomationPointsForTarget: (_, targetId, points) {
                automationPointsByTarget[targetId] = points
                    .map((point) => point.copy())
                    .toList(growable: false);
              },
              getAutomationClipsForTarget: (_, targetId) =>
                  automationClipsByTarget[targetId] ??
                  const <AutomationClipSnapshot>[],
              setAutomationClipsForTarget: (_, targetId, clipsForTarget) {
                automationClipsByTarget[targetId] = clipsForTarget
                    .map((clip) => clip.copyWith())
                    .toList(growable: false);
              },
              onAutomationTargetCommit: (_, __, ___, ____) {},
              onAutomationClipsCommit: null,
              onRevealAutomationTarget: null,
              getStartMs: (clip) => clip.offset,
              getDurationMs: (clip) =>
                  clip.audioDuration.inMilliseconds.toDouble(),
              getTimelineDurationMs: (clip) =>
                  getTimelineDurationOverride?.call(clip) ??
                  (clip.trimEnd.inMilliseconds.toDouble() -
                      clip.trimStart.inMilliseconds.toDouble()),
              getTrimStartMs: (clip) =>
                  clip.trimStart.inMilliseconds.toDouble(),
              getTrimEndMs: (clip) => clip.trimEnd.inMilliseconds.toDouble(),
              getFullDurationMs: (clip) =>
                  clip.audioDuration.inMilliseconds.toDouble(),
              getPeaks: (clip) {
                onReadPeaks?.call();
                return getPeaksOverride?.call(clip) ??
                    List<double>.filled(32, 0.35, growable: false);
              },
              waveformDetailLookup: waveformDetailLookup,
              onWaveformDetailViewportSettled: onWaveformDetailViewportSettled,
              getY: (clip) => clip.y,
              onSelectRow: onSelectRow ?? (_) {},
              recordingInProgress: isRecording,
              onToggleExpanded: (_) {},
              onAddRow: () async {},
              onAddInstrumentLane: onAddInstrumentLane,
              onOpenCaptureDeck: onOpenCaptureDeck,
              onGroupRowsPressed: onGroupRowsPressed,
              onCancelRowGroupingPressed: onCancelRowGroupingPressed,
              onInsertRowAbove: (_) async {},
              onInsertRowBelow: (_) async {},
              onAddAudioToRow: onAddAudioToRow,
              onChangeInstrumentLane: onChangeInstrumentLane,
              onDeleteRow: onDeleteRow ?? (_) async {},
              onDeleteRows: onDeleteRows,
              onMoveRow: onMoveRow ?? (_, __) async {},
              onMoveRows: onMoveRows,
              onDuplicateRows: onDuplicateRows,
              onRenameRow: (_, __) async {},
              onRenameRowGroup: onRenameRowGroup,
              onSetRowIcon: (_, __) async {},
              instrumentIconForRow: instrumentIconForRow,
              onSetRowColor: onSetRowColor,
              onCreateRowGroup: onCreateRowGroup,
              onRemoveRowFromGroup: onRemoveRowFromGroup,
              onToggleRowGroupCollapsed: onToggleRowGroupCollapsed,
              rowGroupingSelectionMode: rowGroupingSelectionMode,
              groupingSelectedRows: groupingSelectedRows,
              onToggleGroupingRowSelection: onToggleGroupingRowSelection,
              onMoveClipCommit: onMoveClipCommit,
              onTrimClip: (_, __, ___, {newStartMs}) {},
              onTrimClipCommit:
                  onTrimClipCommit ??
                  (_, __, ___, ____, _____, ______, {newStartMs}) {},
              transportClockListenable:
                  transportClockListenable ??
                  ValueNotifier<Duration>(Duration.zero),
              onScrubRequested: onScrubRequested ?? (_) {},
              isPlaying: isPlaying,
              maxDuration: const Duration(seconds: 30),
              bpm: bpm,
              beatsPerBar: beatsPerBar,
              selectedClipIndex: selectedClipIndex,
              selectedClipIndices: selectedClipIndices,
              isRecording: isRecording,
              recordingRowIndex: recordingRowIndex,
              recordingStartMs: recordingStartMs,
              recordingPeaks: recordingPeaks,
              recordingPeakTimesMs: recordingPeakTimesMs,
              getRowEffects: (_) async => rowEffects,
              getRowEffectIds: (_) async => List<String>.generate(
                rowEffects.length,
                (index) => 'fx_$index',
                growable: false,
              ),
              getRowEffectBypassState: (_, __) async => false,
              insertRowEffect: onInsertRowEffect ?? (_, __) async {},
              removeRowEffect: onRemoveRowEffect ?? (_, __, ___, ____) async {},
              reorderRowEffects: onReorderRowEffects ?? (_, __, ___) async {},
              setRowEffectBypassed:
                  onSetRowEffectBypassed ?? (_, __, ___) async {},
              getRowPluginParameters: (_, __) async =>
                  const <Map<String, dynamic>>[],
              setRowEffectParam:
                  onSetRowEffectParam ?? (_, __, ___, ____) async {},
              scanPlugins: () async => const <Map<String, dynamic>>[],
              setTrackAutomationPoints: (_, __) async {},
              onAutomationCommit: (_, __, ___) {},
              setRowGain: onSetRowGain ?? (_, __) async {},
              onRowGainCommit: onRowGainCommit ?? (_, __, ___) {},
              muteRow: onMuteRow ?? (_, __) async {},
              soloRow: onSoloRow ?? (_, __) async {},
              setRowPan: onSetRowPan ?? (_, __) async {},
              onRowPanCommit: onRowPanCommit ?? (_, __, ___) {},
              setClipGain: (_, __) async {},
              onClipGainCommit: (_, __, ___) {},
              setClipPitch: (_, __) async {},
              onClipPitchCommit: (_, __, ___) {},
              onDisableClipTempoFollow: (_) async {},
              onAdjustClipToTempo: (_) async {},
              onStretchClipToTempoPreservePitch: (_) async {},
              onDetectClipTempoAndSetProjectTempo: (_) async {},
              onStretchClip: (_, __, {newStartMs}) {},
              onStretchClipCommit: (_) async {},
              onCopyClip: onCopyClip ?? (_) {},
              onCreateSamplerFromClip: onCreateSamplerFromClip,
              canReplaceSamplerSource: canReplaceSamplerSource,
              onReplaceSamplerSource: onReplaceSamplerSource,
              onDeleteClip: onDeleteClip ?? (_) async {},
              onStartClipLoopPreview: onStartClipLoopPreview,
              onSeekClipLoopPreview: onSeekClipLoopPreview,
              onStopClipLoopPreview: onStopClipLoopPreview,
              hasCopiedClip: hasCopiedClip,
              canPasteClipAtRow: canPasteClipAtRow,
              onPasteClipAt: onPasteClipAt ?? (_, __) async => false,
              onClearCopiedClip: onClearCopiedClip,
              onCopyClips: onCopyClips,
              onStepDuplicateClips: onStepDuplicateClips,
              onDeleteClips: null,
              onCutClipAt: onCutClipAt,
              onOpenMidiClip: onOpenMidiClip,
              onOpenInstrumentUi: onOpenInstrumentUi,
              canOpenInstrumentUi: canOpenInstrumentUi,
              onOpenAudioClipOptionsPanel: onOpenAudioClipOptionsPanel,
              onCreateMidiClipInInstrumentLane:
                  onCreateMidiClipInInstrumentLane,
              onStemSeparation: null,
              onSelectionChanged: onSelectionChanged,
              onLoopRegionChanged: onLoopRegionChanged,
              onLoopToggle: onLoopToggle,
              loopEnabled: loopEnabled,
              loopStartMs: loopStartMs,
              loopEndMs: loopEndMs,
              mode: 'Pro',
              onPluginParamCommit: onPluginParamCommit,
              onPresetCommit: null,
              onRowEffectSelected: onRowEffectSelected,
              onCopyRowEffects: onCopyRowEffects,
              onPasteRowEffects: onPasteRowEffects,
              onClearRowEffects: onClearRowEffects,
              hasCopiedRowEffects: hasCopiedRowEffects,
              registerRowFxRefresher: null,
              registerRowFxPlaybackRefresher: null,
              onSnapSettingsChanged: onSnapSettingsChanged,
              onTutorialTimelineScrolled: onTutorialTimelineScrolled,
              onTutorialTimelineZoomed: onTutorialTimelineZoomed,
              meters: MeterBus(numRows: rows.length),
              getRowCompressorMeter: (_, __) async => const <double>[0.0, 0.0],
              getRowEqWaveform: (_, __, ___) async => const <double>[0.0, 0.0],
              getRowStereoScope: (_, __, ___) async => const <double>[0.0, 0.0],
              onExternalSampleDrop: onExternalSampleDrop,
              onExternalSampleDropToNewRow: onExternalSampleDropToNewRow,
              onExternalSampleNewRowUnavailable:
                  onExternalSampleNewRowUnavailable,
              canCreateRowFromSampleDrop: canCreateRowFromSampleDrop,
              onExternalSampleDragEntered: null,
              externalSampleDragActive: false,
              externalSampleDragPassThrough: externalSampleDragPassThrough,
              tutorialHighlighter: tutorialHighlighter,
              bottomDockInset: bottomDockInset,
              useTabletDawLayout: useTabletDawLayout,
              horizontalScrollbarInsets: horizontalScrollbarInsets,
            ),
            if (sampleDragSource != null)
              Positioned(left: 8, top: 8, child: sampleDragSource),
          ],
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'cached waveform pixels track gain trim reverse stretch and source edits',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      final controller = AudioCanvasTimelineController();
      try {
        final clip = await _buildClip(durationMs: 30000);
        var peaks = List<double>.generate(20000, (i) => (i % 97 + 1) / 98);
        var stretch = 1.0;
        Widget harness(int revision) => _buildHarness(
          clips: [clip],
          controller: controller,
          onMoveClipCommit: (_, __, ___) async {},
          clipVisualRevision: revision,
          getPeaksOverride: (_) => peaks,
          getTimelineDurationOverride: (clip) =>
              (clip.trimEnd - clip.trimStart).inMilliseconds * stretch,
        );
        await tester.pumpWidget(harness(0));
        await tester.pumpAndSettle();
        controller.panByMs(2600);
        await tester.pumpAndSettle();
        final edits = <VoidCallback>[
          () {},
          () => clip.gain = 0.25,
          () => clip.trimStart = const Duration(milliseconds: 503),
          () => clip.isReversed = true,
          () => stretch = 1.7,
          () => peaks = List<double>.filled(20000, 0.8),
        ];
        for (var index = 0; index < edits.length; index++) {
          edits[index]();
          await tester.pumpWidget(harness(index));
          await tester.pumpAndSettle();
          final cached = await _renderTimelineForeground(tester);
          await tester.pumpWidget(harness(-1));
          await tester.pumpAndSettle();
          final direct = await _renderTimelineForeground(tester);
          expect(cached.rgbaBytes, direct.rgbaBytes, reason: 'edit $index');
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('new waveform detail invalidates pixels without a clip edit', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    final lookup = _CountingWaveformDetail();
    try {
      final clip = await _buildClip(durationMs: 30000);
      final peaks = List<double>.filled(20000, 0.35);
      await tester.pumpWidget(
        _buildHarness(
          clips: [clip],
          onMoveClipCommit: (_, __, ___) async {},
          clipVisualRevision: 0,
          getPeaksOverride: (_) => peaks,
          waveformDetailLookup: lookup,
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      for (var i = 0; i < 2; i++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: _desktopClipCenter(tester),
            scrollDelta: const Offset(0, -600),
          ),
        );
        await tester.pump();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(lookup.reads, greaterThan(0));
      final before = await _renderTimelineForeground(tester);
      final reads = lookup.reads;
      lookup.peak = 0.9;
      lookup.notifyListeners();
      await tester.pump();
      final after = await _renderTimelineForeground(tester);
      expect(lookup.reads, greaterThan(reads));
      expect(after.rgbaBytes, isNot(before.rgbaBytes));
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      lookup.dispose();
      _setTestTargetPlatform(null);
    }
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('mobile scrolling reuses waveform tiles on $platform', (
      tester,
    ) async {
      _setTestTargetPlatform(platform);
      final clock = ValueNotifier<Duration>(const Duration(seconds: 5));
      final controller = AudioCanvasTimelineController();
      try {
        final clip = await _buildClip(durationMs: 30000);
        final peaks = List<double>.generate(20000, (i) => (i % 97 + 1) / 98);
        Widget harness(int revision) => _buildHarness(
          clips: [clip],
          controller: controller,
          onMoveClipCommit: (_, __, ___) async {},
          transportClockListenable: clock,
          clipVisualRevision: revision,
          getPeaksOverride: (_) => peaks,
          isPlaying: true,
        );
        await tester.pumpWidget(harness(0));
        await tester.pumpAndSettle();
        dynamic painter = _timelineForegroundPainter(tester);
        final initialOffset = painter.scrollOffsetMs as double;
        final initialPlayhead = painter.playheadPx as double;
        final cache = painter.waveformDrawingCache as WaveformDrawingCache;
        for (var frame = 0; frame < 120; frame++) {
          final before = cache.tilesCreated;
          clock.value += const Duration(milliseconds: 16);
          await tester.pump(const Duration(milliseconds: 16));
          expect(cache.tilesCreated - before, lessThanOrEqualTo(2));
          painter = _timelineForegroundPainter(tester);
          expect(painter.playheadPx, initialPlayhead);
        }
        expect(painter.scrollOffsetMs, greaterThan(initialOffset));
        expect(cache.cacheHits, greaterThan(100));
        expect(cache.tilesCreated, lessThan(20));
        final fallback = cache.fallbackColumns;
        clock.value += const Duration(milliseconds: 16);
        await tester.pump(const Duration(milliseconds: 16));
        expect(cache.fallbackColumns, fallback);

        // A gain edit invalidates the old pixels on the next frame.
        final created = cache.tilesCreated;
        clip.gain = 0.25;
        await tester.pumpWidget(harness(1));
        await tester.pump();
        expect(cache.tilesCreated, greaterThan(created));

        // Memory pressure and reopening must not retain disposed GPU handles.
        tester.binding.handleMemoryPressure();
        expect(cache.cachedPixels, 0);
        clock.value += const Duration(milliseconds: 16);
        await tester.pump(const Duration(milliseconds: 16));
        expect(cache.cachedPixels, greaterThan(0));
        await tester.pumpWidget(const SizedBox.shrink());
        expect(cache.cachedPixels, 0);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        clock.dispose();
        controller.dispose();
        _setTestTargetPlatform(null);
      }
    });
  }

  testWidgets('moving desktop cursor reuses timeline paint until content changes', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    final clock = ValueNotifier<Duration>(const Duration(milliseconds: 100));
    final controller = AudioCanvasTimelineController();
    try {
      var waveformReads = 0;
      final clips = [await _buildClip()];
      Widget harness({int revision = 0, bool recording = false}) => _buildHarness(
        clips: clips,
        controller: controller,
        onMoveClipCommit: (_, __, ___) async {},
        transportClockListenable: clock,
        clipVisualRevision: revision,
        onReadPeaks: () => waveformReads++,
        isPlaying: true,
        isRecording: recording,
        recordingRowIndex: 0,
        recordingPeaks: const [0.8, 0.9],
        recordingPeakTimesMs: const [0, 100],
      );
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      expect(waveformReads, greaterThan(0));
      final painted = waveformReads;
      final dynamic before = _timelineForegroundPainter(tester);
      for (int i = 1; i <= 10; i++) {
        clock.value = Duration(milliseconds: 100 + i * 16);
        await tester.pump(const Duration(milliseconds: 16));
      }
      final dynamic after = _timelineForegroundPainter(tester);
      expect(after.playheadPx, isNot(before.playheadPx));
      expect(after.scrollOffsetMs, before.scrollOffsetMs);
      expect(waveformReads, painted,
          reason: 'Moving the cursor must not redraw clip waveforms.');

      await tester.pumpWidget(harness(revision: 1));
      await tester.pumpAndSettle();
      expect(waveformReads, greaterThan(painted));
      final changed = waveformReads;
      controller.panByMs(200);
      await tester.pumpAndSettle();
      expect(waveformReads, greaterThan(changed));

      await tester.pumpWidget(harness(revision: 1, recording: true));
      await tester.pumpAndSettle();
      final recordingReads = waveformReads;
      clock.value += const Duration(milliseconds: 16);
      await tester.pump(const Duration(milliseconds: 16));
      expect(waveformReads, greaterThan(recordingReads),
          reason: 'Live recording previews must continue growing.');
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      clock.dispose();
      controller.dispose();
      _setTestTargetPlatform(null);
    }
  });

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    final desktop = platform == TargetPlatform.macOS;
    testWidgets(
      '${desktop ? 'desktop' : platform.name} tutorial anchors identify headers, tabs and effect tiles',
      (tester) async {
        _setTestTargetPlatform(platform);
        final highlighter = MixChangeHighlighter();
        final controller = AudioCanvasTimelineController();
        try {
          final clip = await _buildClip();
          await tester.pumpWidget(
            _buildHarness(
              clips: [clip],
              controller: controller,
              useTabletDawLayout: desktop,
              tutorialHighlighter: highlighter,
              rowEffects: const ['EQ'],
              onMoveClipCommit: (_, __, ___) async {},
            ),
          );
          await tester.pumpAndSettle();
          expect(
            highlighter.targetBounds(const [HaloKey('row:0:header')]),
            hasLength(1),
          );
          controller.ensureRowExpanded(0, tab: 0);
          await tester.pumpAndSettle();
          expect(
            highlighter.targetBounds(const [HaloKey('row:0:volume_tab')]),
            hasLength(1),
          );
          expect(
            highlighter.targetBounds(const [HaloKey('row:0:mixer')]),
            isNotEmpty,
          );
          expect(
            highlighter.targetBounds(const [HaloKey('row:0:effects_tab')]),
            hasLength(1),
          );
          expect(
            highlighter.targetBounds(const [HaloKey('row:0:automation_tab')]),
            hasLength(1),
          );
          controller.ensureRowExpanded(0, tab: 1);
          await tester.pumpAndSettle();
          final add = highlighter.targetBounds(const [
            HaloKey('row:0:add_effect'),
          ]);
          final effect = highlighter.targetBounds(const [
            HaloKey('tutorial:row:0:effect:0'),
          ]);
          expect(add, hasLength(1));
          expect(effect, hasLength(1));
          if (!desktop) {
            expect(effect.single.overlaps(add.single), isFalse);
            expect(effect.single.center.dy, lessThan(add.single.center.dy));
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          highlighter.dispose();
          _setTestTargetPlatform(null);
        }
      },
    );
  }

  for (final shortcut in [LogicalKeyboardKey.keyV, LogicalKeyboardKey.keyB]) {
    testWidgets('Comment mode blocks music ${shortcut.keyLabel} but Select still edits', (tester) async {
      final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('comment_shortcuts_')))!;
      final comments = ProjectCommentsController(directory: dir, authorRef: 'me',
        authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en', enabled: true);
      final timeline = AudioCanvasTimelineController();
      final clip = await _buildClip();
      var mutations = 0;
      await tester.runAsync(comments.load);
      await tester.pumpWidget(_buildHarness(clips: [clip], controller: timeline,
        comments: comments, selectedClipIndex: 0, selectedClipIndices: const [0], hasCopiedClip: true,
        onMoveClipCommit: (_, __, ___) async {},
        onPasteClipAt: (_, __) async { mutations++; return true; },
        onStepDuplicateClips: (_, __) async { mutations++; return true; }));
      await tester.pumpAndSettle();
      Future<void> press() async {
        tester.widget<Focus>(find.byWidgetPredicate((w) =>
          w is Focus && w.focusNode?.debugLabel == 'Audio timeline')).focusNode!.requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(shortcut);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pumpAndSettle();
      }
      unawaited(timeline.showToolMenu()); await tester.pumpAndSettle();
      await tester.tap(find.text('Comment')); await tester.pumpAndSettle();
      await press();
      expect(mutations, 0);
      unawaited(timeline.showToolMenu()); await tester.pumpAndSettle();
      await tester.tap(find.text('Select')); await tester.pumpAndSettle();
      await press();
      expect(mutations, 1);
      await tester.runAsync(comments.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
      comments.dispose(); timeline.dispose();
      await tester.runAsync(() => dir.delete(recursive: true));
    });
  }

  for (final selectClip in [false, true]) {
    testWidgets('comment reply typing bypasses timeline shortcuts (clip selected: $selectClip)', (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      addTearDown(() => _setTestTargetPlatform(null));
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('comment_reply_keyboard_'),
      ))!;
      final comments = ProjectCommentsController(
        directory: dir, authorRef: 'me',
        authorDisplaySnapshot: const {'displayName': 'Me'},
        originalLanguage: 'en', enabled: true,
      );
      final replyFocus = FocusNode();
      final timeline = AudioCanvasTimelineController();
      final clip = await _buildClip();
      final mutations = <String>[];
      await tester.runAsync(() async {
        await comments.load();
        comments.beginDraft(TimelineCommentAnchor(timeUs: 1000000),
          ProjectCommentCreationContext(timeUs: 1000000, tempo: 120,
            meterNumerator: 4, meterDenominator: 4, musicDigest: 'source'));
        comments.composer.text = 'Timeline note';
        await comments.post();
        comments.openThread(comments.threads.single.id);
      });
      await tester.pumpWidget(AnimatedBuilder(
        animation: comments,
        builder: (_, __) => _buildHarness(
          clips: [clip], controller: timeline, comments: comments,
          commentReplyFocus: replyFocus, useTabletDawLayout: true,
          selectedClipIndex: selectClip ? 0 : -1,
          selectedClipIndices: selectClip ? const [0] : const [],
          onMoveClipCommit: (_, __, ___) async {},
          onDeleteRow: (_) async => mutations.add('row delete'),
          onDeleteClip: (_) async => mutations.add('clip delete'),
          onCopyClips: (_) => mutations.add('copy'),
          onStepDuplicateClips: (_, __) async {
            mutations.add('duplicate');
            return true;
          },
        ),
      ));
      await tester.pumpAndSettle();
      final reply = find.byKey(const Key('project_comment_reply'));
      await tester.tap(reply);
      await tester.enterText(reply, 'Reply text');
      await tester.pumpAndSettle();
      expect(replyFocus.hasFocus, isTrue);
      final tool = timeline.topControlsState.toolLabel;
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(find.text('Delete this row and all its clips?'), findsNothing);
      expect(mutations, isEmpty);
      expect(comments.replyComposer.text, 'Reply tex');
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      for (final key in [LogicalKeyboardKey.keyV, LogicalKeyboardKey.keyB,
        LogicalKeyboardKey.keyC, LogicalKeyboardKey.keyD, LogicalKeyboardKey.space]) {
        await tester.sendKeyEvent(key);
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(mutations, isEmpty);
      expect(timeline.topControlsState.toolLabel, tool);
      expect(replyFocus.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
      await tester.runAsync(comments.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
      comments.dispose(); replyFocus.dispose(); timeline.dispose();
      await tester.runAsync(() => dir.delete(recursive: true));
      _setTestTargetPlatform(null);
    });
  }

  for (final wide in [true, false]) {
    testWidgets('comment conversation Escape keeps only the wide list ($wide)', (tester) async {
      _setTestTargetPlatform(TargetPlatform.iOS);
      addTearDown(() => _setTestTargetPlatform(null));
      final dir = await tester.runAsync(() => Directory.systemTemp.createTemp('timeline_comment_list_'));
      final comments = ProjectCommentsController(directory: dir!, authorRef: 'me',
        authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en', enabled: true);
      final replyFocus = FocusNode();
      final clip = await _buildClip();
      await tester.runAsync(() async {
        await comments.load();
        comments.beginDraft(TimelineCommentAnchor(timeUs: 1000000),
          ProjectCommentCreationContext(timeUs: 1000000, tempo: 120,
            meterNumerator: 4, meterDenominator: 4, musicDigest: 'source'));
        comments.composer.text = 'Timeline note';
        expect(await comments.post(), true);
        comments.showList();
        comments.openThread(comments.threads.single.id);
        comments.replyComposer.text = 'Private reply';
        await comments.flushDrafts();
      });
      await tester.pumpWidget(AnimatedBuilder(animation: comments,
        builder: (_, __) => _buildHarness(clips: [clip], comments: comments,
          commentReplyFocus: replyFocus, useTabletDawLayout: wide, canEdit: () => false,
          onMoveClipCommit: (_, __, ___) async {})));
      await tester.pumpAndSettle();
      expect(find.byType(ProjectCommentThreadCard), findsOneWidget);
      Focus.of(tester.element(find.byType(ProjectCommentsTimelineOverlay))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(comments.surface, wide ? CommentSurface.list : CommentSurface.none);
      expect(find.byType(ProjectCommentThreadCard), findsNothing);
      expect(comments.replyComposer.text, 'Private reply');
      if (wide) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(comments.surface, CommentSurface.none);
      }
      expect(clip.offset, 0);
      expect(tester.takeException(), isNull);
      await tester.runAsync(comments.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
      comments.dispose(); replyFocus.dispose();
      await tester.runAsync(() => dir.delete(recursive: true));
      _setTestTargetPlatform(null);
    });
  }

  for (final canEdit in [true, false]) {
    testWidgets('Comment tool enables visibility independently of other tools (canEdit: $canEdit)', (tester) async {
      final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('comment_tool_visibility_')))!;
      final savedVisibility = <bool>[];
      final comments = ProjectCommentsController(directory: dir, authorRef: 'me',
        authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en',
        persistEnabled: (value) async { savedVisibility.add(value); });
      final timeline = AudioCanvasTimelineController();
      await tester.runAsync(comments.load);
      await tester.pumpWidget(AnimatedBuilder(animation: comments,
        builder: (_, __) => _buildHarness(clips: [], controller: timeline,
          comments: comments, canEdit: () => canEdit,
          onMoveClipCommit: (_, __, ___) async => fail('Tool selection must not edit music'))));
      await tester.pumpAndSettle();
      expect(comments.enabled, isFalse);
      expect(timeline.topControlsState.toolLabel, 'Select');

      Future<void> choose(String tool) async {
        unawaited(timeline.showToolMenu());
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('timeline_tool_menu_$tool')));
        await tester.pumpAndSettle();
      }

      await choose('comment');
      expect(comments.enabled, isTrue);
      expect(savedVisibility, [true]);
      expect(timeline.topControlsState.toolLabel, 'Comment');
      await choose('pencil');
      expect(comments.enabled, isTrue);
      expect(timeline.topControlsState.toolLabel, 'Select');

      await tester.runAsync(() async { comments.setEnabled(false); await comments.flushDrafts(); });
      await tester.pumpAndSettle();
      await tester.runAsync(() async { comments.setEnabled(true); await comments.flushDrafts(); });
      await tester.pumpAndSettle();
      expect(timeline.topControlsState.toolLabel, 'Select');
      await choose('comment');
      timeline.leaveCommentTool();
      await tester.pumpAndSettle();
      expect(timeline.topControlsState.toolLabel, 'Select');
      expect(comments.enabled, isTrue);
      await choose('comment');
      await tester.runAsync(() async { comments.setEnabled(false); await comments.flushDrafts(); });
      await tester.pumpAndSettle();
      expect(timeline.topControlsState.toolLabel, 'Select');
      await choose('comment');
      expect(comments.enabled, isTrue);
      expect(timeline.topControlsState.toolLabel, 'Comment');
      await tester.runAsync(comments.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
      comments.dispose(); timeline.dispose();
      await tester.runAsync(() => dir.delete(recursive: true));
    });
  }

  testWidgets('Comment tool places clip and timeline points without music mutations', (tester) async {
    final dir = await tester.runAsync(() => Directory.systemTemp.createTemp('timeline_comments_'));
    final comments = ProjectCommentsController(directory: dir!, authorRef: 'me',
      authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en', enabled: true);
    await tester.runAsync(comments.load);
    final clip = await _buildClip();
    final timeline = AudioCanvasTimelineController();
    var moves = 0, deletes = 0;
    final placements = <(int, int?, int?)>[];
    Widget build() => _buildHarness(clips: [clip], controller: timeline, comments: comments,
      onCommentPlacement: (time, clip, row) => placements.add((time, clip, row)),
      onDeleteClip: (_) async { deletes++; },
      onMoveClipCommit: (_, __, ___) async { moves++; });
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    final point = _clipCenter(tester);
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    unawaited(timeline.showToolMenu());
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Comment')).dy,
        greaterThan(tester.getTopLeft(find.text('Delete')).dy));
    await tester.tap(find.text('Comment'));
    await tester.pumpAndSettle();
    expect(timeline.topControlsState.toolLabel, 'Comment');
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    expect(placements.single.$2, 0);
    expect(placements.single.$3, 0);
    await tester.tapAt(point + const Offset(160, 0));
    await tester.pumpAndSettle();
    expect(placements.last.$2, isNull);
    final count = placements.length;
    await tester.dragFrom(point, const Offset(60, 0));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(placements, hasLength(count));
    expect((moves, deletes, clip.offset), (0, 0, 0.0));
    comments.setEnabled(false);
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    expect(timeline.topControlsState.toolLabel, 'Select');
    unawaited(timeline.showToolMenu());
    await tester.pumpAndSettle();
    expect(find.text('Comment'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.runAsync(comments.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
    comments.dispose(); timeline.dispose();
    await tester.runAsync(() => dir.delete(recursive: true));
  });

  testWidgets('comment keyboard placement uses the selected row in a Viewer timeline', (tester) async {
    _setTestTargetPlatform(defaultTargetPlatform);
    addTearDown(() => _setTestTargetPlatform(null));
    final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('comment_keyboard_row_')))!;
    final comments = ProjectCommentsController(directory: dir, authorRef: 'me',
      authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en', enabled: true);
    final timeline = AudioCanvasTimelineController();
    final placements = <(int, int?, int?)>[];
    await tester.runAsync(comments.load);
    await tester.pumpWidget(_buildHarness(clips: [], controller: timeline,
      comments: comments, rowsOverride: _namedTrackRows(2), canEdit: () => false,
      onCommentPlacement: (time, clip, row) => placements.add((time, clip, row)),
      onMoveClipCommit: (_, __, ___) async => fail('Viewer music mutation')));
    await tester.pumpAndSettle();
    await _tapRowHeader(tester, 1);
    unawaited(timeline.showToolMenu());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Comment'));
    await tester.pumpAndSettle();
    tester.widget<Focus>(find.byWidgetPredicate((widget) => widget is Focus &&
      widget.focusNode?.debugLabel == 'Audio timeline')).focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(placements.single.$2, isNull);
    expect(placements.single.$3, 1);
    await tester.runAsync(comments.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
    comments.dispose(); timeline.dispose();
    await tester.runAsync(() => dir.delete(recursive: true));
  }, variant: TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('timeline navigation abandons an empty placement but keeps written drafts', (tester) async {
    _setTestTargetPlatform(defaultTargetPlatform);
    addTearDown(() => _setTestTargetPlatform(null));
    final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('empty_comment_navigation_')))!;
    final comments = ProjectCommentsController(directory: dir, authorRef: 'me',
      authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en', enabled: true);
    final clip = await _buildClip();
    final reply = FocusNode();
    await tester.runAsync(comments.load);
    void place() => comments.beginDraft(TimelineCommentAnchor(timeUs: 1000000),
      ProjectCommentCreationContext(timeUs: 1000000, tempo: 120,
        meterNumerator: 4, meterDenominator: 4, musicDigest: 'source'));
    await tester.pumpWidget(AnimatedBuilder(animation: comments,
      builder: (_, __) => _buildHarness(clips: [clip], comments: comments,
        commentReplyFocus: reply, canEdit: () => false,
        onMoveClipCommit: (_, __, ___) async => fail('Navigation must not edit music'))));
    place(); await tester.pump();
    expect(find.byKey(const ValueKey('comment_pin_draft')), findsOneWidget);
    await tester.dragFrom(_clipCenter(tester) + const Offset(100, 0), const Offset(-90, 0));
    await tester.pump();
    expect(comments.pendingAnchor, isNull);
    expect(find.byKey(const ValueKey('comment_pin_draft')), findsNothing);
    place(); comments.composer.text = 'Keep this target'; await tester.pump();
    final anchor = comments.pendingAnchor;
    await tester.sendEventToBinding(PointerScrollEvent(position: _clipCenter(tester),
      scrollDelta: const Offset(90, 0)));
    await tester.pump();
    expect(comments.draftPinVisible, false);
    expect(comments.pendingAnchor, anchor);
    expect(comments.composer.text, 'Keep this target');
    expect(comments.threads, isEmpty);
    await tester.runAsync(comments.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
    comments.dispose(); reply.dispose();
    await tester.runAsync(() => dir.delete(recursive: true));
  }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS}));

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    for (final blocked in ['none', 'other author', 'missing capability']) {
      testWidgets('cloud comment hold drag on $platform with $blocked', (
        tester,
      ) async {
        _setTestTargetPlatform(platform);
        try {
          SharedPreferences.setMockInitialValues({});
          final library = (await tester.runAsync(
            () => Directory.systemTemp.createTemp('cloud_comment_drag_'),
          ))!;
          final fixture = CloudCommentDragFixture(
            library,
            author: blocked == 'other author' ? 'other' : 'owner',
            canMove: blocked != 'missing capability',
          );
          final comments = (await tester.runAsync(fixture.open))!;
          final replyFocus = FocusNode();
          final seeks = <double>[];
          final clock = ValueNotifier(Duration.zero);
          await tester.pumpWidget(
            AnimatedBuilder(
              animation: comments,
              builder: (_, __) => _buildHarness(
                clips: [],
                rowsOverride: _namedTrackRows(2),
                comments: comments,
                commentReplyFocus: replyFocus,
                transportClockListenable: clock,
                onScrubRequested: (ms) {
                  seeks.add(ms);
                  clock.value = Duration(microseconds: (ms * 1000).round());
                },
                onMoveClipCommit: (_, __, ___) async =>
                    fail('Comment drag moved music'),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final id = comments.threads.single.id;
          final pin = find.byKey(ValueKey('comment_pin_$id'));
          final original = comments.threads.single.anchor.toJson();
          final originalScroll =
              ((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs
                  as double);
          expect(
            comments.canMoveThread(comments.threads.single),
            blocked == 'none',
          );
          for (final opened in [false, true]) {
            if (opened) {
              await tester.tap(pin);
              await tester.pumpAndSettle();
              expect(comments.isThreadOpen, true);
            }
            final before = comments.threads.single.anchor.toJson();
            final gesture = await tester.startGesture(
              tester.getCenter(pin),
              kind: platform == TargetPlatform.macOS
                  ? PointerDeviceKind.mouse
                  : PointerDeviceKind.touch,
            );
            await gesture.moveBy(const Offset(4, 2));
            await tester.pump(const Duration(milliseconds: 200));
            expect(tester.widget<ProjectCommentPin>(pin).moving, false);
            if (platform != TargetPlatform.macOS) {
              await tester.pump(const Duration(milliseconds: 400));
              expect(
                tester.widget<ProjectCommentPin>(pin).moving,
                blocked == 'none',
              );
            }
            // Desktop mouse drags pick up the pin without a long-press delay.
            final direction = blocked == 'none' ? 1.0 : -1.0;
            await gesture.moveBy(Offset(30 * direction, 0));
            await tester.pump();
            expect(tester.widget<ProjectCommentPin>(pin).moving, blocked == 'none');
            await gesture.moveBy(Offset(20 * direction, 0));
            await tester.pump();
            await tester.runAsync(() async {
              await gesture.up();
              await comments.flushDrafts();
              if (blocked == 'none') {
                for (
                  var retry = 0;
                  retry < 100 &&
                      comments.threads.single.version != (opened ? 3 : 2);
                  retry++
                ) {
                  await Future<void>.delayed(const Duration(milliseconds: 10));
                }
              }
            });
            await tester.pumpAndSettle();
            if (blocked == 'none') {
              expect(
                ((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs
                    as double),
                originalScroll,
                reason: 'Moving a comment must not pan the timeline.',
              );
              expect(comments.threads.single.anchor.toJson(), isNot(before));
              expect(comments.threads.single.version, opened ? 3 : 2);
              expect(fixture.moves, hasLength(opened ? 2 : 1));
            } else {
              expect(comments.threads.single.anchor.toJson(), original);
              expect(fixture.moves, isEmpty);
            }
          }
          if (blocked == 'none') {
            final persisted = comments.threads.single.anchor.toJson();
            await tester.pumpWidget(const SizedBox.shrink());
            comments.dispose();
            fixture.controllers.remove(comments);
            final reopened = (await tester.runAsync(fixture.open))!;
            expect(reopened.threads.single.anchor.toJson(), persisted);
            expect(reopened.threads.single.version, 3);
          } else {
            expect(
              ((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs
                  as double),
              isNot(originalScroll),
              reason: 'Blocked pickup must still allow navigation.',
            );
            if (platform != TargetPlatform.macOS) expect(seeks, isNotEmpty);
            await tester.pumpWidget(const SizedBox.shrink());
          }
          clock.dispose();
          replyFocus.dispose();
          await tester.runAsync(fixture.dispose);
        } finally {
          _setTestTargetPlatform(null);
        }
      });
    }
  }

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('hold drags an imported comment from the current account on $platform', (tester) async {
      _setTestTargetPlatform(platform);
      try {
        SharedPreferences.setMockInitialValues({});
        final library = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('imported_comment_drag_')))!;
        final fixture = CloudCommentDragFixture(library, imported: true);
        final comments = (await tester.runAsync(fixture.open))!;
        final reply = FocusNode();
        await tester.pumpWidget(AnimatedBuilder(animation: comments,
          builder: (_, __) => _buildHarness(clips: [], rowsOverride: _namedTrackRows(2),
            comments: comments, commentReplyFocus: reply,
            onMoveClipCommit: (_, __, ___) async => fail('Comment drag moved music'))));
        await tester.pumpAndSettle();
        final before = comments.threads.single;
        final pin = find.byKey(ValueKey('comment_pin_${before.id}'));
        final scroll = (_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs;
        final gesture = await tester.startGesture(tester.getCenter(pin),
          kind: platform == TargetPlatform.macOS ? PointerDeviceKind.mouse : PointerDeviceKind.touch);
        await gesture.moveBy(const Offset(4, 2));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.widget<ProjectCommentPin>(pin).moving, isFalse);
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.widget<ProjectCommentPin>(pin).moving, isTrue);
        await gesture.moveBy(const Offset(30, 0));
        await tester.pump();
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump();
        expect((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs, scroll);
        await tester.runAsync(() async {
          await gesture.up();
          await comments.flushDrafts();
          for (var i = 0; i < 100 && comments.threads.single.version != 2; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();
        expect(fixture.moves, hasLength(1));
        expect(comments.threads.single.anchor.toJson(), isNot(before.anchor.toJson()));
        expect(comments.threads.single.messages.first.toJson(), before.messages.first.toJson());
        await tester.pumpWidget(const SizedBox.shrink());
        reply.dispose();
        await tester.runAsync(fixture.dispose);
      } finally {
        _setTestTargetPlatform(null);
      }
    });
  }

  for (final midi in [false, true]) {
    testWidgets('long-press comment reattaches to ${midi ? 'MIDI' : 'audio'} and ruler without moving music', (tester) async {
      _setTestTargetPlatform(defaultTargetPlatform);
      addTearDown(() => _setTestTargetPlatform(null));
      final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('comment_drag_')))!;
      final comments = ProjectCommentsController(directory: dir, authorRef: 'me',
        authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en', enabled: true);
      final clip = midi ? await _buildMidiClip() : await _buildClip();
      final reply = FocusNode();
      final seeks = <double>[];
      final haptics = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments);
          return null;
        });
      addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
      CommentClipGeometry geometry(AudioTrack clip) => CommentClipGeometry(
        clipRef: clip.clipId, laneRef: clip.rowId.toString(), startUs: 0,
        durationUs: 2000000, sourceStartUs: 0, sourceEndUs: 2000000,
        midiSourceTempo: midi ? 120 : null);
      await tester.runAsync(() async {
        await comments.load();
        comments.beginDraft(TimelineCommentAnchor(timeUs: 1000000, laneRef: '1'),
          ProjectCommentCreationContext(timeUs: 1000000, laneRef: '1', tempo: 120,
            meterNumerator: 4, meterDenominator: 4, musicDigest: 'original'));
        comments.composer.text = 'Reposition this'; await comments.post();
        comments.closeSurface(); comments.selectedThreadId = null;
      });
      await tester.pumpWidget(AnimatedBuilder(animation: comments, builder: (_, __) =>
        _buildHarness(clips: [clip], comments: comments, commentReplyFocus: reply,
          commentGeometry: geometry, onScrubRequested: seeks.add, onMoveClipCommit: (_, __, ___) async => fail('Music moved'))));
      await tester.pumpAndSettle();
      final before = comments.threads.single;
      final pin = find.byKey(ValueKey('comment_pin_${before.id}'));
      AnimatedScale pickupScale() => tester.widget<AnimatedScale>(
        find.descendant(of: pin, matching: find.byType(AnimatedScale)));
      Future<void> move(Offset delta) async {
        haptics.clear();
        expect(tester.widget<ProjectCommentPin>(pin).moving, isFalse);
        expect(pickupScale().scale, 1);
        final gesture = await tester.startGesture(tester.getCenter(pin),
          kind: defaultTargetPlatform == TargetPlatform.macOS ? PointerDeviceKind.mouse : PointerDeviceKind.touch);
        // Real fingers and mice drift slightly while holding for pickup.
        await gesture.moveBy(const Offset(4, 2));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.widget<ProjectCommentPin>(pin).moving, isFalse);
        expect(haptics, isEmpty);
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.widget<ProjectCommentPin>(pin).moving, isTrue);
        expect(pickupScale().scale, 1.2);
        expect(haptics, ['HapticFeedbackType.mediumImpact']);
        await gesture.moveBy(delta); await tester.pump();
        final droppedPosition = tester.getTopLeft(pin);
        final previousAnchor = comments.threads.single.anchor.toJson();
        // Hold the real project write lock so frames render before saving ends.
        late Completer<void> releaseWrite;
        late Future<void> writeLock;
        await tester.runAsync(() async {
          releaseWrite = Completer<void>();
          final entered = Completer<void>();
          writeLock = ProjectFileOperations.exclusive(dir, () async {
            entered.complete();
            await releaseWrite.future;
          });
          await entered.future;
          await gesture.up();
        });
        for (var frame = 0; frame < 3; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(comments.threads.single.anchor.toJson(), previousAnchor);
          expect(tester.getTopLeft(pin), droppedPosition,
            reason: 'Dropping must not flash the old anchor while the move saves.');
          expect(tester.widget<ProjectCommentPin>(pin).moving, isFalse);
        }
        await tester.runAsync(() async {
          releaseWrite.complete();
          await writeLock;
          await comments.flushDrafts();
        });
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(pin), droppedPosition);
        expect(tester.widget<ProjectCommentPin>(pin).moving, isFalse);
        expect(pickupScale().scale, 1);
        expect(haptics, ['HapticFeedbackType.mediumImpact']);
      }
      // Opening the comment replaces its visible stem with the card pointer.
      // That pointer must still expose the same hold-to-move target.
      await tester.tap(pin);
      await tester.pumpAndSettle();
      expect(comments.isThreadOpen, isTrue);
      await move(const Offset(25, 0));
      final attached = comments.threads.single.anchor as ClipCommentAnchor;
      expect(attached.clipRef, clip.clipId);
      if (midi) { expect(attached.sourceBeat, closeTo(2.58, .01)); }
      else { expect(attached.sourceTimeUs, closeTo(1290000, 1000)); }
      await move(const Offset(20, -100));
      final ruler = comments.threads.single.anchor as TimelineCommentAnchor;
      expect(ruler.laneRef, isNull);
      expect(ruler.timeUs, closeTo(1530000, 1000));
      expect(comments.threads.single.creationContext.toJson(), before.creationContext.toJson());
      expect(clip.offset, 0);
      final cancelledPickup = await tester.startGesture(tester.getCenter(pin),
        kind: defaultTargetPlatform == TargetPlatform.macOS ? PointerDeviceKind.mouse : PointerDeviceKind.touch);
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.widget<ProjectCommentPin>(pin).moving, isTrue);
      await cancelledPickup.cancel();
      await tester.pumpAndSettle();
      expect(tester.widget<ProjectCommentPin>(pin).moving, isFalse);
      expect(pickupScale().scale, 1);
      final hapticsBeforeScroll = haptics.length;
      final anchorBeforeScroll = comments.threads.single.anchor.toJson();
      final beforeScroll = tester.getTopLeft(pin);
      final swipe = await tester.startGesture(tester.getCenter(pin));
      await swipe.moveBy(const Offset(-35, 0));
      await swipe.moveBy(const Offset(-15, 0));
      await tester.pump();
      expect(tester.getTopLeft(pin).dx, lessThan(beforeScroll.dx));
      await swipe.up();
      await tester.pumpAndSettle();
      if (defaultTargetPlatform != TargetPlatform.macOS) expect(seeks, isNotEmpty);
      expect(comments.threads.single.anchor.toJson(), anchorBeforeScroll);
      expect(haptics.length, hapticsBeforeScroll);
      final anchorBeforeCancel = comments.threads.single.anchor.toJson();
      final gesture = await tester.startGesture(tester.getCenter(pin),
          kind: defaultTargetPlatform == TargetPlatform.macOS ? PointerDeviceKind.mouse : PointerDeviceKind.touch);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveBy(const Offset(20, 0));
      comments.setEnabled(false); await tester.pump();
      await gesture.up(); await tester.pump();
      expect(comments.threads.single.anchor.toJson(), anchorBeforeCancel);
      await tester.runAsync(comments.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
      comments.dispose(); reply.dispose();
      await tester.runAsync(() => dir.delete(recursive: true));
    }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS}));
  }

  testWidgets('desktop trackpad pinch over comment hit areas zooms the timeline', (tester) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    addTearDown(() => _setTestTargetPlatform(null));
    final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('comment_pinch_')))!;
    final comments = ProjectCommentsController(directory: dir, authorRef: 'me',
      authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en', enabled: true);
    final replyFocus = FocusNode();
    await tester.runAsync(() async {
      await comments.load();
      comments.beginDraft(TimelineCommentAnchor(timeUs: 2000000),
        ProjectCommentCreationContext(timeUs: 2000000, tempo: 120,
          meterNumerator: 4, meterDenominator: 4, musicDigest: 'source'));
      comments.composer.text = 'Pinch over this comment';
      await comments.post();
      comments.closeSurface(); comments.selectedThreadId = null;
    });
    Widget build() => _buildHarness(clips: [], comments: comments,
      commentReplyFocus: replyFocus,
      onMoveClipCommit: (_, __, ___) async => fail('Pinch must not edit music'));
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    final pin = find.byKey(ValueKey('comment_pin_${comments.threads.single.id}'));
    final anchor = comments.threads.single.anchor.toJson();
    for (final target in ['face', 'edge', 'card']) {
      if (target == 'card') {
        comments.openThread(comments.threads.single.id);
        await tester.pumpWidget(build());
        await tester.pumpAndSettle();
      }
      final rect = tester.getRect(pin);
      final point = target == 'card'
          ? tester.getCenter(find.byType(ProjectCommentThreadCard))
          : target == 'edge' ? rect.topLeft + const Offset(2, 10)
          : Offset(rect.center.dx, rect.bottom - 15);
      final dynamic before = _timelineForegroundPainter(tester);
      final scale = before.pixelsPerMs as double;
      final gesture = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await gesture.panZoomStart(point);
      await tester.pump();
      await gesture.panZoomUpdate(point, scale: 1.25);
      await tester.pump();
      await gesture.panZoomEnd();
      await tester.pumpAndSettle();
      final dynamic after = _timelineForegroundPainter(tester);
      expect(after.pixelsPerMs, closeTo(scale * 1.25, .000001));
      expect(comments.threads.single.anchor.toJson(), anchor);
      expect(comments.isThreadOpen, target == 'card');
    }
    expect(tester.takeException(), isNull);
    await tester.runAsync(comments.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
    comments.dispose(); replyFocus.dispose();
    await tester.runAsync(() => dir.delete(recursive: true));
    _setTestTargetPlatform(null);
  });

  testWidgets('comment pins follow clip moves while fixed timeline pins stay put', (tester) async {
    _setTestTargetPlatform(defaultTargetPlatform);
    addTearDown(() => _setTestTargetPlatform(null));
    final dir = await tester.runAsync(() => Directory.systemTemp.createTemp('timeline_comment_pins_'));
    final comments = ProjectCommentsController(directory: dir!, authorRef: 'me',
      authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en', enabled: true);
    final clip = await _buildClip();
    final replyFocus = FocusNode();
    await tester.runAsync(() async {
      await comments.load();
      comments.beginDraft(ClipCommentAnchor.audio(clipRef: clip.clipId, sourceTimeUs: 1000000),
        ProjectCommentCreationContext(timeUs: 1000000, tempo: 120,
          meterNumerator: 4, meterDenominator: 4, musicDigest: 'source', clipRef: clip.clipId));
      comments.composer.text = 'Clip note';
      await comments.post();
      comments.beginDraft(TimelineCommentAnchor(timeUs: 1500000),
        ProjectCommentCreationContext(timeUs: 1500000, tempo: 120,
          meterNumerator: 4, meterDenominator: 4, musicDigest: 'source'));
      comments.composer.text = 'Fixed note';
      await comments.post();
      comments.closeSurface();
      comments.selectedThreadId = null;
      await comments.flushDrafts();
    });
    Widget build({bool tall = false}) => _buildHarness(clips: [clip], comments: comments,
      rowsOverride: tall ? List.generate(10, (index) => TimelineRow(
        rowId: index + 1, name: 'Track ${index + 1}', iconId: 0)) : null,
      commentReplyFocus: replyFocus,
      commentGeometry: (clip) => CommentClipGeometry(clipRef: clip.clipId,
        laneRef: clip.rowId.toString(), startUs: (clip.offset*1000000).round(),
        durationUs: 2000000, sourceStartUs: 0, sourceEndUs: 2000000),
      onMoveClipCommit: (_, __, ___) async {});
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    final clipPin = find.byKey(ValueKey('comment_pin_${comments.threads.first.id}'));
    final fixedPin = find.byKey(ValueKey('comment_pin_${comments.threads.last.id}'));
    expect(tester.widget<ProjectCommentPin>(fixedPin).height,
      closeTo(tester.widget<ProjectCommentPin>(clipPin).height, .1),
      reason: 'Time-only comments need the same row-height stem as clip comments.');
    final fixedStem = find.descendant(of: fixedPin, matching: find.byWidgetPredicate(
      (widget) => widget is ColoredBox && widget.color == ProjectCommentStyle.light));
    expect(tester.getSize(fixedStem).height, greaterThan(35),
      reason: 'The stem must extend from the row top toward the bottom avatar.');
    final beforeClip = tester.getTopLeft(clipPin);
    final beforeFixed = tester.getTopLeft(fixedPin);
    clip.offset = 1;
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(clipPin).dx - beforeClip.dx, closeTo(100, .1));
    expect(tester.getTopLeft(fixedPin), beforeFixed);
    expect(comments.threads.first.creationContext.timeUs, 1000000);
    await tester.runAsync(() async {
      comments.openThread(comments.threads.first.id);
      comments.replyComposer.text = 'A visible reply in a short project';
      await comments.post(reply: true);
    });
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    expect(find.text('A visible reply in a short project').hitTestable(), findsOneWidget);
    expect(tester.getSize(find.byType(ProjectCommentThreadCard)).height, greaterThan(110));
    await tester.runAsync(() async {
      comments.closeSurface();
      await comments.flushDrafts();
    });
    comments.selectedThreadId = null;
    clip.rowIndex = 2;
    await tester.pumpWidget(build(tall: true));
    await tester.pumpAndSettle();
    final beforeScroll = tester.getTopLeft(clipPin);
    final fixedBeforeScroll = tester.getTopLeft(fixedPin);
    _timelineVerticalScrollController(tester).jumpTo(40);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(clipPin).dy, closeTo(beforeScroll.dy - 40, .1));
    expect(tester.getTopLeft(fixedPin), fixedBeforeScroll);
    await tester.runAsync(comments.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
    comments.dispose(); replyFocus.dispose();
    await tester.runAsync(() => dir.delete(recursive: true));
  }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS}));

  testWidgets('inherited split pins follow the right child in a read-only timeline', (tester) async {
    final dir = await tester.runAsync(() => Directory.systemTemp.createTemp('timeline_split_pins_'));
    final comments = ProjectCommentsController(directory: dir!, authorRef: 'me',
      authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en', enabled: true);
    final left = await _buildClip();
    final right = await _buildClip();
    right.clipId = 'right-split'; right.offset = 1;
    right.trimStart = const Duration(seconds: 1);
    final replyFocus = FocusNode();
    CommentClipGeometry geometry(AudioTrack clip) => CommentClipGeometry(
      clipRef: clip.clipId, laneRef: clip.rowId.toString(),
      startUs: (clip.offset * 1000000).round(),
      durationUs: (clip.trimEnd - clip.trimStart).inMicroseconds,
      sourceStartUs: clip.trimStart.inMicroseconds, sourceEndUs: clip.trimEnd.inMicroseconds,
      commentSource: clip.commentSource);
    final original = geometry(left);
    final anchor = original.anchorAt(1500000) as ClipCommentAnchor;
    final sources = original.splitSources(1000000);
    left.trimEnd = const Duration(seconds: 1); left.commentSource = sources.left;
    right.commentSource = sources.right;
    await tester.runAsync(() async {
      await comments.load();
      comments.beginDraft(anchor, ProjectCommentCreationContext(timeUs: 1500000,
        tempo: 120, meterNumerator: 4, meterDenominator: 4, clipRef: anchor.clipRef,
        musicDigest: 'source'));
      comments.composer.text = 'Follow the right source'; await comments.post();
      comments.closeSurface(); comments.selectedThreadId = null;
    });
    var clips = [left, right];
    Widget build() => _buildHarness(clips: clips, comments: comments,
      commentReplyFocus: replyFocus, commentGeometry: geometry, canEdit: () => false,
      onMoveClipCommit: (_, __, ___) async => fail('Viewer music mutation'));
    await tester.pumpWidget(build()); await tester.pumpAndSettle();
    final pin = find.byKey(ValueKey('comment_pin_${comments.threads.single.id}'));
    expect(pin, findsOneWidget);
    final before = tester.getTopLeft(pin);
    right.offset = 2;
    await tester.pumpWidget(build()); await tester.pumpAndSettle();
    expect(tester.getTopLeft(pin).dx - before.dx, closeTo(100, .1));
    expect(comments.threads.single.creationContext.timeUs, 1500000);
    clips = [left];
    await tester.pumpWidget(build()); await tester.pumpAndSettle();
    expect(pin, findsOneWidget);
    expect(tester.getTopLeft(pin).dx, closeTo(before.dx, .1),
      reason: 'A deleted source falls back to the original saved timeline time.');
    expect(tester.takeException(), isNull);
    await tester.runAsync(comments.flushDrafts);
    await tester.pumpWidget(const SizedBox.shrink());
    comments.dispose(); replyFocus.dispose();
    await tester.runAsync(() => dir.delete(recursive: true));
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final commentsEnabled in [false, true]) {
      testWidgets('mobile Viewer swipes seek with comments $commentsEnabled on $platform', (tester) async {
        _setTestTargetPlatform(platform);
        final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('viewer_seek_')))!;
        final comments = ProjectCommentsController(directory: dir, authorRef: 'me',
          authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en', enabled: commentsEnabled);
        await tester.runAsync(comments.load);
        final clip = await _buildClip();
        final seeks = <double>[];
        await tester.pumpWidget(_buildHarness(clips: [clip], comments: comments,
          canEdit: () => false, onScrubRequested: seeks.add,
          onMoveClipCommit: (_, __, ___) async => fail('Viewer must not move clips')));
        await tester.pumpAndSettle();
        await tester.dragFrom(_clipCenter(tester), const Offset(-140, 0));
        await tester.pumpAndSettle();
        expect(seeks, hasLength(1));
        expect(seeks.single, greaterThan(0));
        expect(clip.offset, 0);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(comments.flushDrafts);
        comments.dispose();
        await tester.runAsync(() => dir.delete(recursive: true));
        _setTestTargetPlatform(null);
      });
    }
    testWidgets('mobile Viewer can switch tools and dismiss a placement before replacing it on $platform', (tester) async {
      _setTestTargetPlatform(platform);
      final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('mobile_comment_cancel_')))!;
      final comments = ProjectCommentsController(directory: dir, authorRef: 'me',
        authorDisplaySnapshot: const {'displayName': 'Me'}, originalLanguage: 'en', enabled: true);
      await tester.runAsync(comments.load);
      final timeline = AudioCanvasTimelineController();
      final placements = <int>[];
      await tester.pumpWidget(AnimatedBuilder(animation: comments,
        builder: (_, __) => _buildHarness(clips: [], comments: comments, controller: timeline,
          canEdit: () => false, onMoveClipCommit: (_, __, ___) async {},
          onCommentPlacement: (time, clip, row) {
            placements.add(time);
            comments.beginDraft(TimelineCommentAnchor(timeUs: time),
              ProjectCommentCreationContext(timeUs: time, tempo: 120,
                meterNumerator: 4, meterDenominator: 4, musicDigest: 'source'));
          })));
      await tester.pumpAndSettle();
      await tester.runAsync(comments.flushDrafts);
      expect(timeline.topControlsState.toolLabel, 'Select');
      unawaited(timeline.showToolMenu());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('timeline_tool_menu_comment')));
      await tester.pumpAndSettle();
      final point = _clipCenter(tester);
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      await tester.runAsync(comments.flushDrafts);
      expect(placements, hasLength(1));
      expect(comments.draftPinVisible, isTrue);
      await tester.tapAt(point + const Offset(120, 0));
      await tester.pumpAndSettle();
      await tester.runAsync(comments.flushDrafts);
      expect(placements, hasLength(1));
      expect(comments.draftPinVisible, isFalse);
      expect(comments.pendingAnchor, isNull);
      await tester.tapAt(point + const Offset(120, 0));
      await tester.pumpAndSettle();
      await tester.runAsync(comments.flushDrafts);
      expect(placements, hasLength(2));
      expect(placements.last, greaterThan(placements.first));
      await tester.tap(find.bySemanticsLabel('Timeline tool'));
      await tester.pumpAndSettle();
      await tester.runAsync(comments.flushDrafts);
      expect(find.byKey(const ValueKey('timeline_tool_menu_cut')), findsNothing);
      await tester.tap(find.text('Select'));
      await tester.pump();
      await tester.runAsync(comments.flushDrafts);
      await tester.pumpAndSettle();
      await tester.runAsync(comments.flushDrafts);
      expect(timeline.topControlsState.toolLabel, 'Select');
      expect(comments.draftPinVisible, isFalse);
      await tester.tap(find.bySemanticsLabel('Timeline tool'));
      await tester.pumpAndSettle();
      await tester.runAsync(comments.flushDrafts);
      await tester.tap(find.text('Comment'));
      await tester.pumpAndSettle();
      await tester.runAsync(comments.flushDrafts);
      expect(timeline.topControlsState.toolLabel, 'Comment');
      await tester.runAsync(comments.flushDrafts);
      await tester.pumpWidget(const SizedBox.shrink());
      comments.dispose(); timeline.dispose();
      await tester.runAsync(() => dir.delete(recursive: true));
      _setTestTargetPlatform(null);
    });
  }

  testWidgets('Viewer timeline selection and pan never move or edit clips', (tester) async {
    final clip = await _buildClip();
    var moves = 0;
    final controller = AudioCanvasTimelineController();
    await tester.pumpWidget(_buildHarness(clips: [clip], controller: controller,
      canEdit: () => false, onMoveClipCommit: (_, __, ___) async { moves++; }));
    await tester.pumpAndSettle();
    final before = (clip.offset, clip.rowIndex, clip.trimStart, clip.trimEnd, clip.gain, clip.pitchSemitones);
    final point = _clipCenter(tester);
    await tester.tapAt(point);
    await tester.pump();
    await tester.dragFrom(point, const Offset(60, 20));
    await tester.pumpAndSettle();
    controller.pasteCopiedClipsAfterSelection();
    await tester.pump();
    expect(moves, 0);
    expect((clip.offset, clip.rowIndex, clip.trimStart, clip.trimEnd, clip.gain, clip.pitchSemitones), before);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets(
    'File Browser placement exposes one append lane without changing Finder targeting',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      final controller = AudioCanvasTimelineController();
      const data = SampleDragData(
        filePath: '/tmp/kick.wav',
        label: 'kick',
        duration: Duration(milliseconds: 1234),
      );
      try {
        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            controller: controller,
            onMoveClipCommit: (_, __, ___) async {},
            onExternalSampleDropToNewRow: (_, __) async {},
            canCreateRowFromSampleDrop: true,
          ),
        );
        await tester.pumpAndSettle();

        final origin = tester.getTopLeft(find.byType(AudioCanvasTimeline));
        final existingPointer = origin + const Offset(337, 80);
        final appendPointer = origin + const Offset(337, 160);
        final invalidBlankPointer = origin + const Offset(337, 300);

        final existing = controller.placementForExternalSampleDrop(
          existingPointer,
          data: data,
          allowNewRow: true,
        );
        expect(existing?.targetKind, SampleDropTargetKind.existingRow);
        expect(existing?.row, 0);

        final snapped = controller.placementForExternalSampleDrop(
          appendPointer,
          data: data,
          allowNewRow: true,
        );
        expect(snapped?.targetKind, SampleDropTargetKind.appendNewAudioRow);
        expect(snapped?.row, isNull);
        expect(snapped?.startMs, 2500.0);
        expect(snapped?.endMs, 3734.0);
        expect(snapped?.allowed, isTrue);

        controller.toggleMagnet();
        await tester.pump();
        final unsnapped = controller.placementForExternalSampleDrop(
          appendPointer,
          data: data,
          allowNewRow: true,
        );
        expect(unsnapped?.startMs, 2570.0);
        expect(unsnapped?.endMs, 3804.0);

        controller.panByMs(1000.0);
        await tester.pump();
        final scrolled = controller.placementForExternalSampleDrop(
          appendPointer,
          data: data,
          allowNewRow: true,
        );
        expect(scrolled?.startMs, 3570.0);
        expect(scrolled?.endMs, 4804.0);

        expect(
          controller.placementForExternalSampleDrop(
            invalidBlankPointer,
            data: data,
            allowNewRow: true,
          ),
          isNull,
        );
        expect(
          controller.placementForExternalSampleDrop(appendPointer, data: data),
          isNull,
          reason: 'controller-driven Finder drops remain existing-row-only',
        );
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('append lane follows the complete visible folded structure', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    final controller = AudioCanvasTimelineController();
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'rhythm'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'rhythm'),
      TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
    ];
    const groups = <TrackGroup>[
      TrackGroup(
        id: 'rhythm',
        name: 'Rhythm',
        rowIds: <int>[1, 2],
        collapsed: true,
      ),
    ];
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          controller: controller,
          rowsOverride: rows,
          trackGroupsOverride: groups,
          onMoveClipCommit: (_, __, ___) async {},
          onExternalSampleDropToNewRow: (_, __) async {},
          canCreateRowFromSampleDrop: true,
        ),
      );
      await tester.pumpAndSettle();

      final origin = tester.getTopLeft(find.byType(AudioCanvasTimeline));
      final finalVisibleRow = controller.placementForExternalSampleDrop(
        origin + const Offset(337, 170),
        allowNewRow: true,
      );
      final appended = controller.placementForExternalSampleDrop(
        origin + const Offset(337, 240),
        allowNewRow: true,
      );

      expect(finalVisibleRow?.targetKind, SampleDropTargetKind.existingRow);
      expect(finalVisibleRow?.row, 2);
      expect(appended?.targetKind, SampleDropTargetKind.appendNewAudioRow);
      expect(appended?.row, isNull);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets(
    'File Browser drag can recover from blank space and append exactly once',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      final controller = AudioCanvasTimelineController();
      final drops = <({SampleDragData data, double timeMs})>[];
      try {
        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            controller: controller,
            onMoveClipCommit: (_, __, ___) async {},
            onExternalSampleDropToNewRow: (data, timeMs) async {
              drops.add((data: data, timeMs: timeMs));
            },
            canCreateRowFromSampleDrop: true,
            sampleDragSource: buildSampleFileDraggable(
              data: const SampleDragData(
                filePath: '/tmp/kick.wav',
                label: 'kick',
                duration: Duration(milliseconds: 900),
              ),
              feedback: const SizedBox(width: 84, height: 56),
              childWhenDragging: const SizedBox.shrink(),
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Text('kick.wav'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        controller.toggleMagnet();
        await tester.pump();

        expect(
          find.byKey(const ValueKey('timeline_sample_new_row_drop_target')),
          findsNothing,
        );
        expect(find.text('Add Row'), findsOneWidget);
        final origin = tester.getTopLeft(find.byType(AudioCanvasTimeline));
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('kick.wav')),
        );
        await gesture.moveBy(const Offset(24, 16));
        await tester.pump();
        await gesture.moveTo(origin + const Offset(337, 300));
        await tester.pump();

        expect(
          find.byKey(const ValueKey('timeline_sample_new_row_drop_target')),
          findsNothing,
          reason: 'the temporary row appears only over the append target',
        );
        expect(
          find.text('Add Row'),
          findsOneWidget,
          reason: 'the append preview must not replace existing row controls',
        );

        await gesture.moveTo(origin + const Offset(337, 160));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('timeline_sample_new_row_drop_target')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('timeline_sample_new_row_ghost_header')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('timeline_sample_new_row_ghost_name')),
          findsNothing,
        );
        expect(find.text('Track 2'), findsNothing);
        expect(find.text('Drop to create a new row'), findsNothing);
        final ghostCanvas = find.byKey(
          const ValueKey('timeline_sample_new_row_ghost_canvas'),
        );
        expect(
          tester.getRect(ghostCanvas).left,
          tester
              .getRect(find.byKey(const ValueKey('timeline_row_header_0')))
              .right,
          reason: 'the preview belongs only to the timeline canvas',
        );

        final previewFinder = find.byKey(
          const ValueKey('timeline_sample_new_row_drop_preview'),
        );
        expect(previewFinder, findsOneWidget);
        final firstPreviewRect = tester.getRect(previewFinder);

        await gesture.moveTo(origin + const Offset(437, 160));
        await tester.pump();
        final movedPreviewRect = tester.getRect(previewFinder);
        expect(movedPreviewRect.left - firstPreviewRect.left, 100.0);

        await gesture.moveTo(origin + const Offset(337, 300));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('timeline_sample_new_row_drop_target')),
          findsNothing,
          reason: 'leaving the append lane must remove its valid indicator',
        );
        expect(previewFinder, findsNothing);

        await gesture.moveTo(origin + const Offset(337, 160));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('timeline_sample_new_row_drop_target')),
          findsOneWidget,
          reason: 'the claimed DragTarget must recover after invalid space',
        );
        await gesture.up();
        await tester.pump();
        await tester.pump();

        expect(drops, hasLength(1));
        expect(drops.single.data.filePath, '/tmp/kick.wav');
        expect(drops.single.timeMs, 2570.0);
        expect(
          find.byKey(const ValueKey('timeline_sample_new_row_drop_target')),
          findsNothing,
        );
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('tablet append ghost stays canvas-only beside the footer', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    final dragActivity = ValueNotifier<bool>(false);
    final controller = AudioCanvasTimelineController();
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          controller: controller,
          rowsOverride: List<TimelineRow>.generate(
            8,
            (index) => TimelineRow(
              rowId: index + 1,
              name: 'Track ${index + 1}',
              iconId: 0,
            ),
          ),
          onMoveClipCommit: (_, __, ___) async {},
          onExternalSampleDropToNewRow: (_, __) async {},
          canCreateRowFromSampleDrop: true,
          useTabletDawLayout: true,
          externalSampleDragPassThrough: dragActivity,
          sampleDragSource: buildSampleFileDraggable(
            data: const SampleDragData(
              filePath: '/tmp/kick.wav',
              label: 'kick',
              duration: Duration(milliseconds: 900),
            ),
            feedback: const SizedBox(width: 84, height: 56),
            childWhenDragging: const SizedBox.shrink(),
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text('kick.wav'),
            ),
            onDragStarted: () => dragActivity.value = true,
            onDragEnd: (_) => dragActivity.value = false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final footer = find.byKey(
        const ValueKey('tablet_footer_group_rows_button'),
      );
      expect(footer, findsOneWidget);
      final timelineScroll = tester.widget<SingleChildScrollView>(
        find.descendant(
          of: find.byType(AudioCanvasTimeline),
          matching: find.byType(SingleChildScrollView),
        ),
      );
      timelineScroll.controller!.jumpTo(
        timelineScroll.controller!.position.maxScrollExtent,
      );
      await tester.pump();
      final initialScrollOffset = timelineScroll.controller!.offset;
      final initialFinalRowRect = tester.getRect(
        find.byKey(const ValueKey('timeline_tablet_row_header_7')),
      );

      final origin = tester.getTopLeft(find.byType(AudioCanvasTimeline));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('kick.wav')),
      );
      await gesture.moveBy(const Offset(24, 16));
      await tester.pump();
      await gesture.moveTo(origin + const Offset(500, 80));
      await tester.pump();
      await tester.pump();

      final ghost = find.byKey(
        const ValueKey('timeline_sample_new_row_drop_target'),
      );
      final ghostCanvas = find.byKey(
        const ValueKey('timeline_sample_new_row_ghost_canvas'),
      );
      expect(
        ghost,
        findsNothing,
        reason: 'hovering an existing row must not append a preview row',
      );
      expect(footer, findsOneWidget);
      expect(
        timelineScroll.controller!.offset,
        closeTo(initialScrollOffset, 0.01),
        reason: 'starting a drag must not move the existing timeline',
      );
      expect(
        tester.getRect(
          find.byKey(const ValueKey('timeline_tablet_row_header_7')),
        ),
        initialFinalRowRect,
        reason: 'starting a drag must not shift existing track geometry',
      );

      final finalRowBottom = tester
          .getRect(find.byKey(const ValueKey('timeline_tablet_row_header_7')))
          .bottom;
      await gesture.moveTo(Offset(origin.dx + 500, finalRowBottom + 10));
      await tester.pump();
      await tester.pump();

      expect(ghost, findsOneWidget);
      for (var step = 0; step < 6; step += 1) {
        await gesture.moveBy(const Offset(0, 6));
        await tester.pump();
        expect(
          ghost,
          findsOneWidget,
          reason: 'slow downward movement must remain inside the revealed row',
        );
      }
      expect(
        find.byKey(const ValueKey('timeline_sample_new_row_ghost_header')),
        findsNothing,
      );
      expect(ghostCanvas, findsOneWidget);
      expect(find.text('+ Audio Row'), findsOneWidget);
      expect(find.text('+ MIDI Row'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('timeline_sample_new_row_ghost_gain')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('timeline_sample_new_row_ghost_ms')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('timeline_sample_new_row_drop_preview')),
        findsOneWidget,
        reason: 'the clip is highlighted only inside the append target',
      );
      final ghostCanvasBox = tester.widget<DecoratedBox>(
        find.descendant(of: ghostCanvas, matching: find.byType(DecoratedBox)),
      );
      final ghostCanvasDecoration = ghostCanvasBox.decoration as BoxDecoration;
      expect(
        ghostCanvasDecoration.color,
        isNot(const Color(0x946EE7B7)),
        reason: 'the row stays neutral; green belongs only to the clip',
      );
      final previewBox = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byKey(
            const ValueKey('timeline_sample_new_row_drop_preview'),
          ),
          matching: find.byType(DecoratedBox),
        ),
      );
      expect(
        (previewBox.decoration as BoxDecoration).color,
        const Color(0x946EE7B7),
      );

      final ghostRect = tester.getRect(ghost);
      final canvasRect = tester.getRect(ghostCanvas);
      expect(canvasRect.top, ghostRect.top);
      expect(canvasRect.height, ghostRect.height);
      expect(
        canvasRect.left,
        tester
            .getRect(find.byKey(const ValueKey('timeline_tablet_row_header_7')))
            .right,
        reason: 'the ghost must leave the header/footer controls untouched',
      );
      expect(
        timelineScroll.controller!.offset,
        closeTo(initialScrollOffset, 0.01),
        reason: 'revealing the ghost must not scroll the timeline',
      );
      expect(
        tester.getRect(
          find.byKey(const ValueKey('timeline_tablet_row_header_7')),
        ),
        initialFinalRowRect,
        reason: 'revealing the ghost must not shift existing tracks',
      );
      expect(
        controller.placementForExternalSampleDrop(
          Offset(canvasRect.center.dx, ghostRect.bottom + 45),
          allowNewRow: true,
        ),
        isNull,
        reason: 'the reveal handoff must not accept a second invisible row',
      );

      dragActivity.value = false;
      await tester.pump();
      await tester.pump();
      expect(ghost, findsNothing);
      expect(footer, findsOneWidget);
      expect(
        timelineScroll.controller!.offset,
        closeTo(initialScrollOffset, 0.01),
      );
      await gesture.cancel();
    } finally {
      dragActivity.dispose();
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('unavailable append ghost reports row-limit feedback', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    var unavailableCalls = 0;
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          onMoveClipCommit: (_, __, ___) async {},
          onExternalSampleDropToNewRow: (_, __) async {
            fail('An unavailable append target must not insert a sample.');
          },
          onExternalSampleNewRowUnavailable: () {
            unavailableCalls += 1;
          },
          canCreateRowFromSampleDrop: false,
          sampleDragSource: buildSampleFileDraggable(
            data: const SampleDragData(
              filePath: '/tmp/kick.wav',
              label: 'kick',
            ),
            feedback: const SizedBox(width: 84, height: 56),
            childWhenDragging: const SizedBox.shrink(),
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text('kick.wav'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final origin = tester.getTopLeft(find.byType(AudioCanvasTimeline));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('kick.wav')),
      );
      await gesture.moveBy(const Offset(24, 16));
      await tester.pump();
      await gesture.moveTo(origin + const Offset(337, 160));
      await tester.pump();

      final semantics = tester.getSemantics(
        find.byKey(const ValueKey('timeline_sample_new_row_drop_target')),
      );
      expect(semantics.flagsCollection.isEnabled, ui.Tristate.isFalse);

      await gesture.up();
      await tester.pump();
      expect(unavailableCalls, 1);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('Android long-press sample drag reaches the append lane', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.android);
    final drops = <double>[];
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          onMoveClipCommit: (_, __, ___) async {},
          onExternalSampleDropToNewRow: (_, timeMs) async {
            drops.add(timeMs);
          },
          canCreateRowFromSampleDrop: true,
          sampleDragSource: buildSampleFileDraggable(
            data: const SampleDragData(
              filePath: '/tmp/kick.wav',
              label: 'kick',
            ),
            feedback: const SizedBox(width: 84, height: 56),
            childWhenDragging: const SizedBox.shrink(),
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text('kick.wav'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final origin = tester.getTopLeft(find.byType(AudioCanvasTimeline));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('kick.wav')),
      );
      await tester.pump(const Duration(milliseconds: 160));
      await gesture.moveTo(origin + const Offset(337, 160));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('timeline_sample_new_row_drop_target')),
        findsOneWidget,
      );

      await gesture.up();
      await tester.pump();
      await tester.pump();
      expect(drops, hasLength(1));
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('large timeline mounts and paints only the visible working set', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    final timelineController = AudioCanvasTimelineController();
    try {
      final rows = List<TimelineRow>.generate(500, (index) {
        final instrument = index.isOdd;
        return TimelineRow(
          rowId: index + 1,
          name: 'Track ${index + 1}',
          iconId: instrument ? 1 : 0,
          kind: instrument ? TimelineRowKind.instrument : TimelineRowKind.audio,
          instrumentId: instrument ? 'piano' : '',
          instrumentName: instrument ? 'Piano' : '',
        );
      });
      final clips = await Future.wait<AudioTrack>(
        List<Future<AudioTrack>>.generate(1000, (index) {
          final row = index ~/ 2;
          return row.isOdd
              ? _buildMidiClip(row: row, rowId: row + 1)
              : _buildClip(row: row, rowId: row + 1, engineClipId: index + 1);
        }),
      );
      for (int index = 0; index < clips.length; index++) {
        clips[index].offset = (index / (clips.length - 1)) * 27000.0;
      }

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          controller: timelineController,
          rowsOverride: rows,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      final verticalController = _timelineVerticalScrollController(tester);
      expect(verticalController.position.maxScrollExtent, greaterThan(39000));
      expect(
        find.byKey(const ValueKey('timeline_row_header_0')),
        findsOneWidget,
      );
      expect(_mountedTimelineRowHeaderCount(tester), lessThanOrEqualTo(16));
      expect(_paintedTimelineRows(tester), <int>[0, 1, 2, 3, 4, 5, 6, 7, 8]);
      expect(_paintedTimelineClipIndices(tester), contains(0));
      expect(_paintedTimelineClipIndices(tester).length, lessThanOrEqualTo(18));

      verticalController.jumpTo(250 * 80.0);
      await _jumpTimelineHorizontallyTo(
        tester,
        timelineController,
        clips[500].offset - 3000.0,
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('timeline_row_header_250')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('timeline_row_header_0')), findsNothing);
      expect(_mountedTimelineRowHeaderCount(tester), lessThanOrEqualTo(16));
      expect(_paintedTimelineRows(tester), <int>[
        248,
        249,
        250,
        251,
        252,
        253,
        254,
        255,
        256,
        257,
        258,
      ]);
      expect(_paintedTimelineClipIndices(tester), contains(500));
      expect(_paintedTimelineClipIndices(tester).length, lessThanOrEqualTo(22));

      verticalController.jumpTo(499 * 80.0);
      await _jumpTimelineHorizontallyTo(
        tester,
        timelineController,
        clips[999].offset - 3000.0,
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('timeline_row_header_499')),
        findsOneWidget,
      );
      expect(_mountedTimelineRowHeaderCount(tester), lessThanOrEqualTo(16));
      expect(_paintedTimelineRows(tester), <int>[497, 498, 499]);
      expect(_paintedTimelineClipIndices(tester), contains(999));
      expect(_paintedTimelineClipIndices(tester).length, lessThanOrEqualTo(6));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      timelineController.dispose();
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('mobile timeline pan seeks only after the gesture ends', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.android);
    try {
      final scrubs = <double>[];
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          onMoveClipCommit: (_, __, ___) async {},
          onScrubRequested: scrubs.add,
          isPlaying: true,
        ),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(
        _laneCenter(tester),
        kind: PointerDeviceKind.touch,
      );
      await gesture.moveBy(const Offset(-40, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(-40, 0));
      await tester.pump();

      expect(scrubs, isEmpty);

      await gesture.up();
      await tester.pumpAndSettle();

      expect(scrubs, hasLength(1));
      expect(scrubs.single, greaterThan(500.0));
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('tablet long-press enters touch multi-select mode', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.android);
    try {
      final first = await _buildClip();
      final second = await _buildClip();
      second.offset = 2200.0;
      final selectionSnapshots = <List<int>>[];
      final moveCommits = <int>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: <AudioTrack>[first, second],
          useTabletDawLayout: true,
          onMoveClipCommit: (clipIndex, _, __) async {
            moveCommits.add(clipIndex);
          },
          onSelectionChanged: (selectedClipIndices, _, __) {
            selectionSnapshots.add(selectedClipIndices.toList(growable: false));
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.longPressAt(_clipCenter(tester));
      await tester.pumpAndSettle();
      expect(selectionSnapshots.last, <int>[0]);

      await tester.tapAt(_clipCenter(tester, additionalDx: 220.0));
      await tester.pumpAndSettle();
      expect(selectionSnapshots.last, <int>[0, 1]);

      await tester.dragFrom(
        _clipCenter(tester, additionalDx: 220.0),
        const Offset(40.0, 0.0),
      );
      await tester.pumpAndSettle();
      expect(moveCommits, <int>[0, 1]);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets(
    'tablet long-press box selects and highlights clips from the bottom',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.android);
      try {
        final top = await _buildClip(row: 0, rowId: 1, engineClipId: 1);
        final bottom = await _buildClip(row: 1, rowId: 2, engineClipId: 2);
        final selectionSnapshots = <List<int>>[];
        const tabletRowHeight = 102.0;

        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[top, bottom],
            rowsOverride: <TimelineRow>[
              TimelineRow(rowId: 1, name: 'Track 1', iconId: 0),
              TimelineRow(rowId: 2, name: 'Track 2', iconId: 0),
            ],
            useTabletDawLayout: true,
            onMoveClipCommit: (_, __, ___) async {},
            onSelectionChanged: (selectedClipIndices, _, __) {
              selectionSnapshots.add(
                selectedClipIndices.toList(growable: false),
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        final bottomCenter = _clipCenter(
          tester,
          row: 1,
          rowHeight: tabletRowHeight,
        );
        final topCenter = _clipCenter(
          tester,
          row: 0,
          rowHeight: tabletRowHeight,
        );

        final upGesture = await tester.startGesture(bottomCenter);
        await tester.pump(kLongPressTimeout + kPressTimeout);
        await tester.pump();
        expect(
          selectionSnapshots.where((snapshot) => snapshot.contains(1)),
          isNotEmpty,
          reason: 'starting clip must stay selected when the box begins',
        );

        await upGesture.moveTo(topCenter);
        await tester.pump();
        expect(selectionSnapshots.last, <int>[0, 1]);

        await upGesture.up();
        await tester.pumpAndSettle();
        expect(selectionSnapshots.last, <int>[0, 1]);

        selectionSnapshots.clear();
        final downGesture = await tester.startGesture(topCenter);
        await tester.pump(kLongPressTimeout + kPressTimeout);
        await tester.pump();
        await downGesture.moveTo(bottomCenter);
        await tester.pump();
        expect(selectionSnapshots.last, <int>[0, 1]);
        await downGesture.up();
        await tester.pumpAndSettle();
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets(
    'mobile long-press ring and box stay on the finger after vertical scroll',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.iOS);
      try {
        const rowCount = 8;
        const rowHeight = 80.0;
        const scrollOffset = 120.0;
        final rows = List<TimelineRow>.generate(
          rowCount,
          (index) => TimelineRow(
            rowId: index + 1,
            name: 'Track ${index + 1}',
            iconId: 0,
          ),
        );
        final bottom = await _buildClip(row: 4, rowId: 5, engineClipId: 5);
        final selectionSnapshots = <List<int>>[];

        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[bottom],
            rowsOverride: rows,
            onMoveClipCommit: (_, __, ___) async {},
            onSelectionChanged: (selectedClipIndices, _, __) {
              selectionSnapshots.add(
                selectedClipIndices.toList(growable: false),
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        final verticalController = _timelineVerticalScrollController(tester);
        expect(
          verticalController.position.maxScrollExtent,
          greaterThan(scrollOffset),
        );
        verticalController.jumpTo(scrollOffset);
        await tester.pumpAndSettle();

        final press = _visibleClipCenter(tester, row: 4, rowHeight: rowHeight);
        final gesture = await tester.startGesture(press);
        await tester.pump(kLongPressTimeout + kPressTimeout);
        await tester.pump();

        expect(
          selectionSnapshots.where((snapshot) => snapshot.contains(0)),
          isNotEmpty,
          reason: 'starting clip must stay selected when the box begins',
        );
        expect(
          tester
              .getCenter(
                find.byKey(const ValueKey('timeline_selection_arm_ring')),
              )
              .dy,
          closeTo(press.dy, 2.0),
        );

        await gesture.moveBy(const Offset(24.0, 24.0));
        await tester.pump();
        expect(
          tester
              .getTopLeft(find.byKey(const ValueKey('timeline_selection_box')))
              .dy,
          closeTo(press.dy, 2.0),
        );
        expect(selectionSnapshots.last, <int>[0]);

        await gesture.up();
        await tester.pumpAndSettle();
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    final desktop =
        platform != TargetPlatform.iOS && platform != TargetPlatform.android;
  testWidgets(
    'group clip edge scroll preserves offsets and stops away from edge on $platform',
    (tester) async {
      _setTestTargetPlatform(platform);
      try {
        final first = await _buildClip(row: 1, rowId: 2);
        final second = await _buildClip(row: 2, rowId: 3, engineClipId: 2);
        second.offset = 500;
        final clock = ValueNotifier(Duration.zero);
        final moves = <int, (double, int)>{};
        await tester.pumpWidget(
          _buildHarness(
            clips: [first, second],
            rowsOverride: _namedTrackRows(12),
            selectedClipIndex: 0,
            selectedClipIndices: [0, 1],
            transportClockListenable: clock,
            onScrubRequested: (ms) {
              clock.value = Duration(microseconds: (ms * 1000).round());
            },
            onMoveClipCommit: (index, ms, row) async {
              moves[index] = (ms, row);
            },
          ),
        );
        await tester.pumpAndSettle();
        final timeline = tester.getRect(find.byType(AudioCanvasTimeline));
        final press = desktop
            ? timeline.topLeft +
                  const Offset(_kHeaderWidth + 100, _kRulerHeight + 120)
            : _clipCenter(tester, row: 1);
        final originalScroll =
            ((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs
                as double);
        final gesture = await tester.startGesture(
          press,
          kind: desktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
        );
        await tester.pump();
        await gesture.moveBy(const Offset(30, 0));
        await tester.pump();
        await gesture.moveTo(Offset(timeline.right - 4, press.dy));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        final scrolled =
            ((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs
                as double);
        expect(scrolled, greaterThan(originalScroll));
        final away = Offset(timeline.center.dx, press.dy);
        await gesture.moveTo(away);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(
          ((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs
              as double),
          scrolled,
          reason:
              'Moving away from an edge must stop stationary-finger scrolling.',
        );
        await gesture.up();
        await tester.pumpAndSettle();
        expect(moves.keys.toSet(), {0, 1});
        expect(moves[1]!.$1 - moves[0]!.$1, 500);
        expect(moves[0]!.$2, 1);
        expect(moves[1]!.$2, 2);
        final rawDelta =
            (away.dx - press.dx) / _kInitialPixelsPerMs +
            scrolled -
            originalScroll;
        expect(moves[0]!.$1, closeTo(rawDelta, desktop ? 251 : 126));
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

    for (final direction in ['right', 'left', 'down', 'up']) {
      for (final cancel in direction == 'right' ? [false, true] : [false]) {
        testWidgets(
          'selected clip edge scrolls $direction on $platform cancel=$cancel',
          (tester) async {
            _setTestTargetPlatform(platform);
            try {
              final backwards = direction == 'left' || direction == 'up';
              final horizontal = direction == 'left' || direction == 'right';
              final row = direction == 'up' ? 8 : 1;
              final clip = await _buildClip(row: row, rowId: row + 1);
              if (direction == 'left') clip.offset = 8000;
              final clock = ValueNotifier(
                direction == 'left'
                    ? const Duration(seconds: 12)
                    : Duration.zero,
              );
              final controller = AudioCanvasTimelineController();
              final moves = <(double, int)>[];
              await tester.pumpWidget(
                _buildHarness(
                  clips: [clip],
                  controller: controller,
                  rowsOverride: _namedTrackRows(12),
                  transportClockListenable: clock,
                  onScrubRequested: (ms) {
                    clock.value = Duration(microseconds: (ms * 1000).round());
                  },
                  onMoveClipCommit: (_, ms, row) async {
                    moves.add((ms, row));
                  },
                ),
              );
              await tester.pumpAndSettle();
              final vertical = _timelineVerticalScrollController(tester);
              if (direction == 'up') vertical.jumpTo(480);
              if (direction == 'left') {
                controller.panByMs(8000);
              }
              await tester.pumpAndSettle();
              final initialHorizontal =
                  ((_timelineForegroundPainter(
                        tester,
                      ) as dynamic).scrollOffsetMs
                      as double);
              final initialVertical = vertical.offset;
              final timeline = tester.getRect(find.byType(AudioCanvasTimeline));
              final press =
                  timeline.topLeft +
                  Offset(
                    _kHeaderWidth +
                        (clip.offset - initialHorizontal) *
                            _kInitialPixelsPerMs +
                        100,
                    _kRulerHeight + row * 80 + 40 - initialVertical,
                  );
              await tester.tapAt(press);
              await tester.pumpAndSettle();
              await tester.pump(const Duration(milliseconds: 400));
              final pickup = press;
              final gesture = await tester.startGesture(
                pickup,
                kind: desktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
              );
              await gesture.moveBy(const Offset(25, 0));
              await tester.pump();
              final edge = switch (direction) {
                'right' => Offset(timeline.right - 4, press.dy),
                'left' => Offset(timeline.left + _kHeaderWidth + 4, press.dy),
                'down' => Offset(press.dx, timeline.bottom - (desktop ? 4 : 72)),
                _ => Offset(press.dx, timeline.top + _kRulerHeight + 4),
              };
              await gesture.moveTo(edge);
              await tester.pump();
              // A stationary pointer must keep moving through the project.
              await tester.pump(const Duration(seconds: 1));
              final scrolled =
                  ((_timelineForegroundPainter(
                        tester,
                      ) as dynamic).scrollOffsetMs
                      as double);
              expect(
                horizontal ? scrolled : vertical.offset,
                backwards
                    ? lessThan(horizontal ? initialHorizontal : initialVertical)
                    : greaterThan(
                        horizontal ? initialHorizontal : initialVertical,
                      ),
              );
              if (cancel) {
                await gesture.cancel();
              } else {
                await gesture.up();
              }
              await tester.pumpAndSettle();
              expect(moves, hasLength(cancel ? 0 : 1));
              if (!cancel && horizontal) {
                final raw =
                    clip.offset +
                    (edge.dx - pickup.dx) / _kInitialPixelsPerMs +
                    scrolled -
                    initialHorizontal;
                expect(moves.single.$1, closeTo(raw, desktop ? 251 : 126));
              } else if (!cancel) {
                expect(
                  moves.single.$2,
                  backwards ? lessThan(row) : greaterThan(row),
                );
              }
              final stoppedHorizontal =
                  ((_timelineForegroundPainter(
                        tester,
                      ) as dynamic).scrollOffsetMs
                      as double);
              final stoppedVertical = vertical.offset;
              await tester.pump(const Duration(seconds: 1));
              expect(
                ((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs
                    as double),
                stoppedHorizontal,
              );
              expect(vertical.offset, stoppedVertical);
            } finally {
              _setTestTargetPlatform(null);
            }
          },
        );
      }
    }
  }

  for (final direction in ['right', 'left', 'down', 'up']) {
    testWidgets(
      'mobile marquee auto-scrolls $direction with a stationary finger',
      (tester) async {
        _setTestTargetPlatform(TargetPlatform.iOS);
        try {
          final horizontal = direction == 'right' || direction == 'left';
          final backwards = direction == 'left' || direction == 'up';
          final controller = AudioCanvasTimelineController();
          final clock = ValueNotifier(
            direction == 'left' ? const Duration(seconds: 12) : Duration.zero,
          );
          final originRow = horizontal ? 1 : (backwards ? 8 : 1);
          final targetRow = horizontal ? 1 : (backwards ? 0 : 10);
          final origin = await _buildClip(row: originRow, rowId: originRow + 1);
          final target = await _buildClip(row: targetRow, rowId: targetRow + 1);
          origin.offset = direction == 'left' ? 8000 : 0;
          target.offset = direction == 'right' ? 6500 : 0;
          List<int> selected = [];
          var moveCommits = 0;
          var scrubRequests = 0;
          await tester.pumpWidget(
            _buildHarness(
              controller: controller,
              transportClockListenable: clock,
              onScrubRequested: (ms) {
                scrubRequests++;
                clock.value = Duration(microseconds: (ms * 1000).round());
              },
              clips: [origin, target],
              rowsOverride: List.generate(
                12,
                (index) => TimelineRow(
                  rowId: index + 1,
                  name: 'Track ${index + 1}',
                  iconId: 0,
                ),
              ),
              onMoveClipCommit: (_, __, ___) async {
                moveCommits++;
              },
              onSelectionChanged: (indices, _, __) =>
                  selected = List.of(indices),
            ),
          );
          await tester.pumpAndSettle();
          final vertical = _timelineVerticalScrollController(tester);
          if (direction == 'left') controller.panByMs(8000);
          if (direction == 'up') vertical.jumpTo(480);
          await tester.pumpAndSettle();
          final initialHorizontal =
              ((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs
                  as double);
          final initialVertical = vertical.offset;
          final timeline = tester.getRect(find.byType(AudioCanvasTimeline));
          final press =
              timeline.topLeft +
              Offset(
                _kHeaderWidth +
                    (origin.offset - initialHorizontal) * _kInitialPixelsPerMs +
                    100,
                _kRulerHeight + originRow * 80 + 40 - initialVertical,
              );
          final gesture = await tester.startGesture(press);
          await tester.pump(kLongPressTimeout + kPressTimeout);
          await tester.pump();
          expect(selected, contains(0));
          expect(scrubRequests, 0);
          final edge = switch (direction) {
            'right' => Offset(timeline.right - 4, press.dy),
            'left' => Offset(timeline.left + _kHeaderWidth + 4, press.dy),
            'down' => Offset(press.dx, timeline.bottom - 72),
            _ => Offset(press.dx, timeline.top + _kRulerHeight + 4),
          };
          await gesture.moveTo(edge);
          await tester.pump(Duration(seconds: direction == 'down' ? 4 : 1));
          final afterHorizontal =
              ((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs
                  as double);
          final afterVertical = vertical.offset;
          expect(
            horizontal ? afterHorizontal : afterVertical,
            backwards
                ? lessThan(horizontal ? initialHorizontal : initialVertical)
                : greaterThan(horizontal ? initialHorizontal : initialVertical),
          );
          expect(selected.toSet(), {0, 1});
          final box = tester.getRect(
            find.byKey(const ValueKey('timeline_selection_box')),
          );
          final expectedAnchor =
              press -
              Offset(
                (afterHorizontal - initialHorizontal) * _kInitialPixelsPerMs,
                afterVertical - initialVertical,
              );
          if (horizontal) {
            expect(
              backwards ? box.right : box.left,
              closeTo(expectedAnchor.dx, 0.1),
            );
          } else {
            expect(
              backwards ? box.bottom : box.top,
              closeTo(expectedAnchor.dy, 0.1),
            );
          }
          expect(moveCommits, 0);
          expect(scrubRequests, 0);
          if (direction == 'up') expect(vertical.offset, 0);
          await gesture.moveTo(timeline.center);
          await tester.pump(const Duration(milliseconds: 200));
          expect(
            ((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs
                as double),
            afterHorizontal,
          );
          expect(vertical.offset, afterVertical);
          if (backwards) {
            await gesture.cancel();
          } else {
            await gesture.up();
          }
          await tester.pump(const Duration(seconds: 1));
          expect(
            ((_timelineForegroundPainter(tester) as dynamic).scrollOffsetMs
                as double),
            afterHorizontal,
          );
          expect(vertical.offset, afterVertical);
          expect(
            find.byKey(const ValueKey('timeline_selection_box')),
            findsNothing,
          );
          expect(scrubRequests, horizontal ? 1 : 0);
        } finally {
          _setTestTargetPlatform(null);
        }
      },
    );
  }

  for (final recording in [false, true]) {
    testWidgets(
      'mobile marquee does not seek during ${recording ? 'recording' : 'playback'}',
      (tester) async {
        _setTestTargetPlatform(TargetPlatform.iOS);
        try {
          final clip = await _buildClip(row: 1, rowId: 2);
          var scrubRequests = 0;
          await tester.pumpWidget(
            _buildHarness(
              clips: [clip],
              rowsOverride: [
                TimelineRow(rowId: 1, name: 'Track 1', iconId: 0),
                TimelineRow(rowId: 2, name: 'Track 2', iconId: 0),
              ],
              isPlaying: !recording,
              isRecording: recording,
              onMoveClipCommit: (_, __, ___) async {},
              onScrubRequested: (_) => scrubRequests++,
            ),
          );
          await tester.pumpAndSettle();
          final gesture = await tester.startGesture(
            _clipCenter(tester, row: 1),
          );
          await tester.pump(kLongPressTimeout + kPressTimeout);
          final timeline = tester.getRect(find.byType(AudioCanvasTimeline));
          await gesture.moveTo(Offset(timeline.right - 4, timeline.top + 160));
          await tester.pump(const Duration(seconds: 1));
          await gesture.up();
          await tester.pump();
          expect(scrubRequests, 0);
          // Unmount during another active marquee to exercise timer cleanup.
          final active = await tester.startGesture(_clipCenter(tester, row: 1));
          await tester.pump(kLongPressTimeout + kPressTimeout);
          await tester.pumpWidget(const SizedBox.shrink());
          await active.removePointer();
          await tester.pump(const Duration(seconds: 1));
        } finally {
          _setTestTargetPlatform(null);
        }
      },
    );
  }
  testWidgets(
    'mobile long-press ring stays on the finger after closing an effects row',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.iOS);
      try {
        final controller = AudioCanvasTimelineController();
        const rowCount = 8;
        const rowHeight = 80.0;
        final rows = List<TimelineRow>.generate(
          rowCount,
          (index) => TimelineRow(
            rowId: index + 1,
            name: 'Track ${index + 1}',
            iconId: 0,
          ),
        );
        final bottom = await _buildClip(row: 6, rowId: 7, engineClipId: 7);
        final selectionSnapshots = <List<int>>[];

        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[bottom],
            controller: controller,
            rowsOverride: rows,
            rowEffects: const <String>['EQ'],
            onMoveClipCommit: (_, __, ___) async {},
            onSelectionChanged: (selectedClipIndices, _, __) {
              selectionSnapshots.add(
                selectedClipIndices.toList(growable: false),
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        controller.ensureRowExpanded(0, tab: 1);
        await tester.pumpAndSettle();
        final effectsPanel = tester.widget<RowEffectsPanel>(
          find.byType(RowEffectsPanel),
        );
        effectsPanel.onHeightChanged(800.0);
        await tester.pumpAndSettle();
        controller.collapseExpandedRows();
        await tester.pumpAndSettle();

        final press = _visibleClipCenter(tester, row: 6, rowHeight: rowHeight);
        final gesture = await tester.startGesture(press);
        await tester.pump(kLongPressTimeout + kPressTimeout);
        await tester.pump();

        expect(
          selectionSnapshots.where((snapshot) => snapshot.contains(0)),
          isNotEmpty,
          reason: 'starting clip must stay selected when the box begins',
        );
        expect(
          tester
              .getCenter(
                find.byKey(const ValueKey('timeline_selection_arm_ring')),
              )
              .dy,
          closeTo(press.dy, 2.0),
        );

        await gesture.moveBy(const Offset(24.0, 24.0));
        await tester.pump();
        expect(
          tester
              .getTopLeft(find.byKey(const ValueKey('timeline_selection_box')))
              .dy,
          closeTo(press.dy, 2.0),
        );
        expect(selectionSnapshots.last, <int>[0]);

        await gesture.up();
        await tester.pumpAndSettle();
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets(
    'desktop and tablet row scaling keeps its default and reaches 150%',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      final semantics = tester.ensureSemantics();
      try {
        final clip = await _buildClip();
        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[clip],
            useTabletDawLayout: true,
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();

        final rowHeader = find.byKey(
          const ValueKey('timeline_tablet_row_header_0'),
        );
        final heightControl = find.bySemanticsLabel(
          'Rows scrollbar and height',
        );
        final semanticsHeightControl = find.semantics.byLabel(
          'Rows scrollbar and height',
        );
        expect(tester.getSize(rowHeader).height, 102.0);
        expect(tester.getSemantics(heightControl).value, '100%');

        for (var i = 0; i < 8; i++) {
          tester.semantics.increase(semanticsHeightControl);
          await tester.pumpAndSettle();
        }

        expect(tester.getSize(rowHeader).height, 153.0);
        expect(tester.getSemantics(heightControl).value, '150%');
      } finally {
        semantics.dispose();
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets(
    'minimum tablet rail thumb keeps a centre grip for vertical scrolling',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final rows = _namedTrackRows(500);
        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            rowsOverride: rows,
            useTabletDawLayout: true,
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();

        final rail = find.bySemanticsLabel('Rows scrollbar and height');
        final railRect = tester.getRect(rail);
        final verticalController = _timelineVerticalScrollController(tester);
        final initialRowHeightValue = tester.getSemantics(rail).value;

        // With 500 rows the thumb is clamped to its 44 px minimum. Its centre
        // must drag the viewport, not be claimed by either resize end cap.
        final gesture = await tester.startGesture(
          railRect.topLeft + Offset(railRect.width / 2.0, 22.0),
        );
        await gesture.moveBy(const Offset(0.0, 40.0));
        await tester.pump();
        await gesture.moveBy(const Offset(0.0, 40.0));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        expect(verticalController.offset, greaterThan(0.0));
        expect(tester.getSemantics(rail).value, initialRowHeightValue);
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('minimum tablet rail thumb keeps its resize end caps', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(500),
          useTabletDawLayout: true,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      final rail = find.bySemanticsLabel('Rows scrollbar and height');
      final railRect = tester.getRect(rail);
      final verticalController = _timelineVerticalScrollController(tester);
      final initialRowHeightValue = tester.getSemantics(rail).value;

      final gesture = await tester.startGesture(
        railRect.topLeft + Offset(railRect.width / 2.0, 6.0),
      );
      await gesture.moveBy(const Offset(0.0, 30.0));
      await tester.pump();
      await gesture.moveBy(const Offset(0.0, 30.0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(verticalController.offset, 0.0);
      expect(tester.getSemantics(rail).value, isNot(initialRowHeightValue));
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('swiping an unselected clip does not select or move it', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final moveCommits = <double>[];
    final selectionSnapshots = <List<int>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, newStartMs, __) async {
          moveCommits.add(newStartMs);
        },
        onSelectionChanged: (selectedClipIndices, _, __) {
          selectionSnapshots.add(selectedClipIndices.toList(growable: false));
        },
      ),
    );
    await tester.pumpAndSettle();

    final initialCenter = _clipCenter(tester);
    await tester.dragFrom(initialCenter, const Offset(60, 0));
    await tester.pumpAndSettle();

    expect(moveCommits, isEmpty);
    expect(
      selectionSnapshots.where((snapshot) => snapshot.isNotEmpty),
      isEmpty,
    );
  });

  testWidgets('clips require tap selection before a drag begins', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final moveCommits = <double>[];
    final selectionSnapshots = <List<int>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, newStartMs, __) async {
          moveCommits.add(newStartMs);
        },
        onSelectionChanged: (selectedClipIndices, _, __) {
          selectionSnapshots.add(selectedClipIndices.toList(growable: false));
        },
      ),
    );
    await tester.pumpAndSettle();

    final initialCenter = _clipCenter(tester);
    await tester.tapAt(initialCenter);
    await tester.pumpAndSettle();

    expect(selectionSnapshots, isNotEmpty);
    expect(selectionSnapshots.last, <int>[0]);

    final selectedCenter = _clipCenter(tester, additionalDx: 60.0);
    await tester.dragFrom(selectedCenter, const Offset(80, 0));
    await tester.pumpAndSettle();

    expect(moveCommits, hasLength(1));
  });

  testWidgets('desktop mouse drag picks up an unselected clip immediately', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final moveCommits = <double>[];
    final selectionSnapshots = <List<int>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, newStartMs, __) async {
          moveCommits.add(newStartMs);
        },
        onSelectionChanged: (selectedClipIndices, _, __) {
          selectionSnapshots.add(selectedClipIndices.toList(growable: false));
        },
      ),
    );
    await tester.pumpAndSettle();

    // This test covers free movement, independent of the default snap mode.
    await tester.tapAt(_magnetButtonCenter(tester));
    await tester.pumpAndSettle();

    final center = _clipCenter(tester);
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await gesture.down(center);
    await tester.pump();
    await gesture.moveBy(const Offset(80.0, 0.0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      selectionSnapshots.where((snapshot) => snapshot.isNotEmpty).last,
      <int>[0],
    );
    expect(moveCommits, hasLength(1));
    expect(moveCommits.single, closeTo(800.0, 0.01));
  });

  testWidgets(
    'desktop three-finger trackpad drag starts a selection box on a clip',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      TrackpadTouchCount.debugTouchCount = 3;
      try {
        final clips = <AudioTrack>[
          await _buildClip(engineClipId: 1),
          await _buildClip(engineClipId: 2),
        ];
        clips[1].offset = 2200.0;
        final moveCommits = <int>[];
        final selectionSnapshots = <List<int>>[];

        await tester.pumpWidget(
          _buildHarness(
            clips: clips,
            onMoveClipCommit: (clipIndex, _, __) async {
              moveCommits.add(clipIndex);
            },
            onSelectionChanged: (selectedClipIndices, _, __) {
              selectionSnapshots.add(
                selectedClipIndices.toList(growable: false),
              );
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(PlatformCapabilities.current.isDesktop, isTrue);
        expect(TrackpadTouchCount.current, 3);

        final start = _clipCenter(tester);
        final end = start + const Offset(-400.0, 0.0);
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await gesture.down(start);
        await tester.pump();
        await gesture.moveTo(end);
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        expect(moveCommits, isEmpty);
        expect(
          selectionSnapshots.where((snapshot) => snapshot.length >= 2),
          isNotEmpty,
          reason:
              'three-finger drag should box-select, snapshots=$selectionSnapshots',
        );
        expect(selectionSnapshots.last.toSet(), <int>{0, 1});
      } finally {
        TrackpadTouchCount.debugReset();
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets(
    'desktop cmd-click adds each clip instead of skipping earlier clips',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final clips = <AudioTrack>[
          await _buildClip(engineClipId: 1),
          await _buildClip(engineClipId: 2),
        ];
        clips[1].offset = 2200.0;
        final moveCommits = <int>[];
        final selectionSnapshots = <List<int>>[];

        await tester.pumpWidget(
          _buildHarness(
            clips: clips,
            onMoveClipCommit: (clipIndex, _, __) async {
              moveCommits.add(clipIndex);
            },
            onSelectionChanged: (selectedClipIndices, _, __) {
              selectionSnapshots.add(
                selectedClipIndices.toList(growable: false),
              );
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(PlatformCapabilities.current.isDesktop, isTrue);

        final topLeft = tester.getTopLeft(find.byType(AudioCanvasTimeline));
        final firstClipCenter =
            topLeft +
            Offset(
              _kHeaderWidth + (1000.0 * _kInitialPixelsPerMs),
              _kRulerHeight + 46.0,
            );
        final secondClipCenter =
            topLeft +
            Offset(
              _kHeaderWidth + (3200.0 * _kInitialPixelsPerMs),
              _kRulerHeight + 46.0,
            );

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        for (final position in <Offset>[firstClipCenter, secondClipCenter]) {
          final gesture = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
            buttons: kPrimaryMouseButton,
          );
          await gesture.down(position);
          await tester.pump();
          await gesture.up();
          await tester.pump();
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pumpAndSettle();

        expect(moveCommits, isEmpty);
        expect(
          selectionSnapshots.last.toSet(),
          <int>{0, 1},
          reason:
              'cmd-click should keep both clips, snapshots=$selectionSnapshots',
        );
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('desktop cmd-drag on a clip still starts a selection box', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final clips = <AudioTrack>[
        await _buildClip(engineClipId: 1),
        await _buildClip(engineClipId: 2),
      ];
      clips[1].offset = 2200.0;
      final moveCommits = <int>[];
      final selectionSnapshots = <List<int>>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          onMoveClipCommit: (clipIndex, _, __) async {
            moveCommits.add(clipIndex);
          },
          onSelectionChanged: (selectedClipIndices, _, __) {
            selectionSnapshots.add(selectedClipIndices.toList(growable: false));
          },
        ),
      );
      await tester.pumpAndSettle();

      final start = _clipCenter(tester);
      final end = start + const Offset(-400.0, 0.0);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await gesture.down(start);
      await tester.pump();
      await gesture.moveTo(end);
      await tester.pump();
      await gesture.up();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      expect(moveCommits, isEmpty);
      expect(
        selectionSnapshots.where((snapshot) => snapshot.length >= 2),
        isNotEmpty,
        reason: 'cmd-drag should box-select, snapshots=$selectionSnapshots',
      );
      expect(selectionSnapshots.last.toSet(), <int>{0, 1});
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop clip drag snaps to grid when magnet is enabled', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final moveCommits = <double>[];
    final snapStates = <bool>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, newStartMs, __) async {
          moveCommits.add(newStartMs);
        },
        onSnapSettingsChanged: (enabled, _, __) {
          snapStates.add(enabled);
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(snapStates.last, isTrue);

    final center = _clipCenter(tester);
    await tester.tapAt(center);
    await tester.pumpAndSettle();

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await gesture.down(center);
    await tester.pump();
    await gesture.moveBy(const Offset(155.0, 0.0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(moveCommits, hasLength(1));
    expect(moveCommits.single, closeTo(1500.0, 0.01));
  });

  testWidgets('adaptive grid follows timeline zoom without parent churn', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final clips = <AudioTrack>[await _buildClip()];
      final controller = AudioCanvasTimelineController();
      final snapSettings = <(bool, TimelineGridMode, int)>[];
      final moveCommits = <double>[];
      final detailViewports = <WaveformDetailViewport>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          controller: controller,
          onMoveClipCommit: (_, newStartMs, __) async {
            moveCommits.add(newStartMs);
          },
          onSnapSettingsChanged: (enabled, mode, fixedDivisions) {
            snapSettings.add((enabled, mode, fixedDivisions));
          },
          onWaveformDetailViewportSettled: detailViewports.add,
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.topControlsState.gridMode, TimelineGridMode.adaptive);
      expect(controller.topControlsState.quantizeDivisionsPerBar, 4);
      expect(snapSettings, <(bool, TimelineGridMode, int)>[
        (true, TimelineGridMode.adaptive, 4),
      ]);

      final center = _desktopClipCenter(tester);
      await tester.tapAt(center);
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -2000),
        ),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 181));

      expect(controller.topControlsState.gridMode, TimelineGridMode.adaptive);
      expect(controller.topControlsState.quantizeDivisionsPerBar, 512);
      expect(snapSettings, hasLength(1));
      expect(detailViewports.last.pixelsPerMs, 8.0);

      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await gesture.down(center);
      await tester.pump();
      await gesture.moveBy(const Offset(70, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(moveCommits, hasLength(1));
      expect(moveCommits.single, closeTo(7.8125, 0.01));
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets(
    'time signature update publishes top controls after the build phase',
    (tester) async {
      final clips = <AudioTrack>[await _buildClip()];
      final controller = AudioCanvasTimelineController();

      Widget buildHarness(int beatsPerBar) {
        return ValueListenableBuilder<TimelineTopControlsState>(
          valueListenable: controller.topControlsListenable,
          builder: (context, controls, child) => _buildHarness(
            clips: clips,
            controller: controller,
            beatsPerBar: beatsPerBar,
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
      }

      await tester.pumpWidget(buildHarness(4));
      await tester.pumpAndSettle();
      expect(controller.topControlsState.quantizeDivisionsPerBar, 4);

      await tester.pumpWidget(buildHarness(8));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(controller.topControlsState.quantizeDivisionsPerBar, 8);
    },
  );

  testWidgets('waveform detail viewport waits for settled final zoom', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final clip = await _buildClip();
      final viewports = <WaveformDetailViewport>[];
      Widget buildTimeline() => _buildHarness(
        clips: <AudioTrack>[clip],
        onMoveClipCommit: (_, __, ___) async {},
        onWaveformDetailViewportSettled: viewports.add,
      );
      await tester.pumpWidget(buildTimeline());
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pumpWidget(buildTimeline());
      await tester.pump(const Duration(milliseconds: 121));
      expect(viewports, hasLength(1));
      expect(viewports.single.pixelsPerMs, _kInitialPixelsPerMs);
      expect(viewports.single.visibleClipIds, <String>[clip.clipId]);
      viewports.clear();

      final center = _desktopClipCenter(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -600),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -600),
        ),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();

      await tester.pump(const Duration(milliseconds: 179));
      expect(viewports, isEmpty);
      await tester.pump(const Duration(milliseconds: 2));
      expect(viewports, hasLength(1));
      expect(
        viewports.single.pixelsPerMs,
        greaterThanOrEqualTo(kWaveformDetailMinimumPixelsPerMs),
      );
      expect(viewports.single.visibleClipIds, <String>[clip.clipId]);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('fixed grid override stays fixed while timeline zooms', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final clips = <AudioTrack>[await _buildClip()];
      final controller = AudioCanvasTimelineController();
      final snapSettings = <(bool, TimelineGridMode, int)>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          controller: controller,
          onMoveClipCommit: (_, __, ___) async {},
          onSnapSettingsChanged: (enabled, mode, fixedDivisions) {
            snapSettings.add((enabled, mode, fixedDivisions));
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.longPressAt(_magnetButtonCenter(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('timeline_quantize_menu_4')));
      await tester.pumpAndSettle();

      expect(controller.topControlsState.gridMode, TimelineGridMode.fixed);
      expect(controller.topControlsState.quantizeDivisionsPerBar, 4);
      expect(snapSettings.last, (true, TimelineGridMode.fixed, 4));

      final center = _desktopClipCenter(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -1000),
        ),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      expect(controller.topControlsState.gridMode, TimelineGridMode.fixed);
      expect(controller.topControlsState.quantizeDivisionsPerBar, 4);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop alt clip drag overrides enabled snap grid', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final moveCommits = <double>[];
    final snapStates = <bool>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, newStartMs, __) async {
          moveCommits.add(newStartMs);
        },
        onSnapSettingsChanged: (enabled, _, __) {
          snapStates.add(enabled);
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(snapStates.last, isTrue);

    final center = _clipCenter(tester);
    await tester.tapAt(center);
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await gesture.down(center);
    await tester.pump();
    await gesture.moveBy(const Offset(155.0, 0.0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();

    expect(moveCommits, hasLength(1));
    expect(moveCommits.single, closeTo(1550.0, 0.01));
    expect(snapStates.last, isTrue);
  });

  testWidgets('desktop cmd clip drag locks horizontal position', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Track 1', iconId: 0),
      TimelineRow(rowId: 2, name: 'Track 2', iconId: 0),
    ];
    final clips = <AudioTrack>[await _buildClip()];
    final moveCommits = <({double startMs, int row})>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        rowsOverride: rows,
        onMoveClipCommit: (_, newStartMs, newRow) async {
          moveCommits.add((startMs: newStartMs, row: newRow));
        },
      ),
    );
    await tester.pumpAndSettle();

    final center = _clipCenter(tester);
    final lockKey = Platform.isMacOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(lockKey);
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await gesture.down(center);
    await tester.pump();
    await gesture.moveBy(const Offset(120.0, 80.0));
    await tester.pump();
    await gesture.up();
    await tester.sendKeyUpEvent(lockKey);
    await tester.pumpAndSettle();

    expect(moveCommits, hasLength(1));
    expect(moveCommits.single.startMs, closeTo(0.0, 0.01));
    expect(moveCommits.single.row, 1);
  });

  testWidgets('desktop cmd trackpad scroll zooms without vertical movement', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final rows = List<TimelineRow>.generate(
        12,
        (index) => TimelineRow(
          rowId: index + 1,
          name: 'Track ${index + 1}',
          iconId: 0,
        ),
      );
      final clips = <AudioTrack>[await _buildClip()];
      var zoomEvents = 0;

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          rowsOverride: rows,
          onMoveClipCommit: (_, __, ___) async {},
          onTutorialTimelineZoomed: () => zoomEvents++,
        ),
      );
      await tester.pumpAndSettle();

      final clipCenter = _clipCenter(tester);
      final rowHeaderTopBefore = tester
          .getTopLeft(find.byKey(const ValueKey('timeline_row_header_1')))
          .dy;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await _sendTrackpadPanZoomUpdate(
        tester,
        position: clipCenter,
        panDelta: const Offset(120.0, 0.0),
      );
      await tester.pumpAndSettle();

      expect(zoomEvents, 0);
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('timeline_row_header_1')))
            .dy,
        closeTo(rowHeaderTopBefore, 0.01),
      );

      await _sendTrackpadPanZoomUpdate(
        tester,
        position: clipCenter,
        panDelta: const Offset(0.0, 120.0),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      expect(zoomEvents, 1);
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('timeline_row_header_1')))
            .dy,
        closeTo(rowHeaderTopBefore, 0.01),
      );
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop shift trackpad scroll pans without vertical movement', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final rows = List<TimelineRow>.generate(
        12,
        (index) => TimelineRow(
          rowId: index + 1,
          name: 'Track ${index + 1}',
          iconId: 0,
        ),
      );
      final clips = <AudioTrack>[await _buildClip()];
      var scrollEvents = 0;

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          rowsOverride: rows,
          onMoveClipCommit: (_, __, ___) async {},
          onTutorialTimelineScrolled: () => scrollEvents++,
        ),
      );
      await tester.pumpAndSettle();

      final clipCenter = _clipCenter(tester);
      final rowHeaderTopBefore = tester
          .getTopLeft(find.byKey(const ValueKey('timeline_row_header_1')))
          .dy;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await _sendTrackpadPanZoomUpdate(
        tester,
        position: clipCenter,
        panDelta: const Offset(120.0, 0.0),
      );
      await tester.pumpAndSettle();

      expect(scrollEvents, 0);
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('timeline_row_header_1')))
            .dy,
        closeTo(rowHeaderTopBefore, 0.01),
      );

      await _sendTrackpadPanZoomUpdate(
        tester,
        position: clipCenter,
        panDelta: const Offset(0.0, 120.0),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      expect(scrollEvents, 1);
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('timeline_row_header_1')))
            .dy,
        closeTo(rowHeaderTopBefore, 0.01),
      );
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop horizontal trackpad scroll pans timeline', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final rows = List<TimelineRow>.generate(
        12,
        (index) => TimelineRow(
          rowId: index + 1,
          name: 'Track ${index + 1}',
          iconId: 0,
        ),
      );
      final clips = <AudioTrack>[await _buildClip()];
      var scrollEvents = 0;

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          rowsOverride: rows,
          onMoveClipCommit: (_, __, ___) async {},
          loopEnabled: true,
          loopStartMs: 1000,
          loopEndMs: 3000,
          onTutorialTimelineScrolled: () => scrollEvents++,
        ),
      );
      await tester.pumpAndSettle();

      final clipCenter = _clipCenter(tester);
      final loopRightBefore = tester
          .getRect(find.byKey(const ValueKey('timeline_loop_region')))
          .right;
      final rowHeaderTopBefore = tester
          .getTopLeft(find.byKey(const ValueKey('timeline_row_header_1')))
          .dy;

      await _sendTrackpadPanZoomUpdate(
        tester,
        position: clipCenter,
        panDelta: const Offset(-160.0, 80.0),
      );
      await tester.pump();

      expect(scrollEvents, 1);
      expect(
        tester
            .getRect(find.byKey(const ValueKey('timeline_loop_region')))
            .right,
        lessThan(loopRightBefore),
      );
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('timeline_row_header_1')))
            .dy,
        closeTo(rowHeaderTopBefore, 0.01),
      );
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop horizontal trackpad scroll eases after release', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final rows = List<TimelineRow>.generate(
        12,
        (index) => TimelineRow(
          rowId: index + 1,
          name: 'Track ${index + 1}',
          iconId: 0,
        ),
      );
      final clips = <AudioTrack>[await _buildClip()];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          rowsOverride: rows,
          onMoveClipCommit: (_, __, ___) async {},
          loopEnabled: true,
          loopStartMs: 1000,
          loopEndMs: 3000,
        ),
      );
      await tester.pumpAndSettle();

      final clipCenter = _clipCenter(tester);
      final loopRightBefore = tester
          .getRect(find.byKey(const ValueKey('timeline_loop_region')))
          .right;
      final gesture = await tester.createGesture(
        pointer: 101,
        kind: PointerDeviceKind.trackpad,
      );
      await gesture.panZoomStart(clipCenter);
      await tester.pump();
      await gesture.panZoomUpdate(clipCenter, pan: const Offset(-180.0, 20.0));
      await tester.pump();

      final loopRightDuringGesture = tester
          .getRect(find.byKey(const ValueKey('timeline_loop_region')))
          .right;
      await gesture.panZoomEnd();
      await tester.pump(const Duration(milliseconds: 32));

      final loopRightAfterEase = tester
          .getRect(find.byKey(const ValueKey('timeline_loop_region')))
          .right;
      expect(loopRightDuringGesture, lessThan(loopRightBefore));
      expect(loopRightAfterEase, lessThan(loopRightDuringGesture));
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop shift trackpad scroll eases after release', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final rows = List<TimelineRow>.generate(
        12,
        (index) => TimelineRow(
          rowId: index + 1,
          name: 'Track ${index + 1}',
          iconId: 0,
        ),
      );
      final clips = <AudioTrack>[await _buildClip()];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          rowsOverride: rows,
          onMoveClipCommit: (_, __, ___) async {},
          loopEnabled: true,
          loopStartMs: 1000,
          loopEndMs: 3000,
        ),
      );
      await tester.pumpAndSettle();

      final clipCenter = _clipCenter(tester);
      final loopRightBefore = tester
          .getRect(find.byKey(const ValueKey('timeline_loop_region')))
          .right;
      final gesture = await tester.createGesture(
        pointer: 102,
        kind: PointerDeviceKind.trackpad,
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await gesture.panZoomStart(clipCenter);
      await tester.pump();
      await gesture.panZoomUpdate(clipCenter, pan: const Offset(0.0, 180.0));
      await tester.pump();

      final loopRightDuringGesture = tester
          .getRect(find.byKey(const ValueKey('timeline_loop_region')))
          .right;
      await gesture.panZoomEnd();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump(const Duration(milliseconds: 32));

      final loopRightAfterEase = tester
          .getRect(find.byKey(const ValueKey('timeline_loop_region')))
          .right;
      expect(loopRightDuringGesture, lessThan(loopRightBefore));
      expect(loopRightAfterEase, lessThan(loopRightDuringGesture));
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop vertical trackpad scroll does not pan timeline', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final rows = List<TimelineRow>.generate(
        12,
        (index) => TimelineRow(
          rowId: index + 1,
          name: 'Track ${index + 1}',
          iconId: 0,
        ),
      );
      final clips = <AudioTrack>[await _buildClip()];
      var scrollEvents = 0;

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          rowsOverride: rows,
          onMoveClipCommit: (_, __, ___) async {},
          loopEnabled: true,
          loopStartMs: 1000,
          loopEndMs: 3000,
          onTutorialTimelineScrolled: () => scrollEvents++,
        ),
      );
      await tester.pumpAndSettle();

      final clipCenter = _clipCenter(tester);
      final loopRightBefore = tester
          .getRect(find.byKey(const ValueKey('timeline_loop_region')))
          .right;

      await _sendTrackpadPanZoomUpdate(
        tester,
        position: clipCenter,
        panDelta: const Offset(-80.0, 160.0),
      );
      await tester.pumpAndSettle();

      expect(scrollEvents, 0);
      expect(
        tester
            .getRect(find.byKey(const ValueKey('timeline_loop_region')))
            .right,
        closeTo(loopRightBefore, 0.01),
      );
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop tiny horizontal trackpad release does not ease', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final rows = List<TimelineRow>.generate(
        12,
        (index) => TimelineRow(
          rowId: index + 1,
          name: 'Track ${index + 1}',
          iconId: 0,
        ),
      );
      final clips = <AudioTrack>[await _buildClip()];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          rowsOverride: rows,
          onMoveClipCommit: (_, __, ___) async {},
          loopEnabled: true,
          loopStartMs: 1000,
          loopEndMs: 3000,
        ),
      );
      await tester.pumpAndSettle();

      final clipCenter = _clipCenter(tester);
      final gesture = await tester.createGesture(
        pointer: 103,
        kind: PointerDeviceKind.trackpad,
      );
      await gesture.panZoomStart(clipCenter);
      await tester.pump();
      await gesture.panZoomUpdate(clipCenter, pan: const Offset(-18.0, 4.0));
      await tester.pump();

      final loopRightDuringGesture = tester
          .getRect(find.byKey(const ValueKey('timeline_loop_region')))
          .right;
      await gesture.panZoomEnd();
      await tester.pump(const Duration(milliseconds: 48));

      final loopRightAfterRelease = tester
          .getRect(find.byKey(const ValueKey('timeline_loop_region')))
          .right;
      expect(loopRightAfterRelease, closeTo(loopRightDuringGesture, 0.01));
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop scrollbar starts comfortable and shrinks when zoomed', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final controller = AudioCanvasTimelineController();
      final clips = <AudioTrack>[await _buildClip()];
      final detailViewports = <WaveformDetailViewport>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          controller: controller,
          onMoveClipCommit: (_, __, ___) async {},
          onWaveformDetailViewportSettled: detailViewports.add,
          horizontalScrollbarInsets: const EdgeInsets.only(left: 10, right: 20),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump();

      var state = controller.horizontalScrollbarState;
      expect(state.visible, isTrue);
      expect(state.endInset, 10);
      expect(state.trailingInset, 20);
      expect(state.thumbLeft, greaterThanOrEqualTo(state.endInset));
      expect(
        state.thumbLeft + state.thumbWidth,
        lessThanOrEqualTo(state.viewportWidth - state.trailingInset),
      );
      expect(state.thumbWidth, greaterThanOrEqualTo(72.0));
      expect(controller.topControlsState.quantizeDivisionsPerBar, 4);

      controller.beginHorizontalScrollbarDrag(
        state.thumbLeft + state.thumbWidth - 2.0,
      );
      controller.dragHorizontalScrollbarBy(-320.0);
      controller.endHorizontalScrollbarDrag();
      await tester.pumpAndSettle();

      state = controller.horizontalScrollbarState;
      expect(state.thumbWidth, lessThan(72.0));
      expect(state.thumbWidth, greaterThanOrEqualTo(36.0));
      expect(controller.topControlsState.quantizeDivisionsPerBar, 32);

      controller.beginHorizontalScrollbarDrag(
        state.thumbLeft + state.thumbWidth - 2.0,
      );
      controller.dragHorizontalScrollbarBy(-2000.0);
      controller.endHorizontalScrollbarDrag();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 181));

      state = controller.horizontalScrollbarState;
      expect(state.thumbLeft.isFinite, isTrue);
      expect(state.thumbWidth.isFinite, isTrue);
      expect(state.thumbWidth, greaterThanOrEqualTo(36.0));
      expect(controller.topControlsState.quantizeDivisionsPerBar, 512);
      expect(detailViewports.last.pixelsPerMs, 8.0);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop scrollbar track press jumps then captures drag', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final controller = AudioCanvasTimelineController();
      final clips = <AudioTrack>[await _buildClip()];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          controller: controller,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump();

      var state = controller.horizontalScrollbarState;
      controller.beginHorizontalScrollbarDrag(
        state.thumbLeft + state.thumbWidth - 2.0,
      );
      controller.dragHorizontalScrollbarBy(-320.0);
      controller.endHorizontalScrollbarDrag();
      await tester.pumpAndSettle();

      state = controller.horizontalScrollbarState;
      final trackWidth = state.viewportWidth - (state.endInset * 2.0);
      final trackTravel = trackWidth - state.thumbWidth;
      expect(trackTravel, greaterThan(80.0));

      final trackPressX =
          state.endInset + (trackTravel * 0.5) + (state.thumbWidth / 2.0);
      controller.jumpHorizontalScrollbarTo(trackPressX);
      controller.beginHorizontalScrollbarDrag(trackPressX);
      await tester.pump();

      final afterPress = controller.horizontalScrollbarState;
      expect(afterPress.dragging, isTrue);
      expect(afterPress.thumbLeft, greaterThan(state.thumbLeft));

      controller.dragHorizontalScrollbarBy(48.0);
      controller.endHorizontalScrollbarDrag();
      await tester.pump();

      final afterDrag = controller.horizontalScrollbarState;
      expect(afterDrag.dragging, isFalse);
      expect(afterDrag.thumbLeft, greaterThan(afterPress.thumbLeft));
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('external loop state renders the timeline loop region', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];

    await tester.pumpWidget(
      _buildHarness(clips: clips, onMoveClipCommit: (_, __, ___) async {}),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timeline_loop_region')), findsNothing);

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, __, ___) async {},
        loopEnabled: true,
        loopStartMs: 0,
        loopEndMs: 4000,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('timeline_loop_region')), findsOneWidget);
  });

  testWidgets('audio clips cannot be dropped onto instrument lanes', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Audio', iconId: 0),
      TimelineRow(
        rowId: 2,
        name: 'Keys',
        iconId: 1,
        kind: TimelineRowKind.instrument,
        instrumentId: 'piano',
        instrumentName: 'Piano',
      ),
    ];
    final clips = <AudioTrack>[await _buildClip()];
    final moveCommits = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        rowsOverride: rows,
        onMoveClipCommit: (_, __, newRow) async {
          moveCommits.add(newRow);
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(_clipCenter(tester));
    await tester.pumpAndSettle();
    await tester.dragFrom(_clipCenter(tester), const Offset(0.0, 80.0));
    await tester.pumpAndSettle();

    expect(moveCommits, isEmpty);
  });

  for (final tablet in <bool>[false, true]) {
    testWidgets(
      'touch MIDI tap deselects before opening creation (tablet: $tablet)',
      (tester) async {
        _setTestTargetPlatform(TargetPlatform.iOS);
        try {
          final clip = await _buildMidiClip();
          var creates = 0;
          final selections = <List<int>>[];
          await tester.pumpWidget(
            _buildHarness(
              clips: [clip],
              rowsOverride: [
                TimelineRow(
                  rowId: 1,
                  name: 'Keys',
                  iconId: 1,
                  kind: TimelineRowKind.instrument,
                  instrumentId: 'piano',
                ),
              ],
              useTabletDawLayout: tablet,
              selectedClipIndex: 0,
              selectedClipIndices: [0],
              onMoveClipCommit: (_, __, ___) async {},
              onSelectionChanged: (indices, _, __) => selections.add(indices),
              onCreateMidiClipInInstrumentLane: (_, __) async {
                creates++;
              },
            ),
          );
          await tester.pumpAndSettle();
          final empty = _laneCenter(tester) + Offset(0, tablet ? 31 : 0);
          await tester.tapAt(empty);
          await tester.pumpAndSettle();
          expect(selections.last, isEmpty);
          expect(_instrumentLanePopupOpacity(tester), 0);
          await tester.pump(Duration(milliseconds: tablet ? 60 : 400));
          await tester.tapAt(empty);
          await tester.pump();
          expect(_instrumentLanePopupOpacity(tester), 1);
          expect(creates, 0);
          await tester.tap(find.text('Add MIDI Region'));
          await tester.pumpAndSettle();
          expect(creates, 1);
        } finally {
          _setTestTargetPlatform(null);
        }
      },
    );

    for (final instrument in <bool>[false, true]) {
      testWidgets(
        'touch empty lane long-press selects clips (tablet: $tablet, MIDI: $instrument)',
        (tester) async {
          _setTestTargetPlatform(TargetPlatform.android);
          try {
            final clip = instrument
                ? await _buildMidiClip()
                : await _buildClip();
            final selections = <List<int>>[];
            await tester.pumpWidget(
              _buildHarness(
                clips: [clip],
                rowsOverride: [
                  TimelineRow(
                    rowId: 1,
                    name: 'Track',
                    iconId: 1,
                    kind: instrument
                        ? TimelineRowKind.instrument
                        : TimelineRowKind.audio,
                    instrumentId: instrument ? 'piano' : '',
                  ),
                ],
                useTabletDawLayout: tablet,
                onMoveClipCommit: (_, __, ___) async {},
                onSelectionChanged: (indices, _, __) => selections.add(indices),
                onCreateMidiClipInInstrumentLane: (_, __) async {},
              ),
            );
            await tester.pumpAndSettle();
            final gesture = await tester.startGesture(
              _laneCenter(tester) + Offset(0, tablet ? 31 : 0),
            );
            await tester.pump(kLongPressTimeout + kPressTimeout);
            expect(
              find.byKey(const ValueKey('timeline_selection_arm_ring')),
              findsOneWidget,
            );
            expect(_instrumentLanePopupOpacity(tester), 0);
            await gesture.moveTo(
              _clipCenter(tester, rowHeight: tablet ? 102 : 80),
            );
            await tester.pump();
            expect(selections.last, [0]);
            await gesture.up();
            await tester.pumpAndSettle();
            expect(selections.last, [0]);
          } finally {
            _setTestTargetPlatform(null);
          }
        },
      );
    }

    testWidgets(
      'touch short timeline keeps blank viewport space interactive (tablet: $tablet)',
      (tester) async {
        _setTestTargetPlatform(TargetPlatform.android);
        try {
          final clip = await _buildClip();
          final selections = <List<int>>[];
          await tester.pumpWidget(
            _buildHarness(
              clips: [clip],
              useTabletDawLayout: tablet,
              selectedClipIndex: 0,
              selectedClipIndices: [0],
              onMoveClipCommit: (_, __, ___) async {},
              onSelectionChanged: (indices, _, __) => selections.add(indices),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            _timelineVerticalScrollController(tester).position.maxScrollExtent,
            0,
          );
          await tester.tapAt(
            tester.getTopLeft(find.byType(AudioCanvasTimeline)) +
                const Offset(650, 480),
          );
          await tester.pumpAndSettle();
          expect(selections.last, isEmpty);
        } finally {
          _setTestTargetPlatform(null);
        }
      },
    );

    testWidgets(
      'touch filled viewport scrolls to blank deselection and marquee area (tablet: $tablet)',
      (tester) async {
        _setTestTargetPlatform(TargetPlatform.android);
        try {
          final rows = _namedTrackRows(8);
          final clips = <AudioTrack>[];
          for (var row = 0; row < rows.length; row++) {
            clips.add(
              await _buildClip(
                row: row,
                rowId: row + 1,
                engineClipId: row + 1,
                durationMs: 20000,
              ),
            );
            clips.last.offset = -4000;
          }
          final selections = <List<int>>[];
          await tester.pumpWidget(
            _buildHarness(
              clips: clips,
              rowsOverride: rows,
              useTabletDawLayout: tablet,
              selectedClipIndex: 7,
              selectedClipIndices: [7],
              onMoveClipCommit: (_, __, ___) async {},
              onSelectionChanged: (indices, _, __) => selections.add(indices),
            ),
          );
          await tester.pumpAndSettle();
          final scroll = _timelineVerticalScrollController(tester);
          final rowHeight = tablet ? 102.0 : 80.0;
          scroll.jumpTo(scroll.position.maxScrollExtent);
          await tester.pumpAndSettle();
          final origin = tester.getTopLeft(find.byType(AudioCanvasTimeline));
          // Keep clear of the centered add-row control and tablet header footer.
          final blank =
              origin +
              Offset(650, _kRulerHeight + 8 * rowHeight - scroll.offset + 20);
          expect(
            tester.getRect(find.byType(AudioCanvasTimeline)).contains(blank),
            isTrue,
          );
          await tester.tapAt(blank);
          await tester.pumpAndSettle();
          expect(selections.last, isEmpty);
          await tester.pump(const Duration(milliseconds: 400));
          final gesture = await tester.startGesture(blank);
          await tester.pump(kLongPressTimeout + kPressTimeout);
          expect(
            find.byKey(const ValueKey('timeline_selection_arm_ring')),
            findsOneWidget,
          );
          await gesture.moveBy(Offset(-100, -rowHeight));
          await tester.pump();
          expect(selections.last, contains(7));
          await gesture.up();
          await tester.pumpAndSettle();
        } finally {
          _setTestTargetPlatform(null);
        }
      },
    );
  }

  testWidgets('touch MIDI pan and viewer taps never open clip creation', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.iOS);
    try {
      var editable = true;
      final rows = [
        TimelineRow(
          rowId: 1,
          name: 'Keys',
          iconId: 1,
          kind: TimelineRowKind.instrument,
          instrumentId: 'piano',
        ),
      ];
      Widget build() => _buildHarness(
        clips: [],
        rowsOverride: rows,
        canEdit: () => editable,
        onMoveClipCommit: (_, __, ___) async {},
        onCreateMidiClipInInstrumentLane: (_, __) async {},
      );
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      await tester.dragFrom(_laneCenter(tester), const Offset(-80, 0));
      await tester.pumpAndSettle();
      expect(_instrumentLanePopupOpacity(tester), 0);
      expect(
        find.byKey(const ValueKey('timeline_selection_arm_ring')),
        findsNothing,
      );
      editable = false;
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      await tester.tapAt(_laneCenter(tester));
      await tester.pumpAndSettle();
      expect(_instrumentLanePopupOpacity(tester), 0);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  for (final selected in <List<int>>[[0], [0, 1]]) {
    testWidgets('touch navigation preserves selection $selected until a tap', (tester) async {
      _setTestTargetPlatform(TargetPlatform.iOS);
      try {
        final selections = <List<int>>[];
        await tester.pumpWidget(_buildHarness(
          clips: [await _buildMidiClip(), await _buildMidiClip(row: 1, rowId: 2)],
          rowsOverride: List.generate(3, (row) => TimelineRow(
            rowId: row + 1, name: 'Keys $row', iconId: 1,
            kind: TimelineRowKind.instrument, instrumentId: 'piano')),
          expandRowsOnTrackSelect: false,
          onCreateMidiClipInInstrumentLane: (_, __) async {},
          selectedClipIndex: 0,
          selectedClipIndices: selected,
          onMoveClipCommit: (_, __, ___) async {},
          onSelectionChanged: (indices, _, __) => selections.add(List.of(indices)),
        ));
        await tester.pumpAndSettle();
        selections.clear();
        final empty = _laneCenter(tester, row: 2);
        await tester.dragFrom(empty, const Offset(-60, 0));
        await tester.pumpAndSettle();
        expect(selections.where((value) => value.isEmpty), isEmpty);
        final painter = _timelineClipPainter(tester) as dynamic;
        expect(painter.selectedClipIndices, unorderedEquals(selected));

        final first = await tester.startGesture(empty, pointer: 11);
        await tester.pump();
        final second = await tester.startGesture(empty + const Offset(60, 0), pointer: 12);
        await tester.pump();
        await first.moveBy(const Offset(20, 0));
        await second.moveBy(const Offset(-20, 0));
        await tester.pump();
        await first.up();
        await second.up();
        await tester.pumpAndSettle();
        expect(selections.where((value) => value.isEmpty), isEmpty);
        expect((_timelineClipPainter(tester) as dynamic).selectedClipIndices,
          unorderedEquals(selected));

        await tester.tapAt(empty);
        await tester.pumpAndSettle();
        expect(selections.last, isEmpty);
      } finally {
        _setTestTargetPlatform(null);
      }
    });
  }

  for (final drag in [false, true]) {
    testWidgets('fresh empty touch after selecting a clip stays empty (drag: $drag)', (tester) async {
      _setTestTargetPlatform(TargetPlatform.iOS);
      try {
        final selections = <List<int>>[];
        var moves = 0;
        await tester.pumpWidget(_buildHarness(
          clips: [await _buildMidiClip()],
          rowsOverride: List.generate(3, (row) => TimelineRow(
            rowId: row + 1, name: 'Keys $row', iconId: 1,
            kind: TimelineRowKind.instrument, instrumentId: 'piano')),
          expandRowsOnTrackSelect: false,
          onMoveClipCommit: (_, __, ___) async { moves++; },
          onSelectionChanged: (indices, _, __) => selections.add(List.of(indices)),
          onCreateMidiClipInInstrumentLane: (_, __) async {},
        ));
        await tester.pumpAndSettle();
        await tester.tapAt(_clipCenter(tester));
        await tester.pump();
        expect(selections.last, [0]);
        final empty = _laneCenter(tester, row: 2);
        if (drag) {
          await tester.dragFrom(empty, const Offset(-100, 0));
          await tester.pumpAndSettle();
          expect(moves, 0);
          expect((_timelineClipPainter(tester) as dynamic).selectedClipIndices, [0]);
        }
        await tester.tapAt(empty);
        await tester.pump();
        expect(selections.last, isEmpty);
        expect(moves, 0);
        await tester.pumpAndSettle();
      } finally {
        _setTestTargetPlatform(null);
      }
    });
  }

  testWidgets('touch MIDI prompt appears and retargets without a delay', (tester) async {
    _setTestTargetPlatform(TargetPlatform.iOS);
    try {
      await tester.pumpWidget(_buildHarness(
        clips: [],
        rowsOverride: [TimelineRow(rowId: 1, name: 'Keys', iconId: 1,
          kind: TimelineRowKind.instrument, instrumentId: 'piano')],
        onMoveClipCommit: (_, __, ___) async {},
        onCreateMidiClipInInstrumentLane: (_, __) async {},
      ));
      await tester.pumpAndSettle();
      final empty = _laneCenter(tester);
      await tester.tapAt(empty);
      await tester.pump();
      expect(_instrumentLanePopupOpacity(tester), 1);
      final popup = find.byKey(const ValueKey('instrument_lane_region_popup'));
      final first = tester.getTopLeft(popup);
      await tester.tapAt(empty + const Offset(110, 20));
      await tester.pump();
      expect(_instrumentLanePopupOpacity(tester), 1);
      expect(tester.getTopLeft(popup).dx, greaterThan(first.dx));
      expect(tester.getTopLeft(popup).dy, first.dy);
      await tester.dragFrom(empty + const Offset(110, 20), const Offset(-80, 0));
      await tester.pumpAndSettle();
      expect(_instrumentLanePopupOpacity(tester), 0);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('tapping an empty instrument lane does not create a MIDI clip', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(
        rowId: 1,
        name: 'Keys',
        iconId: 1,
        kind: TimelineRowKind.instrument,
        instrumentId: 'piano',
        instrumentName: 'Piano',
      ),
    ];
    final createRequests = <Map<String, Object>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        onMoveClipCommit: (_, __, ___) async {},
        onCreateMidiClipInInstrumentLane: (row, timeMs) async {
          createRequests.add(<String, Object>{'row': row, 'timeMs': timeMs});
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(_laneCenter(tester));
    await tester.pumpAndSettle();

    expect(createRequests, isEmpty);
  });

  testWidgets('third-party instrument header alone exposes a UI button', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(
        rowId: 1,
        name: 'Keys',
        iconId: 1,
        kind: TimelineRowKind.instrument,
        instrumentId: 'vst3:/Library/Audio/Plug-Ins/VST3/Vital.vst3',
        instrumentName: 'Vital',
      ),
      TimelineRow(
        rowId: 2,
        name: 'Mixroom Keys',
        iconId: 1,
        kind: TimelineRowKind.instrument,
        instrumentId: 'sfz.vsco.upright_piano',
        instrumentName: 'Upright Piano',
      ),
      TimelineRow(rowId: 3, name: 'Audio', iconId: 0),
    ];
    final openedRows = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        onMoveClipCommit: (_, __, ___) async {},
        canOpenInstrumentUi: (row) => row == 0,
        onOpenInstrumentUi: (row) async => openedRows.add(row),
      ),
    );
    await tester.pumpAndSettle();

    final button = find.byKey(const ValueKey('timeline_row_instrument_ui_0'));
    expect(button, findsOneWidget);
    expect(
      find.byKey(const ValueKey('timeline_row_instrument_ui_1')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('timeline_row_instrument_ui_2')),
      findsNothing,
    );

    await tester.tap(button);
    await tester.pump();

    expect(openedRows, <int>[0]);
  });

  for (final layout in ['desktop', 'tablet', 'phone']) {
    testWidgets('$layout track icons follow the current instrument', (
      tester,
    ) async {
      _setTestTargetPlatform(
        layout == 'desktop' ? TargetPlatform.macOS : TargetPlatform.android,
      );
      try {
        var row = TimelineRow(
          rowId: 2,
          name: 'Piano-shaped name must not choose the icon',
          iconId: 1,
          kind: TimelineRowKind.instrument,
          instrumentId: '808_drums',
          instrumentName: '808 Drums',
        );
        var opened = 0;
        Future<void> render() async {
          await tester.pumpWidget(
            _buildHarness(
              clips: const <AudioTrack>[],
              rowsOverride: <TimelineRow>[
                TimelineRow(rowId: 1, name: 'Audio', iconId: 6),
                row,
              ],
              useTabletDawLayout: layout != 'phone',
              canOpenInstrumentUi: (index) => index == 1,
              onOpenInstrumentUi: (_) async => opened++,
              onMoveClipCommit: (_, __, ___) async {},
            ),
          );
          await tester.pumpAndSettle();
        }

        final icon = find.byKey(
          const ValueKey('timeline_row_instrument_icon_1'),
        );
        await render();
        expect(tester.widget<Icon>(icon).icon, Icons.album_outlined);
        final originalSize = tester.widget<Icon>(icon).size;
        for (final instrument in <String, IconData>{
          'piano': Icons.piano_outlined,
          'bass': Icons.graphic_eq_rounded,
          'guitar': instrumentIconForCategory('Guitars'),
          'vst3:Vital': Icons.developer_board_rounded,
        }.entries) {
          row = row.copyWith(
            instrumentId: instrument.key,
            instrumentName: instrument.key,
          );
          await render();
          expect(tester.widget<Icon>(icon).icon, instrument.value);
          expect(tester.widget<Icon>(icon).size, originalSize);
          expect(
            find.byKey(const ValueKey('timeline_row_instrument_icon_0')),
            findsNothing,
          );
          expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
          await tester.tap(
            find.byKey(const ValueKey('timeline_row_instrument_ui_1')),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        expect(opened, 4);
      } finally {
        _setTestTargetPlatform(null);
      }
    });
  }

  testWidgets('track icons prefer catalog category to name inference', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: <TimelineRow>[
          TimelineRow(
            rowId: 1,
            name: 'Renamed',
            iconId: 1,
            kind: TimelineRowKind.instrument,
            instrumentId: 'mystery',
            instrumentName: 'Piano',
          ),
        ],
        useTabletDawLayout: true,
        instrumentIconForRow: (row) => instrumentIconForCategory(
          instrumentPickerCategoryForSpec(<String, dynamic>{
            'id': row.instrumentId,
            'name': row.instrumentName,
            'pickerCategory': 'Pads',
          }),
        ),
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Icon>(
            find.byKey(const ValueKey('timeline_row_instrument_icon_0')),
          )
          .icon,
      Icons.waves_rounded,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'tablet track cards match Figma geometry and preserve plugin access',
    (tester) async {
      final openedRows = <int>[];
      final selectedRows = <int>[];
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: <TimelineRow>[
            TimelineRow(rowId: 1, name: 'Audio track', iconId: 6),
            TimelineRow(
              rowId: 2,
              name: 'Vital',
              iconId: 1,
              kind: TimelineRowKind.instrument,
              instrumentId: 'vst3:/Library/Audio/Plug-Ins/VST3/Vital.vst3',
            ),
          ],
          useTabletDawLayout: true,
          onSelectRow: selectedRows.add,
          canOpenInstrumentUi: (row) => row == 1,
          onOpenInstrumentUi: (row) async => openedRows.add(row),
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      for (final row in [0, 1]) {
        final header = find.byKey(ValueKey('timeline_tablet_row_header_$row'));
        final surface = find.byKey(
          ValueKey('timeline_tablet_row_surface_$row'),
        );
        final controls = find.byKey(
          ValueKey('timeline_tablet_row_mix_controls_$row'),
        );
        final bounds = tester.getRect(header);
        final cardBounds = tester.getRect(surface);
        final controlBounds = tester.getRect(controls);
        expect(bounds.size, const Size(272, 102));
        expect(
          cardBounds.left - bounds.left,
          EditorTrackStyle.tabletCardLeftInset,
        );
        expect(cardBounds.size, const Size(240, 96));
        expect(controlBounds.width, 31);
        expect(controlBounds.height, 86);
        expect(cardBounds.contains(controlBounds.topLeft), isTrue);
        expect(cardBounds.right - controlBounds.right, 5);
        expect(controlBounds.center.dy, cardBounds.center.dy);
        expect(
          tester.getSize(
            find.byKey(ValueKey('timeline_tablet_row_gain_thumb_$row')),
          ),
          const Size(29.468, 24),
        );
        expect(
          find.descendant(
            of: header,
            matching: find.text(row == 1 ? 'MIDI' : 'Audio'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('timeline_tablet_row_gain_readout_$row')),
          findsOneWidget,
        );
        final material = tester.widget<EditorTrackSurface>(surface);
        expect(
          material.color,
          EditorTrackStyle.cardColor(
            instrumentLane: row == 1,
            group: false,
            selected: row == 0,
            groupingSelected: false,
          ),
        );
        expect(material.radius, 10);
      }
      final plugin = find.byKey(const ValueKey('timeline_row_instrument_ui_1'));
      expect(tester.getSize(plugin), const Size(26, 26));
      await tester.tap(plugin);
      await tester.pumpAndSettle();
      expect(openedRows, <int>[1]);
      expect(selectedRows, isEmpty);
      expect(
        find.byKey(const ValueKey('timeline_row_instrument_ui_0')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop track sliders stay compact and usable across row sizes',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      final semantics = tester.ensureSemantics();
      final openedRows = <int>[];
      final mutedRows = <int>[];
      final gainRows = <int>[];
      try {
        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            rowsOverride: <TimelineRow>[
              TimelineRow(
                rowId: 1,
                name: 'A long desktop audio track name',
                iconId: 6,
              ),
              TimelineRow(
                rowId: 2,
                name: 'A long desktop instrument track name',
                iconId: 1,
                kind: TimelineRowKind.instrument,
                instrumentId: 'vst3:/Library/Audio/Plug-Ins/VST3/Vital.vst3',
              ),
            ],
            useTabletDawLayout: true,
            canOpenInstrumentUi: (row) => row == 1,
            onOpenInstrumentUi: (row) async => openedRows.add(row),
            onMuteRow: (row, _) async => mutedRows.add(row),
            onSetRowGain: (row, _) async => gainRows.add(row),
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();
        final heightControl = find.semantics.byLabel(
          'Rows scrollbar and height',
        );
        final header = find.byKey(
          const ValueKey('timeline_tablet_row_header_1'),
        );
        final plugin = find.byKey(
          const ValueKey('timeline_row_instrument_ui_1'),
        );

        Future<void> checkLayoutAndActions() async {
          final rowHeight = tester.getSize(header).height;
          final compact = rowHeight < 78;
          final card = tester.getRect(
            find.byKey(const ValueKey('timeline_tablet_row_surface_1')),
          );
          final scrollbar = tester.getRect(
            find.byKey(const ValueKey('editor_left_scrollbar_top')),
          );
          expect(card.left - tester.getRect(header).left, 30.5);
          expect(card.left - scrollbar.right, 8.5);
          expect(
            tester
                .getSize(find.bySemanticsLabel('Rows scrollbar and height'))
                .width,
            31,
          );
          final controls = tester.getRect(
            find.byKey(const ValueKey('timeline_tablet_row_mix_controls_1')),
          );
          final slider = find.byKey(
            const ValueKey('timeline_tablet_row_gain_1'),
          );
          final sliderBounds = tester.getRect(slider);
          final thumbBounds = tester.getRect(
            find.byKey(const ValueKey('timeline_tablet_row_gain_thumb_1')),
          );
          expect(
            thumbBounds.size,
            compact ? const Size(18, 14) : const Size(20, 16),
          );
          expect(sliderBounds.height, compact ? 18 : 24);
          expect(card.contains(controls.topLeft), isTrue);
          expect(
            card.contains(controls.bottomRight - const Offset(.1, .1)),
            isTrue,
          );
          expect(card.contains(thumbBounds.topLeft), isTrue);
          expect(
            card.contains(thumbBounds.bottomRight - const Offset(.1, .1)),
            isTrue,
          );
          expect(sliderBounds.right, lessThan(controls.left));
          final title = find.descendant(
            of: header,
            matching: find.text('A long desktop instrument track name'),
          );
          expect(
            tester.getRect(title).bottom,
            lessThanOrEqualTo(sliderBounds.top),
          );
          expect(
            tester.getRect(plugin).bottom,
            lessThanOrEqualTo(sliderBounds.top),
          );
          if (compact) {
            expect(
              tester.getRect(plugin).center.dy,
              tester.getRect(title).center.dy,
            );
          } else {
            expect(
              tester.getRect(plugin).top,
              closeTo(tester.getRect(title).top, .1),
            );
          }
          expect(
            controlWithLabel('A long desktop instrument track name'),
            findsOneWidget,
          );
          final opensBefore = openedRows.length;
          await tester.tap(plugin);
          await tester.pumpAndSettle();
          expect(openedRows.length, opensBefore + 1);
          final mutesBefore = mutedRows.length;
          await tester.tap(
            find.descendant(of: header, matching: find.text('M')),
          );
          await tester.pumpAndSettle();
          expect(mutedRows.length, mutesBefore + 1);
          final gainsBefore = gainRows.length;
          await tester.dragFrom(
            Offset(
              sliderBounds.left + sliderBounds.width * .25,
              sliderBounds.center.dy,
            ),
            Offset(sliderBounds.width * .35, 0),
          );
          await tester.pumpAndSettle();
          expect(gainRows.length, greaterThan(gainsBefore));
          expect(gainRows.last, 1);
          expect(tester.takeException(), isNull);
        }

        await checkLayoutAndActions();
        for (var i = 0; i < 6; i++) {
          tester.semantics.decrease(heightControl);
          await tester.pumpAndSettle();
          await checkLayoutAndActions();
        }
        expect(tester.getSize(header).height, closeTo(63.24, .01));
        for (var i = 0; i < 12; i++) {
          tester.semantics.increase(heightControl);
          await tester.pumpAndSettle();
          await checkLayoutAndActions();
        }
        expect(tester.getSize(header).height, 153);
      } finally {
        semantics.dispose();
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('tablet track metadata handles enlarged text and compression', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final harness = _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: <TimelineRow>[
          TimelineRow(rowId: 1, name: 'Long localized track title', iconId: 0),
        ],
        rowGainOverride: <double>[0],
        useTabletDawLayout: true,
        onMoveClipCommit: (_, __, ___) async {},
      ) as MaterialApp;
      for (final scale in [1.0, 2.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: harness.home,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
                highContrast: true,
              ),
              child: child!,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final heightControl = find.semantics.byLabel(
          'Rows scrollbar and height',
        );
        for (var i = 0; i < 6; i++) {
          tester.semantics.decrease(heightControl);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        expect(controlWithLabel('Long localized track title'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('timeline_tablet_row_gain_0')),
          findsOneWidget,
        );
      }
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'tablet track footer follows rows and stays reachable by scrolling',
    (tester) async {
      var addMidi = 0;
      var group = 0;
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(8),
          useTabletDawLayout: true,
          onAddInstrumentLane: () async => addMidi++,
          onGroupRowsPressed: () async => group++,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      final scroll = tester.widget<SingleChildScrollView>(
        find.descendant(
          of: find.byType(AudioCanvasTimeline),
          matching: find.byType(SingleChildScrollView),
        ),
      );
      scroll.controller!.jumpTo(scroll.controller!.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final lastCard = tester.getRect(
        find.byKey(const ValueKey('timeline_tablet_row_surface_7')),
      );
      final add = find.text('+ MIDI Row');
      expect(tester.getRect(add).top, greaterThan(lastCard.bottom));
      await tester.tap(add);
      await tester.tap(
        find.byKey(const ValueKey('tablet_footer_group_rows_button')),
      );
      await tester.pumpAndSettle();
      expect(addMidi, 1);
      expect(group, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'floating bottom controls leave the final track footer reachable',
    (tester) async {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(8),
          useTabletDawLayout: true,
          bottomDockInset: 68,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      final scroll = tester.widget<SingleChildScrollView>(
        find.descendant(
          of: find.byType(AudioCanvasTimeline),
          matching: find.byType(SingleChildScrollView),
        ),
      );
      scroll.controller!.jumpTo(scroll.controller!.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final timeline = tester.getRect(find.byType(AudioCanvasTimeline));
      final footer = tester.getRect(
        find.byKey(const ValueKey('tablet_footer_group_rows_button')),
      );
      expect(footer.bottom, lessThanOrEqualTo(timeline.bottom - 68));
      final rail = tester.getRect(
        find.bySemanticsLabel('Rows scrollbar and height'),
      );
      expect(rail.bottom, lessThan(timeline.bottom - 68));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('empty instrument lane menu can create a MIDI clip', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(
        rowId: 1,
        name: 'Keys',
        iconId: 1,
        kind: TimelineRowKind.instrument,
        instrumentId: 'piano',
        instrumentName: 'Piano',
      ),
    ];
    final createRequests = <Map<String, Object>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        onMoveClipCommit: (_, __, ___) async {},
        onCreateMidiClipInInstrumentLane: (row, timeMs) async {
          createRequests.add(<String, Object>{'row': row, 'timeMs': timeMs});
        },
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.down(_laneCenter(tester));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('instrument_lane_region_popup')),
      findsOneWidget,
    );
    expect(find.text('Cancel'), findsNothing);
    expect(find.text('Add MIDI Region'), findsOneWidget);

    await tester.tap(find.text('Add MIDI Region'));
    await tester.pumpAndSettle();

    expect(createRequests, hasLength(1));
    expect(createRequests.single['row'], 0);
    expect(createRequests.single['timeMs'], isA<double>());
  });

  testWidgets('instrument lane menu stays anchored after vertical scrolling', (
    tester,
  ) async {
    final rows = List<TimelineRow>.generate(
      10,
      (index) => TimelineRow(
        rowId: index + 1,
        name: 'Keys ${index + 1}',
        iconId: 1,
        kind: TimelineRowKind.instrument,
        instrumentId: 'piano',
        instrumentName: 'Piano',
      ),
    );

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        onMoveClipCommit: (_, __, ___) async {},
        onCreateMidiClipInInstrumentLane: (_, __) async {},
      ),
    );
    await tester.pumpAndSettle();

    final verticalController = _timelineVerticalScrollController(tester);
    const scrollOffset = 160.0;
    verticalController.jumpTo(scrollOffset);
    await tester.pumpAndSettle();

    final timelineTopLeft = tester.getTopLeft(find.byType(AudioCanvasTimeline));
    final tapPosition =
        timelineTopLeft +
        const Offset(
          _kHeaderWidth + 240.0,
          _kRulerHeight + (4 * 80.0) + 40.0 - scrollOffset,
        );
    await _openInstrumentLaneMenu(tester, tapPosition);

    final popupRect = tester.getRect(
      find.byKey(const ValueKey('instrument_lane_region_popup')),
    );
    expect(popupRect.bottom, moreOrLessEquals(tapPosition.dy - 40.0 + 2.0 - 8.0));
  });

  testWidgets('instrument lane menu dismisses on cancel interactions', (
    tester,
  ) async {
    final rows = List<TimelineRow>.generate(
      10,
      (index) => TimelineRow(
        rowId: index + 1,
        name: 'Keys ${index + 1}',
        iconId: 1,
        kind: TimelineRowKind.instrument,
        instrumentId: 'piano',
        instrumentName: 'Piano',
      ),
    );

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        onMoveClipCommit: (_, __, ___) async {},
        onCreateMidiClipInInstrumentLane: (_, __) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openInstrumentLaneMenu(tester, _laneCenter(tester));
    expect(_instrumentLanePopupOpacity(tester), 1.0);

    final timelineTopLeft = tester.getTopLeft(find.byType(AudioCanvasTimeline));
    await tester.tapAt(timelineTopLeft + const Offset(400.0, 20.0));
    await tester.pumpAndSettle();
    expect(_instrumentLanePopupOpacity(tester), 0.0);

    await _openInstrumentLaneMenu(tester, _laneCenter(tester));
    expect(_instrumentLanePopupOpacity(tester), 1.0);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_instrumentLanePopupOpacity(tester), 0.0);

    await _openInstrumentLaneMenu(tester, _laneCenter(tester));
    expect(_instrumentLanePopupOpacity(tester), 1.0);

    _timelineVerticalScrollController(tester).jumpTo(80.0);
    await tester.pumpAndSettle();
    expect(_instrumentLanePopupOpacity(tester), 0.0);
  });

  testWidgets('add row menu can create an instrument lane', (tester) async {
    var instrumentAdds = 0;

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        onMoveClipCommit: (_, __, ___) async {},
        onAddInstrumentLane: () async {
          instrumentAdds += 1;
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Row'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Instrument Lane'));
    await tester.pumpAndSettle();

    expect(instrumentAdds, 1);
  });

  testWidgets('group cards remain aligned when folded and resized', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    final semantics = tester.ensureSemantics();
    const title = 'A long group name with several instrument tracks';
    var groupCalls = 0;
    var cancelCalls = 0;
    try {
      for (final collapsed in [false, true]) {
        final app = _buildHarness(
          clips: const [],
          rowsOverride: [
            TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
            TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
            TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
          ],
          trackGroupsOverride: [
            TrackGroup(
              id: 'band',
              name: title,
              rowIds: const [1, 2],
              collapsed: collapsed,
            ),
          ],
          useTabletDawLayout: true,
          rowGroupingSelectionMode: true,
          groupingSelectedRows: const {0, 2},
          onGroupRowsPressed: () async => groupCalls++,
          onCancelRowGroupingPressed: () => cancelCalls++,
          onMoveClipCommit: (_, __, ___) async {},
        ) as MaterialApp;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: app.home!,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final card = find.byKey(
          const ValueKey('timeline_tablet_row_surface_0'),
        );
        final folder = find.descendant(
          of: card,
          matching: find.byIcon(
            collapsed ? Icons.folder_rounded : Icons.folder_open_rounded,
          ),
        );
        final badge = find.descendant(
          of: card,
          matching: find.byIcon(
            collapsed
                ? Icons.keyboard_arrow_right_rounded
                : Icons.keyboard_arrow_down_rounded,
          ),
        );
        void checkCard() {
          final bounds = tester.getRect(card);
          expect(
            tester.getRect(folder).left,
            greaterThanOrEqualTo(bounds.left),
          );
          expect(tester.getRect(badge).right, lessThanOrEqualTo(bounds.right));
          expect(
            tester.getRect(badge).bottom,
            lessThanOrEqualTo(bounds.bottom),
          );
          final stack = tester.widget<Stack>(
            find.ancestor(of: folder, matching: find.byType(Stack)).first,
          );
          expect(stack.clipBehavior, Clip.none);
          expect(controlWithLabel(title), findsOneWidget);
          final selection = tester.widget<AnimatedContainer>(
            find.descendant(
              of: card,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is AnimatedContainer &&
                    widget.constraints?.maxWidth == 20,
              ),
            ),
          );
          expect(selection.duration, Duration.zero);
          final checkBounds = tester.getRect(
            find.byKey(const ValueKey('timeline_tablet_row_grouping_check_0')),
          );
          expect(
            bounds.right - checkBounds.right,
            EditorTrackStyle.groupingCircleRightInset,
          );
          expect(tester.takeException(), isNull);
        }

        checkCard();
        final heightControl = find.semantics.byLabel(
          'Rows scrollbar and height',
        );
        for (var i = 0; i < 6; i++) {
          tester.semantics.decrease(heightControl);
          await tester.pumpAndSettle();
          checkCard();
        }
        final cancel = find.byKey(
          const ValueKey('tablet_footer_cancel_group_rows_button'),
        );
        final cancelInk = tester.widget<Ink>(
          find.descendant(of: cancel, matching: find.byType(Ink)),
        );
        expect(
          (cancelInk.decoration! as BoxDecoration).color,
          const Color.fromRGBO(9, 9, 9, .30),
        );
        await tester.tap(
          find.byKey(const ValueKey('tablet_footer_group_rows_button')),
        );
        await tester.tap(cancel);
        await tester.pumpAndSettle();
      }
      expect(groupCalls, 2);
      expect(cancelCalls, 2);
    } finally {
      semantics.dispose();
      _setTestTargetPlatform(null);
    }
  });

  testWidgets(
    'grouping flow counts selections, creates once, folds and cancels',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      var mode = false;
      final selected = <int>{};
      var rows = <TimelineRow>[
        TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
        TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
      ];
      var groups = <TrackGroup>[];
      var creates = 0;
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (_, update) {
                final app = _buildHarness(
                  clips: const [],
                  rowsOverride: rows,
                  trackGroupsOverride: groups,
                  useTabletDawLayout: true,
                  rowGroupingSelectionMode: mode,
                  groupingSelectedRows: selected,
                  onToggleGroupingRowSelection: (row) => update(() {
                    if (!selected.add(row)) selected.remove(row);
                  }),
                  onGroupRowsPressed: () async => update(() {
                    if (!mode || selected.length < 2) {
                      mode = true;
                    } else {
                      creates++;
                      rows = rows
                          .map((row) => row.copyWith(groupId: 'band'))
                          .toList();
                      groups = [
                        const TrackGroup(
                          id: 'band',
                          name: 'Band',
                          rowIds: [1, 2],
                        ),
                      ];
                      mode = false;
                      selected.clear();
                    }
                  }),
                  onToggleRowGroupCollapsed: (_) async => update(() {
                    groups = [
                      TrackGroup(
                        id: 'band',
                        name: 'Band',
                        rowIds: const [1, 2],
                        collapsed: !groups.single.collapsed,
                      ),
                    ];
                  }),
                  onCancelRowGroupingPressed: () => update(() {
                    mode = false;
                    selected.clear();
                  }),
                  onMoveClipCommit: (_, __, ___) async {},
                ) as MaterialApp;
                return app.home!;
              },
            ),
          ),
        );
        final group = find.byKey(
          const ValueKey('tablet_footer_group_rows_button'),
        );
        await tester.tap(group);
        await tester.pumpAndSettle();
        expect(find.byType(EditorGroupingCountBadge), findsNothing);
        expect(find.text('Select Rows'), findsOneWidget);
        for (final row in [0, 1]) {
          await tester.tap(
            find.byKey(ValueKey('timeline_tablet_row_grouping_check_$row')),
          );
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<EditorGroupingCountBadge>(
                  find.byType(EditorGroupingCountBadge),
                )
                .label,
            '${row + 1}',
          );
          expect(creates, 0);
        }
        expect(find.text('Group Rows'), findsOneWidget);
        await tester.tap(group);
        await tester.pumpAndSettle();
        expect(creates, 1);
        expect(find.byType(EditorGroupingCountBadge), findsNothing);
        expect(find.byIcon(Icons.folder_open_rounded), findsOneWidget);
        await tester.tap(find.byIcon(Icons.folder_open_rounded));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.folder_rounded), findsOneWidget);
        expect(find.text('+1'), findsOneWidget);
        await tester.tap(group);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('tablet_footer_cancel_group_rows_button')),
        );
        await tester.pumpAndSettle();
        expect(mode, isFalse);
        expect(selected, isEmpty);
        expect(creates, 1);
        expect(tester.takeException(), isNull);
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('collapsed row group header shows folded child count', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 3, name: 'Keys', iconId: 0, groupId: 'band'),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(
        id: 'band',
        name: 'Band',
        rowIds: <int>[1, 2, 3],
        collapsed: true,
      ),
    ];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        trackGroupsOverride: groups,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('+2'), findsOneWidget);
  });

  testWidgets('collapsed row group child rows do not occupy lane geometry', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
      TimelineRow(
        rowId: 3,
        name: 'Keys',
        iconId: 0,
        kind: TimelineRowKind.instrument,
      ),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(
        id: 'band',
        name: 'Band',
        rowIds: <int>[1, 2],
        collapsed: true,
      ),
    ];
    final createRequests = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        trackGroupsOverride: groups,
        onMoveClipCommit: (_, __, ___) async {},
        onCreateMidiClipInInstrumentLane: (row, _) async {
          createRequests.add(row);
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(_laneCenter(tester, row: 1));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();

    expect(
      _instrumentLanePopupOpacity(tester),
      1,
    );
    expect(find.text('Add MIDI Region'), findsOneWidget);

    await tester.tap(find.text('Add MIDI Region'));
    await tester.pumpAndSettle();

    expect(createRequests, <int>[2]);
  });

  testWidgets(
    'collapsed row group paints a member clip summary without errors',
    (tester) async {
      final rows = <TimelineRow>[
        TimelineRow(rowId: 1, name: 'Guitar', iconId: 0, groupId: 'band'),
        TimelineRow(
          rowId: 2,
          name: 'Keys',
          iconId: 1,
          kind: TimelineRowKind.instrument,
          groupId: 'band',
        ),
      ];
      final groups = <TrackGroup>[
        const TrackGroup(
          id: 'band',
          name: 'Band',
          rowIds: <int>[1, 2],
          collapsed: true,
        ),
      ];
      final audioClip = await _buildClip(row: 0, rowId: 1);
      final midiClip = await _buildSamplerClip(row: 1, rowId: 2);

      await tester.pumpWidget(
        _buildHarness(
          clips: <AudioTrack>[audioClip, midiClip],
          rowsOverride: rows,
          trackGroupsOverride: groups,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('+1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('group header mute fans out to grouped rows only', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(
        id: 'band',
        name: 'Band',
        rowIds: <int>[1, 2],
        collapsed: true,
      ),
    ];
    final muteRequests = <MapEntry<int, bool>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        trackGroupsOverride: groups,
        onMoveClipCommit: (_, __, ___) async {},
        onMuteRow: (row, muted) async {
          muteRequests.add(MapEntry<int, bool>(row, muted));
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('M').first);
    await tester.pumpAndSettle();

    expect(
      muteRequests.map((entry) => '${entry.key}:${entry.value}').toList(),
      <String>['0:true', '1:true'],
    );
  });

  testWidgets('group header solo fans out to grouped rows only', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(
        id: 'band',
        name: 'Band',
        rowIds: <int>[1, 2],
        collapsed: true,
      ),
    ];
    final soloRequests = <MapEntry<int, bool>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        trackGroupsOverride: groups,
        onMoveClipCommit: (_, __, ___) async {},
        onSoloRow: (row, soloed) async {
          soloRequests.add(MapEntry<int, bool>(row, soloed));
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('S').first);
    await tester.pumpAndSettle();

    expect(
      soloRequests.map((entry) => '${entry.key}:${entry.value}').toList(),
      <String>['0:true', '1:true'],
    );
  });

  for (final useTabletLayout in <bool>[false, true]) {
    final layoutName = useTabletLayout ? 'tablet' : 'desktop';

    testWidgets(
      '$layoutName mute and solo callbacks own the shared row state',
      (tester) async {
        final rowMuted = <bool>[false];
        final rowSoloed = <bool>[false];
        final callbackObservations = <String>[];

        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            onMoveClipCommit: (_, __, ___) async {},
            useTabletDawLayout: useTabletLayout,
            rowMutedOverride: rowMuted,
            rowSoloedOverride: rowSoloed,
            onMuteRow: (row, muted) async {
              callbackObservations.add('mute:$row:${rowMuted[row]}->$muted');
              rowMuted[row] = muted;
            },
            onSoloRow: (row, soloed) async {
              callbackObservations.add('solo:$row:${rowSoloed[row]}->$soloed');
              rowSoloed[row] = soloed;
            },
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('M').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('S').first);
        await tester.pumpAndSettle();

        expect(callbackObservations, <String>[
          'mute:0:false->true',
          'solo:0:false->true',
        ]);
        expect(rowMuted, <bool>[true]);
        expect(rowSoloed, <bool>[true]);
      },
    );
  }

  testWidgets('row grouping mode toggles row headers without expanding rows', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
    ];
    final toggledRows = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        rowGroupingSelectionMode: true,
        groupingSelectedRows: const <int>{1},
        onToggleGroupingRowSelection: toggledRows.add,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('timeline_row_header_0')));
    await tester.pumpAndSettle();

    expect(toggledRows, <int>[0]);
    expect(find.text('Volume'), findsNothing);
  });

  testWidgets('mobile grouping hides Add Row while desktop keeps it', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.android);
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowGroupingSelectionMode: true,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Add Row'), findsNothing);

      _setTestTargetPlatform(TargetPlatform.macOS);
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowGroupingSelectionMode: true,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Add Row'), findsOneWidget);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop command-click toggles individual track headers', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 0);
      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.metaLeft,
      );

      expect(_rowHeaderIsSelected(tester, 0), isTrue);
      expect(_rowHeaderIsSelected(tester, 1), isFalse);
      expect(_rowHeaderIsSelected(tester, 2), isTrue);
      expect(_rowHeaderIsSelected(tester, 3), isFalse);

      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.metaLeft,
      );

      expect(_rowHeaderIsSelected(tester, 0), isTrue);
      expect(_rowHeaderIsSelected(tester, 1), isFalse);
      expect(_rowHeaderIsSelected(tester, 2), isFalse);
      expect(_rowHeaderIsSelected(tester, 3), isFalse);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets(
    'desktop shift-click still ranges from the original header after command-clicks',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            rowsOverride: _namedTrackRows(3),
            expandRowsOnTrackSelect: false,
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();

        await _tapRowHeader(tester, 0);
        await _tapRowHeaderWithModifier(
          tester,
          row: 2,
          modifier: LogicalKeyboardKey.metaLeft,
        );
        await _tapRowHeaderWithModifier(
          tester,
          row: 2,
          modifier: LogicalKeyboardKey.shiftLeft,
        );

        expect(_rowHeaderIsSelected(tester, 0), isTrue);
        expect(_rowHeaderIsSelected(tester, 1), isTrue);
        expect(_rowHeaderIsSelected(tester, 2), isTrue);
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('desktop shift-click selects a visible track header range', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 0);
      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.shiftLeft,
      );

      expect(_rowHeaderIsSelected(tester, 0), isTrue);
      expect(_rowHeaderIsSelected(tester, 1), isTrue);
      expect(_rowHeaderIsSelected(tester, 2), isTrue);
      expect(_rowHeaderIsSelected(tester, 3), isFalse);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('plain header click after a range keeps only that track', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 0);
      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.shiftLeft,
      );
      await _tapRowHeader(tester, 1);

      expect(_rowHeaderIsSelected(tester, 0), isFalse);
      expect(_rowHeaderIsSelected(tester, 1), isTrue);
      expect(_rowHeaderIsSelected(tester, 2), isFalse);
      expect(_rowHeaderIsSelected(tester, 3), isFalse);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('command-click does not expand the added track', (tester) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 1);
      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.metaLeft,
      );

      expect(_rowHeaderIsSelected(tester, 1), isTrue);
      expect(_rowHeaderIsSelected(tester, 2), isTrue);
      expect(find.byKey(const ValueKey('expanded_row_2')), findsOneWidget);
      expect(find.byKey(const ValueKey('expanded_row_3')), findsNothing);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets(
    'grouping mode still toggles grouping rows instead of range-select',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final toggledRows = <int>[];
        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            rowsOverride: _namedTrackRows(3),
            rowGroupingSelectionMode: true,
            groupingSelectedRows: const <int>{1},
            onToggleGroupingRowSelection: toggledRows.add,
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();

        await _tapRowHeaderWithModifier(
          tester,
          row: 2,
          modifier: LogicalKeyboardKey.metaLeft,
        );

        expect(toggledRows, <int>[2]);
        expect(_rowHeaderIsSelected(tester, 0), isTrue);
        expect(_rowHeaderIsSelected(tester, 1), isFalse);
        expect(_rowHeaderIsSelected(tester, 2), isFalse);
        expect(find.text('Volume'), findsNothing);
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('mute on a range-selected header mutes every selected track', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final muteRequests = <MapEntry<int, bool>>[];
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onMoveClipCommit: (_, __, ___) async {},
          onMuteRow: (row, muted) async {
            muteRequests.add(MapEntry<int, bool>(row, muted));
          },
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 0);
      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.shiftLeft,
      );

      await tester.tap(find.text('M').first);
      await tester.pumpAndSettle();

      expect(
        muteRequests.map((entry) => '${entry.key}:${entry.value}').toList(),
        <String>['0:true', '1:true', '2:true'],
      );
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets(
    'backspace confirms before deleting every range-selected track',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final rowDeleteRequests = <int>[];
        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            rowsOverride: _namedTrackRows(4),
            onMoveClipCommit: (_, __, ___) async {},
            onDeleteRow: (row) async {
              rowDeleteRequests.add(row);
            },
          ),
        );
        await tester.pumpAndSettle();

        await _tapRowHeader(tester, 0);
        await _tapRowHeaderWithModifier(
          tester,
          row: 2,
          modifier: LogicalKeyboardKey.shiftLeft,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pumpAndSettle();

        expect(rowDeleteRequests, isEmpty);
        expect(find.text('Delete 3 Rows'), findsOneWidget);
        expect(find.text('Delete 3 rows and all their clips?'), findsOneWidget);
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();

        expect(rowDeleteRequests, <int>[2, 1, 0]);
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets(
    'header gain drag shifts every selected track by the same dB offset',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        // Deliberately unequal so a flattening bug is impossible to miss.
        final startGains = <double>[1.5, 2.0, 1.8];
        final liveUpdates = <({int row, double gain})>[];
        final commits = <({int row, double oldGain, double newGain})>[];

        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            rowsOverride: _namedTrackRows(3),
            useTabletDawLayout: true,
            rowGainOverride: List<double>.of(startGains),
            onSetRowGain: (row, gain) async {
              liveUpdates.add((row: row, gain: gain));
            },
            onRowGainCommit: (row, oldGain, newGain) {
              commits.add((row: row, oldGain: oldGain, newGain: newGain));
            },
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();

        // Anchor on the bottom row: expanding it only pushes rows below it, so
        // the rows we still need to reach keep their positions.
        await _tapRowHeader(tester, 2);
        await _tapRowHeaderWithModifier(
          tester,
          row: 0,
          modifier: LogicalKeyboardKey.shiftLeft,
        );
        expect(_rowHeaderIsSelected(tester, 1), isTrue);

        // Drag down so no row can hit the +6 dB ceiling.
        await _dragTabletHeaderGainTo(tester, row: 0, fraction: 0.3);

        expect(liveUpdates.map((entry) => entry.row).toSet(), <int>{0, 1, 2});

        final finalGainByRow = <int, double>{};
        for (final commit in commits) {
          finalGainByRow[commit.row] = commit.newGain;
        }
        expect(finalGainByRow.keys.toSet(), <int>{0, 1, 2});

        final anchorDeltaDb =
            rowGainUiToDb(finalGainByRow[0]!) - rowGainUiToDb(startGains[0]);
        expect(anchorDeltaDb.abs(), greaterThan(1.0));

        for (final row in <int>[1, 2]) {
          expect(
            rowGainUiToDb(finalGainByRow[row]!) -
                rowGainUiToDb(startGains[row]),
            closeTo(anchorDeltaDb, 0.05),
          );
        }

        // Relative balance survives: the rows did not collapse onto one value.
        expect(finalGainByRow[1], isNot(closeTo(finalGainByRow[0]!, 0.01)));
        expect(finalGainByRow[2], isNot(closeTo(finalGainByRow[0]!, 0.01)));
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets(
    'header gain drag on a single selection touches only that track',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final liveUpdates = <({int row, double gain})>[];

        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            rowsOverride: _namedTrackRows(3),
            useTabletDawLayout: true,
            rowGainOverride: <double>[1.5, 2.0, 1.8],
            onSetRowGain: (row, gain) async {
              liveUpdates.add((row: row, gain: gain));
            },
            onRowGainCommit: (_, __, ___) {},
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();

        await _tapRowHeader(tester, 1);
        await _dragTabletHeaderGainTo(tester, row: 1, fraction: 0.3);

        expect(liveUpdates, isNotEmpty);
        expect(liveUpdates.map((entry) => entry.row).toSet(), <int>{1});
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  for (final tabletLayout in <bool>[false, true]) {
    for (final downward in <bool>[false, true]) {
      testWidgets('desktop header hold drag inserts a row '
          '${downward ? 'down' : 'up'} (tablet layout: $tabletLayout)', (
        tester,
      ) async {
        _setTestTargetPlatform(TargetPlatform.macOS);
        try {
          final moves = <(int, int)>[];
          await tester.pumpWidget(
            _buildHarness(
              clips: const <AudioTrack>[],
              rowsOverride: _namedTrackRows(4),
              useTabletDawLayout: tabletLayout,
              onMoveRow: (from, to) async => moves.add((from, to)),
              onMoveClipCommit: (_, __, ___) async {},
            ),
          );
          await tester.pumpAndSettle();
          final source = downward ? 0 : 2;
          final target = downward ? 2 : 0;
          final sourceRect = tester.getRect(_rowHeaderFinder(source));
          final start = sourceRect.topLeft + Offset(tabletLayout ? 70 : 22, 20);
          final targetRect = tester.getRect(_rowHeaderFinder(target));
          final end = Offset(
            start.dx + 24,
            downward ? targetRect.bottom - 2 : targetRect.top + 2,
          );
          final gesture = await tester.startGesture(
            start,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump(const Duration(milliseconds: 250));
          expect(find.text('Move Up'), findsNothing);
          final preview = find.byKey(
            const ValueKey('timeline_row_drag_preview'),
          );
          final sourceOpacity = find.byKey(
            ValueKey('timeline_row_drag_source_$source'),
          );
          expect(
            preview,
            findsOneWidget,
            reason: 'Lift the header as soon as the hold completes',
          );
          expect(tester.getRect(preview), sourceRect);
          expect(tester.widget<Opacity>(preview).opacity, 0.82);
          expect(tester.widget<AnimatedOpacity>(sourceOpacity).opacity, 0.22);
          expect(
            tester
                .widget<RawImage>(
                  find.descendant(of: preview, matching: find.byType(RawImage)),
                )
                .image,
            isNotNull,
          );
          await gesture.moveTo(end);
          await tester.pump();
          expect(
            tester.getTopLeft(preview),
            sourceRect.topLeft + end - start,
            reason:
                'Keep the grabbed point attached to the pointer on both axes',
          );
          expect(tester.getSize(preview), sourceRect.size);
          expect(
            find.byKey(const ValueKey('timeline_row_drop_indicator')),
            findsOneWidget,
          );
          expect(moves, isEmpty, reason: 'Commit only on release');
          await gesture.up();
          await tester.pumpAndSettle();
          expect(moves, <(int, int)>[(source, target)]);
          expect(preview, findsNothing);
          expect(tester.widget<AnimatedOpacity>(sourceOpacity).opacity, 1);
          expect(
            find.byKey(const ValueKey('timeline_row_drop_indicator')),
            findsNothing,
          );
          expect(
            find.text('Volume'),
            findsNothing,
            reason: 'A drag must not expand the source',
          );
        } finally {
          _setTestTargetPlatform(null);
        }
      });
    }
  }

  for (final cancellation in <String>[
    'escape',
    'outside',
    'pointer',
    'early move',
    'hold only',
  ]) {
    testWidgets('desktop header drag cancels on $cancellation', (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final moves = <(int, int)>[];
        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            rowsOverride: _namedTrackRows(4),
            onMoveRow: (from, to) async => moves.add((from, to)),
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();
        final start =
            tester.getRect(_rowHeaderFinder(0)).centerLeft +
            const Offset(22, 0);
        final end =
            tester.getRect(_rowHeaderFinder(2)).bottomLeft +
            const Offset(22, -2);
        final gesture = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        if (cancellation == 'early move') {
          await gesture.moveTo(end);
        }
        await tester.pump(const Duration(milliseconds: 250));
        if (cancellation != 'hold only') {
          await gesture.moveTo(end);
          await tester.pump();
        }
        if (cancellation == 'escape') {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else if (cancellation == 'outside') {
          await gesture.moveTo(const Offset(-10, -10));
        }
        if (cancellation == 'pointer') {
          await gesture.cancel();
        } else {
          await gesture.up();
        }
        await tester.pumpAndSettle();
        expect(moves, isEmpty);
        expect(find.text('Move Up'), findsNothing);
        expect(find.byKey(const ValueKey('timeline_row_drag_preview')), findsNothing);
        expect(
          find.byKey(const ValueKey('timeline_row_drop_indicator')),
          findsNothing,
        );
        expect(find.text('Volume'), findsNothing);
      } finally {
        _setTestTargetPlatform(null);
      }
    });
  }

  testWidgets('desktop header drag moves a collapsed group as a unit', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final rows = _namedTrackRows(4);
      rows[0].groupId = 'band';
      rows[1].groupId = 'band';
      final moves = <(int, int)>[];
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: rows,
          trackGroupsOverride: const <TrackGroup>[
            TrackGroup(
              id: 'band',
              name: 'Band',
              rowIds: <int>[1, 2],
              collapsed: true,
            ),
          ],
          onMoveRow: (from, to) async => moves.add((from, to)),
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      final start =
          tester.getRect(_rowHeaderFinder(0)).topLeft + const Offset(22, 12);
      final end =
          tester.getRect(_rowHeaderFinder(3)).bottomLeft + const Offset(22, -2);
      final gesture = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(end);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('timeline_row_drop_indicator')),
        findsOneWidget,
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(moves, <(int, int)>[(0, 3)]);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop header drag scrolls to rows beyond the viewport', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final moves = <(int, int)>[];
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(30),
          onMoveRow: (from, to) async => moves.add((from, to)),
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      final start =
          tester.getRect(_rowHeaderFinder(0)).centerLeft + const Offset(22, 0);
      final bottom =
          tester.getRect(find.byType(AudioCanvasTimeline)).bottom - 8;
      final gesture = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(Offset(start.dx, bottom));
      await tester.pump();
      final indicator = find.byKey(
        const ValueKey('timeline_row_drop_indicator'),
      );
      expect(indicator, findsOneWidget);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(moves, hasLength(1));
      expect(moves.single.$1, 0);
      expect(moves.single.$2, greaterThan(5));
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('row menu labels count the range-selected tracks', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onDuplicateRows: (_) async {},
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 0);
      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.shiftLeft,
      );

      await _openRowHeaderMenu(tester, 1);

      expect(find.text('Move 3 Rows Up'), findsOneWidget);
      expect(find.text('Move 3 Rows Down'), findsOneWidget);
      expect(find.text('Duplicate 3 Rows'), findsOneWidget);
      expect(find.text('Delete 3 Rows'), findsOneWidget);
      expect(find.text('Move Up'), findsNothing);
      expect(find.text('Delete Row'), findsNothing);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('row menu keeps singular labels for one selected track', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: _namedTrackRows(3),
        onDuplicateRows: (_) async {},
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openRowHeaderMenu(tester, 1);

    expect(find.text('Move Up'), findsOneWidget);
    expect(find.text('Move Down'), findsOneWidget);
    expect(find.text('Duplicate Row'), findsOneWidget);
    expect(find.text('Delete Row'), findsOneWidget);
  });

  testWidgets('audio row menu can add audio to this track', (tester) async {
    final addedRows = <int>[];
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: _namedTrackRows(2),
        onAddAudioToRow: (row) async => addedRows.add(row),
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openRowHeaderMenu(tester, 1);
    expect(find.text('Add audio to this track'), findsOneWidget);
    await tester.tap(find.text('Add audio to this track'));
    await tester.pumpAndSettle();

    expect(addedRows, <int>[1]);
  });

  testWidgets('instrument lane menu hides add audio to this track', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: <TimelineRow>[
          TimelineRow(rowId: 1, name: 'Track 1', iconId: 0),
          TimelineRow(
            rowId: 2,
            name: 'Keys',
            iconId: 1,
            kind: TimelineRowKind.instrument,
            instrumentId: 'piano',
            instrumentName: 'Piano',
          ),
        ],
        onAddAudioToRow: (_) async {},
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openRowHeaderMenu(tester, 1);
    expect(find.text('Add audio to this track'), findsNothing);
  });

  testWidgets('row menu moves the range-selected tracks as one block', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final blockMoves = <({List<int> rows, int delta})>[];
      final singleMoves = <({int from, int to})>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onMoveRow: (from, to) async {
            singleMoves.add((from: from, to: to));
          },
          onMoveRows: (rows, delta) async {
            blockMoves.add((rows: rows.toList(growable: false), delta: delta));
          },
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 1);
      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.metaLeft,
      );

      await _openRowHeaderMenu(tester, 1);
      await tester.tap(find.text('Move 2 Rows Up'));
      await tester.pumpAndSettle();

      expect(blockMoves.length, 1);
      expect(blockMoves.single.rows, <int>[1, 2]);
      expect(blockMoves.single.delta, -1);
      // The block path replaces the per-row path rather than doubling it up.
      expect(singleMoves, isEmpty);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('row menu refuses a block move that would fall off the top', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final blockMoves = <({List<int> rows, int delta})>[];
      final singleMoves = <({int from, int to})>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onMoveRow: (from, to) async {
            singleMoves.add((from: from, to: to));
          },
          onMoveRows: (rows, delta) async {
            blockMoves.add((rows: rows.toList(growable: false), delta: delta));
          },
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 0);
      await _tapRowHeaderWithModifier(
        tester,
        row: 1,
        modifier: LogicalKeyboardKey.metaLeft,
      );

      await _openRowHeaderMenu(tester, 0);
      await tester.tap(find.text('Move 2 Rows Up'));
      await tester.pumpAndSettle();

      expect(blockMoves, isEmpty);
      expect(singleMoves, isEmpty);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('row menu duplicates every range-selected track', (tester) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final duplicateRequests = <List<int>>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onDuplicateRows: (rows) async {
            duplicateRequests.add(rows.toList(growable: false));
          },
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 1);
      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.metaLeft,
      );

      await _openRowHeaderMenu(tester, 2);
      await tester.tap(find.text('Duplicate 2 Rows'));
      await tester.pumpAndSettle();

      expect(duplicateRequests, <List<int>>[
        <int>[1, 2],
      ]);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('row menu hides duplicate when the host provides no handler', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: _namedTrackRows(3),
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openRowHeaderMenu(tester, 1);

    expect(find.text('Duplicate Row'), findsNothing);
  });

  testWidgets('row menu refuses a block move that would fall off the bottom', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final blockMoves = <({List<int> rows, int delta})>[];
      final singleMoves = <({int from, int to})>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onMoveRow: (from, to) async {
            singleMoves.add((from: from, to: to));
          },
          onMoveRows: (rows, delta) async {
            blockMoves.add((rows: rows.toList(growable: false), delta: delta));
          },
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      // Anchor on the lower row so expanding it cannot push the row we still
      // need to click out of reach.
      await _tapRowHeader(tester, 3);
      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.metaLeft,
      );

      await _openRowHeaderMenu(tester, 2);
      await tester.tap(find.text('Move 2 Rows Down'));
      await tester.pumpAndSettle();

      expect(blockMoves, isEmpty);
      expect(singleMoves, isEmpty);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('row menu moves a three-row selection down as a block', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final blockMoves = <({List<int> rows, int delta})>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onMoveRows: (rows, delta) async {
            blockMoves.add((rows: rows.toList(growable: false), delta: delta));
          },
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 0);
      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.shiftLeft,
      );
      await _openRowHeaderMenu(tester, 2);
      await tester.tap(find.text('Move 3 Rows Down'));
      await tester.pumpAndSettle();

      expect(blockMoves.length, 1);
      expect(blockMoves.single.rows, <int>[0, 1, 2]);
      expect(blockMoves.single.delta, 1);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('row menu on an unselected header acts on that row alone', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final blockMoves = <({List<int> rows, int delta})>[];
      final singleMoves = <({int from, int to})>[];
      final duplicateRequests = <List<int>>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onMoveRow: (from, to) async {
            singleMoves.add((from: from, to: to));
          },
          onMoveRows: (rows, delta) async {
            blockMoves.add((rows: rows.toList(growable: false), delta: delta));
          },
          onDuplicateRows: (rows) async {
            duplicateRequests.add(rows.toList(growable: false));
          },
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      // Select rows 1 and 2, anchoring low so row 0 keeps its position.
      await _tapRowHeader(tester, 2);
      await _tapRowHeaderWithModifier(
        tester,
        row: 1,
        modifier: LogicalKeyboardKey.metaLeft,
      );

      // Row 0 is outside the selection, so the menu must ignore the selection.
      await _openRowHeaderMenu(tester, 0);
      expect(find.text('Move Down'), findsOneWidget);
      expect(find.text('Duplicate Row'), findsOneWidget);
      expect(find.text('Move 2 Rows Down'), findsNothing);

      await tester.tap(find.text('Duplicate Row'));
      await tester.pumpAndSettle();

      expect(duplicateRequests, <List<int>>[
        <int>[0],
      ]);

      await _openRowHeaderMenu(tester, 0);
      await tester.tap(find.text('Move Down'));
      await tester.pumpAndSettle();

      // A single row keeps using the per-row path, not the block path.
      expect(singleMoves, <({int from, int to})>[(from: 0, to: 1)]);
      expect(blockMoves, isEmpty);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('a plain header click collapses the menu back to one row', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(4),
          onDuplicateRows: (_) async {},
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 0);
      await _tapRowHeaderWithModifier(
        tester,
        row: 2,
        modifier: LogicalKeyboardKey.shiftLeft,
      );
      await _tapRowHeader(tester, 1);

      await _openRowHeaderMenu(tester, 1);

      expect(find.text('Delete Row'), findsOneWidget);
      expect(find.text('Delete 3 Rows'), findsNothing);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('double tapping a selected header gain resets the whole set', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final liveUpdates = <({int row, double gain})>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(3),
          useTabletDawLayout: true,
          rowGainOverride: <double>[1.5, 2.6, 0.8],
          onSetRowGain: (row, gain) async {
            liveUpdates.add((row: row, gain: gain));
          },
          onRowGainCommit: (_, __, ___) {},
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 2);
      await _tapRowHeaderWithModifier(
        tester,
        row: 0,
        modifier: LogicalKeyboardKey.shiftLeft,
      );

      final gainRect = tester.getRect(
        find.byKey(const ValueKey('timeline_tablet_row_gain_0')),
      );
      await tester.tapAt(gainRect.center);
      await tester.pump(kDoubleTapMinTime);
      await tester.tapAt(gainRect.center);
      await tester.pumpAndSettle();

      // Reset is absolute: every selected row lands on unity together.
      final lastByRow = <int, double>{};
      for (final update in liveUpdates) {
        lastByRow[update.row] = update.gain;
      }
      expect(lastByRow.keys.toSet(), <int>{0, 1, 2});
      for (final row in <int>[0, 1, 2]) {
        expect(lastByRow[row], closeTo(2.0, 0.0001));
      }
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('gain drag clamps at the floor without desyncing the selection', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final liveUpdates = <({int row, double gain})>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(3),
          useTabletDawLayout: true,
          rowGainOverride: <double>[2.4, 0.2, 1.0],
          onSetRowGain: (row, gain) async {
            liveUpdates.add((row: row, gain: gain));
          },
          onRowGainCommit: (_, __, ___) {},
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 2);
      await _tapRowHeaderWithModifier(
        tester,
        row: 0,
        modifier: LogicalKeyboardKey.shiftLeft,
      );

      // Slam the anchor to the far left; row 1 starts near silence already.
      await _dragTabletHeaderGainTo(tester, row: 0, fraction: 0.0);

      final lastByRow = <int, double>{};
      for (final update in liveUpdates) {
        lastByRow[update.row] = update.gain;
      }
      expect(lastByRow.keys.toSet(), <int>{0, 1, 2});
      for (final row in <int>[0, 1, 2]) {
        expect(lastByRow[row], greaterThanOrEqualTo(0.0));
        expect(lastByRow[row], lessThanOrEqualTo(3.0));
      }
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('tablet row grouping mode toggles tablet row headers', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
    ];
    final toggledRows = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        rowGroupingSelectionMode: true,
        groupingSelectedRows: const <int>{1},
        onToggleGroupingRowSelection: toggledRows.add,
        useTabletDawLayout: true,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('timeline_tablet_row_header_0')),
    );
    await tester.pumpAndSettle();

    expect(toggledRows, <int>[0]);
    expect(find.text('Volume'), findsNothing);
  });

  testWidgets('tablet group folder toggles children without expanding header', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(id: 'band', name: 'Band', rowIds: <int>[1, 2]),
    ];
    final toggledGroups = <String>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        trackGroupsOverride: groups,
        useTabletDawLayout: true,
        onToggleRowGroupCollapsed: (groupId) async {
          toggledGroups.add(groupId);
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    final headerRect = tester.getRect(
      find.byKey(const ValueKey('timeline_tablet_row_header_0')),
    );
    await tester.tapAt(headerRect.topLeft + const Offset(55, 40));
    await tester.pumpAndSettle();

    expect(toggledGroups, <String>['band']);
    expect(find.byKey(const ValueKey('expanded_row_1')), findsNothing);
    expect(find.text('Volume'), findsNothing);
  });

  testWidgets('tablet row selection allows multiple expanded rows by default', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
    ];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        useTabletDawLayout: true,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('timeline_tablet_row_header_0')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('timeline_tablet_row_header_1')),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('expanded_row_2')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('escape collapses expanded timeline rows', (tester) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
    ];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        useTabletDawLayout: true,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('timeline_tablet_row_header_0')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('timeline_tablet_row_header_1')),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('expanded_row_2')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('expanded_row_1')), findsNothing);
    expect(find.byKey(const ValueKey('expanded_row_2')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tablet row selection can limit expansion to one row', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
    ];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        useTabletDawLayout: true,
        allowMultipleExpandedRows: false,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('timeline_tablet_row_header_0')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('timeline_tablet_row_header_1')),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('expanded_row_1')), findsNothing);
    expect(find.byKey(const ValueKey('expanded_row_2')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'audio recording row stays expanded and marked when another header is selected',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final rows = <TimelineRow>[
        TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
        TimelineRow(rowId: 2, name: 'Keys', iconId: 0),
      ];

      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: rows,
          useTabletDawLayout: true,
          allowMultipleExpandedRows: false,
          isRecording: true,
          recordingRowIndex: 0,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('timeline_tablet_row_header_0')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('timeline_tablet_row_header_1')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);
      expect(find.byKey(const ValueKey('expanded_row_2')), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'Track header Drums, recording')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'Track header Keys, recording')),
        findsNothing,
      );

      final recordingHeader = tester.widget<Container>(
        find
            .descendant(
              of: find.byKey(const ValueKey('timeline_tablet_row_header_0')),
              matching: find.byType(Container),
            )
            .first,
      );
      final edge = recordingHeader.foregroundDecoration! as BoxDecoration;
      final border = edge.border! as Border;
      expect(border.left.color, const Color(0xFFE24B4B));
      expect(border.left.width, 3);

      final selectedHeader = tester.widget<Container>(
        find
            .descendant(
              of: find.byKey(const ValueKey('timeline_tablet_row_header_1')),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(selectedHeader.foregroundDecoration, isNull);

      semantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('tablet row selection can avoid expanding newly selected rows',
      (tester) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
    ];
    final selectedRows = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        useTabletDawLayout: true,
        expandRowsOnTrackSelect: false,
        onMoveClipCommit: (_, __, ___) async {},
        onSelectRow: selectedRows.add,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('timeline_tablet_row_header_0')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('timeline_tablet_row_header_1')),
    );
    await tester.pumpAndSettle();

    expect(selectedRows, <int>[0, 1]);
    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('expanded_row_2')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tapping the already selected header still reports onSelectRow', (
    tester,
  ) async {
    final selectedRows = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: _namedTrackRows(2),
        expandRowsOnTrackSelect: false,
        onMoveClipCommit: (_, __, ___) async {},
        onSelectRow: selectedRows.add,
      ),
    );
    await tester.pumpAndSettle();

    await _tapRowHeader(tester, 0);
    await _tapRowHeader(tester, 0);

    expect(selectedRows, <int>[0, 0]);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    for (final tablet in [false, true]) {
      for (final loop in [false, true]) {
        testWidgets(
          'entire painted ruler seeks once at labels and lower ticks ($platform tablet=$tablet loop=$loop)',
          (tester) async {
            _setTestTargetPlatform(platform);
            try {
              final scrubs = <double>[];
              await tester.pumpWidget(
                _buildHarness(
                  clips: const <AudioTrack>[],
                  rowsOverride: _namedTrackRows(8),
                  useTabletDawLayout: tablet,
                  loopEnabled: loop,
                  loopStartMs: 0,
                  loopEndMs: 4000,
                  onScrubRequested: scrubs.add,
                  onMoveClipCommit: (_, __, ___) async {},
                ),
              );
              await tester.pumpAndSettle();
              final ticks = find.byKey(const ValueKey('timeline_ruler_ticks'));
              final rect = tester.getRect(ticks);
              final dynamic painter = tester.widget<CustomPaint>(ticks).painter;
              final scale = painter.pixelsPerMs as double;
              final offset = painter.scrollOffsetMs as double;
              for (final ms in [500.0, 750.0]) {
                final x = rect.left + (ms - offset) * scale;
                double? firstScrub;
                for (final y in [
                  rect.bottom - 22,
                  rect.bottom - 9,
                  rect.bottom - 1,
                ]) {
                  final before = scrubs.length;
                  await tester.tapAt(Offset(x, y));
                  await tester.pumpAndSettle();
                  expect(
                    scrubs.length,
                    before + 1,
                    reason: 'Every visible ruler point must seek, including its painted lower edge.',
                  );
                  firstScrub ??= scrubs.last;
                  expect(scrubs.last, firstScrub);
                }
              }
              expect(tester.takeException(), isNull);
              await tester.pumpWidget(const SizedBox());
            } finally {
              _setTestTargetPlatform(null);
            }
          },
        );
      }
    }
  }

  testWidgets(
    'desktop first track shares the scrollbar top gap below the compact ruler',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        for (final tablet in [false, true]) {
          final controller = AudioCanvasTimelineController();
          await tester.pumpWidget(
            _buildHarness(
              clips: const <AudioTrack>[],
              rowsOverride: _namedTrackRows(2),
              useTabletDawLayout: tablet,
              controller: controller,
              onMoveClipCommit: (_, __, ___) async {},
            ),
          );
          await tester.pumpAndSettle();
          final ruler = find.byKey(const ValueKey('timeline_ruler'));
          final layoutHeight = tablet
              ? TabletDawPanelLayout.desktopEditingToolsRowHeight
              : TabletDawPanelLayout.tabletRulerHeight;
          final clearance = tablet
              ? TabletDawPanelLayout.trackContentTopInset
              : 0.0;
          final loopStrip = tester.getRect(
            find.byKey(const ValueKey('timeline_loop_strip')),
          );
          expect(loopStrip.height, 16);
          expect(tester.getSize(ruler).height,
              layoutHeight + EditorTimelineScrollbar.desktopRulerExtraHeight + clearance);
          expect(loopStrip.bottom, lessThan(tester.getRect(ruler).bottom));
          final head = tester.getRect(find.byType(EditorTimelinePlayheadHead));
          final rulerRect = tester.getRect(ruler);
          final requestedHeadTop =
              rulerRect.top + EditorTimelineScrollbar.rulerPlayheadTopInset;
          final latestHeadTop =
              rulerRect.bottom - EditorTimelineStyle.headHeight;
          expect(
            head.top,
            requestedHeadTop.clamp(rulerRect.top, latestHeadTop),
          );
          final scrollbarState = controller.horizontalScrollbarListenable.value;
          expect(scrollbarState.visible, isTrue);
          final scrollbarHitBottom =
              EditorTimelineScrollbar.overlayTop(rulerRect.top) +
              EditorTimelineScrollbar.overlayHitHeight(
                scrollbarState.hitHeight,
              );
          expect(
            head.top,
            greaterThan(scrollbarHitBottom),
            reason:
                'The playhead must clear the scrollbar visual and drag area.',
          );
          if (tablet) {
            final header = find.byKey(
              const ValueKey('timeline_tablet_row_header_0'),
            );
            expect(
              tester.getRect(header).top,
              tester.getRect(ruler).top +
                  layoutHeight +
                  EditorTimelineScrollbar.desktopRulerExtraHeight +
                  TabletDawPanelLayout.trackContentTopInset,
            );
            expect(
              tester
                  .getRect(
                    find.byKey(const ValueKey('editor_left_scrollbar_track')),
                  )
                  .top,
              tester.getRect(header).top,
            );
            final rail = tester.getRect(find.byType(EditorLeftPanelScrollbar));
            for (final edge in ['top', 'bottom']) {
              final cap = tester.getRect(
                find.byKey(ValueKey('editor_left_scrollbar_$edge')),
              );
              expect(cap.size, const Size(12, 12));
              expect(
                cap.center.dx - rail.left,
                EditorLeftPanelScrollbar.macCenterX,
              );
            }
            final ticks = find.byKey(const ValueKey('timeline_ruler_ticks'));
            expect(tester.getRect(ticks).bottom, tester.getRect(header).top);
            expect(TabletDawPanelLayout.trackContentTopInset, 10);
          }
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('phone ruler marker and lane cursor share the same coordinate space', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.android);
    try {
      for (final size in [const Size(384, 824), const Size(800, 384)]) {
        final captureKey = GlobalKey();
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: _buildHarness(
              clips: const <AudioTrack>[],
              rowsOverride: _namedTrackRows(5),
              onMoveClipCommit: (_, __, ___) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final painter = _timelineForegroundPainter(tester) as dynamic;
        final ruler = tester.getRect(find.byKey(const ValueKey('timeline_ruler')));
        final head = tester.getRect(find.byType(EditorTimelinePlayheadHead));
        final cursorX = ruler.left + _kHeaderWidth + (painter.playheadPx as double);
        expect(head.center.dx, closeTo(cursorX, .01));
        expect(head.center.dx, closeTo(ruler.center.dx, .01));
        for (var row = 0; row < 3; row++) {
          final header = find.byKey(ValueKey('timeline_row_header_$row'));
          final rect = tester.getRect(header);
          final rowContent = find.descendant(of: header, matching: find.byType(Row)).first;
          expect(
            tester.getRect(rowContent).bottom,
            closeTo(rect.bottom - EditorTimelineStyle.dividerHeight, .01),
          );
          expect(
            rect.top - ruler.top - ruler.height,
            closeTo((painter.rowTopPositions as List<double>)[row], .01),
          );
        }
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final boundary = captureKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('/private/tmp/android-timeline-${size.width.toInt()}.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
        await tester.pumpWidget(const SizedBox.shrink());
      }
    } finally {
      await tester.binding.setSurfaceSize(null);
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('scrolling rows never cover major or minor ruler ticks', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    final captureKey = GlobalKey();
    try {
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: _buildHarness(
            clips: const <AudioTrack>[],
            rowsOverride: _namedTrackRows(12),
            useTabletDawLayout: true,
            onMoveClipCommit: (_, __, ___) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final captureRect = tester.getRect(find.byKey(captureKey));
      final ticksRect = tester
          .getRect(find.byKey(const ValueKey('timeline_ruler_ticks')))
          .shift(-captureRect.topLeft);
      final scroll = _timelineVerticalScrollController(tester);
      expect(scroll.position.maxScrollExtent, greaterThan(0));

      Future<List<int>> captureTickBand() async {
        final boundary =
            captureKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          final pixels = <int>[];
          // Skip the playhead at the left edge; compare the full height of
          // both long and short ticks, including the overflow into clearance.
          for (
            var y = (ticksRect.bottom - 12).ceil();
            y < ticksRect.bottom.floor();
            y++
          ) {
            for (
              var x = (ticksRect.left + 24).ceil();
              x < ticksRect.right.floor();
              x++
            ) {
              final offset = (y * image.width + x) * 4;
              pixels.addAll(bytes!.buffer.asUint8List(offset, 4));
            }
          }
          image.dispose();
          return pixels;
        }))!;
      }

      final before = await captureTickBand();
      expect(before.any((channel) => channel > 0), isTrue);
      for (final offset in [120.0, scroll.position.maxScrollExtent]) {
        scroll.jumpTo(offset);
        await tester.pumpAndSettle();
        expect(
          await captureTickBand(),
          before,
          reason: 'Vertical scrolling must not cover the ruler at $offset',
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets(
    'ruler playhead is clipped at the editing-tools boundary while panning',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        for (final tablet in [false, true]) {
          final controller = AudioCanvasTimelineController();
          final clock = ValueNotifier<Duration>(
            const Duration(milliseconds: 1),
          );
          final captureKey = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: captureKey,
              child: _buildHarness(
                clips: const <AudioTrack>[],
                rowsOverride: _namedTrackRows(2),
                controller: controller,
                transportClockListenable: clock,
                useTabletDawLayout: tablet,
                onMoveClipCommit: (_, __, ___) async {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          final ruler = find.byKey(const ValueKey('timeline_ruler'));
          final viewport = find.byKey(
            const ValueKey('timeline_ruler_playhead_viewport'),
          );
          final ticks = find.byKey(const ValueKey('timeline_ruler_ticks'));
          expect(tester.widget<ClipRect>(viewport).clipBehavior, Clip.hardEdge);
          expect(tester.getRect(viewport).left, tester.getRect(ticks).left);
          expect(tester.getRect(viewport).right, tester.getRect(ticks).right);

          for (final offsetMs in [300.0, 0.0, -500.0]) {
            controller.panByMs(
              offsetMs - _paintedTimelineHorizontalScrollOffset(tester),
            );
            await tester.pumpAndSettle();
            clock.value += const Duration(milliseconds: 1);
            await tester.pumpAndSettle();
            final captureRect = tester.getRect(find.byKey(captureKey));
            final rulerRect = tester.getRect(ruler).shift(-captureRect.topLeft);
            final clipRect = tester
                .getRect(viewport)
                .shift(-captureRect.topLeft);
            final boundary =
                captureKey.currentContext!.findRenderObject()
                    as RenderRepaintBoundary;
            final snapshot = await tester.runAsync(() async {
              final image = await boundary.toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              );
              final result = _TimelinePaintSnapshot(
                bytes: bytes!,
                width: image.width,
                height: image.height,
              );
              image.dispose();
              return result;
            });
            var railOrange = 0;
            var timelineOrange = 0;
            for (
              var y = rulerRect.top.ceil();
              y < rulerRect.bottom.floor();
              y++
            ) {
              for (
                var x = rulerRect.left.ceil();
                x < rulerRect.right.floor();
                x++
              ) {
                final pixel = snapshot!.pixelAt(x, y);
                if (pixel[0] > 230 &&
                    pixel[1] > 130 &&
                    pixel[1] < 200 &&
                    pixel[2] < 120) {
                  if (x < clipRect.left) {
                    railOrange++;
                  } else {
                    timelineOrange++;
                  }
                }
              }
            }
            expect(
              railOrange,
              0,
              reason: 'Playhead must never cover editing tools',
            );
            if (offsetMs > 0) expect(timelineOrange, 0);
            if (offsetMs < 0) expect(timelineOrange, greaterThan(0));
            expect(tester.takeException(), isNull);
          }
          await tester.pumpWidget(const SizedBox.shrink());
          clock.dispose();
        }
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('playhead skips every inline detail tab and resumes on tracks', (
    tester,
  ) async {
    try {
      for (final config in [
        (TargetPlatform.macOS, false),
        (TargetPlatform.macOS, true),
        (TargetPlatform.iOS, true),
        (TargetPlatform.android, false),
      ]) {
        _setTestTargetPlatform(config.$1);
        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            rowsOverride: _namedTrackRows(4),
            useTabletDawLayout: config.$2,
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();
        if (config.$2) {
          await tester.tap(
            find.byKey(const ValueKey('timeline_tablet_row_header_0')),
          );
        } else {
          await tester.tapAt(const Offset(24, _kRulerHeight + 40));
        }
        await tester.pumpAndSettle();

        for (final tab in ['Volume', 'Effects', 'Automation']) {
          await tester.tap(find.text(tab));
          await tester.pumpAndSettle();
          final dynamic painter = _timelineForegroundPainter(tester);
          final tops = painter.rowTopPositions as List<double>;
          final rowHeight = painter.rowHeight as double;
          final expandedHeight = (painter.expandedHeights as List<double>)[0];
          expect(expandedHeight, greaterThan(0));
          final panelTop = tops[0] + rowHeight;
          final panelBottom = panelTop + expandedHeight;
          final snapshot = await _renderTimelineForeground(
            tester,
            paintHeight: panelBottom + rowHeight,
          );
          final x = (painter.playheadPx as double).floor();
          const orange = [255, 157, 71, 255];
          expect(snapshot.pixelAt(x, (tops[0] + 20).floor()), orange);
          for (var y = panelTop.ceil() + 2; y < panelBottom.floor() - 2; y++) {
            expect(
              snapshot.pixelAt(x, y),
              isNot(orange),
              reason: '$tab must not reveal the underlying playhead',
            );
          }
          expect(
            snapshot.pixelAt(x, (tops[1] + 20).floor()),
            orange,
            reason: 'The cursor must resume on the next track',
          );
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('ruler has long beat ticks and spaced uniform short ticks', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(2),
          useTabletDawLayout: true,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      final ruler = find.byKey(const ValueKey('timeline_ruler_ticks'));
      final widget = tester.widget<CustomPaint>(ruler);
      final dynamic painter = widget.painter!;
      final size = tester.getSize(ruler);
      final recorder = ui.PictureRecorder();
      widget.painter!.paint(ui.Canvas(recorder), size);
      final picture = recorder.endRecording();
      final data = await tester.runAsync(() async {
        final image = await picture.toImage(
          size.width.ceil(),
          size.height.ceil(),
        );
        picture.dispose();
        final bytes = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        image.dispose();
        return bytes!;
      });
      final snapshot = _TimelinePaintSnapshot(
        bytes: data!,
        width: size.width.ceil(),
        height: size.height.ceil(),
      );
      final beatMs =
          60000 / (painter.bpm as double) * 4 / (painter.beatUnit as int);
      final scale = painter.pixelsPerMs as double;
      final offset = painter.scrollOffsetMs as double;
      final beat = (offset / beatMs).ceil().clamp(0, 100000) + 1;
      final beatX = ((beat * beatMs - offset) * scale).floor();
      final quarterX = (((beat + 0.25) * beatMs - offset) * scale).floor();
      final eighthX = (((beat + 0.125) * beatMs - offset) * scale).floor();
      final halfX = (((beat + 0.5) * beatMs - offset) * scale).floor();
      // Every beat, not just a bar start, gets the longer numbered tick.
      expect(
        snapshot.pixelAt(beatX, (size.height - 10).floor()).last,
        greaterThan(0),
      );
      expect(
        snapshot.pixelAt(quarterX, (size.height - 3).floor()).last,
        greaterThan(0),
      );
      expect(snapshot.pixelAt(quarterX, (size.height - 8).floor()).last, 0);
      // At ordinary zoom, skip crowded eighth ticks; closer zoom adds them.
      expect(snapshot.pixelAt(eighthX, (size.height - 3).floor()).last, 0);
      // The midpoint is the same short height as Figma's other minor ticks.
      expect(
        snapshot.pixelAt(halfX, (size.height - 3).floor()).last,
        greaterThan(0),
      );
      expect(snapshot.pixelAt(halfX, (size.height - 8).floor()).last, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets(
    'Figma timeline uses gray lanes and black separators on desktop and tablet',
    (tester) async {
      try {
        for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
          _setTestTargetPlatform(platform);
          await tester.pumpWidget(
            _buildHarness(
              clips: const <AudioTrack>[],
              rowsOverride: _namedTrackRows(3),
              useTabletDawLayout: true,
              onMoveClipCommit: (_, __, ___) async {},
            ),
          );
          await tester.pumpAndSettle();
          final dynamic painter = _timelineForegroundPainter(tester);
          final snapshot = await _renderTimelineForeground(tester);
          final rowHeight = painter.rowHeight as double;
          final top = painter.contentTopInset as double;
          // Sample away from changing grid/playhead lines on both adjacent lanes.
          expect(snapshot.pixelAt(17, (top + 20).floor()), [49, 49, 49, 255]);
          expect(snapshot.pixelAt(17, (top + rowHeight + 20).floor()), [
            49,
            49,
            49,
            255,
          ]);
          expect(snapshot.pixelAt(17, (top + rowHeight - 2).floor()), [
            0,
            0,
            0,
            255,
          ]);
          final playheadX = (painter.playheadPx as double).floor();
          expect(snapshot.pixelAt(playheadX, (top + 20).floor()), [
            255,
            157,
            71,
            255,
          ]);
          expect(snapshot.pixelAt(playheadX + 3, (top + 20).floor()), [
            49,
            49,
            49,
            255,
          ]); // No painted glow around the cursor.
          final background = tester.widget<Positioned>(
            find.byKey(const ValueKey('timeline_ruler_background')),
          );
          expect((background.child as ColoredBox).color, Colors.black);
          expect(find.byType(EditorTimelinePlayheadHead), findsOneWidget);
          expect(
            tester.getSize(find.byType(EditorTimelinePlayheadHead)).width,
            closeTo(EditorTimelineStyle.headWidth, 0.01),
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('tablet ruler leaves the editing-tools rail backdrop uncovered', (
    tester,
  ) async {
    for (final tablet in [false, true]) {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(2),
          useTabletDawLayout: tablet,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      final background = tester.widget<Positioned>(
        find.byKey(const ValueKey('timeline_ruler_background')),
      );
      expect(
        background.left,
        tablet ? TabletDawPanelLayout.leftExpandedWidth : 0,
      );
      expect(background.right, 0);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color ==
                  const Color(0xFF485660).withValues(alpha: .80),
        ),
        findsNothing,
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tapping outside the track panel closes it', (tester) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
    ];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        useTabletDawLayout: true,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('timeline_tablet_row_header_0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('expanded_row_1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);

    await _tapTimelineOutsideRows(tester);
    expect(find.byKey(const ValueKey('expanded_row_1')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tapping another track name keeps open track panels', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
    ];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        useTabletDawLayout: true,
        allowMultipleExpandedRows: true,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('timeline_tablet_row_header_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('timeline_tablet_row_header_1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('expanded_row_2')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('dragging on the song does not close the track panel', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
    ];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        useTabletDawLayout: true,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('timeline_tablet_row_header_0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);

    final rect = tester.getRect(find.byType(AudioCanvasTimeline));
    await tester.timedDragFrom(
      Offset(rect.right - 40, rect.bottom - 40),
      const Offset(-36, 0),
      const Duration(milliseconds: 180),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('outside tap keeps the recording track panel open', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Keys', iconId: 0),
    ];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        useTabletDawLayout: true,
        allowMultipleExpandedRows: true,
        isRecording: true,
        recordingRowIndex: 0,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('timeline_tablet_row_header_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('timeline_tablet_row_header_1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('expanded_row_2')), findsOneWidget);

    await _tapTimelineOutsideRows(tester);
    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('expanded_row_2')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('phone outside tap closes the track panel', (tester) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
    ];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('timeline_row_header_0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);

    await _tapTimelineOutsideRows(tester);
    expect(find.byKey(const ValueKey('expanded_row_1')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('outside tap stays quiet while row dismiss is suspended', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
    ];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        useTabletDawLayout: true,
        suspendOutsideRowDismiss: true,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('timeline_tablet_row_header_0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);

    await _tapTimelineOutsideRows(tester);
    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('phone outside tap keeps the track panel open when suspended', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: <TimelineRow>[
          TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
        ],
        suspendOutsideRowDismiss: true,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('timeline_row_header_0')));
    await tester.pumpAndSettle();
    await _tapTimelineOutsideRows(tester);
    expect(find.byKey(const ValueKey('expanded_row_1')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tablet grouping footer shows selected count and group CTA',
      (tester) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
      TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
    ];
    var groupPressed = 0;

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        rowGroupingSelectionMode: true,
        groupingSelectedRows: const <int>{0, 1},
        onGroupRowsPressed: () async {
          groupPressed += 1;
        },
        useTabletDawLayout: true,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Group Rows'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        rowGroupingSelectionMode: true,
        groupingSelectedRows: const <int>{0, 1},
        onGroupRowsPressed: () async {
          groupPressed += 1;
        },
        useTabletDawLayout: true,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('tablet_footer_group_rows_button')),
    );
    await tester.pumpAndSettle();

    expect(groupPressed, 1);
  });

  testWidgets('tablet row header gain updates and commits the touched row', (
    tester,
  ) async {
    final liveUpdates = <({int row, double gain})>[];
    final commits = <({int row, double oldGain, double newGain})>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: <TimelineRow>[
          TimelineRow(rowId: 1, name: 'Track 1', iconId: 0),
          TimelineRow(rowId: 2, name: 'Track 2', iconId: 0),
        ],
        useTabletDawLayout: true,
        onSetRowGain: (row, gain) async {
          liveUpdates.add((row: row, gain: gain));
        },
        onRowGainCommit: (row, oldGain, newGain) {
          commits.add((row: row, oldGain: oldGain, newGain: newGain));
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(_tabletHeaderGainPoint(tester, 1));
    // The slider also listens for a double tap, so the single-tap callbacks
    // stay deferred until that window closes.
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(liveUpdates.map((entry) => entry.row), contains(1));
    expect(liveUpdates.map((entry) => entry.row), isNot(contains(0)));
    expect(commits.map((entry) => entry.row), contains(1));
    expect(commits.map((entry) => entry.row), isNot(contains(0)));
    expect(commits.last.oldGain, closeTo(1.0, 0.001));
    expect(commits.last.newGain, isNot(closeTo(1.0, 0.001)));
  });

  testWidgets('mobile row hold tolerates finger drift inside touch slop', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.iOS);
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(2),
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      final header = tester.getRect(_rowHeaderFinder(0));
      final down = header.centerLeft + const Offset(22, 0);
      final gesture = await tester.startGesture(down);
      await tester.pump(const Duration(milliseconds: 75));
      await gesture.moveTo(down + const Offset(0, 14));
      await tester.pump(const Duration(milliseconds: 75));
      await tester.pump();
      expect(find.text('Rename Row'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('expanded_row_1')), findsNothing);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('mobile magnet hold opens grid at 160ms from pointer down', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.iOS);
    try {
      final controller = AudioCanvasTimelineController();
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(2),
          controller: controller,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      final initialMagnet = controller.topControlsState.magnetEnabled;
      final down = _magnetButtonCenter(tester);
      final gesture = await tester.startGesture(down);
      await tester.pump(const Duration(milliseconds: 80));
      await gesture.moveTo(down + const Offset(0, 5));
      await tester.pump(const Duration(milliseconds: 79));
      expect(find.byKey(const ValueKey('timeline_quantize_menu_auto')), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(find.byKey(const ValueKey('timeline_quantize_menu_auto')), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(controller.topControlsState.magnetEnabled, initialMagnet);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('mobile magnet tap and canceled hold keep their own actions', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.iOS);
    try {
      final controller = AudioCanvasTimelineController();
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(2),
          controller: controller,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      final initialMagnet = controller.topControlsState.magnetEnabled;
      await tester.tapAt(_magnetButtonCenter(tester));
      await tester.pumpAndSettle();
      expect(controller.topControlsState.magnetEnabled, !initialMagnet);
      final gesture = await tester.startGesture(_magnetButtonCenter(tester));
      await tester.pump(const Duration(milliseconds: 80));
      await gesture.cancel();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('timeline_quantize_menu_auto')), findsNothing);
      expect(controller.topControlsState.magnetEnabled, !initialMagnet);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('mobile row options recognize a stationary hold after 150ms', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.iOS);
    try {
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: _namedTrackRows(2),
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();
      final header = tester.getRect(_rowHeaderFinder(0));
      final gesture = await tester.startGesture(
        header.centerLeft + const Offset(22, 0),
      );
      await tester.pump(const Duration(milliseconds: 149));
      expect(find.text('Rename Row'), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(find.text('Rename Row'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('expanded_row_1')), findsNothing);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('tablet row header gain does not trigger header long press', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: <TimelineRow>[
          TimelineRow(rowId: 1, name: 'Track 1', iconId: 0),
          TimelineRow(rowId: 2, name: 'Track 2', iconId: 0),
        ],
        useTabletDawLayout: true,
        onSetRowColor: (_, __) async {},
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPressAt(_tabletHeaderGainPoint(tester, 1));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('row_color_choice_1_1')), findsNothing);

    final headerRect = tester.getRect(
      find.byKey(const ValueKey('timeline_tablet_row_header_1')),
    );
    await tester.longPressAt(headerRect.topLeft + const Offset(46, 24));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('row_color_choice_1_1')), findsOneWidget);
  });

  testWidgets('tablet row header gain value accepts typed dB', (tester) async {
    final liveUpdates = <({int row, double gain})>[];
    final commits = <({int row, double oldGain, double newGain})>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: <TimelineRow>[
          TimelineRow(rowId: 1, name: 'Track 1', iconId: 0),
          TimelineRow(rowId: 2, name: 'Track 2', iconId: 0),
        ],
        useTabletDawLayout: true,
        onSetRowGain: (row, gain) async {
          liveUpdates.add((row: row, gain: gain));
        },
        onRowGainCommit: (row, oldGain, newGain) {
          commits.add((row: row, oldGain: oldGain, newGain: newGain));
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('timeline_tablet_row_gain_value_1')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('tablet_header_gain_db_field')),
      '-6',
    );
    await tester.tap(find.byKey(const ValueKey('tablet_header_gain_db_apply')));
    await tester.pumpAndSettle();

    expect(liveUpdates.map((entry) => entry.row), contains(1));
    expect(liveUpdates.map((entry) => entry.row), isNot(contains(0)));
    expect(commits.map((entry) => entry.row), contains(1));
    expect(commits.map((entry) => entry.row), isNot(contains(0)));
    expect(commits.last.oldGain, closeTo(1.0, 0.001));
    expect(commits.last.newGain, closeTo(1.8, 0.001));
  });

  testWidgets('typed header gain cancellation does not change audio values', (
    tester,
  ) async {
    var updates = 0;
    var commits = 0;
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: <TimelineRow>[
          TimelineRow(rowId: 1, name: 'Track 1', iconId: 0),
        ],
        useTabletDawLayout: true,
        onSetRowGain: (_, __) async {
          updates++;
        },
        onRowGainCommit: (_, __, ___) {
          commits++;
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('timeline_tablet_row_gain_value_0')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('tablet_header_gain_db_field')),
      '-12',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(updates, 0);
    expect(commits, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tablet group header gain does not fan out to child rows', (
    tester,
  ) async {
    final liveUpdates = <({int row, double gain})>[];
    final commits = <({int row, double oldGain, double newGain})>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: <TimelineRow>[
          TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
          TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
          TimelineRow(rowId: 3, name: 'Vox', iconId: 0),
        ],
        trackGroupsOverride: const <TrackGroup>[
          TrackGroup(id: 'band', name: 'Band', rowIds: <int>[1, 2]),
        ],
        useTabletDawLayout: true,
        onSetRowGain: (row, gain) async {
          liveUpdates.add((row: row, gain: gain));
        },
        onRowGainCommit: (row, oldGain, newGain) {
          commits.add((row: row, oldGain: oldGain, newGain: newGain));
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(_tabletHeaderGainPoint(tester, 0));
    await tester.pumpAndSettle();

    expect(liveUpdates.map((entry) => entry.row), isNot(contains(1)));
    expect(liveUpdates.map((entry) => entry.row), isNot(contains(2)));
    expect(commits.map((entry) => entry.row), isNot(contains(1)));
    expect(commits.map((entry) => entry.row), isNot(contains(2)));
  });

  testWidgets('row long-press menu applies inline row color swatch', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
    ];
    final colorRequests = <MapEntry<int, int>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        onSetRowColor: (row, color) async {
          colorRequests.add(MapEntry<int, int>(row, color));
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openRowHeaderMenu(tester, 0);

    await tester.tap(find.byKey(const ValueKey('row_color_choice_0_1')));
    await tester.pumpAndSettle();

    expect(
      colorRequests.map((entry) => '${entry.key}:${entry.value}').toList(),
      <String>['0:${const Color(0xFFFFA654).toARGB32()}'],
    );
  });

  testWidgets('group header row color fans out to grouped rows only', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(
        id: 'band',
        name: 'Band',
        rowIds: <int>[1, 2],
        collapsed: true,
      ),
    ];
    final colorRequests = <MapEntry<int, int>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        trackGroupsOverride: groups,
        onSetRowColor: (row, color) async {
          colorRequests.add(MapEntry<int, int>(row, color));
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openRowHeaderMenu(tester, 0);

    await tester.tap(find.byKey(const ValueKey('row_color_choice_0_1')));
    await tester.pumpAndSettle();

    expect(
      colorRequests.map((entry) => '${entry.key}:${entry.value}').toList(),
      <String>[
        '0:${const Color(0xFFFFA654).toARGB32()}',
        '1:${const Color(0xFFFFA654).toARGB32()}',
      ],
    );
  });

  testWidgets('row menu groups selected clip rows from long press', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
      TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
    ];
    final clips = <AudioTrack>[
      await _buildClip(row: 0, rowId: 1),
      await _buildClip(row: 1, rowId: 2),
    ];
    final groupRequests = <List<int>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        rowsOverride: rows,
        selectedClipIndex: 0,
        selectedClipIndices: const <int>[0, 1],
        onCreateRowGroup: (rows) async {
          groupRequests.add(rows.toList(growable: false));
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openRowHeaderMenu(tester, 0);

    expect(find.text('Group Selected Rows'), findsOneWidget);

    await tester.tap(find.text('Group Selected Rows'));
    await tester.pumpAndSettle();

    expect(groupRequests, <List<int>>[
      <int>[0, 1],
    ]);
  });

  testWidgets(
    'row menu groups command-selected tracks without clip selection',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final groupRequests = <List<int>>[];
        await tester.pumpWidget(
          _buildHarness(
            clips: const <AudioTrack>[],
            rowsOverride: _namedTrackRows(3),
            onCreateRowGroup: (rows) async {
              groupRequests.add(rows.toList(growable: false));
            },
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();

        await _tapRowHeader(tester, 0);
        await _tapRowHeaderWithModifier(
          tester,
          row: 1,
          modifier: LogicalKeyboardKey.metaLeft,
        );

        await _openRowHeaderMenu(tester, 0);

        expect(find.text('Group Selected Rows'), findsOneWidget);

        await tester.tap(find.text('Group Selected Rows'));
        await tester.pumpAndSettle();

        expect(groupRequests, <List<int>>[
          <int>[0, 1],
        ]);
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('row menu hides create group action for a single row', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0),
    ];
    final groupRequests = <List<int>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        onCreateRowGroup: (rows) async {
          groupRequests.add(rows.toList(growable: false));
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openRowHeaderMenu(tester, 0);

    expect(find.text('Create Row Group'), findsNothing);
    expect(find.text('Group Selected Rows'), findsNothing);
    expect(groupRequests, isEmpty);
  });

  testWidgets('row menu folds and removes an existing row group', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(id: 'band', name: 'Band', rowIds: <int>[1, 2]),
    ];
    final toggledGroups = <String>[];
    final removedRows = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        trackGroupsOverride: groups,
        onToggleRowGroupCollapsed: (groupId) async {
          toggledGroups.add(groupId);
        },
        onRemoveRowFromGroup: (row) async {
          removedRows.add(row);
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openRowHeaderMenu(tester, 0);
    expect(find.text('Collapse Group'), findsOneWidget);
    expect(find.text('Remove From Group'), findsOneWidget);

    await tester.tap(find.text('Collapse Group'));
    await tester.pumpAndSettle();
    expect(toggledGroups, <String>['band']);

    await _openRowHeaderMenu(tester, 1);
    await tester.tap(find.text('Remove From Group'));
    await tester.pumpAndSettle();
    expect(removedRows, <int>[1]);
  });

  testWidgets('folded group menu deletes every hidden member as one batch', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 3, name: 'Keys', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 4, name: 'Vocal', iconId: 0),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(
        id: 'band',
        name: 'Band',
        rowIds: <int>[1, 2, 3],
        collapsed: true,
      ),
    ];
    final deletedBatches = <List<int>>[];
    final deletedSingles = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        trackGroupsOverride: groups,
        onDeleteRow: (row) async => deletedSingles.add(row),
        onDeleteRows: (rows) async {
          deletedBatches.add(rows.toList(growable: false));
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('timeline_row_header_1')), findsNothing);
    expect(find.byKey(const ValueKey('timeline_row_header_2')), findsNothing);
    await _openRowHeaderMenu(tester, 0);
    expect(find.text('Delete 3 Rows'), findsOneWidget);

    await tester.tap(find.text('Delete 3 Rows'));
    await tester.pumpAndSettle();

    expect(deletedBatches, <List<int>>[
      <int>[2, 1, 0],
    ]);
    expect(deletedSingles, isEmpty);
  });

  testWidgets(
    'folded group deletion falls back to descending single callbacks',
    (tester) async {
      final deletedSingles = <int>[];
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: <TimelineRow>[
            TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
            TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
            TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
          ],
          trackGroupsOverride: const <TrackGroup>[
            TrackGroup(
              id: 'band',
              name: 'Band',
              rowIds: <int>[1, 2],
              collapsed: true,
            ),
          ],
          onDeleteRow: (row) async => deletedSingles.add(row),
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _openRowHeaderMenu(tester, 0);
      await tester.tap(find.text('Delete 2 Rows'));
      await tester.pumpAndSettle();

      expect(deletedSingles, <int>[1, 0]);
    },
  );

  testWidgets('keyboard delete expands a folded two-row group', (tester) async {
    final deletedBatches = <List<int>>[];
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: <TimelineRow>[
          TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
          TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
          TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
        ],
        trackGroupsOverride: const <TrackGroup>[
          TrackGroup(
            id: 'band',
            name: 'Band',
            rowIds: <int>[1, 2],
            collapsed: true,
          ),
        ],
        onDeleteRows: (rows) async {
          deletedBatches.add(rows.toList(growable: false));
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('timeline_row_header_0')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();

    expect(deletedBatches, <List<int>>[
      <int>[1, 0],
    ]);
  });

  testWidgets('folded group deletion combines other selected rows once', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final deletedBatches = <List<int>>[];
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: <TimelineRow>[
            TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
            TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
            TimelineRow(rowId: 3, name: 'Keys', iconId: 0, groupId: 'band'),
            TimelineRow(rowId: 4, name: 'Vocal', iconId: 0),
          ],
          trackGroupsOverride: const <TrackGroup>[
            TrackGroup(
              id: 'band',
              name: 'Band',
              rowIds: <int>[1, 2, 3],
              collapsed: true,
            ),
          ],
          onDeleteRows: (rows) async {
            deletedBatches.add(rows.toList(growable: false));
          },
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapRowHeader(tester, 0);
      await _tapRowHeaderWithModifier(
        tester,
        row: 3,
        modifier: LogicalKeyboardKey.metaLeft,
      );
      await _openRowHeaderMenu(tester, 0);
      expect(find.text('Delete 4 Rows'), findsOneWidget);

      await tester.tap(find.text('Delete 4 Rows'));
      await tester.pumpAndSettle();

      expect(deletedBatches, <List<int>>[
        <int>[3, 2, 1, 0],
      ]);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('expanded group deletion keeps single-row behavior', (
    tester,
  ) async {
    final deletedBatches = <List<int>>[];
    final deletedSingles = <int>[];
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: <TimelineRow>[
          TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
          TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
        ],
        trackGroupsOverride: const <TrackGroup>[
          TrackGroup(id: 'band', name: 'Band', rowIds: <int>[1, 2]),
        ],
        onDeleteRow: (row) async => deletedSingles.add(row),
        onDeleteRows: (rows) async {
          deletedBatches.add(rows.toList(growable: false));
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openRowHeaderMenu(tester, 0);
    expect(find.text('Delete Row'), findsOneWidget);
    await tester.tap(find.text('Delete Row'));
    await tester.pumpAndSettle();

    expect(deletedSingles, <int>[0]);
    expect(deletedBatches, isEmpty);
  });

  testWidgets('group header menu renames the group instead of the row', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(id: 'band', name: 'Band', rowIds: <int>[1, 2]),
    ];
    final renamedGroups = <String, String>{};

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        trackGroupsOverride: groups,
        onRenameRowGroup: (groupId, name) async {
          renamedGroups[groupId] = name;
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await _openRowHeaderMenu(tester, 0);
    expect(find.text('Rename Group'), findsOneWidget);
    expect(find.text('Rename Row'), findsNothing);

    await tester.tap(find.text('Rename Group'));
    await tester.pumpAndSettle();
    expect(find.text('Rename Group'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Rhythm Bus');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(renamedGroups, <String, String>{'band': 'Rhythm Bus'});
  });

  testWidgets('group volume panel gain controls group bus only', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(
        id: 'band',
        name: 'Band',
        rowIds: <int>[1, 2],
        collapsed: true,
      ),
    ];
    final gainCommits = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        trackGroupsOverride: groups,
        onMoveClipCommit: (_, __, ___) async {},
        onRowGainCommit: (row, _, __) {
          gainCommits.add(row);
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(24, _kRulerHeight + 40.0));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PrettyGainSlider), const Offset(120, 0));
    await tester.pumpAndSettle();

    expect(gainCommits, <int>[0]);
  });

  testWidgets('group volume panel pan controls group bus only', (tester) async {
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(
        id: 'band',
        name: 'Band',
        rowIds: <int>[1, 2],
        collapsed: true,
      ),
    ];
    final panCommits = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        trackGroupsOverride: groups,
        onMoveClipCommit: (_, __, ___) async {},
        onRowPanCommit: (row, _, __) {
          panCommits.add(row);
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(24, _kRulerHeight + 40.0));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PrettyStereoSlider), const Offset(120, 0));
    await tester.pumpAndSettle();

    expect(panCommits, <int>[0]);
  });

  testWidgets('invalid copied clips do not block instrument-lane MIDI menu', (
    tester,
  ) async {
    final rows = <TimelineRow>[
      TimelineRow(
        rowId: 1,
        name: 'Keys',
        iconId: 1,
        kind: TimelineRowKind.instrument,
        instrumentId: 'piano',
        instrumentName: 'Piano',
      ),
    ];

    final createRequests = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        rowsOverride: rows,
        hasCopiedClip: true,
        canPasteClipAtRow: (_) => false,
        onMoveClipCommit: (_, __, ___) async {},
        onCreateMidiClipInInstrumentLane: (row, _) async {
          createRequests.add(row);
        },
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.down(_laneCenter(tester));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add MIDI Region'));
    await tester.pumpAndSettle();

    expect(createRequests, <int>[0]);
  });

  testWidgets('selected audio clip popup exposes sampler action', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final samplerRequests = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, __, ___) async {},
        onCreateSamplerFromClip: (clipIndex) async {
          samplerRequests.add(clipIndex);
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(_clipCenter(tester));
    await tester.pumpAndSettle();

    final samplerAction = find.byKey(
      const ValueKey('selected_clip_popup_sampler'),
    );
    expect(samplerAction, findsOneWidget);

    await tester.tap(samplerAction);
    await tester.pumpAndSettle();

    expect(samplerRequests, <int>[0]);
  });

  for (final kind in ['audio', 'MIDI', 'sampler']) {
    testWidgets('selected $kind clip splits at the playhead from its popup', (
      tester,
    ) async {
      final clip = switch (kind) {
        'MIDI' => await _buildMidiClip(),
        'sampler' => await _buildSamplerClip(),
        _ => await _buildClip(),
      };
      final clock = ValueNotifier(const Duration(milliseconds: 1000));
      addTearDown(clock.dispose);
      final cutRequests = <(int, double)>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: [clip],
          selectedClipIndex: 0,
          transportClockListenable: clock,
          onMoveClipCommit: (_, __, ___) async {},
          onCutClipAt: (index, timeMs) async {
            cutRequests.add((index, timeMs));
          },
        ),
      );
      await tester.pumpAndSettle();

      final splitAction = find.byKey(
        const ValueKey('selected_clip_popup_split_at_playhead'),
      );
      expect(splitAction, findsOneWidget);
      await tester.tap(splitAction);
      await tester.pumpAndSettle();

      expect(cutRequests, [(0, 1000.0)]);
    });
  }

  for (final cutTimeMs in [-100, 0, 25, 1975, 2000, 2100]) {
    testWidgets('MIDI clip hides split action at invalid playhead $cutTimeMs', (
      tester,
    ) async {
      final clip = await _buildMidiClip();
      final clock = ValueNotifier(Duration(milliseconds: cutTimeMs));
      addTearDown(clock.dispose);

      await tester.pumpWidget(
        _buildHarness(
          clips: [clip],
          selectedClipIndex: 0,
          transportClockListenable: clock,
          onMoveClipCommit: (_, __, ___) async {},
          onCutClipAt: (_, __) async {
            fail('Invalid split must not be requested.');
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('selected_clip_popup_split_at_playhead')),
        findsNothing,
      );
    });
  }

  testWidgets('selected MIDI clip popup exposes piano roll action', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildMidiClip()];
    final rows = <TimelineRow>[
      TimelineRow(
        rowId: 1,
        name: 'Keys',
        iconId: 1,
        kind: TimelineRowKind.instrument,
        instrumentId: 'sfz.vsco.upright_piano',
        instrumentName: 'Upright Piano',
      ),
    ];
    final openRequests = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        rowsOverride: rows,
        onMoveClipCommit: (_, __, ___) async {},
        onOpenMidiClip: openRequests.add,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(_clipCenter(tester));
    await tester.pumpAndSettle();

    final pianoRollAction = find.byKey(
      const ValueKey('selected_clip_popup_open_piano_roll'),
    );
    expect(pianoRollAction, findsOneWidget);
    expect(
      tester.getRect(pianoRollAction).left,
      lessThan(tester.getRect(find.byIcon(Icons.copy)).left),
    );

    await tester.tap(pianoRollAction);
    await tester.pumpAndSettle();

    expect(openRequests, <int>[0]);
  });

  testWidgets('desktop double-click MIDI clip opens piano roll', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final clips = <AudioTrack>[await _buildMidiClip()];
      final rows = <TimelineRow>[
        TimelineRow(
          rowId: 1,
          name: 'Keys',
          iconId: 1,
          kind: TimelineRowKind.instrument,
          instrumentId: 'sfz.vsco.upright_piano',
          instrumentName: 'Upright Piano',
        ),
      ];
      final openRequests = <int>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          rowsOverride: rows,
          onMoveClipCommit: (_, __, ___) async {},
          onOpenMidiClip: openRequests.add,
        ),
      );
      await tester.pumpAndSettle();

      await _desktopDoubleTapAt(tester, _desktopClipCenter(tester));

      expect(openRequests, <int>[0]);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop double-click audio clip opens clip options panel', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final clips = <AudioTrack>[await _buildClip()];
      final panelRequests = <int>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          useTabletDawLayout: true,
          onMoveClipCommit: (_, __, ___) async {},
          onOpenAudioClipOptionsPanel: panelRequests.add,
        ),
      );
      await tester.pumpAndSettle();

      await _desktopDoubleTapAt(tester, _desktopClipCenter(tester));

      expect(panelRequests, <int>[0]);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop single click MIDI clip does not open piano roll', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final clips = <AudioTrack>[await _buildMidiClip()];
      final rows = <TimelineRow>[
        TimelineRow(
          rowId: 1,
          name: 'Keys',
          iconId: 1,
          kind: TimelineRowKind.instrument,
          instrumentId: 'sfz.vsco.upright_piano',
          instrumentName: 'Upright Piano',
        ),
      ];
      final openRequests = <int>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          rowsOverride: rows,
          onMoveClipCommit: (_, __, ___) async {},
          onOpenMidiClip: openRequests.add,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tapAt(_desktopClipCenter(tester));
      await tester.pumpAndSettle();

      expect(openRequests, isEmpty);
      expect(
        find.byKey(const ValueKey('selected_clip_popup_open_piano_roll')),
        findsOneWidget,
      );
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('phone second tap on selected MIDI clip still opens piano roll', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.android);
    try {
      final clips = <AudioTrack>[await _buildMidiClip()];
      final rows = <TimelineRow>[
        TimelineRow(
          rowId: 1,
          name: 'Keys',
          iconId: 1,
          kind: TimelineRowKind.instrument,
          instrumentId: 'sfz.vsco.upright_piano',
          instrumentName: 'Upright Piano',
        ),
      ];
      final openRequests = <int>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          rowsOverride: rows,
          onMoveClipCommit: (_, __, ___) async {},
          onOpenMidiClip: openRequests.add,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tapAt(_clipCenter(tester));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(openRequests, isEmpty);
      expect(
        find.byKey(const ValueKey('selected_clip_popup_open_piano_roll')),
        findsOneWidget,
      );

      await tester.tapAt(_clipCenter(tester));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();

      expect(openRequests, <int>[0]);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets(
    'tablet MIDI clip settings opens the side panel instead of overlay',
    (tester) async {
      final clips = <AudioTrack>[await _buildMidiClip()];
      final rows = <TimelineRow>[
        TimelineRow(
          rowId: 1,
          name: 'Keys',
          iconId: 1,
          kind: TimelineRowKind.instrument,
          instrumentId: 'sfz.vsco.upright_piano',
          instrumentName: 'Upright Piano',
        ),
      ];
      final panelRequests = <int>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: clips,
          rowsOverride: rows,
          selectedClipIndex: 0,
          useTabletDawLayout: true,
          onMoveClipCommit: (_, __, ___) async {},
          onOpenAudioClipOptionsPanel: panelRequests.add,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('selected_clip_popup_clip_settings')),
      );
      await tester.pumpAndSettle();

      expect(panelRequests, <int>[0]);
      expect(find.text('No extra tempo mode is needed here.'), findsNothing);
    },
  );

  testWidgets('tablet audio clip settings still opens the side panel', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final panelRequests = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        selectedClipIndex: 0,
        useTabletDawLayout: true,
        onMoveClipCommit: (_, __, ___) async {},
        onOpenAudioClipOptionsPanel: panelRequests.add,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('selected_clip_popup_clip_settings')),
    );
    await tester.pumpAndSettle();

    expect(panelRequests, <int>[0]);
  });

  testWidgets(
    'tablet selection reports a new primary after clip settings opens',
    (tester) async {
      final first = await _buildClip(engineClipId: 1);
      final second = await _buildClip(engineClipId: 2);
      second.offset = 2200.0;
      final panelRequests = <int>[];
      final selectionSnapshots =
          <
            ({
              List<int> selected,
              int primary,
              TimelineSelectionChangeOrigin origin,
            })
          >[];

      await tester.pumpWidget(
        _buildHarness(
          clips: <AudioTrack>[first, second],
          selectedClipIndex: 0,
          useTabletDawLayout: true,
          onMoveClipCommit: (_, __, ___) async {},
          onOpenAudioClipOptionsPanel: panelRequests.add,
          onSelectionChanged: (selected, primary, origin) {
            selectionSnapshots.add((
              selected: List<int>.from(selected),
              primary: primary,
              origin: origin,
            ));
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('selected_clip_popup_clip_settings')),
      );
      await tester.pumpAndSettle();
      expect(panelRequests, <int>[0]);
      expect(selectionSnapshots.last.selected, isEmpty);
      expect(selectionSnapshots.last.primary, -1);

      await tester.tapAt(_clipCenter(tester, additionalDx: 220.0));
      await tester.pumpAndSettle();

      expect(selectionSnapshots.last.selected, <int>[1]);
      expect(selectionSnapshots.last.primary, 1);
      expect(
        selectionSnapshots.last.origin,
        TimelineSelectionChangeOrigin.interaction,
      );
    },
  );

  testWidgets(
    'topology reconciliation is distinct from the next user selection',
    (tester) async {
      final first = await _buildClip(engineClipId: 1);
      final second = await _buildClip(engineClipId: 2);
      second.offset = 2200.0;
      final origins = <TimelineSelectionChangeOrigin>[];

      Widget harness(List<AudioTrack> clips, int topologyRevision) {
        return _buildHarness(
          clips: clips,
          clipTopologyRevision: topologyRevision,
          onMoveClipCommit: (_, __, ___) async {},
          onSelectionChanged: (_, __, origin) => origins.add(origin),
        );
      }

      await tester.pumpWidget(harness(<AudioTrack>[first], 0));
      await tester.pumpAndSettle();
      origins.clear();

      await tester.pumpWidget(harness(<AudioTrack>[first, second], 1));
      await tester.pumpAndSettle();
      expect(origins, contains(TimelineSelectionChangeOrigin.reconciliation));
      origins.clear();

      await tester.tapAt(_clipCenter(tester, additionalDx: 220.0));
      await tester.pumpAndSettle();
      expect(origins.last, TimelineSelectionChangeOrigin.interaction);

      origins.clear();
      await tester.pumpWidget(harness(<AudioTrack>[first, second], 2));
      await tester.pumpAndSettle();
      expect(origins, contains(TimelineSelectionChangeOrigin.reconciliation));

      origins.clear();
      await tester.tapAt(_clipCenter(tester));
      await tester.pumpAndSettle();
      expect(origins.last, TimelineSelectionChangeOrigin.interaction);
    },
  );

  testWidgets('phone MIDI clip settings keeps the timeline overlay', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildMidiClip()];
    final rows = <TimelineRow>[
      TimelineRow(
        rowId: 1,
        name: 'Keys',
        iconId: 1,
        kind: TimelineRowKind.instrument,
        instrumentId: 'sfz.vsco.upright_piano',
        instrumentName: 'Upright Piano',
      ),
    ];
    final panelRequests = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        rowsOverride: rows,
        selectedClipIndex: 0,
        onMoveClipCommit: (_, __, ___) async {},
        onOpenAudioClipOptionsPanel: panelRequests.add,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('selected_clip_popup_clip_settings')),
    );
    await tester.pumpAndSettle();

    expect(panelRequests, isEmpty);
    expect(find.text('No extra tempo mode is needed here.'), findsOneWidget);
  });

  testWidgets('selected sampler clip popup exposes replace source action', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildSamplerClip()];
    final rows = <TimelineRow>[
      TimelineRow(
        rowId: 1,
        name: 'Kick Sampler',
        iconId: 1,
        kind: TimelineRowKind.instrument,
        instrumentId: 'sfz_asset:/tmp/kick.sfz',
        instrumentName: 'Kick Sampler',
      ),
    ];
    final replaceRequests = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        rowsOverride: rows,
        onMoveClipCommit: (_, __, ___) async {},
        canReplaceSamplerSource: (clipIndex) => clipIndex == 0,
        onReplaceSamplerSource: (clipIndex) async {
          replaceRequests.add(clipIndex);
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(_clipCenter(tester));
    await tester.pumpAndSettle();

    final replaceAction = find.byKey(
      const ValueKey('selected_clip_popup_replace_sampler_source'),
    );
    expect(replaceAction, findsOneWidget);

    await tester.tap(replaceAction);
    await tester.pumpAndSettle();

    expect(replaceRequests, <int>[0]);
  });

  testWidgets('desktop right-click deletes clips under the pointer', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final deleteRequests = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, __, ___) async {},
        onDeleteClip: (clipIndex) async {
          deleteRequests.add(clipIndex);
        },
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.down(_clipCenter(tester));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(deleteRequests, <int>[0]);
  });

  testWidgets('clip deletion cancels a drag that holds a stale clip index', (
    tester,
  ) async {
    final clips = <AudioTrack>[
      await _buildClip(),
      await _buildClip(),
      await _buildClip(),
    ];
    final moveRequests = <int>[];

    Widget harness(List<AudioTrack> currentClips) => _buildHarness(
      clips: currentClips,
      onMoveClipCommit: (clipIndex, _, __) async {
        moveRequests.add(clipIndex);
      },
    );

    await tester.pumpWidget(harness(clips));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(_clipCenter(tester));
    await gesture.moveBy(const Offset(24.0, 0.0));
    await tester.pump();

    // The topmost clip is index 2. Removing it while the pointer remains down
    // must invalidate the transient drag before another update arrives.
    await tester.pumpWidget(harness(clips.take(2).toList(growable: false)));
    await tester.pump();
    await gesture.moveBy(const Offset(24.0, 0.0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(moveRequests, isEmpty);
  });

  testWidgets('desktop delete key removes selected clips', (tester) async {
    final clips = <AudioTrack>[await _buildClip()];
    final deleteRequests = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        selectedClipIndex: 0,
        selectedClipIndices: const <int>[0],
        onMoveClipCommit: (_, __, ___) async {},
        onDeleteClip: (clipIndex) async {
          deleteRequests.add(clipIndex);
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();

    expect(deleteRequests, <int>[0]);
  });

  testWidgets(
    'desktop backspace confirms before deleting the selected row',
    (tester) async {
      final rowDeleteRequests = <int>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          onMoveClipCommit: (_, __, ___) async {},
          onDeleteRow: (row) async {
            rowDeleteRequests.add(row);
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();

      expect(rowDeleteRequests, isEmpty);
      expect(find.text('Delete this row and all its clips?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(rowDeleteRequests, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(find.text('Delete this row and all its clips?'), findsOneWidget);
      expect(rowDeleteRequests, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(rowDeleteRequests, isEmpty);
      expect(find.text('Delete this row and all its clips?'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(rowDeleteRequests, <int>[0]);
    },
  );

  testWidgets('desktop command-c copies the selected clip', (tester) async {
    final clips = <AudioTrack>[await _buildClip()];
    final copyRequests = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        selectedClipIndex: 0,
        selectedClipIndices: const <int>[0],
        onMoveClipCommit: (_, __, ___) async {},
        onCopyClip: copyRequests.add,
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();

    expect(copyRequests, <int>[0]);
  });

  testWidgets('desktop command-v pastes copied clip at the playhead', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip(row: 1, rowId: 2)];
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Track 1', iconId: 0),
      TimelineRow(rowId: 2, name: 'Track 2', iconId: 0),
    ];
    final pasteRequests = <MapEntry<int, double>>[];
    final clock = ValueNotifier<Duration>(const Duration(milliseconds: 1234));

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        rowsOverride: rows,
        selectedClipIndex: 0,
        selectedClipIndices: const <int>[0],
        hasCopiedClip: true,
        transportClockListenable: clock,
        onMoveClipCommit: (_, __, ___) async {},
        onPasteClipAt: (row, timeMs) async {
          pasteRequests.add(MapEntry<int, double>(row, timeMs));
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();

    // Preserve the exact playhead position being exercised by this test.
    await tester.tapAt(_magnetButtonCenter(tester));
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();

    expect(pasteRequests, hasLength(1));
    expect(pasteRequests.single.key, 1);
    expect(pasteRequests.single.value, 1234.0);
  });

  testWidgets('desktop command-v prefers the last empty timeline click', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final pasteRequests = <MapEntry<int, double>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        hasCopiedClip: true,
        onClearCopiedClip: () {},
        onMoveClipCommit: (_, __, ___) async {},
        onPasteClipAt: (row, timeMs) async {
          pasteRequests.add(MapEntry<int, double>(row, timeMs));
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();

    // Preserve the exact empty-lane click position being exercised here.
    await tester.tapAt(_magnetButtonCenter(tester));
    await tester.pumpAndSettle();

    final timelineTopLeft = tester.getTopLeft(find.byType(AudioCanvasTimeline));
    await tester.tapAt(
      timelineTopLeft + const Offset(_kHeaderWidth + 560.0, _kRulerHeight + 40),
    );
    await tester.pump();

    final popupRect = tester.getRect(
      find.byKey(const ValueKey('timeline_paste_popup')),
    );
    expect(popupRect.width, 79.0);
    expect(popupRect.height, 36.0);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();

    expect(pasteRequests, hasLength(1));
    expect(pasteRequests.single.key, 0);
    expect(pasteRequests.single.value, 2400.0);
  });

  testWidgets('desktop paste popup appears on pointer down', (tester) async {
    final clips = <AudioTrack>[await _buildClip()];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        hasCopiedClip: true,
        onClearCopiedClip: () {},
        onMoveClipCommit: (_, __, ___) async {},
        onPasteClipAt: (_, __) async => true,
      ),
    );
    await tester.pumpAndSettle();

    final timelineTopLeft = tester.getTopLeft(find.byType(AudioCanvasTimeline));
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await gesture.down(
      timelineTopLeft + const Offset(_kHeaderWidth + 560.0, _kRulerHeight + 40),
    );
    await tester.pump();

    final popupRect = tester.getRect(
      find.byKey(const ValueKey('timeline_paste_popup')),
    );
    expect(popupRect.top, greaterThanOrEqualTo(0.0));
    expect(popupRect.height, 36.0);

    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('desktop command-b step duplicates the selected clip', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip(row: 1, rowId: 2)];
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Track 1', iconId: 0),
      TimelineRow(rowId: 2, name: 'Track 2', iconId: 0),
    ];
    final duplicateRequests = <MapEntry<List<int>, double>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        rowsOverride: rows,
        selectedClipIndex: 0,
        selectedClipIndices: const <int>[0],
        onMoveClipCommit: (_, __, ___) async {},
        onStepDuplicateClips: (clipIndices, pasteStartMs) async {
          duplicateRequests.add(
            MapEntry<List<int>, double>(
              clipIndices.toList(growable: false),
              pasteStartMs,
            ),
          );
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();

    expect(duplicateRequests, hasLength(1));
    expect(duplicateRequests.single.key, <int>[0]);
    expect(duplicateRequests.single.value, 2000.0);
  });

  testWidgets('holding desktop command-b keeps step duplicating forward', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final duplicateRequests = <double>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        selectedClipIndex: 0,
        selectedClipIndices: const <int>[0],
        onMoveClipCommit: (_, __, ___) async {},
        onStepDuplicateClips: (_, pasteStartMs) async {
          duplicateRequests.add(pasteStartMs);
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();

    expect(duplicateRequests, <double>[2000.0, 4000.0, 6000.0]);
  });

  testWidgets('desktop command-b step duplicates a selected clip group', (
    tester,
  ) async {
    final clips = <AudioTrack>[
      await _buildClip(row: 0, rowId: 1),
      await _buildClip(row: 1, rowId: 2),
    ];
    clips[1].offset = 750.0;
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Track 1', iconId: 0),
      TimelineRow(rowId: 2, name: 'Track 2', iconId: 0),
    ];
    final duplicateRequests = <MapEntry<List<int>, double>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        rowsOverride: rows,
        selectedClipIndex: 1,
        selectedClipIndices: const <int>[0, 1],
        onMoveClipCommit: (_, __, ___) async {},
        onStepDuplicateClips: (clipIndices, pasteStartMs) async {
          duplicateRequests.add(
            MapEntry<List<int>, double>(
              clipIndices.toList(growable: false),
              pasteStartMs,
            ),
          );
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();

    // This test validates group spacing rather than snap quantization.
    await tester.tapAt(_magnetButtonCenter(tester));
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();

    expect(duplicateRequests, hasLength(1));
    expect(duplicateRequests.single.key, <int>[0, 1]);
    expect(duplicateRequests.single.value, 2750.0);
  });

  testWidgets('desktop alt right-hold starts clip loop preview from pointer', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final starts = <double>[];
    final seeks = <double>[];
    var stops = 0;
    final deletes = <int>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, __, ___) async {},
        onDeleteClip: (clipIndex) async {
          deletes.add(clipIndex);
        },
        onStartClipLoopPreview: (clipIndex, startMs) async {
          expect(clipIndex, 0);
          starts.add(startMs);
        },
        onSeekClipLoopPreview: (clipIndex, startMs) async {
          expect(clipIndex, 0);
          seeks.add(startMs);
        },
        onStopClipLoopPreview: () async {
          stops += 1;
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    final center = _clipCenter(tester);
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.down(center);
    await tester.pump();
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    await gesture.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();

    expect(deletes, isEmpty);
    expect(starts, hasLength(1));
    expect(starts.single, closeTo(1000.0, 1.0));
    expect(seeks, isNotEmpty);
    expect(stops, 1);
  });

  testWidgets('trim handles require selection before trim begins', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final trimCommits = <Map<String, double?>>[];
    final selectionSnapshots = <List<int>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, __, ___) async {},
        onTrimClipCommit:
            (_, newTrimStartMs, newTrimEndMs, __, ___, ____, {newStartMs}) {
              trimCommits.add(<String, double?>{
                'newTrimStartMs': newTrimStartMs,
                'newTrimEndMs': newTrimEndMs,
                'newStartMs': newStartMs,
              });
            },
        onSelectionChanged: (selectedClipIndices, _, __) {
          selectionSnapshots.add(selectedClipIndices.toList(growable: false));
        },
      ),
    );
    await tester.pumpAndSettle();

    final initialHandle = _clipLeftHandle(tester);
    await tester.dragFrom(initialHandle, const Offset(0, 30));
    await tester.pumpAndSettle();

    expect(trimCommits, isEmpty);
    expect(
      selectionSnapshots.where((snapshot) => snapshot.isNotEmpty),
      isEmpty,
    );

    await tester.tapAt(_clipCenter(tester));
    await tester.pumpAndSettle();

    expect(selectionSnapshots, isNotEmpty);
    expect(selectionSnapshots.last, <int>[0]);

    final selectedHandle = _clipLeftHandle(tester);
    await tester.dragFrom(selectedHandle, const Offset(80, 0));
    await tester.pumpAndSettle();

    expect(trimCommits, hasLength(1));
  });

  testWidgets(
    'desktop group trim applies the same edge drag to every selected clip',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final clips = <AudioTrack>[
          await _buildClip(engineClipId: 1),
          await _buildClip(engineClipId: 2),
        ];
        clips[1].offset = 2200.0;
        final trimCommits = <int>[];
        final moveCommits = <int>[];

        await tester.pumpWidget(
          _buildHarness(
            clips: clips,
            selectedClipIndex: 0,
            selectedClipIndices: const <int>[0, 1],
            onMoveClipCommit: (clipIndex, _, __) async {
              moveCommits.add(clipIndex);
            },
            onTrimClipCommit:
                (
                  clipIndex,
                  newTrimStartMs,
                  newTrimEndMs,
                  oldTrimStartMs,
                  oldTrimEndMs,
                  originalStartMs, {
                  newStartMs,
                }) {
                  trimCommits.add(clipIndex);
                },
          ),
        );
        await tester.pumpAndSettle();

        final clipWidthPx = _kClipDurationMs * _kInitialPixelsPerMs;
        final clip1LeftHandle =
            _clipCenter(tester) +
            Offset(
              -clipWidthPx - _kTrimHandleGapPx - (_kTrimHandleWidthPx / 2.0),
              0,
            );
        await tester.dragFrom(clip1LeftHandle, const Offset(80, 0));
        await tester.pumpAndSettle();

        expect(trimCommits.toSet(), <int>{
          0,
          1,
        }, reason: 'trim=$trimCommits move=$moveCommits');
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('tiny selected clips drag from the body instead of arming trim', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip(durationMs: 60)];
    final moveCommits = <double>[];
    final trimCommits = <Map<String, double?>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, newStartMs, __) async {
          moveCommits.add(newStartMs);
        },
        onTrimClipCommit:
            (_, newTrimStartMs, newTrimEndMs, __, ___, ____, {newStartMs}) {
              trimCommits.add(<String, double?>{
                'newTrimStartMs': newTrimStartMs,
                'newTrimEndMs': newTrimEndMs,
                'newStartMs': newStartMs,
              });
            },
      ),
    );
    await tester.pumpAndSettle();

    final clipCenter = _clipCenter(tester, clipDurationMs: 60.0);
    await tester.tapAt(clipCenter);
    await tester.pumpAndSettle();

    await tester.dragFrom(clipCenter, const Offset(80, 0));
    await tester.pumpAndSettle();

    expect(moveCommits, hasLength(1));
    expect(trimCommits, isEmpty);
  });

  testWidgets('pinch zoom does not commit a clip drag', (tester) async {
    final clips = <AudioTrack>[await _buildClip()];
    final moveCommits = <double>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, newStartMs, __) async {
          moveCommits.add(newStartMs);
        },
      ),
    );
    await tester.pumpAndSettle();

    final center = _clipCenter(tester);
    await tester.tapAt(center);
    await tester.pumpAndSettle();

    final first = await tester.startGesture(
      center + const Offset(-20, 0),
      pointer: 1,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();
    final second = await tester.startGesture(
      center + const Offset(20, 0),
      pointer: 2,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();

    await first.moveBy(const Offset(-70, 0));
    await second.moveBy(const Offset(10, 0));
    await tester.pump();

    await first.up();
    await second.up();
    await tester.pumpAndSettle();

    expect(moveCommits, isEmpty);
  });

  testWidgets('scale gesture reaches the shared deep zoom ceiling', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final controller = AudioCanvasTimelineController();
    final detailViewports = <WaveformDetailViewport>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        controller: controller,
        onMoveClipCommit: (_, __, ___) async {},
        onWaveformDetailViewportSettled: detailViewports.add,
      ),
    );
    await tester.pumpAndSettle();

    final center = _clipCenter(tester);
    final gesture = await tester.createGesture(
      pointer: 103,
      kind: PointerDeviceKind.trackpad,
    );
    await gesture.panZoomStart(center);
    await tester.pump();
    await gesture.panZoomUpdate(center, scale: 100.0);
    await tester.pump();
    await gesture.panZoomEnd();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 181));

    expect(controller.topControlsState.quantizeDivisionsPerBar, 512);
    expect(detailViewports.last.pixelsPerMs, 8.0);
  });

  testWidgets('pinch zoom does not leave an unselected clip selected', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final selectionSnapshots = <List<int>>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, __, ___) async {},
        onSelectionChanged: (selectedClipIndices, _, __) {
          selectionSnapshots.add(selectedClipIndices.toList(growable: false));
        },
      ),
    );
    await tester.pumpAndSettle();

    final center = _clipCenter(tester);
    final first = await tester.startGesture(
      center + const Offset(-20, 0),
      pointer: 1,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();
    final second = await tester.startGesture(
      center + const Offset(20, 0),
      pointer: 2,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();

    await first.moveBy(const Offset(-70, 0));
    await second.moveBy(const Offset(10, 0));
    await tester.pump();

    await first.up();
    await second.up();
    await tester.pumpAndSettle();

    if (selectionSnapshots.isNotEmpty) {
      expect(selectionSnapshots.last, isEmpty);
    }
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const ValueKey('selected_clip_popup')),
          )
          .opacity,
      0.0,
    );
  });

  testWidgets('effects panel preloads offstage before effects tab is shown', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];

    await tester.pumpWidget(
      _buildHarness(
        clips: clips,
        onMoveClipCommit: (_, __, ___) async {},
        rowEffects: const <String>['EQ', 'Delay', 'Reverb'],
      ),
    );
    await tester.pumpAndSettle();

    const headerTap = Offset(24, _kRulerHeight + 40.0);
    await tester.tapAt(headerTap);
    await tester.pumpAndSettle();

    expect(find.byType(RowEffectsPanel, skipOffstage: false), findsOneWidget);
    expect(find.byType(RowEffectsPanel), findsNothing);

    await tester.tap(find.text('Effects'));
    await tester.pumpAndSettle();

    expect(find.byType(RowEffectsPanel), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets(
    'effect parameter geometry admits an off-screen clip on the next scroll',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.iOS);
      try {
        final controller = AudioCanvasTimelineController();
        final rows = List<TimelineRow>.generate(
          8,
          (index) => TimelineRow(
            rowId: index + 1,
            name: 'Track ${index + 1}',
            iconId: 0,
          ),
        );
        final upperClip = await _buildClip(row: 0, rowId: 1, engineClipId: 1);

        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[upperClip],
            controller: controller,
            rowsOverride: rows,
            rowEffects: const <String>['EQ'],
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();

        controller.ensureRowExpanded(7, tab: 1);
        await tester.pumpAndSettle();

        final effectsPanel = tester.widget<RowEffectsPanel>(
          find.byType(RowEffectsPanel),
        );
        effectsPanel.onHeightChanged(800.0);
        await tester.pumpAndSettle();

        final verticalController = _timelineVerticalScrollController(tester);
        verticalController.jumpTo(verticalController.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(_paintedTimelineClipIndices(tester), isNot(contains(0)));
        final painterWithoutClipZero = _timelineClipPainter(tester);

        effectsPanel.onHeightChanged(240.0);
        await tester.pumpAndSettle();

        expect(
          _paintedTimelineVerticalScrollOffset(tester),
          closeTo(verticalController.offset, 0.01),
        );

        final stableOffset = verticalController.offset;
        effectsPanel.onHeightChanged(240.0);
        await tester.pumpAndSettle();
        expect(verticalController.offset, stableOffset);

        verticalController.jumpTo(0.0);
        await tester.pumpAndSettle();
        expect(_paintedTimelineClipIndices(tester), contains(0));
        final painterWithClipZero = _timelineClipPainter(tester);
        expect(
          painterWithClipZero.shouldRepaint(painterWithoutClipZero),
          isTrue,
          reason: 'clip index 0 entering the viewport must invalidate paint',
        );
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets('tablet effects tab shows horizontal device chain controls', (
    tester,
  ) async {
    final controller = AudioCanvasTimelineController();
    final selectedEffects = <MapEntry<int, int>>[];
    final bypassRequests = <String>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: <AudioTrack>[await _buildClip()],
        controller: controller,
        useTabletDawLayout: true,
        rowEffects: const <String>['EQ', 'Delay', 'Reverb'],
        onRowEffectSelected: (row, effectIndex) {
          selectedEffects.add(MapEntry<int, int>(row, effectIndex));
        },
        onSetRowEffectBypassed: (row, effectIndex, bypass) async {
          bypassRequests.add('$row:$effectIndex:$bypass');
        },
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    controller.ensureRowExpanded(0, tab: 1);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('device_add_effect')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('device_effect_bypass_0_1')),
      findsOneWidget,
    );

    await tester.tap(find.text('Delay'));
    await tester.pumpAndSettle();
    expect(
      selectedEffects.map((entry) => '${entry.key}:${entry.value}').toList(),
      <String>['0:1'],
    );

    await tester.tap(find.byKey(const ValueKey('device_effect_bypass_0_1')));
    await tester.pumpAndSettle();
    expect(bypassRequests, <String>['0:1:true']);
  });

  testWidgets('row effects menu exposes copy, paste, and clear actions', (
    tester,
  ) async {
    bool copied = false;
    int? pastedRow;
    int? clearedRow;

    await tester.pumpWidget(
      _buildHarness(
        clips: <AudioTrack>[await _buildClip()],
        onMoveClipCommit: (_, __, ___) async {},
        rowEffects: const <String>['EQ'],
        onCopyRowEffects: () {
          copied = true;
        },
        onPasteRowEffects: (row) async {
          pastedRow = row;
        },
        onClearRowEffects: (row) async {
          clearedRow = row;
        },
        hasCopiedRowEffects: true,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(24, _kRulerHeight + 40.0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Effects'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('row_effects_menu_0')));
    await tester.pumpAndSettle();

    final panelFinder = find.byKey(const ValueKey('row_effects_menu_panel_0'));
    expect(panelFinder, findsOneWidget);
    expect(
      find.descendant(of: panelFinder, matching: find.text('Copy effects')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panelFinder, matching: find.text('Paste effects')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panelFinder, matching: find.text('Clear effects')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('row_effects_menu_action_0_copy')),
    );
    await tester.pumpAndSettle();
    expect(copied, isTrue);

    await tester.tap(find.byKey(const ValueKey('row_effects_menu_0')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('row_effects_menu_action_0_paste')),
    );
    await tester.pumpAndSettle();
    expect(pastedRow, 0);

    await tester.tap(find.byKey(const ValueKey('row_effects_menu_0')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('row_effects_menu_action_0_clear')),
    );
    await tester.pumpAndSettle();
    expect(clearedRow, 0);
  });

  testWidgets(
    'group effects menu paste and clear target the group header bus',
    (tester) async {
      final rows = <TimelineRow>[
        TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
        TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
        TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
      ];
      final groups = <TrackGroup>[
        const TrackGroup(
          id: 'band',
          name: 'Band',
          rowIds: <int>[1, 2],
          collapsed: true,
        ),
      ];
      final pastedRows = <int>[];
      final clearedRows = <int>[];

      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          rowsOverride: rows,
          trackGroupsOverride: groups,
          onMoveClipCommit: (_, __, ___) async {},
          rowEffects: const <String>['EQ'],
          onPasteRowEffects: (row) async {
            pastedRows.add(row);
          },
          onClearRowEffects: (row) async {
            clearedRows.add(row);
          },
          hasCopiedRowEffects: true,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(24, _kRulerHeight + 40.0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Effects'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('row_effects_menu_0')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('row_effects_menu_action_0_paste')),
      );
      await tester.pumpAndSettle();
      expect(pastedRows, <int>[0]);

      await tester.tap(find.byKey(const ValueKey('row_effects_menu_0')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('row_effects_menu_action_0_clear')),
      );
      await tester.pumpAndSettle();
      expect(clearedRows, <int>[0]);
    },
  );

  testWidgets('group header effect actions target the group header bus', (
    tester,
  ) async {
    final controller = AudioCanvasTimelineController();
    final rows = <TimelineRow>[
      TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
      TimelineRow(rowId: 3, name: 'Vocal', iconId: 0),
    ];
    final groups = <TrackGroup>[
      const TrackGroup(id: 'band', name: 'Band', rowIds: <int>[1, 2]),
    ];
    final insertRequests = <String>[];
    final bypassRequests = <String>[];

    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        controller: controller,
        rowsOverride: rows,
        trackGroupsOverride: groups,
        useTabletDawLayout: true,
        onMoveClipCommit: (_, __, ___) async {},
        rowEffects: const <String>['EQ'],
        onInsertRowEffect: (row, pathOrName) async {
          insertRequests.add('$row:$pathOrName');
        },
        onSetRowEffectBypassed: (row, effectIndex, bypass) async {
          bypassRequests.add('$row:$effectIndex:$bypass');
        },
      ),
    );
    await tester.pumpAndSettle();

    controller.ensureRowExpanded(0, tab: 1);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('device_effect_bypass_0_0')));
    await tester.pumpAndSettle();
    expect(bypassRequests, <String>['0:0:true']);

    await tester.tap(find.byKey(const ValueKey('device_add_effect')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EQ Parametric'));
    await tester.pumpAndSettle();

    expect(insertRequests, <String>['0:EQ Parametric']);
  });

  testWidgets('trim handle zone stays inert while clip is unselected', (
    tester,
  ) async {
    final clips = <AudioTrack>[await _buildClip()];
    final popupFinder = find.byKey(const ValueKey('selected_clip_popup'));

    await tester.pumpWidget(
      _buildHarness(clips: clips, onMoveClipCommit: (_, __, ___) async {}),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(_clipLeftHandle(tester));
    await tester.pump();

    expect(tester.widget<AnimatedOpacity>(popupFinder).opacity, 0.0);

    await gesture.up();
    await tester.pumpAndSettle();

    await tester.tapAt(_clipCenter(tester));
    await tester.pumpAndSettle();

    expect(tester.widget<AnimatedOpacity>(popupFinder).opacity, 1.0);
    expect(find.byIcon(Icons.copy), findsOneWidget);
  });

  testWidgets(
    'paint tool clip selection shows popup without waiting for tap up',
    (tester) async {
      final clips = <AudioTrack>[await _buildClip()];
      final popupFinder = find.byKey(const ValueKey('selected_clip_popup'));

      await tester.pumpWidget(
        _buildHarness(clips: clips, onMoveClipCommit: (_, __, ___) async {}),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.near_me_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('timeline_tool_menu_paint')));
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(
        _clipCenter(tester),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump();

      expect(tester.widget<AnimatedOpacity>(popupFinder).opacity, 1.0);
      expect(find.byIcon(Icons.copy), findsOneWidget);

      await gesture.up();
      await tester.pumpAndSettle();
    },
  );

  testWidgets('tool selector menu is wide enough for single-line labels', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.near_me_outlined));
    await tester.pumpAndSettle();

    final itemRect = tester.getRect(
      find.byKey(const ValueKey('timeline_tool_menu_paint')),
    );
    expect(itemRect.width, greaterThanOrEqualTo(176.0));
    final paintText = tester.widget<Text>(find.text('Paint').last);
    expect(paintText.maxLines, 1);
    expect(paintText.overflow, TextOverflow.ellipsis);
  });

  testWidgets('tool selector toggles foreground grid rendering', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.near_me_outlined));
    await tester.pumpAndSettle();
    var gridItem = tester.widget<CheckedPopupMenuItem<Object>>(
      find.byKey(const ValueKey('timeline_foreground_grid_toggle')),
    );
    expect(gridItem.checked, isTrue);

    await tester.tap(
      find.byKey(const ValueKey('timeline_foreground_grid_toggle')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.near_me_outlined));
    await tester.pumpAndSettle();
    gridItem = tester.widget<CheckedPopupMenuItem<Object>>(
      find.byKey(const ValueKey('timeline_foreground_grid_toggle')),
    );
    expect(gridItem.checked, isFalse);
  });

  testWidgets('number keys select timeline tools in toolbar order', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(_laneCenter(tester));
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('timeline_active_tool_stretch')),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('timeline_active_tool_paint')),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('timeline_active_tool_cut')),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('timeline_active_tool_delete')),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('timeline_active_tool_pencil')),
      findsOneWidget,
    );
  });

  testWidgets('quantize menu exposes fixed 1/32 in a readable glass menu', (
    tester,
  ) async {
    final controller = AudioCanvasTimelineController();
    await tester.pumpWidget(
      _buildHarness(
        clips: const <AudioTrack>[],
        controller: controller,
        onMoveClipCommit: (_, __, ___) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPressAt(_magnetButtonCenter(tester));
    await tester.pumpAndSettle();

    final fixedThirtySecond = find.byKey(
      const ValueKey('timeline_quantize_menu_32'),
    );
    final itemRect = tester.getRect(fixedThirtySecond);
    expect(itemRect.width, inInclusiveRange(96.0, 119.0));
    expect(itemRect.height, greaterThanOrEqualTo(44));

    await tester.tap(fixedThirtySecond);
    await tester.pumpAndSettle();

    expect(controller.topControlsState.gridMode, TimelineGridMode.fixed);
    expect(controller.topControlsState.quantizeDivisionsPerBar, 32);
  });

  testWidgets(
    'rail quantize menu keeps Auto on one line and preserves selection',
    (tester) async {
      final controller = AudioCanvasTimelineController();
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          controller: controller,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      final menu = controller.showQuantizeMenu(
        anchorRect: const Rect.fromLTWH(200, 72, 72, 46),
      );
      await tester.pumpAndSettle();

      final auto = find.byKey(const ValueKey('timeline_quantize_menu_auto'));
      expect(tester.getSize(auto).width, inInclusiveRange(96.0, 119.0));
      final label = find.descendant(of: auto, matching: find.text('Auto'));
      expect(tester.getSize(label).height, lessThan(30));
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('timeline_quantize_menu_32')));
      await tester.pumpAndSettle();
      await menu;
      expect(controller.topControlsState.gridMode, TimelineGridMode.fixed);
      expect(controller.topControlsState.quantizeDivisionsPerBar, 32);
    },
  );

  testWidgets('grid menu grows for large text and Escape preserves the grid', (
    tester,
  ) async {
    final controller = AudioCanvasTimelineController();
    final harness = _buildHarness(
      clips: const <AudioTrack>[],
      controller: controller,
      onMoveClipCommit: (_, __, ___) async {},
    ) as MaterialApp;
    await tester.pumpWidget(
      MaterialApp(
        home: harness.home,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(2),
            disableAnimations: true,
            highContrast: true,
          ),
          child: child!,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final before = controller.topControlsState;
    final menu = controller.showQuantizeMenu(
      anchorRect: const Rect.fromLTWH(200, 72, 72, 46),
    );
    await tester.pumpAndSettle();

    final auto = find.byKey(const ValueKey('timeline_quantize_menu_auto'));
    final label = find.descendant(of: auto, matching: find.text('Auto'));
    expect(tester.getSize(auto).width, greaterThan(119));
    expect(tester.getSize(auto).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(label).height, lessThan(50));
    expect(tester.takeException(), isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await menu;
    expect(auto, findsNothing);
    expect(controller.topControlsState.gridMode, before.gridMode);
    expect(
      controller.topControlsState.quantizeDivisionsPerBar,
      before.quantizeDivisionsPerBar,
    );
  });

  for (final (platform, tablet) in [
    (TargetPlatform.android, false),
    (TargetPlatform.iOS, false),
    (TargetPlatform.iOS, true),
    (TargetPlatform.macOS, true),
    (TargetPlatform.windows, true),
  ]) {
    testWidgets('automation lane playhead aligns on $platform tablet=$tablet', (
      tester,
    ) async {
      _setTestTargetPlatform(platform);
      try {
        final controller = AudioCanvasTimelineController();
        final clock = ValueNotifier(const Duration(milliseconds: 1500));
        addTearDown(clock.dispose);
        final clips = <AudioTrack>[await _buildClip()];
        const targetId = 'fxid:test:mix';

        await tester.pumpWidget(
          _buildHarness(
            clips: clips,
            controller: controller,
            transportClockListenable: clock,
            useTabletDawLayout: tablet,
            onMoveClipCommit: (_, __, ___) async {},
            automationTargets: const <Map<String, dynamic>>[
              <String, dynamic>{
                'id': targetId,
                'label': 'Mix',
                'fullLabel': 'Delay Mix',
                'paramId': 'mix',
                'min': 0.0,
                'max': 1.0,
                'isVolume': false,
                'isOrphan': false,
              },
            ],
            initialSelectedAutomationTargetId: targetId,
          ),
        );
        await tester.pumpAndSettle();

        controller.ensureRowExpanded(0, tab: 2);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('automation_panel')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('automation_panel_title')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('automation_panel_subtitle')),
          findsOneWidget,
        );
        expect(find.text('Delay Mix'), findsWidgets);
        final playhead = find.byKey(const ValueKey('automation_lane_playhead'));
        expect(playhead, findsOneWidget);
        expect(
          find.ancestor(
            of: playhead,
            matching: find.byKey(const ValueKey('automation_panel')),
          ),
          findsOneWidget,
        );
        expect(tester.getSize(playhead).height, greaterThan(0));
        for (final timeMs in [1500, 2000]) {
          clock.value = Duration(milliseconds: timeMs);
          await tester.pump();
          final position = tester.widget<Positioned>(playhead);
          final dynamic painter = _timelineForegroundPainter(tester);
          expect(
            position.left! + EditorTimelineStyle.playheadWidth / 2,
            closeTo(painter.playheadPx as double, 0.01),
          );
        }

        expect(
          find.byKey(const ValueKey('automation_clip_hit_automation_fixture')),
          findsNothing,
        );

        await tester.tap(find.widgetWithText(EditorPanelAction, 'Copy'));
        await tester.pumpAndSettle();
        expect(find.byType(AppSnackBarContent), findsOneWidget);
        expect(find.text('Copied all automation points'), findsOneWidget);
        expect(
          tester.widget<SnackBar>(find.byType(SnackBar)).duration,
          const Duration(milliseconds: 1200),
        );
        // Copy remains non-destructive and retains the active parameter.
        expect(find.text('Delay Mix'), findsWidgets);
        expect(clips, hasLength(1));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        _setTestTargetPlatform(null);
      }
    });
  }

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    for (final tab in [0, 2]) {
      testWidgets(
        'desktop automation graph pinch zooms on $platform tab=$tab',
        (tester) async {
          _setTestTargetPlatform(platform);
          try {
            final controller = AudioCanvasTimelineController();
            final clock = ValueNotifier(const Duration(milliseconds: 1500));
            addTearDown(clock.dispose);
            final clips = <AudioTrack>[await _buildClip()];
            await tester.pumpWidget(
              _buildHarness(
                clips: clips,
                controller: controller,
                transportClockListenable: clock,
                useTabletDawLayout: true,
                rowsOverride: _namedTrackRows(12),
                onMoveClipCommit: (_, __, ___) async {},
              ),
            );
            await tester.pumpAndSettle();
            controller.ensureRowExpanded(0, tab: tab);
            await tester.pumpAndSettle();

            final playhead = find.byKey(
              const ValueKey('automation_lane_playhead'),
            );
            expect(playhead, findsOneWidget);
            final graph = find
                .ancestor(of: playhead, matching: find.byType(Stack))
                .first;
            final center = tester.getCenter(graph);
            final dynamic before = _timelineForegroundPainter(tester);
            final beforeScale = before.pixelsPerMs as double;
            final focalPx = center.dx - tester.getTopLeft(graph).dx;
            final focalMs =
                (before.scrollOffsetMs as double) + focalPx / beforeScale;
            final gesture = await tester.createGesture(
              pointer: 103,
              kind: PointerDeviceKind.trackpad,
            );
            await gesture.panZoomStart(center);
            await tester.pump();
            await gesture.panZoomUpdate(center, scale: 1.25);
            await tester.pump();
            await gesture.panZoomUpdate(center, scale: 2.0);
            await tester.pump();
            await gesture.panZoomEnd();
            await tester.pumpAndSettle();

            final dynamic after = _timelineForegroundPainter(tester);
            expect(after.pixelsPerMs, closeTo(beforeScale * 2, 0.000001));
            expect(
              (after.scrollOffsetMs as double) +
                  focalPx / (after.pixelsPerMs as double),
              closeTo(focalMs, 0.000001),
            );
            for (final timeMs in [1500, 2000]) {
              clock.value = Duration(milliseconds: timeMs);
              await tester.pump();
              final dynamic painter = _timelineForegroundPainter(tester);
              final position = tester.widget<Positioned>(playhead);
              expect(
                position.left! + EditorTimelineStyle.playheadWidth / 2,
                closeTo(painter.playheadPx as double, 0.000001),
              );
              expect(
                tester.getSize(playhead).width,
                EditorTimelineStyle.playheadWidth,
              );
              final line = find.descendant(
                of: playhead,
                matching: find.byType(ColoredBox),
              );
              expect(
                tester.widget<ColoredBox>(line).color,
                EditorTimelineStyle.playhead,
              );
            }
            final header = find.byKey(
              const ValueKey('timeline_tablet_row_header_0'),
            );
            final topBefore = tester.getTopLeft(header).dy;
            await _sendTrackpadPanZoomUpdate(
              tester,
              position: tester.getCenter(graph),
              panDelta: const Offset(0, -60),
            );
            await tester.pumpAndSettle();
            expect(tester.getTopLeft(header).dy, lessThan(topBefore - 20));

            final topAfterPan = tester.getTopLeft(header).dy;
            await tester.sendEventToBinding(
              PointerScrollEvent(
                position: tester.getCenter(graph),
                scrollDelta: const Offset(0, 40),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.getTopLeft(header).dy, lessThan(topAfterPan));
            final dynamic afterScroll = _timelineForegroundPainter(tester);
            expect(afterScroll.pixelsPerMs, after.pixelsPerMs);
            expect(afterScroll.scrollOffsetMs, after.scrollOffsetMs);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            _setTestTargetPlatform(null);
          }
        },
      );
    }
  }

  testWidgets('desktop panByMs scrolls the timeline view', (tester) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final controller = AudioCanvasTimelineController();
      final clips = <AudioTrack>[await _buildClip()];
      var scrollEvents = 0;
      await tester.pumpWidget(
        _buildHarness(
          controller: controller,
          clips: clips,
          onMoveClipCommit: (_, __, ___) async {},
          onTutorialTimelineScrolled: () => scrollEvents++,
        ),
      );
      await tester.pumpAndSettle();

      final thumbLeftBefore = controller.horizontalScrollbarState.thumbLeft;
      controller.panByMs(2000);
      await tester.pump();

      expect(scrollEvents, greaterThan(0));
      expect(
        controller.horizontalScrollbarState.thumbLeft,
        greaterThan(thumbLeftBefore),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('desktop panByMs clamps extreme negative scroll', (tester) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final controller = AudioCanvasTimelineController();
      final clips = <AudioTrack>[await _buildClip()];
      await tester.pumpWidget(
        _buildHarness(
          controller: controller,
          clips: clips,
          onMoveClipCommit: (_, __, ___) async {},
        ),
      );
      await tester.pumpAndSettle();

      controller.panByMs(-1000000);
      await tester.pump();
      final thumbLeftAtMin = controller.horizontalScrollbarState.thumbLeft;
      expect(thumbLeftAtMin.isFinite, isTrue);

      controller.panByMs(-1000000);
      await tester.pump();
      expect(
        controller.horizontalScrollbarState.thumbLeft,
        closeTo(thumbLeftAtMin, 0.5),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets(
    'clip previews retain original waveform and MIDI colors in both selection states',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final audio = await _buildClip();
        final midi = await _buildMidiClip(row: 1, rowId: 2);
        final notes = midi.midiNotes;
        for (final selected in [-1, 1]) {
          Widget harness() => _buildHarness(
            clips: [audio, midi],
            rowsOverride: _namedTrackRows(2),
            selectedClipIndex: selected,
            selectedClipIndices: selected < 0 ? const [] : [selected],
            onMoveClipCommit: (_, __, ___) async {},
          );
          midi.midiNotes = notes;
          await tester.pumpWidget(harness());
          await tester.pumpAndSettle();
          final dynamic painter = _timelineForegroundPainter(tester);
          final scale = painter.pixelsPerMs as double;
          final offset = painter.scrollOffsetMs as double;
          final rowHeight = painter.rowHeight as double;
          final layouts = painter.visibleRowLayouts as List;
          // Sample inside the preview, away from the overlaid beat grid lines.
          final x = ((975 - offset) * scale).floor();
          final clipHeight = EditorTimelineStyle.clipHeight(rowHeight);
          final audioY =
              ((layouts[0] as dynamic).top as double) + 2 + clipHeight / 2;
          final noteY =
              ((layouts[1] as dynamic).top as double) +
              2 +
              clipHeight / 2 -
              1.5;
          // Check the original waveform color at retina resolution.
          final painted = await _renderTimelineForeground(
            tester,
            rasterScale: 2,
          );
          final audioPixels = [
            for (var dx = -2; dx <= 2; dx++)
              painted.pixelAt(x * 2 + dx, (audioY * 2).floor()),
          ];
          // The half-pixel strokes leave a gap at retina resolution;
          // sample that gap at the same height (the clip fill varies vertically).
          final waveBackground = audioPixels.reduce(
            (a, b) => a[0] < b[0] ? a : b,
          );
          final expectedWave = Color.alphaBlend(
            EditorTimelineStyle.waveform,
            Color.fromARGB(
              waveBackground[3],
              waveBackground[0],
              waveBackground[1],
              waveBackground[2],
            ),
          ).toARGB32();
          expect(
            audioPixels.any(
              (pixel) => List.generate(3, (channel) {
                final expectedChannel =
                    (expectedWave >> (16 - 8 * channel)) & 255;
                return (pixel[channel] - expectedChannel).abs() <= 5;
              }).every((matches) => matches),
            ),
            isTrue,
          );
          final notePixel = painted.pixelAt(x * 2, (noteY * 2).floor());
          midi.midiNotes = [];
          await tester.pumpWidget(harness());
          await tester.pumpAndSettle();
          final background = (await _renderTimelineForeground(
            tester,
            rasterScale: 2,
          )).pixelAt(x * 2, (noteY * 2).floor());
          final expected = Color.alphaBlend(
            EditorTimelineStyle.midiNoteColor(0.9),
            Color.fromARGB(
              background[3],
              background[0],
              background[1],
              background[2],
            ),
          ).toARGB32();
          for (var channel = 0; channel < 3; channel++) {
            final expectedChannel = (expected >> (16 - 8 * channel)) & 255;
            // Foreground grid lines add a subtle white pass over the note.
            expect(notePixel[channel], closeTo(expectedChannel, 5));
          }
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets(
    'live recording waveform paints above overlapping clips and stays row-scoped',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final clock = ValueNotifier<Duration>(
          const Duration(milliseconds: 1500),
        );
        final clips = <AudioTrack>[
          await _buildClip(engineClipId: 1),
          await _buildClip(engineClipId: 2),
          await _buildClip(row: 1, rowId: 2, engineClipId: 3),
        ];
        final rows = _namedTrackRows(2);
        final peaks = List<double>.filled(32, 0.35);

        Widget harness({required bool recording, int selectedClip = 0}) {
          return _buildHarness(
            clips: clips,
            clipVisualRevision: 0,
            getPeaksOverride: (_) => peaks,
            rowsOverride: rows,
            onMoveClipCommit: (_, __, ___) async {},
            transportClockListenable: clock,
            selectedClipIndex: selectedClip,
            selectedClipIndices: <int>[selectedClip],
            isRecording: recording,
            recordingRowIndex: 0,
            recordingStartMs: 500.0,
            recordingPeaks: const <double>[1.0, 1.0],
            recordingPeakTimesMs: const <double>[0.0, 1000.0],
          );
        }

        await tester.pumpWidget(harness(recording: false));
        await tester.pumpAndSettle();
        final withoutRecording = await _renderTimelineForeground(tester);
        final dynamic baselinePainter = _timelineForegroundPainter(tester);
        final pixelsPerMs = baselinePainter.pixelsPerMs as double;
        final scrollOffsetMs = baselinePainter.scrollOffsetMs as double;
        final rowHeight = baselinePainter.rowHeight as double;
        final overlapX = ((1250.0 - scrollOffsetMs) * pixelsPerMs).round();
        final beforeRecordingX = ((250.0 - scrollOffsetMs) * pixelsPerMs)
            .round();
        final rowZeroY = (rowHeight / 2.0).round();
        final rowOneY = (rowHeight * 1.5).round();

        await tester.pumpWidget(harness(recording: true));
        await tester.pumpAndSettle();
        final recordingAboveFirstSelection = await _renderTimelineForeground(
          tester,
        );

        final baselineOverlap = withoutRecording.pixelAt(overlapX, rowZeroY);
        final liveOverlap = recordingAboveFirstSelection.pixelAt(
          overlapX,
          rowZeroY,
        );
        // White clip waveforms must still yield to the red live recording.
        expect(liveOverlap, isNot(baselineOverlap));
        expect(liveOverlap[0], greaterThan(liveOverlap[1] + 80));
        expect(liveOverlap[0], greaterThan(liveOverlap[2] + 80));
        expect(
          recordingAboveFirstSelection.pixelAt(beforeRecordingX, rowZeroY),
          withoutRecording.pixelAt(beforeRecordingX, rowZeroY),
        );
        expect(
          recordingAboveFirstSelection.pixelAt(overlapX, rowOneY),
          withoutRecording.pixelAt(overlapX, rowOneY),
        );

        await tester.pumpWidget(harness(recording: true, selectedClip: 1));
        await tester.pumpAndSettle();
        final recordingAboveSecondSelection = await _renderTimelineForeground(
          tester,
        );
        final reorderedOverlap = recordingAboveSecondSelection.pixelAt(
          overlapX,
          rowZeroY,
        );
        expect(reorderedOverlap[0], greaterThan(reorderedOverlap[1] + 80));
        expect(reorderedOverlap[0], greaterThan(reorderedOverlap[2] + 80));

        clock.dispose();
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets(
    'recording preview skips stopped empty invalid and folded-away rows',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final clock = ValueNotifier<Duration>(
          const Duration(milliseconds: 1500),
        );
        final rows = _namedTrackRows(2);

        Future<_TimelinePaintSnapshot> render({
          required bool isRecording,
          required int? recordingRow,
          required List<double> peaks,
          double recordingStartMs = 500.0,
          List<TimelineRow>? rowFixtures,
          List<TrackGroup>? groups,
        }) async {
          await tester.pumpWidget(
            _buildHarness(
              clips: const <AudioTrack>[],
              rowsOverride: rowFixtures ?? rows,
              trackGroupsOverride: groups,
              onMoveClipCommit: (_, __, ___) async {},
              transportClockListenable: clock,
              isRecording: isRecording,
              recordingRowIndex: recordingRow,
              recordingStartMs: recordingStartMs,
              recordingPeaks: peaks,
              recordingPeakTimesMs: peaks.isEmpty
                  ? const <double>[]
                  : const <double>[0.0, 1000.0],
            ),
          );
          await tester.pumpAndSettle();
          return _renderTimelineForeground(tester);
        }

        final baseline = await render(
          isRecording: false,
          recordingRow: 0,
          peaks: const <double>[1.0, 1.0],
        );
        final stopped = await render(
          isRecording: false,
          recordingRow: 0,
          peaks: const <double>[1.0, 1.0],
        );
        final empty = await render(
          isRecording: true,
          recordingRow: 0,
          peaks: const <double>[],
        );
        final invalid = await render(
          isRecording: true,
          recordingRow: 20,
          peaks: const <double>[1.0, 1.0],
        );
        final nonPositiveDuration = await render(
          isRecording: true,
          recordingRow: 0,
          recordingStartMs: 1500.0,
          peaks: const <double>[1.0, 1.0],
        );
        expect(stopped.rgbaBytes, orderedEquals(baseline.rgbaBytes));
        expect(empty.rgbaBytes, orderedEquals(baseline.rgbaBytes));
        expect(invalid.rgbaBytes, orderedEquals(baseline.rgbaBytes));
        expect(
          nonPositiveDuration.rgbaBytes,
          orderedEquals(baseline.rgbaBytes),
        );

        final groupedRows = <TimelineRow>[
          TimelineRow(rowId: 1, name: 'Drums', iconId: 0, groupId: 'band'),
          TimelineRow(rowId: 2, name: 'Bass', iconId: 0, groupId: 'band'),
        ];
        const collapsedGroup = <TrackGroup>[
          TrackGroup(
            id: 'band',
            name: 'Band',
            rowIds: <int>[1, 2],
            collapsed: true,
          ),
        ];
        final foldedBaseline = await render(
          isRecording: false,
          recordingRow: 1,
          peaks: const <double>[1.0, 1.0],
          rowFixtures: groupedRows,
          groups: collapsedGroup,
        );
        final foldedRecording = await render(
          isRecording: true,
          recordingRow: 1,
          peaks: const <double>[1.0, 1.0],
          rowFixtures: groupedRows,
          groups: collapsedGroup,
        );
        expect(
          foldedRecording.rgbaBytes,
          orderedEquals(foldedBaseline.rgbaBytes),
        );

        clock.dispose();
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets(
    'a MIDI clip stays painted after its start scrolls off the left',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      final controller = AudioCanvasTimelineController();
      try {
        final clip = await _buildMidiClip(durationMs: 400);
        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[clip],
            controller: controller,
            onMoveClipCommit: (_, __, ___) async {},
            isRecording: true,
            selectedClipIndex: -1,
          ),
        );
        await tester.pumpAndSettle();

        clip.trimEnd = const Duration(milliseconds: 20000);
        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[clip],
            controller: controller,
            onMoveClipCommit: (_, __, ___) async {},
            isRecording: true,
            selectedClipIndex: -1,
          ),
        );
        await tester.pump();
        controller.panByMs(3000);
        await tester.pump();

        final painter = _timelineForegroundPainter(tester) as dynamic;
        expect(painter.scrollOffsetMs as double, greaterThan(1000));
        expect(_paintedTimelineClipIndices(tester), contains(0));

        final snapshot = await _renderTimelineForeground(tester);
        // Below the sticky name. The body stays the MIDI fill even though
        // the clip's left edge is off the left of the lane.
        final pixel = snapshot.pixelAt(24, 30);
        expect(pixel, <int>[106, 122, 137, 255]);
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets(
    'stacked MIDI clips stay visible and audio overlap still warns',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final audioUnder = await _buildClip(durationMs: 4000, engineClipId: 1);
        final audioOver = await _buildClip(durationMs: 2000, engineClipId: 2);
        audioOver.offset = 1000.0;
        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[audioUnder, audioOver],
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pump();
        final audio = await _renderTimelineForeground(tester);
        expect(audio.pixelAt(24, 30), <int>[192, 103, 103, 255]);

        final midiUnder = await _buildMidiClip(durationMs: 4000);
        final midiOver = await _buildMidiClip(durationMs: 2000);
        midiOver.offset = 1000.0;
        midiOver.engineClipId = 4;
        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[midiUnder, midiOver],
            onMoveClipCommit: (_, __, ___) async {},
            selectedClipIndex: 1,
          ),
        );
        await tester.pump();
        expect(_paintedTimelineClipIndices(tester), containsAll(<int>[0, 1]));
        final midi = await _renderTimelineForeground(tester);
        // The clip underneath still shows beside the one on top.
        expect(midi.pixelAt(24, 30), <int>[106, 122, 137, 255]);
        // The selected clip stays on top in its normal warm color, not the
        // red warning used for overlapping audio.
        final overlap = midi.pixelAt(150, 30);
        expect(overlap, isNot(<int>[192, 103, 103, 255]));
        expect(overlap[0] > overlap[1] && overlap[1] > overlap[2], isTrue);
        expect(overlap[1] - overlap[2], greaterThan(20));
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  int _pixelLuminance(List<int> pixel) => pixel[0] + pixel[1] + pixel[2];

  int _brightestLuminance(
    _TimelinePaintSnapshot snapshot,
    int x,
    int y,
  ) {
    var brightest = 0;
    for (var dx = -1; dx <= 1; dx++) {
      final sampleX = x + dx;
      if (sampleX < 0 || sampleX >= snapshot.width) continue;
      final luminance = _pixelLuminance(snapshot.pixelAt(sampleX, y));
      if (luminance > brightest) brightest = luminance;
    }
    return brightest;
  }

  testWidgets(
    'a stacked MIDI clip shows its edge without being selected',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final touchingUnder = await _buildMidiClip(durationMs: 2000);
        final touchingOver = await _buildMidiClip(durationMs: 2000);
        touchingOver.offset = 2000;
        touchingOver.engineClipId = 4;
        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[touchingUnder, touchingOver],
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pump();
        final touchingPainter = _timelineForegroundPainter(tester) as dynamic;
        final touchingPpm = touchingPainter.pixelsPerMs as double;
        final touchingScroll = touchingPainter.scrollOffsetMs as double;
        final touchingEdge =
            ((2000 - touchingScroll) * touchingPpm).round();
        final touching = await _renderTimelineForeground(tester);
        // Clips that only meet do not get the stack outline.
        expect(
          _brightestLuminance(touching, touchingEdge, 30),
          lessThan(520),
        );

        final under = await _buildMidiClip(durationMs: 4000);
        final over = await _buildMidiClip(durationMs: 2000);
        over.offset = 800;
        over.engineClipId = 5;
        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[under, over],
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pump();
        final painter = _timelineForegroundPainter(tester) as dynamic;
        final ppm = painter.pixelsPerMs as double;
        final scroll = painter.scrollOffsetMs as double;
        final edgeX = ((800 - scroll) * ppm).round();
        final midi = await _renderTimelineForeground(tester);
        final body = _pixelLuminance(midi.pixelAt(edgeX + 16, 30));
        expect(_brightestLuminance(midi, edgeX, 30), greaterThan(body + 80));
        // The clip underneath is still visible beside the one on top.
        expect(midi.pixelAt(24, 30), <int>[106, 122, 137, 255]);

        final covered = await _buildMidiClip(durationMs: 800);
        final cover = await _buildMidiClip(durationMs: 4000);
        covered.offset = 1000;
        covered.engineClipId = 8;
        cover.engineClipId = 9;
        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[covered, cover],
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pump();
        final coverPainter = _timelineForegroundPainter(tester) as dynamic;
        final coverPpm = coverPainter.pixelsPerMs as double;
        final coverScroll = coverPainter.scrollOffsetMs as double;
        final coveredEdge = ((1000 - coverScroll) * coverPpm).round();
        final coveredShot = await _renderTimelineForeground(tester);
        // The hidden clip's edge must not cut through the clip on top.
        expect(
          _brightestLuminance(coveredShot, coveredEdge, 30),
          lessThan(520),
        );
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  testWidgets(
    'a dragged MIDI clip keeps a visible edge over the clip below',
    (tester) async {
      _setTestTargetPlatform(TargetPlatform.macOS);
      try {
        final under = await _buildMidiClip(durationMs: 2000);
        final over = await _buildMidiClip(durationMs: 2000);
        over.offset = 2500;
        over.engineClipId = 6;
        await tester.pumpWidget(
          _buildHarness(
            clips: <AudioTrack>[under, over],
            onMoveClipCommit: (_, __, ___) async {},
          ),
        );
        await tester.pumpAndSettle();

        final timeline = tester.getTopLeft(find.byType(AudioCanvasTimeline));
        final painter = _timelineForegroundPainter(tester) as dynamic;
        final ppm = painter.pixelsPerMs as double;
        final scroll = painter.scrollOffsetMs as double;
        final rowHeight = painter.rowHeight as double;
        final press = timeline +
            Offset(
              _kHeaderWidth + ((2500 + 1000 - scroll) * ppm),
              _kRulerHeight + (rowHeight / 2.0),
            );
        final gesture = await tester.startGesture(
          press,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await gesture.moveBy(const Offset(-220, 0));
        await tester.pump();

        final dragging = _timelineForegroundPainter(tester) as dynamic;
        final dragStart = dragging.draggedClipStartMs as double?;
        expect(dragStart, isNotNull);
        expect(dragStart!, lessThan(2000));
        final edgeX = ((dragStart - (dragging.scrollOffsetMs as double)) *
                (dragging.pixelsPerMs as double))
            .round();
        final shot = await _renderTimelineForeground(tester);
        final bodyX = (edgeX + 16).clamp(0, shot.width - 1);
        final body = _pixelLuminance(shot.pixelAt(bodyX, 30));
        expect(_brightestLuminance(shot, edgeX, 30), greaterThan(body + 80));
        await gesture.up();
        await tester.pumpAndSettle();
      } finally {
        _setTestTargetPlatform(null);
      }
    },
  );

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final tablet in [false, true]) {
      for (final start in [true, false]) {
        testWidgets(
          'mobile loop edge accepts an outward drag from outside $platform tablet=$tablet start=$start',
          (tester) async {
            _setTestTargetPlatform(platform);
            try {
              final regions = <List<int>>[];
              await tester.pumpWidget(
                _buildHarness(
                  clips: const <AudioTrack>[],
                  useTabletDawLayout: tablet,
                  onMoveClipCommit: (_, __, ___) async {},
                  loopEnabled: true,
                  loopStartMs: 1000,
                  loopEndMs: 2500,
                  onLoopRegionChanged: (a, b) => regions.add([a, b]),
                ),
              );
              await tester.pumpAndSettle();
              final ruler = tester.getRect(
                find.byKey(const ValueKey('timeline_ruler_ticks')),
              );
              final region = tester.getRect(
                find.byKey(const ValueKey('timeline_loop_region')),
              );
              final x = start ? region.left - 20 : region.right + 20;
              final drag = await tester.startGesture(
                Offset(x, ruler.center.dy),
              );
              await drag.moveBy(Offset(start ? -30 : 30, 0));
              await tester.pump();
              await drag.moveBy(Offset(start ? -20 : 20, 0));
              await tester.pump();
              await drag.up();
              await tester.pumpAndSettle();
              expect(regions, isNotEmpty);
              expect(
                start ? regions.last[1] : regions.last[0],
                start ? 2500 : 1000,
              );
              expect(
                start ? regions.last[0] : regions.last[1],
                start ? lessThan(1000) : greaterThan(2500),
              );
              expect(tester.takeException(), isNull);
            } finally {
              _setTestTargetPlatform(null);
            }
          },
        );
      }
    }
  }

  testWidgets('desktop loop strip resizes an edge and moves the middle', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final regions = <List<int>>[];
      var scrubs = 0;
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          onMoveClipCommit: (_, __, ___) async {},
          loopEnabled: true,
          loopStartMs: 1000,
          loopEndMs: 5000,
          onLoopRegionChanged: (start, end) => regions.add(<int>[start, end]),
          onScrubRequested: (_) => scrubs++,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('timeline_loop_strip')), findsOneWidget);
      final strip = tester.getRect(
        find.byKey(const ValueKey('timeline_loop_strip')),
      );
      final before = tester.getRect(
        find.byKey(const ValueKey('timeline_loop_region')),
      );

      final edge = await tester.startGesture(
        Offset(strip.left + 100, strip.center.dy),
      );
      await tester.pump();
      await edge.moveBy(const Offset(100, 0));
      await tester.pump();
      await edge.up();
      await tester.pump();

      final afterEdge = tester.getRect(
        find.byKey(const ValueKey('timeline_loop_region')),
      );
      expect(afterEdge.left, closeTo(before.left + 100, 1));
      expect(afterEdge.right, closeTo(before.right, 1));
      expect(regions.last, <int>[2000, 5000]);
      expect(scrubs, 0);

      final moved = tester.getRect(
        find.byKey(const ValueKey('timeline_loop_region')),
      );
      final middle = await tester.startGesture(
        Offset(moved.center.dx, strip.center.dy),
      );
      await tester.pump();
      await middle.moveBy(const Offset(100, 0));
      await tester.pump();
      await middle.up();
      await tester.pump();

      final afterMove = tester.getRect(
        find.byKey(const ValueKey('timeline_loop_region')),
      );
      expect(afterMove.left, closeTo(moved.left + 100, 1));
      expect(afterMove.right, closeTo(moved.right + 100, 1));
      expect(regions.last, <int>[3000, 6000]);
      expect(scrubs, 0);

      final timeline = tester.getTopLeft(find.byType(AudioCanvasTimeline));
      await tester.dragFrom(
        timeline + const Offset(_kHeaderWidth + 200, 30),
        const Offset(40, 0),
      );
      await tester.pump();
      expect(scrubs, greaterThan(0));
      expect(
        tester
            .getRect(find.byKey(const ValueKey('timeline_loop_region')))
            .left,
        closeTo(afterMove.left, 1),
      );
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('a click on the empty loop strip removes the loop in place', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final toggles = <bool>[];
      final regions = <List<int>>[];
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          onMoveClipCommit: (_, __, ___) async {},
          loopEnabled: true,
          loopStartMs: 1000,
          loopEndMs: 5000,
          onLoopToggle: toggles.add,
          onLoopRegionChanged: (start, end) => regions.add(<int>[start, end]),
        ),
      );
      await tester.pumpAndSettle();

      final strip = tester.getRect(
        find.byKey(const ValueKey('timeline_loop_strip')),
      );
      final before = tester.getRect(
        find.byKey(const ValueKey('timeline_loop_region')),
      );
      final click = await tester.startGesture(
        Offset(strip.left + 24, strip.center.dy),
      );
      await tester.pump();

      final duringPress = tester.getRect(
        find.byKey(const ValueKey('timeline_loop_region')),
      );
      expect(duringPress.left, closeTo(before.left, 1));
      expect(duringPress.right, closeTo(before.right, 1));
      expect(regions, isEmpty);

      await click.up();
      await tester.pump();

      expect(find.byKey(const ValueKey('timeline_loop_region')), findsNothing);
      expect(toggles, <bool>[false]);
    } finally {
      _setTestTargetPlatform(null);
    }
  });

  testWidgets('a drag on the empty loop strip draws a new loop', (
    tester,
  ) async {
    _setTestTargetPlatform(TargetPlatform.macOS);
    try {
      final toggles = <bool>[];
      await tester.pumpWidget(
        _buildHarness(
          clips: const <AudioTrack>[],
          onMoveClipCommit: (_, __, ___) async {},
          loopEnabled: true,
          loopStartMs: 1000,
          loopEndMs: 5000,
          onLoopToggle: toggles.add,
        ),
      );
      await tester.pumpAndSettle();

      final strip = tester.getRect(
        find.byKey(const ValueKey('timeline_loop_strip')),
      );
      final before = tester.getRect(
        find.byKey(const ValueKey('timeline_loop_region')),
      );
      final drag = await tester.startGesture(
        Offset(strip.left + 24, strip.center.dy),
      );
      await tester.pump();
      expect(
        tester.getRect(find.byKey(const ValueKey('timeline_loop_region'))).left,
        closeTo(before.left, 1),
      );

      await drag.moveBy(const Offset(80, 0));
      await tester.pump();
      await drag.up();
      await tester.pump();

      final after = tester.getRect(
        find.byKey(const ValueKey('timeline_loop_region')),
      );
      expect(after.left, lessThan(before.left));
      expect(after.width, greaterThan(20));
      expect(toggles, isEmpty);
    } finally {
      _setTestTargetPlatform(null);
    }
  });
}
