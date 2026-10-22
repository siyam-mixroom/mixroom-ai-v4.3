import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/project_comment_assistance_cache.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/models/project_comment_suggestion.dart';

import 'package:mixroom/widgets/editor_chat_ui.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';

class CommentSuggestionAccessAction {
  const CommentSuggestionAccessAction(this.label, this.icon, this.onPressed);
  final String label;
  final IconData icon;
  final VoidCallback onPressed;
}

/// The private opening exchange for a comment. The editor owns execution and
/// conversation handoff; this surface never changes comments or music itself.
class ProjectCommentAssistanceView extends StatefulWidget {
  const ProjectCommentAssistanceView({
    super.key,
    required this.auth,
    required this.comments,
    required this.service,
    required this.capture,
    required this.isOpeningCurrent,
    required this.sourceText,
    required this.location,
    required this.onClose,
    this.onResult,
    this.onGenerated,
    this.onContinueInChat,
    this.onUseSuggestion,
    this.onResumeInChat,
    this.onCancelUse,
    this.openCache,
    this.cachedResult,
    this.suggestionAccessActions = const [],
  });

  final AuthService auth;
  final ProjectCommentsController comments;
  final ProjectCommentAssistanceService service;
  final CommentAssistanceRequest Function() capture;
  final bool Function() isOpeningCurrent;
  final String sourceText, location;
  final VoidCallback onClose;
  final ValueChanged<CommentAssistanceResult>? onResult;
  final void Function(CommentAssistanceRequest, CommentAssistanceResult)?
  onGenerated;
  final void Function(CommentAssistanceRequest, CommentAssistanceResult)?
  onContinueInChat;
  final Future<CommentSuggestionUseResult> Function(
    CommentAssistanceRequest, CommentAssistanceResult)? onUseSuggestion;
  final VoidCallback? onResumeInChat, onCancelUse;
  final Future<ProjectCommentAssistanceCache> Function()? openCache;
  final CommentAssistanceResult? cachedResult;
  final List<CommentSuggestionAccessAction> suggestionAccessActions;

  @override
  State<ProjectCommentAssistanceView> createState() =>
      _ProjectCommentAssistanceViewState();
}

class _ProjectCommentAssistanceViewState
    extends State<ProjectCommentAssistanceView> {
  CommentAssistanceOperation? _operation;
  CommentAssistanceRequest? _request;
  CommentAssistanceResult? _result;
  CommentAssistanceFailure? _failure;
  bool _busy = false, _changed = false, _closing = false, _using = false;
  CommentSuggestionUseResult? _useResult;
  bool _cacheUnavailable = false, _saveFailed = false;
  int _attempt = 0;
  final _replyKey = GlobalKey();
  final _keyboardFocus = FocusNode(debugLabel: 'Comment assistance');
  late final String? _account;
  late final int _session;

  String _t(String text) => L10n.translate(context, text);

  @override
  void initState() {
    super.initState();
    _account = widget.auth.signedInUser?.userId;
    _session = widget.auth.sessionGeneration;
    widget.auth.addListener(_validate);
    widget.comments.addListener(_validate);
    unawaited(_ask(useCache: true));
    // The waveform button can retain focus in the editor's existing scope.
    // Take focus once on opening so Escape belongs to this private surface.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !_closing &&
          widget.isOpeningCurrent() &&
          widget.comments.enabled &&
          widget.auth.signedInUser?.userId == _account &&
          widget.auth.sessionGeneration == _session) {
        _keyboardFocus.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(covariant ProjectCommentAssistanceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Locale/music can change through an editor rebuild without a comment event.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _validate();
    });
  }

  bool _matches(CommentAssistanceRequest request) {
    try {
      return widget.isOpeningCurrent() &&
          widget.comments.enabled &&
          request.sourceFingerprint == widget.capture().sourceFingerprint;
    } catch (_) {
      return false;
    }
  }

  bool _sameSource() {
    try {
      // A verified music edit can reattach/split the comment's clip. Keep its
      // completion visible, while edits to the actual message still invalidate it.
      final before = Map<String, dynamic>.from(_request!.toJson()['source'] as Map)..remove('anchor');
      final after = Map<String, dynamic>.from(widget.capture().toJson()['source'] as Map)..remove('anchor');
      return jsonEncode(before) == jsonEncode(after);
    } catch (_) { return false; }
  }

  void _validate() {
    if (!mounted || _closing) return;
    if (!widget.isOpeningCurrent() ||
        !widget.comments.enabled ||
        widget.auth.signedInUser?.userId != _account ||
        widget.auth.sessionGeneration != _session) {
      _close();
      return;
    }
    if (_using) {
      if (!_sameSource()) _close();
      return;
    }
    final sourceOnly = _useResult?.applied == true;
    bool matches = _request == null || _matches(_request!);
    if (sourceOnly && _request != null) {
      matches = _sameSource();
    }
    if (_request != null && !_changed && !matches) {
      _attempt++;
      _operation?.cancel();
      setState(() {
        _changed = true;
        _busy = false;
        _result = null;
      });
    }
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    if (_using) widget.onCancelUse?.call();
    _attempt++;
    _operation?.cancel();
    widget.onClose();
  }

  Future<void> _ask({bool useCache = false}) async {
    if (_using) return;
    _useResult = null;
    final attempt = ++_attempt;
    _operation?.cancel();
    _operation?.dispose();
    _operation = null;
    setState(() {
      _busy = true;
      _changed = false;
      _failure = null;
      _result = null;
      _cacheUnavailable = _saveFailed = false;
    });
    CommentAssistanceOperation? operation;
    try {
      final request = widget.capture();
      _request = request;
      _revealReply(attempt);
      operation = CommentAssistanceOperation(
        auth: widget.auth,
        request: request,
        isCurrent: () => _matches(request),
      );
      _operation = operation;
      Future<T> guarded<T>(Future<T> work) => Future.any([
        work,
        operation!.aborted.then<T>(
          (_) => throw const CommentAssistanceException(
            CommentAssistanceFailure.cancelled,
          ),
        ),
      ]);
      ProjectCommentAssistanceCache? cache;
      CommentAssistanceResult? cached = useCache ? widget.cachedResult : null;
      if (widget.openCache != null) {
        try {
          final opened = await guarded(widget.openCache!());
          cache = opened;
          operation.check();
          if (useCache) {
            final lookup = await guarded(opened.lookup(request, operation));
            operation.check();
            if (lookup.status == CommentAssistanceCacheStatus.stale ||
                lookup.status == CommentAssistanceCacheStatus.unavailable) {
              if (mounted && attempt == _attempt) {
                setState(() {
                  _busy = false;
                  _changed =
                      lookup.status == CommentAssistanceCacheStatus.stale;
                  _cacheUnavailable = !_changed;
                });
              }
              return;
            }
            cached = lookup.result;
          }
        } catch (_) {
          operation.check();
          if (useCache) {
            if (mounted && attempt == _attempt) {
              setState(() {
                _busy = false;
                _cacheUnavailable = true;
              });
            }
            return;
          }
          // Explicit regeneration remains possible even if optional storage fails.
          cache = null;
        }
      }
      final reused =
          cached != null &&
          cached.sourceFingerprint == request.sourceFingerprint;
      final result = reused ? cached : await widget.service.suggest(operation);
      operation.check();
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _result = result;
        _busy = false;
      });
      _revealReply(attempt);
      widget.onResult?.call(result);
      if (!reused) {
        try {
          widget.onGenerated?.call(request, result);
        } catch (_) {}
      }
      if (!reused && widget.openCache != null) {
        if (cache == null) {
          setState(() {
            _saveFailed = true;
          });
        } else {
          // A successful answer owns a finite save independent of surface lifetime.
          // The cache keeps its original namespace and a separate session fence.
          unawaited(
            cache.save(request, result, widget.auth).then((saved) {
              if (mounted &&
                  !_closing &&
                  attempt == _attempt &&
                  _matches(request)) {
                setState(() {
                  _saveFailed = !saved;
                });
              }
            }),
          );
        }
      }
    } on CommentAssistanceException catch (error) {
      if (mounted && attempt == _attempt) {
        setState(() {
          _failure = error.failure;
          _busy = false;
        });
      }
    } catch (_) {
      if (mounted && attempt == _attempt) {
        setState(() {
          _failure = CommentAssistanceFailure.invalidRequest;
          _busy = false;
        });
      }
    } finally {
      operation?.dispose();
      if (identical(_operation, operation)) _operation = null;
    }
  }

  // Keep a long forwarded comment from hiding the opening response. This only
  // scrolls this private exchange and never focuses or changes any composer.
  void _revealReply(int attempt) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closing || attempt != _attempt) return;
      final reply = _replyKey.currentContext;
      if (reply != null) {
        unawaited(Scrollable.ensureVisible(reply, alignment: .1));
      }
    });
  }

  String _locationLabel(Map? target) {
    if (target == null) return widget.location;
    final unavailable = target['kind'] == 'unavailable';
    final location = unavailable
        ? _request!.toJson()['source']['creation_context'] as Map
        : target;
    final milliseconds = (location['timeUs'] as int) ~/ 1000;
    final minutes = milliseconds ~/ 60000;
    final seconds = ((milliseconds % 60000) / 1000)
        .toStringAsFixed(3)
        .padLeft(6, '0');
    final labels = <String>{
      if (location['clipLabel'] case final String label) label,
      if (location['laneLabel'] case final String label) label,
    }..remove('');
    return [
      if (unavailable) _t('Location unavailable'),
      ...labels,
      '$minutes:$seconds',
    ].join(' · ');
  }

  // Match the existing project-chat messages: blue outgoing context, neutral
  // Mixroom replies, 18 px corners and the same 14/10 px content padding.
  Widget _messageBubble({required bool source, required Widget child}) =>
      LayoutBuilder(
        builder: (context, bounds) => Align(
          alignment: source ? Alignment.centerRight : Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: bounds.maxWidth * .94),
            child: Container(
              key: Key(
                source
                    ? 'comment_assistance_context'
                    : 'comment_assistance_reply',
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: source
                    ? const Color.fromRGBO(25, 94, 160, .42)
                    : const Color.fromRGBO(244, 244, 244, .18),
                borderRadius: BorderRadius.circular(18),
              ),
              child: child,
            ),
          ),
        ),
      );

  static const _messageText = TextStyle(
    fontFamily: 'Pretendard',
    fontSize: 15,
    fontWeight: FontWeight.w500,
    height: 1.2,
    color: Colors.white,
  );

  void _cancel() {
    _attempt++;
    _operation?.cancel();
    setState(() {
      _busy = false;
      _failure = CommentAssistanceFailure.cancelled;
    });
  }

  @override
  void dispose() {
    if (_using && !_closing) widget.onCancelUse?.call();
    _attempt++;
    _operation?.dispose();
    widget.auth.removeListener(_validate);
    widget.comments.removeListener(_validate);
    _keyboardFocus.dispose();
    super.dispose();
  }

  String get _failureText => _cacheUnavailable
      ? 'Saved suggestions could not be read. Ask again to generate a new suggestion.'
      : _changed
      ? 'The comment or project changed. Ask AI again.'
      : switch (_failure) {
          CommentAssistanceFailure.authentication =>
            'Sign in to ask AI about this comment.',
          CommentAssistanceFailure.limit => 'Your AI prompt allowance has been reached. Try again when it resets.',
          CommentAssistanceFailure.timeout =>
            'AI assistance timed out. Try again.',
          CommentAssistanceFailure.cancelled => 'Request cancelled.',
          CommentAssistanceFailure.invalidRequest =>
            'This comment is unavailable for AI assistance.',
          CommentAssistanceFailure.invalidResponse =>
            'AI could not return a complete suggestion. Try again.',
          _ => 'AI assistance is unavailable. Check your connection and try again.',
        };

  Future<void> _useSuggestion() async {
    if (_using || _request == null || _result == null || !_matches(_request!)) return;
    setState(() { _using = true; _useResult = null; });
    CommentSuggestionUseResult result;
    try {
      result = await widget.onUseSuggestion!(_request!, _result!);
    } catch (_) {
      result = const CommentSuggestionUseResult(applied: false,
        message: 'AI changes could not be prepared. Nothing was changed. Try again.');
    }
    if (!mounted || _closing) return;
    setState(() { _using = false; _useResult = result; });
    _validate();
  }

  Widget _buildSuggestionActions() {
    if (widget.onContinueInChat == null ||
        _request == null ||
        _result == null) {
      return const SizedBox.shrink();
    }
    Widget action;
    if (widget.suggestionAccessActions.isNotEmpty) {
      action = Wrap(spacing: 8, runSpacing: 8, children: [
        for (final item in widget.suggestionAccessActions)
          EditorChatHeaderAction(key: Key('comment_suggestion_${item.label}'),
            label: _t(item.label), icon: item.icon, onPressed: item.onPressed),
      ]);
    } else if (_using) {
      action = Row(children: [
        const SizedBox.square(dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 1.5, color: Colors.white70)),
        const SizedBox(width: 10),
        Text(_t('Thinking…'), style: _messageText),
      ]);
    } else if (_useResult?.applied == true) {
      action = const Icon(Icons.check_circle_outline_rounded, color: Colors.white70);
    } else if (widget.onUseSuggestion != null && _useResult?.inChat != true &&
        _request!.toJson()['current_context']['target']['kind'] != 'unavailable') {
      action = EditorChatHeaderAction(
        key: const Key('comment_suggestion_use'), label: _t('Use suggestion'),
        icon: Icons.auto_awesome_outlined,
        onPressed: _matches(_request!) ? () => unawaited(_useSuggestion()) : null,
      );
    } else {
      action = EditorChatHeaderAction(
        key: const Key('comment_suggestion_continue_chat'),
        label: _t('Continue in AI chat'), icon: Icons.chat_bubble_outline_rounded,
        onPressed: _matches(_request!) ? () {
          if (_useResult?.inChat == true && widget.onResumeInChat != null) {
            widget.onResumeInChat!();
          } else {
            widget.onContinueInChat!(_request!, _result!);
          }
        } : null,
      );
    }
    return Padding(padding: const EdgeInsets.only(top: 14), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_useResult case final result?) ...[
          Semantics(liveRegion: true, child: SelectableText(
            result.message.isNotEmpty ? _t(result.message) : _t(result.applied
              ? 'Applied 1 change.' : 'No changes were prepared. Nothing was changed.'),
            key: const Key('comment_suggestion_result'), style: _messageText)),
          const SizedBox(height: 10),
        ],
        action,
      ],
    ));
  }

  @override
  Widget build(BuildContext context) {
    // A revoked session must not keep private text visible.
    if (widget.auth.signedInUser?.userId != _account ||
        widget.auth.sessionGeneration != _session) {
      return const SizedBox.shrink();
    }
    final source = _request?.toJson()['source'] as Map?;
    final target = _request?.toJson()['current_context']['target'] as Map?;
    final unavailable = target?['kind'] == 'unavailable';
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: Focus(
        focusNode: _keyboardFocus,
        autofocus: true,
        child: Material(
          key: const Key('project_comment_assistance'),
          color: Colors.transparent,
          child: EditorChatSurface(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 10, 8),
                  child: Row(
                    children: [
                      EditorChatHeaderAction(
                        label: _t('Back to comments'),
                        icon: Icons.arrow_back_rounded,
                        iconOnly: true,
                        onPressed: _close,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _t('Private chat'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: EditorPopupStyle.text.copyWith(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      EditorChatHeaderAction(
                        label: _t('Close'),
                        icon: Icons.close_rounded,
                        iconOnly: true,
                        onPressed: _close,
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: EditorPopupStyle.divider),
                Expanded(
                  child: EditorPopupScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _messageBubble(
                          source: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _t('Source comment'),
                                style: EditorPopupStyle.text.copyWith(
                                  fontSize: 11,
                                  color: Colors.white70,
                                ),
                              ),
                              const SizedBox(height: 6),
                              SelectableText(
                                source?['text'] as String? ?? widget.sourceText,
                                style: _messageText,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _locationLabel(target),
                                key: const Key('comment_assistance_location'),
                                style: EditorPopupStyle.text.copyWith(
                                  fontSize: 11,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (unavailable)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              _t(
                                'Location unavailable. The suggestion uses the original comment context.',
                              ),
                              style: EditorPopupStyle.text.copyWith(
                                fontSize: 12,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            Image.asset(
                              'assets/short_white_splash.png',
                              width: 25,
                              height: 16,
                              excludeFromSemantics: true,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Mixroom',
                              style: EditorPopupStyle.text.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        KeyedSubtree(
                          key: _replyKey,
                          child: _messageBubble(
                            source: false,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_busy)
                                  Row(
                                    children: [
                                      const SizedBox.square(
                                        dimension: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.5,
                                          color: Colors.white70,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          _t('Thinking…'),
                                          style: _messageText,
                                        ),
                                      ),
                                    ],
                                  )
                                else if (_result != null)
                                  SelectableText(
                                    _result!.text,
                                    key: const Key(
                                      'comment_assistance_suggestion',
                                    ),
                                    style: _messageText,
                                  )
                                else
                                  Semantics(
                                    liveRegion: true,
                                    child: Text(
                                      _t(_failureText),
                                      key: const Key(
                                        'comment_assistance_status',
                                      ),
                                      style: _messageText,
                                    ),
                                  ),
                                if (_result != null) _buildSuggestionActions(),
                                if (_saveFailed) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    _t(
                                      'This suggestion could not be saved on this device. You can still read it here.',
                                    ),
                                    key: const Key(
                                      'comment_assistance_save_status',
                                    ),
                                    style: EditorPopupStyle.text.copyWith(
                                      fontSize: 12,
                                      color: Colors.white70,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 12),
                                if (_busy)
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: EditorChatHeaderAction(
                                      label: _t('Cancel'),
                                      icon: Icons.stop_rounded,
                                      onPressed: _cancel,
                                    ),
                                  )
                                else if (_result == null)
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: EditorChatHeaderAction(
                                      label: _t(
                                        _changed || _cacheUnavailable
                                            ? 'Ask again'
                                            : 'Try again',
                                      ),
                                      icon: Icons.refresh_rounded,
                                      onPressed: () => unawaited(_ask()),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _t('Private · Only you can see this'),
                          style: EditorPopupStyle.text.copyWith(
                            fontSize: 11,
                            color: Colors.white60,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
