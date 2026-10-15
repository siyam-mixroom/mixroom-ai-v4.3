import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'dart:math' as math;

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../l10n/l10n.dart';
import 'app_shell_figma.dart';
import 'popup_glass_material.dart';

/// Editor overlays use a restrained material over busy clips and track headers.
/// Native menu routes still own anchoring, focus, scrolling and dismissal.
abstract final class EditorPopupStyle {
  static const panelTint = Color.fromRGBO(244, 244, 244, .20);
  static const menuTint = panelTint;
  // Dimming beneath (not another glass layer above) the material keeps text
  // readable over bright clips and busy track headers. Optics stay standard.
  static const backer = Color.fromRGBO(0, 0, 0, .45);
  static const foreground = Color(0xFFF4F4F4);
  static const selectedForeground = Color(0xFF195EA0);
  static const selected = Color.fromRGBO(244, 244, 244, .80);
  static const divider = Color.fromRGBO(244, 244, 244, .16);
  static const text = TextStyle(
    fontFamily: 'Pretendard',
    fontSize: 14,
    fontWeight: FontWeight.w400,
    color: foreground,
    height: 1.4,
  );
}

class EditorPopupSurface extends StatelessWidget {
  const EditorPopupSurface({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.menu = false,
    this.radius = 24,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool menu;
  final double radius;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: GlassContainer(
      quality: PopupGlassMaterial.quality,
      useOwnLayer: true,
      clipBehavior: Clip.antiAlias,
      shape: LiquidRoundedRectangle(borderRadius: radius),
      settings: PopupGlassMaterial.settings(
        LiquidGlassSettings(
          glassColor: menu
              ? EditorPopupStyle.menuTint
              : EditorPopupStyle.panelTint,
          backerColor: EditorPopupStyle.backer,
        ),
      ),
      padding: padding,
      child: ListTileTheme(
        data: const ListTileThemeData(
          textColor: EditorPopupStyle.foreground,
          iconColor: EditorPopupStyle.foreground,
        ),
        child: DefaultTextStyle.merge(
          style: EditorPopupStyle.text,
          child: child,
        ),
      ),
    ),
  );
}

/// One edge scrollbar outside the content gutter, without the platform's
/// automatic duplicate scrollbar. Trackpad, touch and keyboard scrolling stay
/// native Flutter behavior and focused fields still scroll into view.
class EditorPopupScrollView extends StatefulWidget {
  const EditorPopupScrollView({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  State<EditorPopupScrollView> createState() => _EditorPopupScrollViewState();
}

class _EditorPopupScrollViewState extends State<EditorPopupScrollView> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PrimaryScrollController(
    controller: _controller,
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: ScrollbarTheme(
        data: ScrollbarTheme.of(context)
            .copyWith(crossAxisMargin: 4, mainAxisMargin: 14),
        child: Scrollbar(
          controller: _controller,
          thumbVisibility: true,
          thickness: 4,
          radius: const Radius.circular(4),
          child: SingleChildScrollView(
            primary: true,
            padding: widget.padding,
            child: widget.child,
          ),
        ),
      ),
    ),
  );
}

/// Numeric edits commit only on Apply/Enter. Cancellation and invalid input
/// must never change the caller's live audio value.
class EditorNumericInputDialog extends StatefulWidget {
  const EditorNumericInputDialog({
    super.key,
    required this.title,
    required this.initialValue,
    required this.min,
    required this.max,
    required this.suffix,
    this.fieldKey,
    this.applyKey,
  });

  final String title, suffix;
  final double initialValue, min, max;
  final Key? fieldKey, applyKey;

  @override
  State<EditorNumericInputDialog> createState() =>
      _EditorNumericInputDialogState();
}

class _EditorNumericInputDialogState extends State<EditorNumericInputDialog> {
  late final _controller = TextEditingController(
    text: widget.initialValue.toStringAsFixed(1),
  );
  String? _error;

  void _submit() {
    final value = double.tryParse(
      _controller.text.trim().replaceAll(',', '.').replaceAll('+', ''),
    );
    if (value == null || !value.isFinite) {
      setState(() => _error = L10n.translate(context, 'Enter a valid number.'));
      return;
    }
    Navigator.pop(context, value.clamp(widget.min, widget.max).toDouble());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EditorGlassAlertDialog(
    title: Text(widget.title),
    content: TextField(
      key: widget.fieldKey,
      controller: _controller,
      autofocus: true,
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      textInputAction: TextInputAction.done,
      style: EditorPopupStyle.text.copyWith(fontSize: 15),
      decoration: InputDecoration(
        suffixText: widget.suffix,
        suffixStyle: EditorPopupStyle.text,
        errorText: _error,
        helperStyle: EditorPopupStyle.text.copyWith(
          color: EditorPopupStyle.foreground.withValues(alpha: .70),
          fontSize: 12,
        ),
        helperText:
            '${widget.min.toStringAsFixed(0)} … ${widget.max.toStringAsFixed(0)} ${widget.suffix}',
        filled: true,
        fillColor: const Color.fromRGBO(244, 244, 244, .12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      EditorPopupButton(
        onPressed: () => Navigator.pop(context),
        child: Text(L10n.translate(context, 'Cancel')),
      ),
      EditorPopupButton(
        key: widget.applyKey,
        primary: true,
        onPressed: _submit,
        child: Text(L10n.translate(context, 'Apply')),
      ),
    ],
  );
}

class EditorPopupButton extends StatelessWidget {
  const EditorPopupButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.primary = false,
    this.danger = false,
    this.selected = false,
    this.glassColor,
    this.focusNode,
    this.autofocus = false,
    this.width,
    this.height,
    this.transparent = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  });

  final VoidCallback? onPressed;
  final Widget child;
  final bool primary, danger, selected, autofocus;
  final Color? glassColor;
  final FocusNode? focusNode;
  final double? width, height;
  final bool transparent;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      selected: selected,
      child: GlassButton.custom(
        onTap: onPressed ?? () {},
        enabled: onPressed != null,
        focusNode: focusNode,
        autofocus: autofocus,
        width: width,
        height: height,
        quality: GlassQuality.standard,
        useOwnLayer: true,
        style: transparent
            ? GlassButtonStyle.transparent
            : GlassButtonStyle.filled,
        shape: const LiquidRoundedRectangle(borderRadius: 16),
        settings: LiquidGlassSettings(
          glassColor:
              glassColor ??
              (selected
                  ? EditorPopupStyle.selected
                  : danger
                  ? kMixroomFeedbackDangerTint
                  : primary
                  ? kMixroomFeedbackPrimaryTint
                  : kMixroomFeedbackNeutralTint),
        ),
        interactionScale: reducedMotion ? 1 : .97,
        stretch: reducedMotion ? 0 : .15,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: height ?? 44),
          child: Padding(
            padding: padding,
            child: IconTheme.merge(
              data: IconThemeData(
                color: selected
                    ? EditorPopupStyle.selectedForeground
                    : EditorPopupStyle.foreground,
              ),
              child: DefaultTextStyle.merge(
                textAlign: TextAlign.center,
                textHeightBehavior: kMixroomActionTextHeightBehavior,
                style: EditorPopupStyle.text.copyWith(
                  fontWeight: FontWeight.w600,
                  color: selected
                      ? EditorPopupStyle.selectedForeground
                      : EditorPopupStyle.foreground,
                ),
                child: Center(widthFactor: 1, heightFactor: 1, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact meter choices keep their labels centered within the entire target,
/// rather than using the larger vertical padding intended for dialog actions.
class EditorTimeSignatureChoices extends StatelessWidget {
  const EditorTimeSignatureChoices({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Keep the original 48px targets and 6px gaps whenever they fit. Narrow
      // popovers tighten only the gaps, then wrap rather than hide an option.
      final choicesPerRow = constraints.maxWidth.isFinite
          ? (constraints.maxWidth / 48).floor().clamp(
              1,
              math.max(1, children.length),
            )
          : children.length;
      final gap = choicesPerRow < 2
          ? 0.0
          : ((constraints.maxWidth - choicesPerRow * 48) / (choicesPerRow - 1))
                .clamp(0.0, 6.0);
      return Wrap(spacing: gap, runSpacing: 6, children: children);
    },
  );
}

class EditorTimeSignatureChoice extends StatelessWidget {
  const EditorTimeSignatureChoice({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.selected,
    required this.onPressed,
  });

  final String label, semanticLabel;
  final bool selected;
  final VoidCallback onPressed;

  static const selectedTint = EditorPopupStyle.selected;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: semanticLabel,
    child: EditorPopupButton(
      selected: selected,
      glassColor: selected ? selectedTint : kMixroomFeedbackNeutralTint,
      width: 48,
      height: 44,
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      child: Center(
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            fontFamily: 'Pretendard',
            color: selected
                ? EditorPopupStyle.selectedForeground
                : EditorPopupStyle.foreground.withValues(alpha: .74),
            fontSize: 12,
            fontWeight: FontWeight.w600,
            height: 1,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ),
  );
}

/// A form-backed selector using the same anchored glass menu. Keeps live
/// device/channel values, disabled options and refresh keys owned by callers.
class EditorPopupDropdown<T> extends FormField<T> {
  EditorPopupDropdown({
    super.key,
    super.initialValue,
    required List<DropdownMenuItem<T>>? items,
    required ValueChanged<T?>? onChanged,
    InputDecoration decoration = const InputDecoration(),
    TextStyle? style,
    Widget? hint,
    DropdownButtonBuilder? selectedItemBuilder,
  }) : super(
         builder: (field) {
           final context = field.context;
           final index =
               items?.indexWhere((item) => item.value == field.value) ?? -1;
           final selectedChildren = selectedItemBuilder?.call(context);
           final value = index < 0
               ? hint ?? const SizedBox.shrink()
               : selectedChildren != null && index < selectedChildren.length
               ? selectedChildren[index]
               : items![index].child;
           return InputDecorator(
             decoration: decoration.copyWith(
               errorText: field.errorText,
               enabled: onChanged != null,
             ),
             isEmpty: field.value == null && hint == null,
             child: Builder(
               builder: (anchorContext) => EditorPopupButton(
                 transparent: true,
                 padding: EdgeInsets.zero,
                 onPressed: onChanged == null || items == null || items.isEmpty
                     ? null
                     : () async {
                         final box =
                             anchorContext.findRenderObject() as RenderBox?;
                         final overlay =
                             Overlay.of(anchorContext).context
                                     .findRenderObject()
                                 as RenderBox?;
                         if (box == null || overlay == null || !box.hasSize) {
                           return;
                         }
                         final rect =
                             box.localToGlobal(Offset.zero, ancestor: overlay) &
                             box.size;
                         final width = math.min(
                           math.max(rect.width, 120.0),
                           overlay.size.width - 32,
                         );
                         final result = await showEditorGlassMenu<T>(
                           context: anchorContext,
                           position: RelativeRect.fromLTRB(
                             rect.left,
                             rect.bottom,
                             overlay.size.width - rect.right,
                             overlay.size.height - rect.bottom,
                           ),
                           constraints: BoxConstraints.tightFor(width: width),
                           items: [
                             for (final item in items)
                               PopupMenuItem<T>(
                                 value: item.value,
                                 enabled: item.enabled,
                                 onTap: item.onTap,
                                 height: 44,
                                 child: Row(
                                   children: [
                                     Expanded(child: item.child),
                                     if (item.value == field.value) ...[
                                       const SizedBox(width: 8),
                                       const Icon(
                                         Icons.check_rounded,
                                         size: 18,
                                         color: EditorPopupStyle.foreground,
                                       ),
                                     ],
                                   ],
                                 ),
                               ),
                           ],
                         );
                         if (result == null || !field.mounted) return;
                         field.didChange(result);
                         onChanged(result);
                       },
                 child: DefaultTextStyle.merge(
                   style: style ?? EditorPopupStyle.text,
                   child: Row(
                     children: [
                       Expanded(child: value),
                       const SizedBox(width: 8),
                       const Icon(Icons.expand_more_rounded, size: 20),
                     ],
                   ),
                 ),
               ),
             ),
           );
         },
       );

  @override
  FormFieldState<T> createState() => _EditorPopupDropdownState<T>();
}

class _EditorPopupDropdownState<T> extends FormFieldState<T> {
  @override
  void didUpdateWidget(covariant EditorPopupDropdown<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Match DropdownButtonFormField: programmatic route/device refreshes
    // update the visible value without firing the user's selection callback.
    if (oldWidget.initialValue != widget.initialValue) {
      setValue(widget.initialValue);
    }
  }
}

/// One materialization, instead of nested slide/scale/fade animations.
class EditorPopupReveal extends StatefulWidget {
  const EditorPopupReveal({
    super.key,
    required this.child,
    this.compactMotion = false,
  });
  final Widget child;
  // Dense anchored editor panels should respond quickly without resampling
  // their text, pickers and glass during a large scale/blur transition.
  final bool compactMotion;
  static const compactDuration = Duration(milliseconds: 160);

  @override
  State<EditorPopupReveal> createState() => _EditorPopupRevealState();
}

class _EditorPopupRevealState extends State<EditorPopupReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else if (_controller.status == AnimationStatus.dismissed) {
      _controller.duration =
          widget.compactMotion || PopupGlassMaterial.fastMotion
          ? EditorPopupReveal.compactDuration
          : GlassDefaults.materializeDuration;
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? widget.child
      : GlassMaterializeTransition(
          animation: _controller,
          alignment: Alignment.topCenter,
          scaleFrom: widget.compactMotion || PopupGlassMaterial.fastMotion
              ? 1
              : 1.15,
          contentSigma: widget.compactMotion || PopupGlassMaterial.fastMotion
              ? 0
              : 8,
          child: RepaintBoundary(child: widget.child),
        );
}

Future<T?> showEditorGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
  bool? requestFocus,
  Color? barrierColor,
}) async {
  final reducedMotion = MediaQuery.disableAnimationsOf(context);
  final route = RawDialogRoute<T>(
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    requestFocus: requestFocus,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor ?? const Color.fromRGBO(0, 0, 0, .58),
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: reducedMotion
        ? Duration.zero
        : PopupGlassMaterial.fastMotion
        ? PopupGlassMaterial.duration
        : GlassDefaults.materializeDuration,
    pageBuilder: (_, __, ___) => InheritedTheme.captureAll(
      context,
      SafeArea(
        child: Builder(
          builder: (dialogContext) => CallbackShortcuts(
            bindings: {
              if (barrierDismissible)
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  Navigator.of(dialogContext).maybePop();
                },
            },
            child: builder(dialogContext),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, animation, __, child) => reducedMotion
        ? child
        : GlassMaterializeTransition(
            animation: animation,
            scaleFrom: PopupGlassMaterial.fastMotion ? 1 : 1.15,
            contentSigma: PopupGlassMaterial.fastMotion ? 0 : 8,
            child: child,
          ),
  );
  final result = await Navigator.of(
    context,
    rootNavigator: useRootNavigator,
  ).push<T>(route);
  // Navigator.pop resolves push before the reverse transition ends. Callers
  // own search/picker controllers; keep them alive until the outgoing widgets
  // are unmounted rather than disposing resources under an animating dialog.
  await route.completed;
  return result;
}

/// Wrap all native entries in one optical surface, never one layer per row.
/// Keeping PopupMenuItem children preserves their values, onTap, disabled
/// states, keyboard activation and route result handling.
Future<T?> showEditorGlassMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<PopupMenuEntry<T>> items,
  BoxConstraints? constraints,
}) => showMenu<T>(
  context: context,
  position: position,
  color: Colors.transparent,
  surfaceTintColor: Colors.transparent,
  shadowColor: Colors.transparent,
  elevation: 0,
  menuPadding: EdgeInsets.zero,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
  clipBehavior: Clip.antiAlias,
  constraints: constraints,
  popUpAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  items: [_EditorGlassMenuEntries<T>(items)],
);

class _EditorGlassMenuEntries<T> extends PopupMenuEntry<T> {
  const _EditorGlassMenuEntries(this.items);
  final List<PopupMenuEntry<T>> items;

  @override
  double get height => items.fold(0.0, (height, item) => height + item.height);

  @override
  bool represents(T? value) => items.any((item) => item.represents(value));

  @override
  State<_EditorGlassMenuEntries<T>> createState() =>
      _EditorGlassMenuEntriesState<T>();
}

class _EditorGlassMenuEntriesState<T>
    extends State<_EditorGlassMenuEntries<T>> {
  @override
  Widget build(BuildContext context) => EditorPopupSurface(
    menu: true,
    child: Column(mainAxisSize: MainAxisSize.min, children: widget.items),
  );
}

/// A glass alternative to AlertDialog with the same title/content/actions
/// contract. Content can grow and scroll above the keyboard without losing
/// validation, controllers or the original action callbacks.
class EditorGlassAlertDialog extends StatelessWidget {
  const EditorGlassAlertDialog({
    super.key,
    this.title,
    this.content,
    this.actions,
    this.insetPadding = const EdgeInsets.symmetric(
      horizontal: 20,
      vertical: 24,
    ),
    this.titlePadding = const EdgeInsets.fromLTRB(20, 18, 20, 12),
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 20),
    this.actionsPadding = const EdgeInsets.fromLTRB(20, 14, 20, 18),
    this.backgroundColor,
    this.surfaceTintColor,
    this.shadowColor,
    this.clipBehavior = Clip.antiAlias,
    this.shape,
    this.scrollable = false,
  });

  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;
  final EdgeInsets insetPadding;
  final EdgeInsetsGeometry titlePadding;
  final EdgeInsetsGeometry contentPadding;
  final EdgeInsetsGeometry actionsPadding;
  // Accepted for mechanical migrations; the shared glass owns its chrome.
  final Color? backgroundColor, surfaceTintColor, shadowColor;
  final Clip clipBehavior;
  final ShapeBorder? shape;
  final bool scrollable;

  Widget _glassAction(Widget action) {
    if (action is! ButtonStyleButton || action.onLongPress != null) {
      return action;
    }
    final background = action.style?.backgroundColor?.resolve({});
    final danger =
        background != null &&
        background.r > background.g * 1.4 &&
        background.r > background.b * 1.4;
    return EditorPopupButton(
      key: action.key,
      onPressed: action.onPressed,
      focusNode: action.focusNode,
      autofocus: action.autofocus,
      danger: danger,
      primary: action is FilledButton || action is ElevatedButton,
      child: action.child ?? const SizedBox.shrink(),
    );
  }

  @override
  Widget build(BuildContext context) => MixroomShellDialog(
    padding: EdgeInsets.zero,
    insetPadding: insetPadding,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Padding(
            padding: titlePadding,
            child: DefaultTextStyle.merge(
              style: const TextStyle(
                fontFamily: 'Pretendard',
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: EditorPopupStyle.foreground,
              ),
              child: title!,
            ),
          ),
        if (content != null)
          Padding(
            padding: contentPadding,
            child: DefaultTextStyle.merge(
              style: EditorPopupStyle.text,
              child: content!,
            ),
          ),
        if (actions?.isNotEmpty ?? false)
          Padding(
            padding: actionsPadding,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: actions!.map(_glassAction).toList(),
            ),
          ),
      ],
    ),
  );
}
