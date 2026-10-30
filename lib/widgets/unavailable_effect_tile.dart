import 'package:flutter/material.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';

/// A saved plugin without a processor on this device. Only removal is enabled.
class UnavailableEffectTile extends StatelessWidget {
  const UnavailableEffectTile({
    super.key,
    required this.name,
    required this.onRemove,
    this.deviceLayout = false,
  });

  final String name;
  final Future<void> Function()? onRemove;
  final bool deviceLayout;

  Future<void> _confirmRemove(BuildContext context) async {
    final remove = await showEditorGlassDialog<bool>(
      context: context,
      builder: (_) => EditorGlassAlertDialog(
        title: Text(L10n.translate(context, 'Delete Effect?')),
        content: Text(name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(L10n.translate(context, 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              L10n.translate(context, 'Delete'),
              style: const TextStyle(color: Color(0xFFFFA4A4)),
            ),
          ),
        ],
      ),
    );
    if (remove == true) await onRemove?.call();
  }

  @override
  Widget build(BuildContext context) {
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: deviceLayout
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Text(
          name,
          maxLines: deviceLayout ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          textAlign: deviceLayout ? TextAlign.center : TextAlign.start,
          style: const TextStyle(
            color: Color(0xFFB8BDC3),
            fontSize: 13,
            fontWeight: FontWeight.w600,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          L10n.translate(context, 'Unavailable'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFF8F969D),
            fontSize: 11,
            height: 1.15,
          ),
        ),
      ],
    );
    final remove = IconButton(
      constraints: deviceLayout
          ? const BoxConstraints.tightFor(width: 32, height: 32)
          : null,
      padding: deviceLayout ? EdgeInsets.zero : null,
      style: deviceLayout
          ? IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            )
          : null,
      tooltip: L10n.translate(context, 'Delete'),
      onPressed: onRemove == null ? null : () => _confirmRemove(context),
      icon: const Icon(
        Icons.delete_outline,
        size: 20,
        color: Color(0xFFFFA4A4),
      ),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        borderRadius: BorderRadius.circular(deviceLayout ? 24 : 14),
      ),
      child: deviceLayout
          ? Column(
              children: [
                Align(alignment: Alignment.centerRight, child: remove),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) => Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(
                          width: constraints.maxWidth,
                          child: label,
                        ),
                      ),
                    ),
                  ),
                ),
                const Icon(
                  Icons.extension_off_outlined,
                  size: 18,
                  color: Color(0xFF8F969D),
                ),
                const SizedBox(height: 4),
              ],
            )
          : Row(
              children: [
                const SizedBox(width: 4),
                const Icon(
                  Icons.extension_off_outlined,
                  size: 20,
                  color: Color(0xFF8F969D),
                ),
                const SizedBox(width: 10),
                Expanded(child: label),
                remove,
              ],
            ),
    );
  }
}
