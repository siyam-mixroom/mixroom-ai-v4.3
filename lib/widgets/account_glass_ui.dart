import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

const Color kAccountGlassText = Color(0xFFF4F4F4);
const Color kAccountGlassMutedText = Color.fromRGBO(244, 244, 244, 0.82);
const Color kAccountGlassSubtleText = Color.fromRGBO(244, 244, 244, 0.60);
const Color kAccountGlassBlue = Color(0xFF0095FF);
const Color kAccountGlassGreen = Color(0xFF5EFF87);
const Color kAccountGlassYellow = Color(0xFFFFE57F);
const Color kAccountGlassDanger = Color(0xFFFF8188);
const Color kAccountGlassTint = Color.fromRGBO(244, 244, 244, 0.20);
const Color kAccountGlassEditingTint = Color.fromRGBO(244, 244, 244, 0.60);
const Color kAccountEditingInk = Color(0xFF102C44);

class _AccountSurfaceAppearance extends InheritedWidget {
  const _AccountSurfaceAppearance({
    required this.editing,
    required super.child,
  });
  final bool editing;

  static bool isEditing(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_AccountSurfaceAppearance>()
          ?.editing ??
      false;

  @override
  bool updateShouldNotify(_AccountSurfaceAppearance oldWidget) =>
      editing != oldWidget.editing;
}

const kAccountBodyStyle = TextStyle(
  fontFamily: 'Pretendard',
  color: kAccountGlassMutedText,
  fontSize: 14,
  fontWeight: FontWeight.w400,
  height: 1.4,
);
const kAccountValueStyle = TextStyle(
  fontFamily: 'Pretendard',
  color: kAccountGlassText,
  fontSize: 15,
  fontWeight: FontWeight.w400,
  height: 1.4,
);
const kAccountLabelStyle = TextStyle(
  fontFamily: 'Pretendard',
  color: kAccountGlassSubtleText,
  fontSize: 12,
  fontWeight: FontWeight.w400,
  height: 1.4,
);

// Retained for source compatibility. New surfaces use AccountGlassSurface.
BoxDecoration accountGlassDecoration({
  double radius = 24,
  bool strong = false,
  bool selected = false,
  bool danger = false,
}) => BoxDecoration(
  color: kAccountGlassTint,
  borderRadius: BorderRadius.circular(radius),
);

class AccountGlassSurface extends StatelessWidget {
  const AccountGlassSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.radius = 24,
    this.strong = false,
    this.selected = false,
    this.danger = false,
    this.editing = false,
    this.width = double.infinity,
    this.height,
    this.margin,
    this.constraints,
    this.alignment,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool strong, selected, danger, editing;
  final double? width, height;
  final EdgeInsetsGeometry? margin;
  final BoxConstraints? constraints;
  final AlignmentGeometry? alignment;
  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Container(
      width: width,
      height: height,
      margin: margin,
      constraints: constraints,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(
          end: editing ? kAccountGlassEditingTint : kAccountGlassTint,
        ),
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 180),
        builder: (context, color, child) => MixroomFeedbackSurface(
          isPopup: false,
          radius: radius,
          color: color ?? kAccountGlassTint,
          padding: padding,
          child: DefaultTextStyle.merge(
            style: kAccountBodyStyle,
            child: Align(
              alignment: alignment ?? Alignment.topLeft,
              widthFactor: 1,
              heightFactor: 1,
              child: child!,
            ),
          ),
        ),
        child: _AccountSurfaceAppearance(editing: editing, child: child),
      ),
    );
  }
}

class AccountGlassAction extends StatelessWidget {
  const AccountGlassAction({
    super.key,
    required this.onPressed,
    required this.child,
    this.primary = false,
    this.danger = false,
    this.color,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  });
  final VoidCallback? onPressed;
  final Widget child;
  final bool primary, danger;
  final Color? color;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return GlassButton.custom(
      onTap: onPressed ?? () {},
      enabled: onPressed != null,
      quality: GlassQuality.standard,
      useOwnLayer: true,
      shape: const LiquidRoundedRectangle(borderRadius: 24),
      settings: LiquidGlassSettings(
        glassColor:
            color ??
            (danger
                ? kMixroomFeedbackDangerTint
                : primary
                ? kMixroomFeedbackPrimaryTint
                : kMixroomFeedbackNeutralTint),
      ),
      interactionScale: reduceMotion ? 1 : 0.97,
      stretch: reduceMotion ? 0 : 0.15,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: padding,
          child: Opacity(
            opacity: onPressed == null ? 0.45 : 1,
            child: IconTheme.merge(
              data: const IconThemeData(color: kAccountGlassText, size: 20),
              child: DefaultTextStyle(
                style: kAccountValueStyle.copyWith(fontWeight: FontWeight.w600),
                textAlign: TextAlign.center,
                textHeightBehavior: kMixroomActionTextHeightBehavior,
                child: Center(widthFactor: 1, heightFactor: 1, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AccountSectionHeading extends StatelessWidget {
  const AccountSectionHeading({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontFamily: 'Pretendard',
                color: kAccountGlassText,
                fontSize: 16,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
            if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(subtitle!, style: kAccountBodyStyle),
            ],
          ],
        ),
      ),
      if (trailing != null) ...[const SizedBox(width: 12), trailing!],
    ],
  );
}

class AccountGlassDivider extends StatelessWidget {
  const AccountGlassDivider({super.key, this.indent = 0});
  final double indent;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: indent),
    child: SizedBox(
      height: 0.75,
      width: double.infinity,
      child: ColoredBox(
        color: _AccountSurfaceAppearance.isEditing(context)
            ? kAccountEditingInk.withValues(alpha: 0.30)
            : const Color.fromRGBO(244, 244, 244, 0.30),
      ),
    ),
  );
}

/// Shared read/edit layout: identical label, value, and input baselines.
class AccountProfileField extends StatelessWidget {
  const AccountProfileField({
    super.key,
    required this.label,
    required this.value,
    this.controller,
    this.editing = false,
    this.onTap,
    this.inputFormatters,
    this.maxLength,
  });
  final String label, value;
  final TextEditingController? controller;
  final bool editing;
  final VoidCallback? onTap;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  @override
  Widget build(BuildContext context) {
    final brightSurface = _AccountSurfaceAppearance.isEditing(context);
    final valueStyle = kAccountValueStyle.copyWith(
      color: brightSurface ? kAccountEditingInk : kAccountGlassText,
    );
    final labelStyle = kAccountLabelStyle.copyWith(
      color: brightSurface
          ? kAccountEditingInk.withValues(alpha: 0.82)
          : kAccountGlassSubtleText,
    );
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 58),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: labelStyle),
              const SizedBox(height: 4),
              if (editing && controller != null)
                TextField(
                  controller: controller,
                  inputFormatters: inputFormatters,
                  maxLength: maxLength,
                  minLines: 1,
                  maxLines: maxLength == null ? 1 : null,
                  style: valueStyle,
                  cursorColor: valueStyle.color,
                  textInputAction: maxLength == null
                      ? TextInputAction.done
                      : TextInputAction.newline,
                  scrollPadding: const EdgeInsets.all(36),
                  onTapOutside: (_) => FocusScope.of(context).unfocus(),
                  decoration: InputDecoration(
                    semanticCounterText: '',
                    counterText: '',
                    isDense: true,
                    hintText: value,
                    hintStyle: valueStyle,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                  ),
                )
              else
                Text(value, style: valueStyle),
            ],
          ),
        ),
      ),
    );
  }
}

class AccountPasswordField extends StatelessWidget {
  const AccountPasswordField({
    super.key,
    required this.label,
    required this.hint,
    required this.controller,
    required this.obscureText,
    required this.onToggleVisibility,
    required this.visibilityLabel,
  });
  final String label, hint, visibilityLabel;
  final TextEditingController controller;
  final bool obscureText;
  final VoidCallback onToggleVisibility;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: kAccountLabelStyle),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          obscureText: obscureText,
          style: kAccountValueStyle,
          scrollPadding: const EdgeInsets.all(36),
          cursorColor: kAccountGlassText,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: kAccountValueStyle.copyWith(
              color: kAccountGlassSubtleText,
            ),
            isDense: true,
            contentPadding: EdgeInsets.zero,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            suffixIconConstraints: const BoxConstraints(
              minWidth: 44,
              minHeight: 44,
              maxWidth: 44,
              maxHeight: 44,
            ),
            suffixIcon: TooltipVisibility(visible: false, child: MergeSemantics(child: Semantics(tooltip: visibilityLabel, child: IconButton(tooltip: visibilityLabel, padding: EdgeInsets.zero, onPressed: onToggleVisibility, icon: Icon(obscureText ? Icons.visibility_off_rounded : Icons.visibility_rounded, color: kAccountGlassMutedText, size: 20))))),
          ),
        ),
      ],
    ),
  );
}
