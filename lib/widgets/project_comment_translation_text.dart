import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mixroom/helpers/project_comment_translations.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';

/// Translation text and menu actions, composed into the existing comment row.
class ProjectCommentTranslationText extends StatefulWidget {
  const ProjectCommentTranslationText({
    super.key,
    required this.translations,
    required this.threadId,
    required this.messageId,
    required this.original,
    required this.style,
    required this.builder,
  });
  final ProjectCommentTranslations translations;
  final String threadId, messageId, original;
  final TextStyle style;
  final Widget Function(
    Widget text,
    List<PopupMenuEntry<String>> items,
    ValueChanged<String> onSelected,
  )
  builder;
  @override
  State<ProjectCommentTranslationText> createState() => _TranslationTextState();
}

class _TranslationTextState extends State<ProjectCommentTranslationText> {
  CommentAssistanceRequest? _request;
  String _t(String text) => L10n.translate(context, text);
  @override
  void initState() {
    super.initState();
    widget.translations.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _capture();
  }

  @override
  void didUpdateWidget(covariant ProjectCommentTranslationText old) {
    super.didUpdateWidget(old);
    if (old.translations != widget.translations) {
      old.translations.removeListener(_changed);
      widget.translations.addListener(_changed);
    }
    _capture();
  }

  void _capture() {
    try {
      _request = widget.translations.request(
        widget.threadId,
        widget.messageId,
        L10n.getDeviceLocale(context).languageCode,
      );
    } catch (_) {
      _request = null;
    }
    final request = _request;
    if (request != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _request?.sourceFingerprint == request.sourceFingerprint) {
          unawaited(
            widget.translations.load(
              request,
              isSourceVisible: () =>
                  mounted &&
                  _request?.sourceFingerprint == request.sourceFingerprint,
            ),
          );
        }
      });
    }
  }

  void _changed() {
    if (mounted) setState(_capture);
  }

  @override
  void dispose() {
    widget.translations.removeListener(_changed);
    super.dispose();
  }

  Future<void> _configure(String choice) async {
    final translations = widget.translations;
    var auto = translations.automatic;
    var language = translations.languageOverride;
    if (choice == 'auto') {
      if (!auto) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => EditorGlassAlertDialog(
            title: Text(_t('Automatically translate comments')),
            content: Text(
              _t(
                'Visible comments will be translated using your AI allowance. Originals are kept. You can turn this off at any time.',
              ),
            ),
            actions: [
              EditorPopupButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(_t('Cancel')),
              ),
              EditorPopupButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(_t('Turn on')),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }
      auto = !auto;
    } else {
      language = choice == 'default' ? null : choice;
    }
    await translations.configure(language: language, auto: auto);
  }

  Future<void> _showSettings(BuildContext anchor) async {
    final box = anchor.findRenderObject() as RenderBox;
    final overlay = Overlay.of(anchor).context.findRenderObject() as RenderBox;
    final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final translations = widget.translations;
    final choice = await showEditorGlassMenu<String>(
      context: anchor,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 300),
      items: [
        for (final option in const {
          'default': 'App language',
          'en': 'English',
          'ko': 'Korean',
          'ja': 'Japanese',
        }.entries)
          CheckedPopupMenuItem(
            key: ValueKey('comment_translation_language_${option.key}'),
            value: option.key,
            checked: (translations.languageOverride ?? 'default') == option.key,
            child: Text(_t(option.value), style: EditorPopupStyle.text),
          ),
        const PopupMenuDivider(),
        CheckedPopupMenuItem(
          key: const ValueKey('comment_translation_auto'),
          value: 'auto',
          checked: translations.automatic,
          child: Text(
            _t('Automatically translate comments'),
            style: EditorPopupStyle.text,
          ),
        ),
        PopupMenuItem(
          enabled: false,
          child: Text(
            _t('Translation uses your AI allowance.'),
            style: EditorPopupStyle.text,
          ),
        ),
      ],
    );
    if (choice != null && mounted) await _configure(choice);
  }

  @override
  Widget build(BuildContext context) {
    final request = _request;
    if (request == null) {
      return widget.builder(
        Text(widget.original, style: widget.style),
        const [],
        (_) {},
      );
    }
    final translations = widget.translations;
    final item = translations.entry(request);
    final translated = item.text != null && !item.showOriginal;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (translated)
          Text(
            '${_t('Translation')} · ${request.toJson()['output_language'].toString().toUpperCase()}',
            style: widget.style.copyWith(
              fontSize: 12,
              color: widget.style.color?.withValues(alpha: .6),
            ),
          ),
        Text(translated ? item.text! : widget.original, style: widget.style),
        if (item.notice != null)
          Text(
            _t(item.notice!),
            style: widget.style.copyWith(
              fontSize: 12,
              color: widget.style.color?.withValues(alpha: .7),
            ),
          ),
      ],
    );
    return widget.builder(
      text,
      [
        PopupMenuItem(
          key: ValueKey('comment_translate_${widget.messageId}'),
          value: 'translate',
          enabled: !item.busy,
          child: Text(
            _t(
              item.busy
                  ? 'Translating…'
                  : item.text != null
                  ? translated
                        ? 'Show original'
                        : 'Show translation'
                  : 'Translate',
            ),
            style: EditorPopupStyle.text,
          ),
        ),
        PopupMenuItem(
          key: ValueKey('comment_translation_options_${widget.messageId}'),
          value: 'translation-settings',
          child: Text(_t('Translation settings'), style: EditorPopupStyle.text),
        ),
      ],
      (choice) {
        if (choice == 'translation-settings') {
          unawaited(_showSettings(context));
        } else if (choice == 'translate' && !item.busy) {
          if (item.text != null) {
            translations.toggleOriginal(request);
          } else {
            unawaited(
              translations.load(
                request,
                generate: true,
                isSourceVisible: () =>
                    mounted &&
                    _request?.sourceFingerprint == request.sourceFingerprint,
              ),
            );
            setState(() {});
          }
        }
      },
    );
  }
}
