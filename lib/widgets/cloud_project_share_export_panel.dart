import 'package:mixroom/l10n/l10n.dart';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

/// Figma's Owner entry; selection alone performs no save or publication.
class CloudProjectShareExportPanel extends StatelessWidget {
  const CloudProjectShareExportPanel({super.key});
  @override
  Widget build(BuildContext context) => MixroomShellDialog(
    maxWidth: 440,
    radius: 34,
    insetPadding: const EdgeInsets.all(12),
    padding: const EdgeInsets.all(14),
    color: const Color.fromRGBO(244, 244, 244, .2),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const SizedBox(width: 48),
            Expanded(
              child: Text(
                L10n.translate(context, "Share | Export"),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontFamily: 'Pretendard',
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            MixroomShellRoundButton(
              size: 48,
              liquidGlass: true,
              onTap: () => Navigator.pop(context),
              icon: Transform.rotate(
                angle: math.pi / 4,
                child: SvgPicture.asset(
                  'assets/app_shell/project_selection_close.svg',
                  width: 21.7993,
                  height: 21.7993,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        AccountGlassAction(
          key: const Key('daw_owner_share'),
          onPressed: () => Navigator.pop(context, 'share'),
          primary: true,
          child: Text(
            L10n.translate(context, "Share"),
            style: TextStyle(fontSize: 18, height: 22 / 18),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Text(
            L10n.translate(context, "Share your project, collab with others."),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white70,
              fontFamily: 'Pretendard',
              fontSize: 12,
              height: 14 / 12,
            ),
          ),
        ),
        AccountGlassAction(
          key: const Key('daw_owner_export'),
          color: const Color(0x33F4F4F4),
          onPressed: () => Navigator.pop(context, 'export'),

          child: Text(
            L10n.translate(context, "Export"),
            style: TextStyle(fontSize: 18, height: 22 / 18),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(top: 10),
          child: Text(
            L10n.translate(
              context,
              "Export your project into WAV, MP3, FLAC, etc.",
            ),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white70,
              fontFamily: 'Pretendard',
              fontSize: 12,
              height: 14 / 12,
            ),
          ),
        ),
      ],
    ),
  );
}
