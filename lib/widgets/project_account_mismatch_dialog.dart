import 'package:flutter/material.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/helpers/project_account_mismatch.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:mixroom/widgets/cloud_project_notice_dialog.dart';

Future<bool> showProjectAccountMismatchDialog(
  BuildContext context, {
  ProjectAccountMismatch mismatch = ProjectAccountMismatch.project,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => CloudProjectNoticeDialog(
        title: Text(
          L10n.translate(
            context,
            mismatch == ProjectAccountMismatch.pendingPublication
                ? 'Cloud save started by another account'
                : 'Project belongs to another account',
          ),
        ),
        content: Text(
          L10n.translate(
            context,
            mismatch == ProjectAccountMismatch.pendingPublication
                ? 'Another account started this cloud save, so you cannot finish or share it with this account. Sign in to that account, or save a copy on this device to share from this account. The copy will not include the other account’s comments.'
                : 'You cannot save or share this project to the current account’s cloud. Sign in to the original account, or save a copy on this device to share from this account. The copy will not include the other account’s comments.',
          ),
        ),
        actions: [
          AccountGlassAction(
            onPressed: () => Navigator.pop(context, false),
            child: Text(L10n.translate(context, 'Cancel')),
          ),
          AccountGlassAction(
            primary: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(L10n.translate(context, 'Save a copy')),
          ),
        ],
      ),
    ) ??
    false;
