import 'package:flutter/material.dart';

import 'app_popup.dart';
import '../l10n/l10n.dart';

Future<bool> confirmProjectNameConflict(BuildContext context, String name) =>
    showAppConfirmDialog(
      context: context,
      title: 'Project name already exists',
      message: L10n.translateWithParams(context, 'Save as “{name}” instead?', {
        'name': name,
      }),
      confirmLabel: 'Save Anyway',
      cancelLabel: 'Cancel',
    );
