import 'package:flutter/material.dart';
import 'package:mixroom/helpers/cloud_project_locations.dart';
import 'package:mixroom/l10n/l10n.dart';

class CloudProjectLocationHelp extends StatelessWidget {
  const CloudProjectLocationHelp({super.key, required this.location});

  final CloudProjectLocation location;

  @override
  Widget build(BuildContext context) {
    final explanation = location.readOnlyExplanation;
    if (explanation == null) return const SizedBox.shrink();
    return Tooltip(
      key: ValueKey('location_access_help_${location.workspaceId}'),
      message: L10n.translate(context, explanation),
      triggerMode: TooltipTriggerMode.tap,
      waitDuration: const Duration(milliseconds: 350),
      showDuration: const Duration(seconds: 8),
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF23313C),
        borderRadius: BorderRadius.circular(10),
      ),
      textStyle: const TextStyle(
        fontFamily: 'Pretendard',
        color: Colors.white,
        fontSize: 12,
        height: 1.4,
      ),
      child: Semantics(
        button: true,
        child: const SizedBox.square(
          dimension: 28,
          child: Icon(
            Icons.info_outline_rounded,
            size: 16,
            color: Colors.white60,
          ),
        ),
      ),
    );
  }
}
