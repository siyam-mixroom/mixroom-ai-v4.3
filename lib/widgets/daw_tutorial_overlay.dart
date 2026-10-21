import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../helpers/mix_change_highlighter.dart';
import 'editor_popup_ui.dart';

/// Keeps the coachmark beside live targets, including controls in moving panels.
class DawTutorialOverlay extends StatefulWidget {
  const DawTutorialOverlay({
    super.key,
    required this.highlighter,
    required this.targets,
    required this.stepKey,
    required this.title,
    required this.body,
    required this.progressLabel,
    required this.progress,
    required this.statusLabel,
    required this.hint,
    required this.actionRequired,
    required this.completed,
    required this.waiting,
    required this.nextLabel,
    required this.skipLabel,
    required this.onSkip,
    this.combineTargets = false,
    this.centerCard = false,
    this.placementTargets,
    this.belowTarget = false,
    this.bottomClearance = 0,
    this.emphasizeTarget = false,
    this.interactionTargets,
    this.onNext,
    this.onSkipAction,
    this.skipActionLabel,
  });

  final MixChangeHighlighter highlighter;
  final List<HaloKey> targets;
  // Placement may protect a smaller working area than the spotlight itself.
  final List<HaloKey>? placementTargets;
  // Highlights can describe controls without making them interactive.
  final List<HaloKey>? interactionTargets;
  final bool belowTarget;
  final double bottomClearance;
  final Object stepKey;
  final String title,
      body,
      progressLabel,
      statusLabel,
      hint,
      nextLabel,
      skipLabel;
  final double progress;
  final bool actionRequired,
      completed,
      waiting,
      combineTargets,
      centerCard,
      emphasizeTarget;
  final VoidCallback onSkip;
  final VoidCallback? onNext, onSkipAction;
  final String? skipActionLabel;

  @override
  State<DawTutorialOverlay> createState() => _DawTutorialOverlayState();
}

class _DawTutorialOverlayState extends State<DawTutorialOverlay>
    with SingleTickerProviderStateMixin {
  final _focusScope = FocusScopeNode(
    debugLabel: 'DAW tutorial',
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );
  late final AnimationController _positionAnimation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  );
  Timer? _anchorTimer;
  Timer? _settleTimer;
  List<Rect> _bounds = const [];
  List<Rect> _layoutBounds = const [];
  List<Rect>? _candidateBounds;
  List<Rect>? _candidateLayoutBounds;
  bool _placementPending = true;
  bool _positionUpdateScheduled = false;
  Offset? _queuedPosition;
  Offset? _fromPosition;
  Offset? _toPosition;

  Offset? get _currentPosition => _toPosition == null
      ? null
      : Offset.lerp(
          _fromPosition,
          _toPosition,
          Curves.easeInOutCubic.transform(_positionAnimation.value),
        );

  // Layout reports a destination once the actual card size is known. Retarget
  // from the currently displayed offset, never from a re-solved old anchor.
  void _queuePosition(Offset position) {
    if (_placementPending ||
        (_toPosition != null && (position - _toPosition!).distance < 0.5)) {
      return;
    }
    _queuedPosition = position;
    if (_positionUpdateScheduled) return;
    _positionUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _positionUpdateScheduled = false;
      if (!mounted || _placementPending) return;
      final destination = _queuedPosition!;
      final current = _currentPosition;
      if (_toPosition != null && (destination - _toPosition!).distance < 0.5) {
        return;
      }
      setState(() {
        _fromPosition = current ?? destination;
        _toPosition = destination;
      });
      if (current == null || MediaQuery.disableAnimationsOf(context)) {
        _positionAnimation.value = 1;
      } else {
        _positionAnimation.forward(from: 0);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    // Only this overlay checks moving targets; the DAW never rebuilds on a timer.
    _anchorTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _measure(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  void _measure() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final viewport = Offset.zero & box.size;
    var bounds = widget.highlighter
        .targetBounds(widget.targets)
        .map((rect) => rect.shift(-origin).intersect(viewport))
        .where((rect) => !rect.isEmpty)
        .toList();
    // Collapse enclosing/duplicate anchors before drawing any outline.
    bounds = bounds
        .where(
          (rect) => !bounds.any(
            (other) =>
                other != rect &&
                other.left <= rect.left &&
                other.top <= rect.top &&
                other.right >= rect.right &&
                other.bottom >= rect.bottom,
          ),
        )
        .toSet()
        .toList();
    if (widget.combineTargets && bounds.isNotEmpty) {
      bounds = [bounds.reduce((a, b) => a.expandToInclude(b))];
    }
    if (widget.centerCard) bounds = const [];
    final layoutBounds = widget.placementTargets == null
        ? bounds
        : widget.highlighter
              .targetBounds(widget.placementTargets!)
              .map((rect) => rect.shift(-origin).intersect(viewport))
              .where((rect) => !rect.isEmpty)
              .toList();
    if (listEquals(bounds, _candidateBounds) &&
        listEquals(layoutBounds, _candidateLayoutBounds)) {
      return;
    }
    _candidateBounds = bounds;
    _candidateLayoutBounds = layoutBounds;
    _settleTimer?.cancel();
    // A disappearing/re-mounting target is not a new location. Keep the current
    // card position until the next target has finished its panel transition.
    if (bounds.isEmpty && widget.targets.isNotEmpty && !widget.centerCard) {
      return;
    }
    if (widget.placementTargets?.isNotEmpty == true && layoutBounds.isEmpty) {
      return;
    }
    _settleTimer = Timer(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      setState(() {
        _bounds = bounds;
        _layoutBounds = layoutBounds;
        _placementPending = false;
      });
    });
  }

  @override
  void didUpdateWidget(covariant DawTutorialOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stepKey != widget.stepKey ||
        (!oldWidget.completed && widget.completed)) {
      _focusScope.requestFocus();
    }
    if (oldWidget.stepKey != widget.stepKey ||
        oldWidget.centerCard != widget.centerCard) {
      _placementPending = true;
      _candidateBounds = null;
      _candidateLayoutBounds = null;
      _settleTimer?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    }
  }

  @override
  void dispose() {
    _anchorTimer?.cancel();
    _settleTimer?.cancel();
    _positionAnimation.dispose();
    _focusScope.dispose();
    super.dispose();
  }

  Widget _nextButton() => FilledButton(
    onPressed: widget.onNext,
    style: FilledButton.styleFrom(
      backgroundColor: const Color(0xFFD8EEFF),
      foregroundColor: const Color(0xFF152433),
      minimumSize: const Size(76, 44),
    ),
    child: Text(widget.nextLabel),
  );

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final reduceMotion = media.disableAnimations;
    final accent = widget.completed
        ? const Color(0xFF8DEBA4)
        : widget.actionRequired
        ? const Color(0xFF8DD6FF)
        : Colors.white70;
    final safe = EdgeInsets.fromLTRB(
      math.max(12, media.padding.left),
      math.max(12, media.padding.top),
      math.max(12, media.padding.right),
      math.max(
        12,
        math.max(
          media.padding.bottom + widget.bottomClearance,
          media.viewInsets.bottom,
        ),
      ),
    );
    final overlay = Stack(
      fit: StackFit.expand,
      children: [
        _TutorialInteractionBarrier(
          highlighter: widget.highlighter,
          targets: widget.completed || widget.waiting
              ? const []
              : widget.interactionTargets ??
                    (widget.actionRequired ? widget.targets : const []),
        ),
        IgnorePointer(
          child: CustomPaint(
            painter: _TutorialSpotlightPainter(
              bounds: _bounds,
              color: widget.emphasizeTarget && !widget.completed
                  ? const Color(0xFF8DD6FF)
                  : accent,
              emphasizeTarget: widget.emphasizeTarget,
              actionRequired: widget.actionRequired,
              completed: widget.completed,
            ),
          ),
        ),
        AnimatedBuilder(
          animation: _positionAnimation,
          builder: (context, child) => CustomSingleChildLayout(
            delegate: TutorialCardLayout(
              targets: _layoutBounds,
              safe: safe,
              belowTarget: widget.belowTarget,
              centered: widget.centerCard,
              displayedPosition: _currentPosition,
              onPositionResolved: _queuePosition,
            ),
            child: child,
          ),
          child: AnimatedOpacity(
            opacity: _toPosition == null ? 0 : 1,
            duration: Duration(milliseconds: reduceMotion ? 0 : 120),
            child: Material(
              type: MaterialType.transparency,
              // Overlay text has no inherited Material and otherwise gets Flutter's
              // yellow double underline from the fallback DefaultTextStyle.
              child: DefaultTextStyle(
                style: const TextStyle(
                  fontFamily: 'Pretendard',
                  fontSize: 13,
                  color: Color(0xFFF4F4F4),
                  height: 1.4,
                  decoration: TextDecoration.none,
                ),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: accent.withValues(alpha: 0.25)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.32),
                        blurRadius: 32,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: EditorPopupSurface(
                    padding: const EdgeInsets.all(18),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  widget.progressLabel,
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              IconButton(
                                onPressed: widget.onSkip,
                                tooltip: widget.skipLabel,
                                constraints: const BoxConstraints.tightFor(
                                  width: 44,
                                  height: 44,
                                ),
                                padding: EdgeInsets.zero,
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: Colors.white70,
                                  size: 18,
                                ),
                              ),
                            ],
                          ),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: widget.progress,
                              minHeight: 3,
                              color: accent,
                              backgroundColor: Colors.white10,
                            ),
                          ),
                          const SizedBox(height: 16),
                          AnimatedSwitcher(
                            duration: Duration(
                              milliseconds: reduceMotion ? 0 : 180,
                            ),
                            child: Row(
                              key: ValueKey(widget.statusLabel),
                              children: [
                                if (widget.waiting && !widget.completed)
                                  SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: accent,
                                    ),
                                  )
                                else
                                  Icon(
                                    widget.completed
                                        ? Icons.check_circle_rounded
                                        : widget.actionRequired
                                        ? Icons.touch_app_rounded
                                        : Icons.info_outline_rounded,
                                    color: accent,
                                    size: 18,
                                  ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    widget.statusLabel,
                                    style: TextStyle(
                                      color: accent,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            widget.title,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            widget.body,
                            style: const TextStyle(color: Color(0xFFCCD2DA)),
                          ),
                          const SizedBox(height: 16),
                          if (widget.onSkipAction != null &&
                              !widget.completed) ...[
                            Text(
                              widget.hint,
                              style: TextStyle(
                                color: accent,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (widget.onSkipAction != null && !widget.completed)
                            Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                TextButton(
                                  onPressed: widget.onSkipAction,
                                  style: TextButton.styleFrom(
                                    foregroundColor: Colors.white70,
                                    minimumSize: const Size(0, 44),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                  ),
                                  child: Text(
                                    widget.skipActionLabel!,
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                ),
                                if (widget.onNext != null) _nextButton(),
                              ],
                            )
                          else
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    widget.hint,
                                    style: TextStyle(
                                      color: accent,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (widget.onNext != null &&
                                    !widget.completed) ...[
                                  const SizedBox(width: 12),
                                  _nextButton(),
                                ],
                              ],
                            ),
                        ],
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
    return FocusScope(node: _focusScope, autofocus: true, child: overlay);
  }
}

class _TutorialInteractionBarrier extends LeafRenderObjectWidget {
  const _TutorialInteractionBarrier({
    required this.highlighter,
    required this.targets,
  });

  final MixChangeHighlighter highlighter;
  final List<HaloKey> targets;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTutorialInteractionBarrier(highlighter, targets);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderTutorialInteractionBarrier renderObject,
  ) {
    renderObject
      ..highlighter = highlighter
      ..targets = targets;
  }
}

class _RenderTutorialInteractionBarrier extends RenderProxyBox {
  _RenderTutorialInteractionBarrier(this.highlighter, this.targets);

  MixChangeHighlighter highlighter;
  List<HaloKey> targets;

  @override
  bool hitTestSelf(Offset position) {
    final global = localToGlobal(position);
    // Use live anchors, not the delayed/combined spotlight bounds. A moving or
    // unmounted target must never leave a hole over an unrelated control.
    return !highlighter
        .targetBounds(targets)
        .any((rect) => rect.contains(global));
  }
}

/// Uses the measured card size, so translations and text scaling affect placement.
@visibleForTesting
class TutorialCardLayout extends SingleChildLayoutDelegate {
  TutorialCardLayout({
    required this.targets,
    required this.safe,
    this.centered = false,
    this.belowTarget = false,
    this.displayedPosition,
    this.onPositionResolved,
  });
  final bool centered, belowTarget;
  final Offset? displayedPosition;
  final ValueChanged<Offset>? onPositionResolved;
  final List<Rect> targets;
  final EdgeInsets safe;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    var width = math.min(
      340.0,
      math.max(0.0, constraints.maxWidth - safe.horizontal),
    );
    if (!centered && constraints.maxWidth >= 700 && targets.isNotEmpty) {
      final area = targets.reduce((a, b) => a.expandToInclude(b));
      final sideRoom = math.max(
        area.left - safe.left - 18,
        constraints.maxWidth - safe.right - area.right - 18,
      );
      // Let the card fit beside a wide working area instead of covering its tabs.
      if (sideRoom >= 240) width = math.min(width, sideRoom);
    }
    final protectedBottom = belowTarget && targets.isNotEmpty
        ? targets.map((rect) => rect.bottom).reduce(math.max) + 18
        : safe.top;
    return BoxConstraints(
      maxWidth: width,
      maxHeight: math.max(
        0,
        constraints.maxHeight -
            safe.bottom -
            math.max(safe.top, protectedBottom),
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final destination = _position(size, childSize, targets);
    onPositionResolved?.call(destination);
    return displayedPosition ?? destination;
  }

  Offset _position(Size size, Size childSize, List<Rect> targets) {
    final area = Rect.fromLTRB(
      safe.left,
      safe.top,
      math.max(safe.left, size.width - safe.right),
      math.max(safe.top, size.height - safe.bottom),
    );
    Offset clamp(Offset point) => Offset(
      point.dx.clamp(
        area.left,
        math.max(area.left, area.right - childSize.width),
      ),
      point.dy.clamp(
        area.top,
        math.max(area.top, area.bottom - childSize.height),
      ),
    );
    if (centered) {
      return clamp(
        area.center - Offset(childSize.width / 2, childSize.height / 2),
      );
    }
    if (belowTarget || targets.isEmpty) {
      return clamp(
        Offset(
          area.center.dx - childSize.width / 2,
          area.bottom - childSize.height,
        ),
      );
    }
    // Prefer the smallest concrete control over a containing panel or timeline.
    final target = targets.reduce(
      (a, b) => a.width * a.height <= b.width * b.height ? a : b,
    );
    const gap = 18.0;
    final candidates = <Offset>[
      Offset(target.right + gap, target.center.dy - childSize.height / 2),
      Offset(
        target.left - gap - childSize.width,
        target.center.dy - childSize.height / 2,
      ),
      Offset(target.center.dx - childSize.width / 2, target.bottom + gap),
      Offset(
        target.center.dx - childSize.width / 2,
        target.top - gap - childSize.height,
      ),
      Offset(area.left, area.bottom - childSize.height),
      Offset(area.right - childSize.width, area.top),
      Offset(area.left, area.top),
      Offset(area.right - childSize.width, area.bottom - childSize.height),
    ].map(clamp).toList();
    double score(Offset offset) {
      final card = offset & childSize;
      double overlap = 0;
      for (final bounds in targets) {
        final intersection = card.intersect(bounds.inflate(8));
        if (!intersection.isEmpty) {
          overlap += intersection.width * intersection.height;
        }
      }
      return overlap * 1000 + (card.center - target.center).distance;
    }

    return candidates.reduce((a, b) => score(a) <= score(b) ? a : b);
  }

  @override
  bool shouldRelayout(covariant TutorialCardLayout oldDelegate) =>
      !listEquals(targets, oldDelegate.targets) ||
      safe != oldDelegate.safe ||
      centered != oldDelegate.centered ||
      belowTarget != oldDelegate.belowTarget ||
      displayedPosition != oldDelegate.displayedPosition ||
      onPositionResolved != oldDelegate.onPositionResolved;
}

class _TutorialSpotlightPainter extends CustomPainter {
  const _TutorialSpotlightPainter({
    required this.bounds,
    required this.color,
    required this.actionRequired,
    required this.completed,
    required this.emphasizeTarget,
  });
  final List<Rect> bounds;
  final Color color;
  final bool actionRequired, completed, emphasizeTarget;
  bool get strong => actionRequired || emphasizeTarget;
  double get targetPadding => emphasizeTarget ? 8 : 5;

  @override
  void paint(Canvas canvas, Size size) {
    var scrim = Path()..addRect(Offset.zero & size);
    for (final rect in bounds) {
      scrim = Path.combine(
        PathOperation.difference,
        scrim,
        Path()..addRRect(
          RRect.fromRectAndRadius(
            rect.inflate(targetPadding),
            const Radius.circular(12),
          ),
        ),
      );
    }
    canvas.drawPath(
      scrim,
      Paint()
        ..color = Colors.black.withValues(
          alpha: emphasizeTarget
              ? 0.62
              : actionRequired
              ? 0.56
              : 0.30,
        ),
    );
    for (final rect in bounds) {
      final shape = RRect.fromRectAndRadius(
        rect.inflate(targetPadding),
        const Radius.circular(12),
      );
      if (strong || completed) {
        canvas.drawRRect(
          shape,
          Paint()
            ..color = color.withValues(alpha: emphasizeTarget ? 0.70 : 0.48)
            ..style = PaintingStyle.stroke
            ..strokeWidth = emphasizeTarget ? 8 : 5
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
        );
      }
      canvas.drawRRect(
        shape,
        Paint()
          ..color = color.withValues(alpha: strong || completed ? 0.95 : 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = emphasizeTarget
              ? 3
              : actionRequired
              ? 2
              : 1,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TutorialSpotlightPainter oldDelegate) =>
      !listEquals(bounds, oldDelegate.bounds) ||
      color != oldDelegate.color ||
      actionRequired != oldDelegate.actionRequired ||
      completed != oldDelegate.completed ||
      emphasizeTarget != oldDelegate.emphasizeTarget;
}
