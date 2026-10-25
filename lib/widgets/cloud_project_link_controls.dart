import 'package:mixroom/l10n/l10n.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:uuid/uuid.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/widgets/cloud_project_access_panels.dart';
import 'package:mixroom/widgets/mixroom_glass_menu_host.dart';

class CloudProjectLinkAttempt {
  CloudProjectLinkAttempt(
    this.expected,
    this.mode,
    this.enabled, {
    this.reset = false,
    this.copy = false,
  });
  final CloudProjectLinkSettings expected;
  final String mode;
  final bool enabled, reset, copy;
  final String operationId = const Uuid().v4();
  bool submitted = false, settled = false;
}

/// Owner settings only; this component never creates a project or upload.
class CloudProjectLinkControls extends StatefulWidget {
  const CloudProjectLinkControls({
    super.key,
    required this.auth,
    required this.service,
    required this.project,
    required this.attempts,
    required this.isCurrent,
    this.enabled = true,
  });
  final bool enabled;
  final AuthService auth;
  final CloudProjectService service;
  final CloudProjectAccessItem project;
  final Map<String, CloudProjectLinkAttempt> attempts;
  final bool Function() isCurrent;
  @override
  State<CloudProjectLinkControls> createState() =>
      _CloudProjectLinkControlsState();
}

class _CloudProjectLinkControlsState extends State<CloudProjectLinkControls> {
  late final int generation;
  late final String account;
  CloudDownloadOperation? operation;
  CloudProjectLinkSettings? settings;
  bool busy = false;
  String? error, message, confirmation;

  Widget _linkAction({
    required Key key,
    required String label,
    required VoidCallback? onPressed,
  }) => TextButton(
    key: key,
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: kAccountGlassMutedText,
      disabledForegroundColor: Colors.white38,
      backgroundColor: const Color(0x33090909),
      minimumSize: const Size(0, 44),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      textStyle: kAccountBodyStyle.copyWith(fontWeight: FontWeight.w500),
    ),
    child: Text(L10n.translate(context, label)),
  );
  bool get current =>
      mounted &&
      widget.enabled &&
      widget.isCurrent() &&
      widget.auth.sessionGeneration == generation &&
      widget.auth.signedInUser?.userId == account;
  void check(CloudDownloadOperation op) {
    op.check();
    if (!current) {
      throw const CloudDownloadException('CANCELLED', 'Link action cancelled.');
    }
  }

  @override
  void initState() {
    super.initState();
    generation = widget.auth.sessionGeneration;
    account = widget.auth.signedInUser?.userId ?? '';
    unawaited(load());
  }

  @override
  void didUpdateWidget(covariant CloudProjectLinkControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.enabled && widget.enabled) unawaited(load());
  }

  @override
  void dispose() {
    operation?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    if (!current || busy) return;
    final op = CloudDownloadOperation(widget.auth);
    operation = op;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final value = await widget.service.projectLinkSettings(
        operation: op,
        project: widget.project,
      );
      check(op);
      setState(() => settings = value);
    } catch (e) {
      if (current) setState(() => error = cloudAccessError(e));
    } finally {
      op.dispose();
      if (operation == op) operation = null;
      if (current) setState(() => busy = false);
    }
  }

  Future<void> change(CloudProjectLinkAttempt attempt) async {
    if (!current || busy) return;
    widget.attempts['pending'] = attempt;
    attempt.submitted = true;
    final op = CloudDownloadOperation(widget.auth);
    operation = op;
    setState(() {
      busy = true;
      error = null;
      message = null;
      confirmation = null;
    });
    try {
      await widget.service.changeProjectLink(
        operation: op,
        project: widget.project,
        expected: attempt.expected,
        operationId: attempt.operationId,
        generalAccess: attempt.mode,
        enabled: attempt.enabled,
        reset: attempt.reset,
      );
      check(op);
      attempt.settled = true;
      final latest = await widget.service.projectLinkSettings(
        operation: op,
        project: widget.project,
      );
      check(op);
      setState(() {
        settings = latest;
        message = 'Link settings confirmed.';
      });
      if (attempt.copy) {
        if (latest.shareUrl == null) {
          throw const CloudSharingException(
            'LINK_DISABLED',
            'The link is disabled. Enable it before copying.',
          );
        }
        check(op);
        await Clipboard.setData(
          ClipboardData(text: latest.shareUrl.toString()),
        );
        check(op);
        setState(() => message = 'Invitation link copied.');
      }
    } catch (e) {
      if (current) setState(() => error = cloudAccessError(e));
      if (e is CloudSharingException && e.code == 'LINK_CHANGED') {
        attempt.settled = true;
        widget.attempts.remove('pending');
        if (current) {
          setState(
            () => message = 'Link settings changed. Review the current settings and confirm again.',
          );
        }
      }
    } finally {
      op.dispose();
      if (operation == op) operation = null;
      if (current) {
        setState(() => busy = false);
        if (error != null && attempt.settled) unawaited(load());
      }
    }
  }

  Future<void> copy() async {
    if (!current || busy || settings == null) return;
    final value = settings!;
    if (!value.hasLink) {
      await change(
        CloudProjectLinkAttempt(value, 'restricted', true, copy: true),
      );
      return;
    }
    final op = CloudDownloadOperation(widget.auth);
    operation = op;
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      final latest = await widget.service.projectLinkSettings(
        operation: op,
        project: widget.project,
      );
      check(op);
      if (latest.shareUrl == null) {
        throw const CloudSharingException(
          'LINK_DISABLED',
          'Enable the link before copying.',
        );
      }
      await Clipboard.setData(ClipboardData(text: latest.shareUrl.toString()));
      check(op);
      setState(() {
        settings = latest;
        message = 'Invitation link copied.';
      });
    } catch (e) {
      if (current) setState(() => error = cloudAccessError(e));
    } finally {
      op.dispose();
      if (operation == op) operation = null;
      if (current) setState(() => busy = false);
    }
  }

  Widget icon(String mode) => SvgPicture.asset(
    'assets/app_shell/cloud_share_${mode == 'anyone' ? 'globe' : 'lock'}.svg',
    width: mode == 'anyone' ? 18 : 19.0526,
    height: mode == 'anyone' ? 18 : 20,
  );
  @override
  Widget build(BuildContext context) {
    final value = settings;
    final pending = widget.attempts['pending'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        if (value != null)
          MixroomGlassMenuHost(
            builder: (context, controller, reduceMotion) => GlassMenu(
              controller: controller,
              menuWidth: 260,
              menuBorderRadius: 24,
              autoAdjustToScreen: true,
              quality: GlassQuality.standard,
              menuAlignment: GlassMenuAlignment.topRight,
              menuPadding: const EdgeInsets.all(12),
              settings: const LiquidGlassSettings(
                glassColor: Color(0x33F4F4F4),
              ),
              triggerBuilder: (context, toggle) => TextButton(
                key: const Key('cloud_general_access'),
                onPressed: current && !busy ? toggle : null,
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  disabledForegroundColor: Colors.white38,
                  backgroundColor: const Color(0x33090909),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
                child: Opacity(
                  opacity: current && !busy ? 1 : .38,
                  child: Row(
                    children: [
                      icon(value.generalAccess),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          value.generalAccess == 'anyone'
                              ? L10n.translate(context, "Anyone with the link")
                              : L10n.translate(context, "Restricted"),
                          style: const TextStyle(
                            color: Colors.white,
                            fontFamily: 'Pretendard',
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 16.0804,
                        height: 8.93355,
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: SvgPicture.asset(
                            'assets/app_shell/cloud_invitation_role_chevron.svg',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              items: [
                for (final mode in ['restricted', 'anyone'])
                  GlassMenuItem(
                    key: ValueKey('cloud_general_access_$mode'),
                    title: mode == 'anyone'
                        ? L10n.translate(context, "Anyone with the link")
                        : L10n.translate(context, "Restricted"),
                    icon: icon(mode),
                    height: 48,
                    enabled: mode == 'restricted' || value.configured,
                    titleStyle: const TextStyle(
                      color: Colors.white,
                      fontFamily: 'Pretendard',
                      fontSize: 14,
                    ),
                    onTap: () {
                      if (current &&
                          !busy &&
                          (mode == 'restricted' || value.configured)) {
                        unawaited(
                          change(
                            CloudProjectLinkAttempt(
                              value,
                              mode,
                              mode == 'anyone' ? true : value.enabled,
                            ),
                          ),
                        );
                      }
                    },
                  ),
              ],
            ),
          ),
        if (value != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              !value.enabled && value.hasLink
                  ? L10n.translate(
                      context,
                      "Link disabled. Direct invitations keep their permissions.",
                    )
                  : value.generalAccess == 'anyone'
                  ? L10n.translate(
                      context,
                      "Anyone with the link can view after signing in. Edit requires direct access.",
                    )
                  : L10n.translate(
                      context,
                      "Only invited people can open. Others with an enabled link can request access.",
                    ),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontFamily: 'Pretendard',
                fontSize: 12,
              ),
            ),
          ),
        if (value != null)
          TextButton(
            key: const Key('cloud_copy_invitation_link'),
            onPressed:
                current &&
                    !busy &&
                    value.configured &&
                    (!value.hasLink || value.enabled)
                ? copy
                : null,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white38,
              backgroundColor: const Color(0x33090909),
              minimumSize: const Size(0, 48),
              visualDensity: VisualDensity.standard,
              padding: const EdgeInsets.all(14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Opacity(
                  opacity:
                      current &&
                          !busy &&
                          value.configured &&
                          (!value.hasLink || value.enabled)
                      ? 1
                      : .38,
                  child: SvgPicture.asset(
                    'assets/app_shell/cloud_share_link.svg',
                    width: 18,
                    height: 18,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    L10n.translate(context, "Copy invitation link"),
                    style: TextStyle(
                      fontFamily: 'Pretendard',
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (value != null && value.hasLink) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            children: [
              _linkAction(
                key: const Key('cloud_link_toggle'),
                onPressed: !current || busy
                    ? null
                    : () => value.enabled
                          ? setState(() => confirmation = 'disable')
                          : change(
                              CloudProjectLinkAttempt(
                                value,
                                'restricted',
                                true,
                              ),
                            ),
                label: value.enabled ? 'Disable link' : 'Enable link',
              ),
              _linkAction(
                key: const Key('cloud_link_reset'),
                onPressed: !current || busy || !value.configured
                    ? null
                    : () => setState(() => confirmation = 'reset'),
                label: 'Reset link',
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (confirmation != null && value != null) ...[
          Text(
            confirmation == 'reset'
                ? L10n.translate(
                    context,
                    "Replace this link? The previous link will stop working. Direct invitations remain.",
                  )
                : L10n.translate(
                    context,
                    "Disable this link? People without direct access will no longer be able to download or request access.",
                  ),
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              AccountGlassAction(
                onPressed: () => setState(() => confirmation = null),
                child: Text(L10n.translate(context, "Cancel")),
              ),
              AccountGlassAction(
                key: const Key('cloud_link_confirm'),
                danger: true,
                onPressed: busy
                    ? null
                    : () => change(
                        CloudProjectLinkAttempt(
                          value,
                          confirmation == 'disable'
                              ? 'restricted'
                              : value.generalAccess,
                          confirmation == 'disable' ? false : value.enabled,
                          reset: confirmation == 'reset',
                        ),
                      ),
                child: Text(
                  confirmation == 'reset'
                      ? L10n.translate(context, "Reset link")
                      : L10n.translate(context, "Disable link"),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (value != null && !value.configured)
          Text(
            L10n.translate(context, "Project links are not configured."),
            style: TextStyle(color: Colors.white70, fontSize: 12),
          ),
        if (busy)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              L10n.cloudProjectMessage(context, error!),
              key: const Key('cloud_link_error'),
              style: const TextStyle(color: Color(0xffffc9cc), fontSize: 13),
            ),
          ),
        if (message != null)
          Text(
            L10n.cloudProjectMessage(context, message!),
            key: const Key('cloud_link_outcome'),
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        if (pending != null && pending.submitted && !pending.settled)
          AccountGlassAction(
            key: const Key('cloud_link_retry'),
            onPressed: current && !busy ? () => change(pending) : null,
            child: Text(L10n.translate(context, "Retry link action")),
          ),
        if (error != null || value == null && !busy)
          AccountGlassAction(
            key: const Key('cloud_link_refresh'),
            onPressed: current && !busy ? load : null,
            child: Text(L10n.translate(context, "Refresh link settings")),
          ),
      ],
    );
  }
}
