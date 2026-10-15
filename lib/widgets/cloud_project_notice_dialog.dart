import 'package:flutter/material.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

/// Cloud notices use the same scrolling glass surface as the app's dialogs.
class CloudProjectNoticeDialog extends StatelessWidget {
  const CloudProjectNoticeDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
  });
  final Widget title, content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => MixroomShellDialog(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DefaultTextStyle(
          style: const TextStyle(
            fontFamily: 'Pretendard',
            color: Color(0xFFF4F4F4),
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
          child: title,
        ),
        const SizedBox(height: 8),
        DefaultTextStyle(style: kMixroomFeedbackBodyStyle, child: content),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: actions,
        ),
      ],
    ),
  );
}
