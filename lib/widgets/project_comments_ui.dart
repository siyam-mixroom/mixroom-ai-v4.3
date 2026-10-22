import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/widgets/app_shell_figma.dart' show MixroomFeedbackSurface;
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:mixroom/widgets/mixroom_profile_avatar.dart';
import 'package:mixroom/widgets/project_comment_translation_text.dart';

abstract final class ProjectCommentStyle {
  static const toolAsset = 'assets/app_shell/comment-tool.svg';
  static const deleteAsset = 'assets/app_shell/comment-delete.svg';
  static const reportAsset = 'assets/app_shell/comment-filter.svg';
  static const locateAsset = 'assets/app_shell/comment-locate.svg';
  static const resolveAsset = 'assets/app_shell/comment-resolve.svg';
  static const pinAsset = 'assets/app_shell/comment-pin.svg';
  static const selectedPinAsset = 'assets/app_shell/comment-pin-selected.svg';
  static const threadAsset = 'assets/app_shell/comment-thread.svg';
  static const assistanceAsset = 'assets/app_shell/comment-assistance.png';
  static const light = Color(0xFFF4F4F4);
  static const ink = Color(0xFF090909);
  static const blue = Color(0xFF195EA0);
  static const font = TextStyle(
    fontFamily: 'Pretendard',
    height: 1.3,
    fontWeight: FontWeight.w400,
  );
}

typedef AskProjectComment = void Function(ProjectCommentThread thread, ProjectCommentMessage message);

String _t(BuildContext context, String text) => L10n.translate(context, text);

String _authorName(BuildContext context, Map<String, Object?> author) {
  final username = author['username'];
  if (username is String && username.trim().isNotEmpty) return username.trim();
  final name = author['displayName'];
  return name is String && name.trim().isNotEmpty
      ? name.trim()
      : _t(context, 'Local user');
}

class _CommentMenuButton extends StatelessWidget {
  const _CommentMenuButton({
    required this.tooltip,
    required this.itemBuilder,
    required this.onSelected,
    required this.child,
  });

  final String tooltip;
  final List<PopupMenuEntry<String>> Function(BuildContext) itemBuilder;
  final ValueChanged<String> onSelected;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () async {
          final box = context.findRenderObject() as RenderBox;
          final overlay =
              Overlay.of(context).context.findRenderObject() as RenderBox;
          final rect =
              box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
          final value = await showEditorGlassMenu<String>(
            context: context,
            position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
            constraints: const BoxConstraints(minWidth: 140),
            items: itemBuilder(context),
          );
          if (value != null && context.mounted) onSelected(value);
        },
        child: child,
      ),
    ),
  );
}

class ProjectCommentComposer extends StatelessWidget {
  const ProjectCommentComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onStartDraft,
    required this.onAll,
  });
  final ProjectCommentsController controller;
  final FocusNode focusNode;
  final VoidCallback onStartDraft, onAll;

  @override
  Widget build(BuildContext context) {
    final hasText = controller.composer.text.trim().isNotEmpty;
    final commentCount = controller.threads
        .where((thread) => thread.status == ProjectCommentStatus.open)
        .length;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          focusNode.unfocus();
          controller.closeSurface();
        },
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            unawaited(controller.post()),
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () =>
            unawaited(controller.post()),
      },
      child: Container(
        key: const Key('project_comment_composer'),
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(
            // Upright coordinates of Figma's transformed blue comment fill.
            begin: Alignment(0, -1.25),
            end: Alignment(0, 2.125),
            colors: [Color(0x800082FF), Color(0x260082FF)],
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x40000000),
              blurRadius: 15,
              spreadRadius: 4,
            ),
          ],
        ),
        child: Row(
          children: [
            _pill(
              context,
              width: 38,
              label: controller.lastError != null || controller.needsRecovery
                  ? 'Comments need attention'
                  : 'Comment help',
              onTap: () => _showStatus(context),
              child: Text(
                controller.lastError != null || controller.needsRecovery
                    ? '!'
                    : '?',
                style: ProjectCommentStyle.font.copyWith(
                  color: ProjectCommentStyle.light,
                  fontSize: 15,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Focus(
                onFocusChange: (focused) {
                  if (focused) {
                    onStartDraft();
                  } else {
                    controller.dismissDraft();
                  }
                },
                child: TextField(
                  key: const Key('project_comment_input'),
                  controller: controller.composer,
                  focusNode: focusNode,
                  readOnly: !controller.canPost,
                  onTap: onStartDraft,
                  onChanged: (text) {
                    if (text.isNotEmpty &&
                        (controller.pendingAnchor == null || !controller.draftPinVisible)) {
                      onStartDraft();
                    }
                  },
                  minLines: 1,
                  maxLines: 3,
                  textCapitalization: TextCapitalization.sentences,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  style: ProjectCommentStyle.font.copyWith(
                    fontSize: 15,
                    color: ProjectCommentStyle.light,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintText: _t(context, controller.isCloud && !controller.canPost ? 'Read only' : 'Comment'),
                    hintStyle: ProjectCommentStyle.font.copyWith(
                      fontSize: 15,
                      color: ProjectCommentStyle.light,
                    ),
                  ),
                ),
              ),
            ),
            if (hasText)
              _pill(
                context,
                width: 38,
                label: 'Post comment',
                onTap: controller.canPost && controller.pendingAnchor != null
                    ? () {
                        // An explicit Send accepts the visible IME candidate.
                        // Keyboard shortcuts keep the controller's composition
                        // guard until the user finishes choosing their text.
                        controller.composer.clearComposing();
                        unawaited(controller.post());
                      }
                    : null,
                child: controller.posting
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(
                        Icons.arrow_upward_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
              ),
            const SizedBox(width: 4),
            _pill(
              context,
              width: 72,
              label: 'All Comments',
              semanticsValue: '$commentCount',
              onTap: () {
                FocusManager.instance.primaryFocus?.unfocus();
                onAll();
              },
              child: ExcludeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SvgPicture.asset(
                      ProjectCommentStyle.toolAsset,
                      width: 20,
                      height: 20,
                      colorFilter: const ColorFilter.mode(
                        ProjectCommentStyle.light,
                        BlendMode.srcIn,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '$commentCount',
                      key: const Key('project_comment_count'),
                      style: ProjectCommentStyle.font.copyWith(
                        fontSize: 15,
                        color: ProjectCommentStyle.light,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(
    BuildContext context, {
    required double width,
    required String label,
    String? semanticsValue,
    required Widget child,
    required VoidCallback? onTap,
  }) => Tooltip(
    message: _t(context, label),
    excludeFromSemantics: true,
    child: Semantics(
      container: true,
      button: true,
      label: _t(context, label),
      value: semanticsValue,
      child: Material(
        color: Colors.white.withValues(alpha: .2),
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: width),
            child: SizedBox(
              height: 38,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Center(widthFactor: 1, child: child),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> _showStatus(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (context) => EditorGlassAlertDialog(
        title: Text(_t(context, 'Comments')),
        content: Text(
          _t(
            context,
            controller.statusMessage,
          ),
          style: EditorPopupStyle.text,
        ),
        actions: [
          EditorPopupButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_t(context, 'Close')),
          ),
          if (controller.needsRecovery)
            EditorPopupButton(
              primary: true,
              onPressed: () {
                Navigator.pop(context);
                unawaited(controller.restoreRecovery());
              },
              child: Text(_t(context, 'Restore comments')),
            ),
          if (!controller.isCloud && !controller.ready && controller.lastError != null)
            EditorPopupButton(
              primary: true,
              onPressed: () {
                Navigator.pop(context);
                unawaited(controller.load());
              },
              child: Text(_t(context, 'Retry')),
            ),
          if (controller.savedCloudEdits.isNotEmpty)
            EditorPopupButton(onPressed: () {
              final edits = controller.savedCloudEdits;
              Navigator.pop(context);
              unawaited(showDialog<void>(context: context, builder: (context) => EditorGlassAlertDialog(
                title: Text(_t(context, 'Saved edits')),
                content: SingleChildScrollView(child: SelectableText(edits.join('\n\n'), style: EditorPopupStyle.text)),
                actions: [
                  EditorPopupButton(onPressed: () => Navigator.pop(context), child: Text(_t(context, 'Close'))),
                  EditorPopupButton(onPressed: () => Clipboard.setData(ClipboardData(text: edits.join('\n\n'))), child: Text(_t(context, 'Copy'))),
                ],
              )));
            }, child: Text(_t(context, 'Review saved edits'))),
          if (controller.canRetryCloudNow)
            EditorPopupButton(primary: true, onPressed: () {
              Navigator.pop(context);
              unawaited(controller.retryCloudComments());
            }, child: Text(_t(context, 'Retry comments'))),
        ],
      ),
    );
  }
}

class ProjectCommentAvatar extends StatelessWidget {
  const ProjectCommentAvatar({
    super.key,
    required this.author,
    this.size = 28,
    this.onTap,
  });
  final Map<String, Object?> author;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final label = _authorName(context, author);
    final initials = String.fromCharCode(label.runes.first).toUpperCase();
    final fallbackColors = [
      ProjectCommentStyle.blue,
      const Color(0xFF77559B),
      const Color(0xFF36776E),
      const Color(0xFF9B613E),
    ];
    final colorIndex =
        label.runes.fold<int>(
          0,
          (hash, rune) => (hash * 31 + rune) & 0x7fffffff,
        ) %
        fallbackColors.length;
    final handleTap =
        onTap ??
        () => showDialog<void>(
          context: context,
          builder: (context) => EditorGlassAlertDialog(
            title: Text(label),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IgnorePointer(
                  child: ProjectCommentAvatar(author: author, size: 96),
                ),
                if (author['username'] is String) ...[
                  const SizedBox(height: 12),
                  Text('@${author['username']}', style: EditorPopupStyle.text),
                ],
                if (author['accessLabel'] is String) ...[
                  const SizedBox(height: 8),
                  Text(
                    _t(context, author['accessLabel'] as String),
                    style: EditorPopupStyle.text,
                  ),
                ],
              ],
            ),
            actions: [
              EditorPopupButton(
                onPressed: () => Navigator.pop(context),
                child: Text(_t(context, 'Close')),
              ),
            ],
          ),
        );
    return Semantics(
      button: true,
      label: label,
      onTap: handleTap,
      child: ExcludeSemantics(
        child: ClipOval(
          child: MediaQuery.withNoTextScaling(
            child: MixroomProfileAvatar(
              size: size,
              avatarUrl: author['avatarUrl'] is String
                  ? author['avatarUrl'] as String
                  : null,
              initials: initials,
              showCameraBadge: false,
              borderWidth: 0,
              backgroundColor: fallbackColors[colorIndex],
              initialsStyle: ProjectCommentStyle.font.copyWith(
                color: Colors.white,
                fontSize: size * .54,
              ),
              onTap: handleTap,
            ),
          ),
        ),
      ),
    );
  }
}

// A mouse often drifts a few pixels during pickup. Flutter's normal mouse pan
// slop is smaller than its long-press slop, so it steals the hold prematurely.
class _CommentPinPanRecognizer extends PanGestureRecognizer {
  // Trackpad pan/zoom belongs to the timeline, never to comment dragging.
  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    resolvePointer(event.pointer, GestureDisposition.rejected);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind kind,
    double? slop,
  ) => kind == PointerDeviceKind.mouse
      ? globalDistanceMoved.abs() > kTouchSlop
      : super.hasSufficientGlobalDistanceToAccept(kind, slop);
}

// Mouse drags can pick up a movable pin without waiting for a touch hold.
// Retain the origin on the recognizer because moving the pin rebuilds its UI.
class _CommentPinMouseDragRecognizer extends _CommentPinPanRecognizer {
  _CommentPinMouseDragRecognizer() {
    supportedDevices = {PointerDeviceKind.mouse};
    dragStartBehavior = DragStartBehavior.down;
  }

  Offset? moveOrigin;
}

class ProjectCommentPin extends StatelessWidget {
  const ProjectCommentPin({
    super.key,
    required this.author,
    required this.height,
    required this.selected,
    this.moving = false,
    required this.onTap,
    this.onMoveStart,
    this.onMoveUpdate,
    this.onMoveEnd,
    this.onMoveCancel,
    this.onPan,
    this.onPanStart,
    this.onPanEnd,
  });
  final VoidCallback? onMoveStart, onMoveEnd, onMoveCancel;
  final ValueChanged<Offset>? onMoveUpdate, onPan;
  final VoidCallback? onPanStart, onPanEnd;
  final Map<String, Object?> author;
  final double height;
  final bool selected;
  final bool moving;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pickupDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 120);
    final faceSize = selected ? 27.723 : 16.0;
    final assetSize = selected
        ? const Size(44.7783, 148.392)
        : const Size(30.0723, 106.608);
    final capHeight = selected ? 54.0 : 35.0;
    final width = selected ? 45.0 : 40.0;
    final faceBottom = selected ? 8.5277 : 7.0361;
    // Selection changes the face size, not its location at the stem's end.
    final totalHeight = height + faceSize / 2 + faceBottom;
    return RawGestureDetector(
      gestures: {
        if (onMoveStart != null && onMoveUpdate != null)
          _CommentPinMouseDragRecognizer:
              GestureRecognizerFactoryWithHandlers<_CommentPinMouseDragRecognizer>(
                _CommentPinMouseDragRecognizer.new,
                (recognizer) => recognizer
                  ..onStart = (details) {
                    recognizer.moveOrigin = details.globalPosition;
                    onMoveStart!();
                  }
                  ..onUpdate = (details) {
                    final origin = recognizer.moveOrigin;
                    if (origin != null) {
                      onMoveUpdate!(details.globalPosition - origin);
                    }
                  }
                  ..onEnd = (_) {
                    recognizer.moveOrigin = null;
                    onMoveEnd?.call();
                  }
                  ..onCancel = () {
                    // A long press can win before the mouse drag starts.
                    if (recognizer.moveOrigin == null) return;
                    recognizer.moveOrigin = null;
                    onMoveCancel?.call();
                  },
              ),
        if (onPan != null)
          _CommentPinPanRecognizer:
              GestureRecognizerFactoryWithHandlers<_CommentPinPanRecognizer>(
                _CommentPinPanRecognizer.new,
                (recognizer) => recognizer
                  ..supportedDevices = onMoveStart != null && onMoveUpdate != null
                      ? PointerDeviceKind.values
                          .where((kind) => kind != PointerDeviceKind.mouse)
                          .toSet()
                      : null
                  ..onStart = (_) {
                    onPanStart?.call();
                  }
                  ..onUpdate = (details) {
                    onPan?.call(details.delta);
                  }
                  ..onEnd = (_) {
                    onPanEnd?.call();
                  }
                  ..onCancel = onPanEnd,
              ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPressStart: onMoveStart == null ? null : (_) => onMoveStart!(),
        onLongPressMoveUpdate: onMoveStart == null || onMoveUpdate == null
            ? null
            : (details) => onMoveUpdate!(details.offsetFromOrigin),
        onLongPressEnd: onMoveStart == null || onMoveEnd == null
            ? null
            : (_) => onMoveEnd!(),
        onLongPressCancel: onMoveStart == null ? null : onMoveCancel,
        child: SizedBox(
          width: width,
          height: totalHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: (width - 2) / 2,
                top: 5,
                width: 2,
                height: math.max(0, totalHeight - capHeight),
                child: AnimatedContainer(
                  duration: pickupDuration,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(2),
                    boxShadow: moving
                        ? const [
                            BoxShadow(
                              color: Color(0xFF64CFFF),
                              blurRadius: 12,
                              spreadRadius: 3,
                            ),
                            BoxShadow(
                              color: ProjectCommentStyle.light,
                              blurRadius: 4,
                              spreadRadius: 1,
                            ),
                          ]
                        : const [],
                  ),
                  child: const ColoredBox(color: ProjectCommentStyle.light),
                ),
              ),
              // Only the stem varies with lane height. Keep the original Figma
              // circle/pointer at its native aspect ratio, including short
              // timeline-wide anchors and expanded rows.
              Positioned(
                left: (width - assetSize.width) / 2,
                bottom: 0,
                width: assetSize.width,
                height: capHeight,
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.bottomCenter,
                    minWidth: assetSize.width,
                    maxWidth: assetSize.width,
                    minHeight: assetSize.height,
                    maxHeight: assetSize.height,
                    child: Transform.flip(
                      flipY: true,
                      child: SvgPicture.asset(
                        selected
                            ? ProjectCommentStyle.selectedPinAsset
                            : ProjectCommentStyle.pinAsset,
                        width: assetSize.width,
                        height: assetSize.height,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: (width - faceSize) / 2,
                bottom: faceBottom,
                child: AnimatedScale(
                  scale: moving ? 1.2 : 1,
                  duration: pickupDuration,
                  curve: Curves.easeOutCubic,
                  child: AnimatedContainer(
                    duration: pickupDuration,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: moving
                          ? const [
                              BoxShadow(
                                color: ProjectCommentStyle.blue,
                                blurRadius: 12,
                                spreadRadius: 4,
                              ),
                              BoxShadow(
                                color: ProjectCommentStyle.light,
                                spreadRadius: 2,
                              ),
                            ]
                          : const [],
                    ),
                    child: ProjectCommentAvatar(
                      author: author,
                      size: faceSize,
                      onTap: onTap,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Reusable thread content. The timeline positions its pointer independently.
class ProjectCommentThreadCard extends StatefulWidget {
  const ProjectCommentThreadCard({
    super.key,
    required this.controller,
    required this.replyFocus,
    required this.location,
    required this.onClose,
    this.onAskAI,
    this.maxHeight = 300,
  });
  final ProjectCommentsController controller;
  final FocusNode replyFocus;
  final String location;
  final VoidCallback onClose;
  final AskProjectComment? onAskAI;
  final double maxHeight;

  @override
  State<ProjectCommentThreadCard> createState() => _ProjectCommentThreadCardState();
}

class _ProjectCommentThreadCardState extends State<ProjectCommentThreadCard> {
  final _messages = ScrollController(keepScrollOffset: false);
  ProjectCommentsController get controller => widget.controller;
  FocusNode get replyFocus => widget.replyFocus;
  String get location => widget.location;
  VoidCallback get onClose => widget.onClose;
  AskProjectComment? get onAskAI => widget.onAskAI;
  double get maxHeight => widget.maxHeight;

  Future<void> _postReply() async {
    final source = controller;
    final threadId = source.selectedThreadId;
    if (!await source.post(reply: true) || !mounted || threadId == null ||
        controller != source || controller.selectedThreadId != threadId) {
      return;
    }
    _revealReply(source, threadId);
  }

  void _revealReply(ProjectCommentsController source, String threadId, [int remaining = 3]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || controller != source ||
          controller.selectedThreadId != threadId || !controller.isThreadOpen ||
          !_messages.hasClients) {
        return;
      }
      final bottom = _messages.position.maxScrollExtent;
      if ((bottom - _messages.offset).abs() <= 1) return;
      _messages.jumpTo(bottom);
      // A lazy list refines its extent as variable-height replies are laid out.
      if (remaining > 0) _revealReply(source, threadId, remaining - 1);
    });
  }

  @override
  void dispose() {
    _messages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final thread = controller.selectedThread;
    if (thread == null) return const SizedBox.shrink();
    final resolved = thread.status == ProjectCommentStatus.resolved;
    final messages = thread.visibleMessages;
    return Material(
      color: ProjectCommentStyle.light,
      elevation: 4,
      borderRadius: BorderRadius.circular(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              // Off-screen replies must not start metered auto-translation.
              child: ListView.builder(
                key: ValueKey((controller, thread.id)),
                controller: _messages,
                shrinkWrap: true,
                scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                padding: const EdgeInsets.fromLTRB(10, 8, 6, 0),
                itemCount: messages.length,
                itemBuilder: (context, index) => _CommentMessageRow(
                  controller: controller,
                  thread: thread,
                  message: messages[index],
                  dark: false,
                  inCard: true,
                  location: location,
                  root: index == 0,
                  onAskAI: onAskAI,
                  onClose: index == 0 ? onClose : null,
                ),
              ),
            ),
            if (resolved)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _t(context, 'Resolved'),
                  style: ProjectCommentStyle.font.copyWith(
                    fontSize: 12,
                    color: Colors.black54,
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 5, 5, 6),
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.escape): () {
                      replyFocus.unfocus();
                      onClose();
                    },
                    const SingleActivator(
                      LogicalKeyboardKey.enter,
                      control: true,
                    ): () =>
                        unawaited(_postReply()),
                    const SingleActivator(
                      LogicalKeyboardKey.enter,
                      meta: true,
                    ): () =>
                        unawaited(_postReply()),
                  },
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 42),
                    decoration: BoxDecoration(
                      color: const Color(0xFFD9D9D9),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    padding: const EdgeInsets.only(left: 19, right: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('project_comment_reply'),
                            controller: controller.replyComposer,
                            focusNode: replyFocus,
                            readOnly: !controller.canReply,
                            minLines: 1,
                            maxLines: 3,
                            keyboardType: TextInputType.multiline,
                            style: ProjectCommentStyle.font.copyWith(
                              fontSize: 14,
                              color: ProjectCommentStyle.ink,
                            ),
                            decoration: InputDecoration(
                              border: InputBorder.none,
                              isDense: true,
                              hintText: _t(context, 'Comment...'),
                              hintStyle: ProjectCommentStyle.font.copyWith(
                                fontSize: 14,
                                color: Colors.black54,
                              ),
                            ),
                          ),
                        ),
                        if (controller.replyComposer.text.trim().isNotEmpty)
                          IconButton(
                            key: const Key('project_comment_reply_send'),
                            style: const ButtonStyle(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            tooltip: _t(context, 'Post reply'),
                            onPressed: controller.canReply
                                ? () {
                                    controller.replyComposer.clearComposing();
                                    unawaited(_postReply());
                                  }
                                : null,
                            color: ProjectCommentStyle.blue,
                            disabledColor: Colors.black38,
                            iconSize: 20,
                            constraints: const BoxConstraints.tightFor(
                              width: 38,
                              height: 38,
                            ),
                            padding: EdgeInsets.zero,
                            icon: const Icon(Icons.arrow_upward_rounded),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Consume an outside timeline tap before it can place a new comment or edit
/// music. The composer, transport and top navigation remain directly usable.
class ProjectCommentsPhoneOverlay extends StatelessWidget {
  const ProjectCommentsPhoneOverlay({super.key, required this.composerTop,
    required this.dismissTop, required this.onDismiss, required this.child});

  final double composerTop, dismissTop;
  final VoidCallback onDismiss;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, bounds) {
    final width = math.min(356.0, math.max(0.0, bounds.maxWidth - 32));
    final bottom = composerTop.clamp(0.0, bounds.maxHeight).toDouble();
    final top = dismissTop.clamp(0.0, bottom).toDouble();
    final height = math.min(488.0, math.max(100.0, bottom - 148));
    return Stack(children: [
      Positioned(left: 0, right: 0, top: top, height: bottom - top,
        child: GestureDetector(behavior: HitTestBehavior.opaque,
          onTap: onDismiss, child: const SizedBox.expand())),
      Positioned(left: (bounds.maxWidth - width) / 2, width: width,
        top: math.max(100.0, bottom - 20 - height), height: height,
        child: child),
    ]);
  });
}

class ProjectCommentsList extends StatefulWidget {
  const ProjectCommentsList({
    super.key,
    required this.controller,
    required this.dark,
    required this.location,
    required this.onLocate,
    required this.onOpen,
    required this.onClose,
    this.currentTime,
    this.onReportIssue,
    this.onAskAI,
  });
  final ProjectCommentsController controller;
  final bool dark;
  final int? Function(ProjectCommentThread)? currentTime;
  final String Function(ProjectCommentThread) location;
  final void Function(ProjectCommentThread) onLocate, onOpen;
  final VoidCallback onClose;
  final VoidCallback? onReportIssue;
  final AskProjectComment? onAskAI;

  @override
  State<ProjectCommentsList> createState() => _ProjectCommentsListState();
}

class _ProjectCommentsListState extends State<ProjectCommentsList> {
  String _filter = 'Open';

  List<PopupMenuEntry<String>> _filters(BuildContext context) =>
      ['Open', 'Resolved', 'All']
          .map(
            (filter) => CheckedPopupMenuItem(
              value: filter,
              checked: _filter == filter,
              child: Text(
                _t(context, filter == 'Open' ? 'Unresolved' : filter),
                style: EditorPopupStyle.text,
              ),
            ),
          )
          .toList();

  @override
  Widget build(BuildContext context) {
    final color = widget.dark
        ? ProjectCommentStyle.light
        : ProjectCommentStyle.ink;
    final threads = widget.controller.threads
        .where(
          (thread) =>
              _filter == 'All' ||
              (_filter == 'Resolved') ==
                  (thread.status == ProjectCommentStatus.resolved),
        )
        .toList();
    int time(ProjectCommentThread thread) => widget.currentTime == null
        ? thread.creationContext.timeUs
        : widget.currentTime!(thread) ?? 0x7fffffffffffffff;
    threads.sort((a, b) => time(a).compareTo(time(b)));
    final content = Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(30),
      child: Padding(
        padding: widget.dark
            ? const EdgeInsets.symmetric(horizontal: 10)
            : const EdgeInsets.all(10),
        child: Column(
          children: [
            Container(
              constraints: BoxConstraints(minHeight: widget.dark ? 36 : 48),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: widget.dark ? .2 : .4),
                borderRadius: BorderRadius.circular(24),
              ),
              padding: EdgeInsets.only(left: widget.dark ? 0 : 16,
                right: widget.dark ? 0 : 8, top: widget.dark ? 6 : 0,
                bottom: widget.dark ? 6 : 0),
              child: widget.dark
                  ? _CommentMenuButton(
                      tooltip: _t(context, 'Filter comments'),
                      onSelected: (value) {
                        if (value == 'report') { widget.onReportIssue?.call(); }
                        else { setState(() => _filter = value); }
                      },
                      itemBuilder: (context) => [
                        ..._filters(context),
                        if (widget.onReportIssue != null) ...[
                          const PopupMenuDivider(),
                          PopupMenuItem(value: 'report', child: Text(_t(context, 'Report issue'), style: EditorPopupStyle.text)),
                        ],
                      ],
                      child: Center(
                        child: Text(
                          _t(context, 'All Comments'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ProjectCommentStyle.font.copyWith(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: _CommentMenuButton(
                            tooltip: _t(context, 'Filter comments'),
                            onSelected: (value) => setState(() => _filter = value),
                            itemBuilder: _filters,
                            child: Row(children: [
                              Flexible(child: Text(_t(context, 'All Comments'), maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: ProjectCommentStyle.font.copyWith(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                  ),
                              const Icon(Icons.arrow_drop_down, size: 16, color: Colors.white70),
                            ]),
                          ),
                        ),
                        IconButton(
                          onPressed: widget.onReportIssue,
                          tooltip: _t(context, 'Report issue'),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                          icon: SvgPicture.asset(ProjectCommentStyle.reportAsset, width: 17.4871, height: 16.2683),
                        ),
                        Container(width: 1, height: 22, color: Colors.white.withValues(alpha: .2)),
                        IconButton(
                          onPressed:
                              widget.controller.selectedThread != null &&
                              widget.controller.canEditMessage(widget.controller.selectedThread!,
                                widget.controller.selectedThread!.visibleMessages.first, delete: true)
                              ? () => _editProjectComment(
                                  context,
                                  widget.controller,
                                  widget.controller.selectedThread!,
                                  widget
                                      .controller
                                      .selectedThread!
                                      .visibleMessages
                                      .first,
                                  true,
                                )
                              : null,
                          tooltip: _t(context, 'Delete selected comment'),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          icon: Opacity(
                            opacity: widget.controller.selectedThread == null
                                ? .4
                                : 1,
                            child: SvgPicture.asset(
                              ProjectCommentStyle.deleteAsset,
                              width: 17.166,
                              height: 17.487,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            if (widget.controller.hasStatusNotice)
              Padding(
                padding: const EdgeInsets.all(10),
                child: Text(
                  _t(
                    context,
                    widget.controller.statusMessage,
                  ),
                  style: ProjectCommentStyle.font.copyWith(
                    color: color,
                    fontSize: 14,
                  ),
                ),
              ),
            Expanded(
                child: threads.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            _t(context, 'No comments here yet.'),
                            textAlign: TextAlign.center,
                            style: ProjectCommentStyle.font.copyWith(
                              color: color,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      )
                    : ListView.separated(
                        scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: threads.length,
                        separatorBuilder: (_, __) =>
                            SizedBox(height: widget.dark ? 12 : 5),
                        itemBuilder: (context, index) {
                          final thread = threads[index];
                          return InkWell(
                            key: ValueKey('comment_list_thread_${thread.id}'),
                            onTap: () => widget.onOpen(thread),
                            borderRadius: BorderRadius.circular(12),
                            child: _CommentMessageRow(
                              controller: widget.controller,
                              thread: thread,
                              message: thread.visibleMessages.first,
                              dark: widget.dark,
                              location: widget.location(thread),
                              root: true,
                              onAskAI: widget.onAskAI,
                              onLocate:
                                  widget.currentTime != null &&
                                      widget.currentTime!(thread) == null
                                  ? null
                                  : () => widget.onLocate(thread),
                            ),
                          );
                        },
                      ),
              ),
          ],
        ),
      ),
    );
    return widget.dark ? content : MixroomFeedbackSurface(
      radius: 30,
      color: ProjectCommentStyle.light.withValues(alpha: .8),
      padding: EdgeInsets.zero,
      child: content,
    );
  }
}

class _CommentMessageRow extends StatelessWidget {
  const _CommentMessageRow({
    required this.controller,
    required this.thread,
    required this.message,
    required this.dark,
    required this.location,
    required this.root,
    this.onLocate,
    this.onClose,
    this.inCard = false,
    this.onAskAI,
  });
  final ProjectCommentsController controller;
  final ProjectCommentThread thread;
  final ProjectCommentMessage message;
  final bool dark, root, inCard;
  final String location;
  final VoidCallback? onLocate, onClose;
  final AskProjectComment? onAskAI;

  @override
  Widget build(BuildContext context) {
    final color = dark ? ProjectCommentStyle.light : ProjectCommentStyle.ink;
    final style = ProjectCommentStyle.font.copyWith(
      color: color,
      fontSize: 14,
      height: 1.4,
      fontWeight: FontWeight.w600,
    );
    if (!message.isDeleted &&
        !thread.isDeleted &&
        controller.translations != null) {
      return ProjectCommentTranslationText(
        key: ValueKey('comment_translation_text_${message.id}'),
        translations: controller.translations!,
        threadId: thread.id,
        messageId: message.id,
        original: message.originalText,
        style: style,
        builder: (text, items, onSelected) =>
            _buildRow(context, text, items, onSelected),
      );
    }
    return _buildRow(
      context,
      Text(
        message.originalText,
        style: style,
      ),
      const [],
      (_) {},
    );
  }

  Widget _buildRow(
    BuildContext context, Widget text,
    List<PopupMenuEntry<String>> translationItems,
    ValueChanged<String> onTranslationAction,
  ) {
    final color = dark ? ProjectCommentStyle.light : ProjectCommentStyle.ink;
    final display = controller.displayFor(message);
    final name = _authorName(context, display);
    final access = display['accessLabel'];
    final authorLabel =
        '$name | ${_t(context, access is String && access.isNotEmpty ? access : 'Access unavailable')}';
    final time = TimeOfDay.fromDateTime(message.createdAtUtc.toLocal())
        .format(context);
    final sync = controller.syncStatusFor(thread.id, messageId: message.id);
    final resolved = thread.status == ProjectCommentStatus.resolved;
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onLocate != null)
          _assetAction(
            context,
            ProjectCommentStyle.locateAsset,
            'Locate comment',
            onLocate!,
            color,
          ),
        if (onAskAI != null && !message.isDeleted && !thread.isDeleted)
          SizedBox(
            width: 36,
            height: inCard ? 24 : 32,
            child: IconButton(
              key: ValueKey('comment_ask_ai_${message.id}'),
              padding: EdgeInsets.zero,
              tooltip: _t(context, 'Ask AI'),
              onPressed: () => onAskAI!(thread, message),
              icon: Opacity(
                opacity: .6,
                child: SizedBox(
                  width: 21,
                  height: 13,
                  child: Center(
                    child: Image.asset(
                      ProjectCommentStyle.assistanceAsset,
                      width: 20.6852,
                      height: 13,
                      cacheWidth: 160,
                      fit: BoxFit.fill,
                      color: color,
                      colorBlendMode: BlendMode.srcIn,
                      excludeFromSemantics: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (root &&
            (!controller.isCloud || controller.cloudReader!.canResolve))
          _assetAction(
            context,
            ProjectCommentStyle.resolveAsset,
            resolved ? 'Reopen comment' : 'Resolve comment',
            controller.canResolveThread(thread)
                ? () =>
                      unawaited(controller.setResolved(thread.id, !resolved))
                : null,
            resolved
                ? const Color(0xFF0082FF)
                : color,
            size: const Size(16, 16),
            opacity: resolved ? 1 : .6,
          ),
        if (controller.canEditMessage(thread, message, delete: true))
          KeyedSubtree(
            key: ValueKey('comment_delete_${message.id}'),
            child: _assetAction(
              context,
              ProjectCommentStyle.deleteAsset,
              'Delete comment',
              () => unawaited(
                _editProjectComment(
                  context,
                  controller,
                  thread,
                  message,
                  true,
                ),
              ),
              color,
              size: const Size(16, 16.3),
            ),
          ),
        if (translationItems.isNotEmpty ||
            controller.canEditMessage(thread, message) ||
            controller.canEditMessage(thread, message, delete: true) ||
            root && controller.canDeleteThread(thread))
          SizedBox(
            width: 28,
            height: inCard ? 24 : 32,
            child: _CommentMenuButton(
              tooltip: _t(context, 'Comment actions'),
              child: Center(
                child: Icon(
                  Icons.more_horiz,
                  color: color.withValues(alpha: .6),
                  size: 16,
                ),
              ),
              onSelected: (action) {
                if (action == 'translate' ||
                    action == 'translation-settings') {
                  onTranslationAction(action);
                } else {
                  unawaited(
                    _editProjectComment(
                      context,
                      controller,
                      thread,
                      message,
                      action != 'edit',
                      deleteThread: action == 'delete-thread',
                    ),
                  );
                }
              },
              itemBuilder: (context) => [
                ...translationItems,
                if (translationItems.isNotEmpty &&
                    (controller.canEditMessage(thread, message) ||
                        root && controller.canDeleteThread(thread)))
                  const PopupMenuDivider(),
                if (controller.canEditMessage(thread, message))
                  PopupMenuItem(
                    value: 'edit',
                    enabled: controller.canEditMessage(thread, message),
                    child: Text(
                      _t(context, 'Edit'),
                      style: EditorPopupStyle.text,
                    ),
                  ),
                if (controller.canEditMessage(thread, message, delete: true))
                  PopupMenuItem(
                    value: 'delete',
                    enabled: controller.canEditMessage(
                      thread,
                      message,
                      delete: true,
                    ),
                    child: Text(
                      _t(context, 'Delete'),
                      style: EditorPopupStyle.text,
                    ),
                  ),
                if (root && controller.canDeleteThread(thread))
                  PopupMenuItem(
                    value: 'delete-thread',
                    child: Text(
                      _t(context, 'Delete thread'),
                      style: EditorPopupStyle.text,
                    ),
                  ),
              ],
            ),
          ),
        if (onClose != null)
          IconButton(
            style: const ButtonStyle(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            tooltip: _t(context, 'Close'),
            onPressed: onClose,
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(width: 28, height: inCard ? 24 : 32),
            icon: Icon(
              Icons.close_rounded,
              color: color.withValues(alpha: .6),
              size: 14,
            ),
          ),
      ],
    );
    final body = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: inCard ? 0 : 2),
          child: ProjectCommentAvatar(author: display),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Tooltip(
                      message:
                          '$authorLabel\n${message.createdAtUtc.toLocal()} · $location',
                      child: Text(
                        authorLabel,
                        key: ValueKey('comment_author_${message.id}'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: ProjectCommentStyle.font.copyWith(
                          fontSize: inCard ? 13 : 14,
                          fontWeight: FontWeight.w600,
                          color: color.withValues(alpha: .6),
                        ),
                      ),
                    ),
                  ),
                  if (!dark) actions,
                ],
              ),
              SizedBox(height: inCard ? 2 : 3),
              text,
              if (inCard || sync != null && sync != 'Synced')
                Text(
                  inCard
                      ? '$time${sync == null ? '' : ' · ${_t(context, sync)}'}'
                      : _t(context, sync!),
                  key: ValueKey('comment_metadata_${message.id}'),
                  style: ProjectCommentStyle.font.copyWith(
                    fontSize: 12,
                    color: color.withValues(alpha: .6),
                  ),
                ),
              if (root && thread.visibleMessages.length > 1 && onLocate != null)
                Text(
                  L10n.translateWithParams(
                    context,
                    thread.visibleMessages.length == 2 ? '{count} reply' : '{count} replies',
                    {'count': '${thread.visibleMessages.length - 1}'},
                  ),
                  style: ProjectCommentStyle.font.copyWith(
                    fontSize: 12,
                    color: color.withValues(alpha: .6),
                  ),
                ),
              if (dark) actions,
            ],
          ),
        ),
      ],
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: dark || inCard ? 0 : 5,
        vertical: inCard ? 2 : 4,
      ),
      child: body,
    );
  }

  Widget _assetAction(
    BuildContext context,
    String asset,
    String label,
    VoidCallback? onTap,
    Color color, {
    Size size = const Size(16.5, 16.5),
    double opacity = .6,
  }) => IconButton(
    style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
    tooltip: _t(context, label),
    onPressed: controller.posting ? null : onTap,
    constraints: BoxConstraints.tightFor(width: 28, height: inCard ? 24 : 32),
    padding: EdgeInsets.zero,
    icon: SvgPicture.asset(
      asset,
      width: size.width,
      height: size.height,
      colorFilter: ColorFilter.mode(
        color.withValues(alpha: opacity),
        BlendMode.srcIn,
      ),
    ),
  );
}

Future<void> _editProjectComment(
  BuildContext context,
  ProjectCommentsController controller,
  ProjectCommentThread thread,
  ProjectCommentMessage message,
  bool delete, {
  bool deleteThread = false,
}) async {
  await showDialog<void>(context: context, barrierDismissible: false,
    builder: (_) => _EditProjectCommentDialog(controller: controller, thread: thread, message: message, delete: delete, deleteThread: deleteThread));
}

class _EditProjectCommentDialog extends StatefulWidget {
  const _EditProjectCommentDialog({required this.controller, required this.thread, required this.message, required this.delete, this.deleteThread = false});
  final ProjectCommentsController controller;
  final ProjectCommentThread thread;
  final ProjectCommentMessage message;
  final bool delete;
  final bool deleteThread;
  @override
  State<_EditProjectCommentDialog> createState() => _EditProjectCommentDialogState();
}

class _EditProjectCommentDialogState extends State<_EditProjectCommentDialog> {
  late final input = TextEditingController(text: widget.controller.editTextFor(widget.message));
  bool saving = false, failed = false;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => PopScope(canPop: !saving, child: EditorGlassAlertDialog(
    title: Text(_t(context, widget.deleteThread ? 'Delete thread?' : widget.delete ? 'Delete comment?' : 'Edit comment')),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      if (widget.delete) Text(_t(context,
        widget.deleteThread ? 'This will delete the comment and all replies.' : widget.controller.isCloud && widget.message.version == 0 && widget.thread.messages.first.id == widget.message.id
          ? 'If this comment has not been sent, its unsent replies will also be removed.'
          : 'Replies will remain in the discussion.'), style: EditorPopupStyle.text)
      else TextField(controller: input, autofocus: true, enabled: !saving,
        minLines: 2, maxLines: 6, style: EditorPopupStyle.text),
      if (failed) Padding(padding: const EdgeInsets.only(top: 12), child: Text(
        _t(context, 'Comments could not be saved. Your draft is kept. Try again.'), style: EditorPopupStyle.text)),
    ]),
    actions: [
      EditorPopupButton(onPressed: saving ? null : () => Navigator.pop(context), child: Text(_t(context, 'Cancel'))),
      EditorPopupButton(primary: true, onPressed: saving ? null : () async {
        if (!widget.delete && (input.text.trim().isEmpty || input.value.composing.isValid && !input.value.composing.isCollapsed)) return;
        setState(() { saving = true; failed = false; });
        final saved = widget.deleteThread
          ? await widget.controller.deleteThread(widget.thread.id)
          : await widget.controller.editMessage(widget.thread.id, widget.message.id, input.text, delete: widget.delete);
        if (!context.mounted) return;
        if (saved) { Navigator.pop(context); }
        else { setState(() { saving = false; failed = true; }); }
      }, child: Text(_t(context, widget.delete ? 'Delete' : 'Save'))),
    ],
  ));
}

class CommentPinPlacement {
  const CommentPinPlacement({
    required this.id,
    required this.position,
    required this.laneHeight,
    required this.author,
    this.draft = false,
  });
  final String id;

  /// The source point's x and current lane's top y, in timeline widget space.
  final Offset position;
  final double laneHeight;
  final Map<String, Object?> author;
  final bool draft;
}

class ProjectCommentsTimelineOverlay extends StatelessWidget {
  const ProjectCommentsTimelineOverlay({
    super.key,
    required this.controller,
    required this.pins,
    required this.replyFocus,
    required this.location,
    this.onAskAI,
    this.keepListOnClose = false,
    this.rightInset = 0,
    this.movingPinId,
    this.onMoveStart,
    this.onMoveUpdate,
    this.onMoveEnd,
    this.onMoveCancel,
    this.onPan,
    this.onPanStart,
    this.onPanEnd,
  });
  final String? movingPinId;
  final ValueChanged<CommentPinPlacement>? onMoveStart;
  final void Function(CommentPinPlacement, Offset)? onMoveUpdate;
  final VoidCallback? onMoveEnd, onMoveCancel;
  final ValueChanged<Offset>? onPan;
  final VoidCallback? onPanStart, onPanEnd;
  final ProjectCommentsController controller;
  final List<CommentPinPlacement> pins;
  final FocusNode replyFocus;
  final String location;
  final AskProjectComment? onAskAI;
  final bool keepListOnClose;
  final double rightInset;

  Future<void> _openPin(BuildContext context, CommentPinPlacement pin) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final overlapping = pins
        .where(
          (other) =>
              !other.draft &&
              (other.position.dx - pin.position.dx).abs() < 24 &&
              ((other.position.dy + other.laneHeight) -
                          (pin.position.dy + pin.laneHeight))
                      .abs() <
                  24,
        )
        .toList();
    if (overlapping.length < 2) {
      controller.openThread(pin.id);
      return;
    }
    final box = context.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final point = box.localToGlobal(
      pin.position + Offset(0, pin.laneHeight),
      ancestor: overlay,
    );
    final id = await showEditorGlassMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(point.dx, point.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: overlapping.map((placement) {
        final thread = controller.threads.firstWhere(
          (t) => t.id == placement.id,
        );
        final message = thread.visibleMessages.first;
        return PopupMenuItem(
          value: placement.id,
          child: Text(
            message.originalText,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: EditorPopupStyle.text,
          ),
        );
      }).toList(),
    );
    if (id != null && context.mounted) controller.openThread(id);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      CommentPinPlacement? selected;
      for (final pin in pins) {
        if (!pin.draft && pin.id == controller.selectedThreadId) selected = pin;
      }
      final card = controller.isThreadOpen && controller.selectedThread != null &&
          movingPinId != controller.selectedThreadId;
      final right = math.max(8.0, rightInset + 8);
      final width = math.min(352.0, math.max(0.0, bounds.maxWidth - right - 8));
      final selectedX = selected?.position.dx ?? bounds.maxWidth / 2;
      final left = (selectedX - 124)
          .clamp(8.0, math.max(8.0, bounds.maxWidth - width - right))
          .toDouble();
      final attachedPointer = selected != null &&
          selectedX >= left && selectedX <= left + width;
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      final availableBottom = math.max(148.0, bounds.maxHeight - keyboard - 72);
      final top =
          ((selected?.position.dy ?? 40) + (selected?.laneHeight ?? 0) + 14)
              .clamp(40.0, math.max(40.0, availableBottom - 110))
              .toDouble();
      bool isSelected(CommentPinPlacement pin) => pin.draft ||
          controller.isThreadOpen && pin.id == controller.selectedThreadId;
      return Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          for (final pin in pins)
            if (pin.position.dx >= 0 &&
                pin.position.dx <= bounds.maxWidth &&
                pin.position.dy + pin.laneHeight >= 0 &&
                pin.position.dy < bounds.maxHeight)
              Positioned(
                left:
                    pin.position.dx -
                    (isSelected(pin) ? 22.5 : 20),
                top: pin.position.dy - 5,
                child: IgnorePointer(
                  ignoring: pin.draft,
                  // Keep the selected marker interactive beneath the decorative
                  // card pointer. Opacity preserves hit testing and gesture state.
                  child: Opacity(
                    opacity: card && attachedPointer &&
                        pin.id == controller.selectedThreadId ? 0 : 1,
                    child: ProjectCommentPin(
                      key: ValueKey('comment_pin_${pin.id}'),
                      author: pin.author,
                      height: pin.laneHeight,
                      selected: isSelected(pin),
                      moving: pin.id == movingPinId,
                      onTap: pin.draft ? () {} : () => _openPin(context, pin),
                      onMoveStart: !pin.draft && onMoveStart != null &&
                          controller.threads.any((t) => t.id == pin.id && controller.canMoveThread(t))
                          ? () => onMoveStart!(pin) : null,
                      onMoveUpdate: onMoveUpdate == null ? null :
                          (delta) => onMoveUpdate!(pin, delta),
                      onMoveEnd: onMoveEnd,
                      onMoveCancel: onMoveCancel,
                      onPan: onPan, onPanStart: onPanStart, onPanEnd: onPanEnd,
                    ),
                  ),
                ),
              ),
          if (card) ...[
            // The Figma union supplies the stem/pointer. Clip its fixed card body;
            // the native body below can wrap replies and accessibility text.
            if (selected != null && attachedPointer)
              Positioned(
                left: left,
                top: selected.position.dy,
                width: width,
                height: math.max(0.0, top - selected.position.dy),
                child: IgnorePointer(
                  child: ClipRect(
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: selectedX - left - 134,
                          bottom: -108,
                          child: SvgPicture.asset(
                            ProjectCommentStyle.threadAsset,
                            width: 372,
                            height: 229,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Positioned(
              left: left,
              top: top,
              width: width,
              child: ProjectCommentThreadCard(
                controller: controller,
                replyFocus: replyFocus,
                maxHeight: math.max(
                  98.0,
                  math.min(300.0, availableBottom - top),
                ),
                location: location,
                onAskAI: onAskAI,
                onClose: () {
                  replyFocus.unfocus();
                  controller.closeThread(keepList: keepListOnClose);
                },
              ),
            ),
          ],
        ],
      );
    },
  );
}
