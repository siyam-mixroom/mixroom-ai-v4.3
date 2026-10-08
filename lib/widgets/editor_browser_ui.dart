import 'package:flutter/material.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'editor_panel_ui.dart';
import 'editor_popup_ui.dart';
import 'editor_control_density.dart';

/// Figma's instrument/file browsers: neutral panel, quiet inset rows and
/// restrained blue accents. Audio, catalog and filesystem state stay outside.
abstract final class EditorBrowserStyle {
  static const inset = Color.fromRGBO(9, 9, 9, .20);
  static const foreground = EditorPopupStyle.foreground;
  static const secondary = Color.fromRGBO(244, 244, 244, .70);
  static const accent = Color(0xFF0095FF);
  static const divider = EditorPopupStyle.divider;
  static const title = TextStyle(
    fontFamily: 'Pretendard',
    fontSize: 15,
    fontWeight: FontWeight.w600,
    color: foreground,
    letterSpacing: -.2,
  );
  static const name = TextStyle(
    fontFamily: 'Pretendard',
    fontSize: 13.6,
    fontWeight: FontWeight.w700,
    color: foreground,
    height: kTextHeightNone,
  );
  static const detail = TextStyle(
    fontFamily: 'Pretendard',
    fontSize: 11,
    fontWeight: FontWeight.w500,
    color: secondary,
    height: kTextHeightNone,
  );

  static double choiceHeight(BuildContext context) =>
      (MediaQuery.textScalerOf(context).scale(14) + 20).clamp(
        44,
        double.infinity,
      );
  static Duration duration(BuildContext context) =>
      EditorPanelStyle.duration(context);

  static BoxDecoration row({bool selected = false, bool playing = false}) =>
      BoxDecoration(
        color: playing
            ? const Color.fromRGBO(244, 244, 244, .20)
            : selected
            ? const Color.fromRGBO(244, 244, 244, .12)
            : inset,
        borderRadius: BorderRadius.circular(10),
        // Selection cue, not an additional painted glass rim.
        border: selected || playing
            ? Border.all(color: const Color.fromRGBO(244, 244, 244, .32))
            : null,
      );
}

/// Dialog chrome and the list remain reachable above a keyboard or in a short
/// window. The normal list retains its own lazy scrolling viewport.
class EditorBrowserDialogViewport extends StatelessWidget {
  const EditorBrowserDialogViewport({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final minimumHeight = 220.0 + MediaQuery.textScalerOf(context).scale(60);
      return SingleChildScrollView(
        child: SizedBox(
          height: constraints.maxHeight < minimumHeight
              ? minimumHeight
              : constraints.maxHeight,
          child: child,
        ),
      );
    },
  );
}

/// Shared library hover/press/focus without a separate optical layer per chip.
class EditorBrowserChoice extends StatelessWidget {
  const EditorBrowserChoice({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.height,
    this.fontSize = 12,
    this.iconSize = 17,
    this.horizontalPadding = 12,
    this.gap = 6,
    this.textHeight,
    this.fontWeight = FontWeight.w600,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final double? height;
  final double fontSize, iconSize, horizontalPadding;
  final double gap;
  final double? textHeight;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) => EditorPanelAction(
    label: label,
    selected: selected,
    onTap: onTap,
    height: EditorControlDensity.extent(
      context,
      height ?? EditorBrowserStyle.choiceHeight(context),
    ),
    radius: 22,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: iconSize),
          SizedBox(width: gap),
          Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontFamily: 'Pretendard',
              fontSize: fontSize,
              fontWeight: fontWeight,
              height: textHeight,
            ),
          ),
        ],
      ),
    ),
  );
}

class EditorBrowserIconButton extends StatelessWidget {
  const EditorBrowserIconButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.width = 44,
    this.height = 44,
    this.iconSize = 19,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final double width, height, iconSize;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    // Original browser icons had no permanently filled circular tile.
    // Keep their original footprint and use only library interaction feedback.
    child: SizedBox(
      width: EditorControlDensity.extent(context, width),
      height: EditorControlDensity.extent(context, height),
      child: GlassButton.custom(
        label: label,
        onTap: onTap ?? () {},
        enabled: onTap != null,
        width: EditorControlDensity.extent(context, width),
        height: EditorControlDensity.extent(context, height),
        quality: GlassQuality.standard,
        style: GlassButtonStyle.transparent,
        shape: LiquidRoundedRectangle(borderRadius: height / 2),
        stretch: MediaQuery.disableAnimationsOf(context) ? 0 : .15,
        interactionScale: MediaQuery.disableAnimationsOf(context) ? 1 : null,
        child: Center(
          child: Icon(
            icon,
            size: iconSize,
            color: EditorBrowserStyle.secondary,
          ),
        ),
      ),
    ),
  );
}

class EditorInstrumentPickerRow extends StatelessWidget {
  const EditorInstrumentPickerRow({
    super.key,
    required this.name,
    required this.categoryLabel,
    required this.icon,
    required this.isLocked,
    required this.onTap,
  });
  final String name, categoryLabel;
  final IconData icon;
  final bool isLocked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final reduced = MediaQuery.disableAnimationsOf(context);
      return GlassButton.custom(
        label: '$name, $categoryLabel',
        onTap: onTap,
        width: box.maxWidth,
        style: GlassButtonStyle.transparent,
        quality: GlassQuality.standard,
        shape: const LiquidRoundedRectangle(borderRadius: 10),
        stretch: 0, // A scrolling list must not drag-follow under the pointer.
        interactionScale: reduced ? 1 : .97,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: EditorBrowserStyle.row(),
                  alignment: Alignment.center,
                  child: Icon(
                    icon,
                    size: 17,
                    color: EditorBrowserStyle.foreground,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: EditorBrowserStyle.name),
                      const SizedBox(height: 2),
                      Text(categoryLabel, style: EditorBrowserStyle.detail),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Icon(
                  isLocked ? Icons.lock_rounded : Icons.chevron_right_rounded,
                  size: isLocked ? 16 : 18,
                  color: EditorBrowserStyle.foreground.withValues(alpha: .36),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Same padding/baseline in idle and editing states; grows with text scaling.
class EditorInstrumentSearchField extends StatelessWidget {
  const EditorInstrumentSearchField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.clearLabel,
    required this.hasSearch,
    required this.onChanged,
    required this.onClear,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint, clearLabel;
  final bool hasSearch;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: (MediaQuery.textScalerOf(context).scale(12.5) * 1.4 + 16).clamp(
      34,
      double.infinity,
    ),
    child: TextField(
      controller: controller,
      focusNode: focusNode,
      onChanged: onChanged,
      style: EditorBrowserStyle.name.copyWith(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
      cursorColor: EditorBrowserStyle.foreground,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: EditorBrowserStyle.name.copyWith(
          fontSize: 12.5,
          color: EditorBrowserStyle.secondary,
          fontWeight: FontWeight.w600,
        ),
        prefixIcon: const Icon(
          Icons.search_rounded,
          size: 17,
          color: EditorBrowserStyle.secondary,
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 48,
          minHeight: 34,
        ),
        suffixIcon: hasSearch
            ? EditorBrowserIconButton(
                width: 48,
                height: 34,
                iconSize: 16,
                label: clearLabel,
                icon: Icons.close_rounded,
                onTap: onClear,
              )
            : null,
        suffixIconConstraints: const BoxConstraints.tightFor(
          width: 48,
          height: 34,
        ),
        filled: true,
        fillColor: EditorBrowserStyle.inset,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: EditorBrowserStyle.accent),
        ),
      ),
    ),
  );
}
