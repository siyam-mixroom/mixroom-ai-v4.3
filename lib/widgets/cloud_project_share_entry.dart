import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:mixroom/widgets/cloud_project_access_panels.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

/// Show the Share surface before resolving its destination. A null destination
/// needs first-time/unfinished preparation; a published destination is shared
/// as-is, independently of newer local edits or a pending save.
class CloudProjectShareEntry extends StatefulWidget {
  const CloudProjectShareEntry({
    super.key,
    required this.auth,
    this.initialProject,
    required this.resolve,
    required this.prepare,
    required this.share,
    required this.isEnabled,
  });

  final AuthService auth;
  final CloudProjectAccessItem? initialProject;
  final Future<CloudProjectAccessItem?> Function(CloudDownloadOperation)
  resolve;
  final Widget Function(ValueChanged<OwnerPublicationResult>) prepare;
  final Widget Function(
    CloudProjectAccessItem,
    bool hasPluginPlaybackLimitations,
    Future<void>? accessReady,
  )
  share;
  final bool Function() isEnabled;

  @override
  State<CloudProjectShareEntry> createState() => _ShareEntryState();
}

class _ShareEntryState extends State<CloudProjectShareEntry> {
  CloudDownloadOperation? _operation;
  Widget? _panel;
  final _accessReady = Completer<void>();
  Object? _error;
  late final int _generation;
  late final String? _account;
  bool _closing = false;
  bool get _current =>
      mounted &&
      !_closing &&
      widget.auth.sessionGeneration == _generation &&
      widget.auth.signedInUser?.userId == _account;

  @override
  void initState() {
    super.initState();
    _generation = widget.auth.sessionGeneration;
    _account = widget.auth.signedInUser?.userId;
    widget.auth.addListener(_authChanged);
    // The panel can render and accept text while destination checks run.
    // Mutations still wait for those checks and fresh server authorization.
    unawaited(_accessReady.future.then<void>((_) {}, onError: (Object _) {}));
    final initial = widget.initialProject;
    if (initial != null)
      _panel = widget.share(initial, false, _accessReady.future);
    unawaited(_resolve());
  }

  void _authChanged() {
    // The resolved child owns its session guards.
    if (_panel == null && !_current) _close();
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    _operation?.cancel();
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _resolve() async {
    if (!_current || _operation != null) return;
    CloudDownloadOperation? operation;
    try {
      operation = CloudDownloadOperation(widget.auth);
      _operation = operation;
      operation.check();
      if (!widget.isEnabled()) {
        throw const CloudDownloadException(
          'SHARING_DISABLED',
          'Project sharing is temporarily unavailable.',
        );
      }
      final project = await widget.resolve(operation);
      operation.check();
      if (!_current) return;
      if (!widget.isEnabled()) {
        throw const CloudDownloadException(
          'SHARING_DISABLED',
          'Project sharing is temporarily unavailable.',
        );
      }
      if (!_accessReady.isCompleted) {
        if (project == null) {
          _accessReady.completeError(
            const CloudDownloadException(
              'CANCELLED',
              'Project preparation is required.',
            ),
          );
        } else {
          _accessReady.complete();
        }
      }
      setState(() {
        if (project != null &&
            widget.initialProject?.projectId == project.projectId &&
            widget.initialProject?.groupId == project.groupId &&
            _panel != null)
          return;
        _panel = project == null
            ? widget.prepare(_prepared)
            : widget.share(project, false, null);
      });
    } catch (error) {
      if (!_accessReady.isCompleted) _accessReady.completeError(error);
      if (_current)
        setState(() {
          _panel = null;
          _error = error;
        });
    } finally {
      operation?.dispose();
      if (_operation == operation) _operation = null;
    }
  }

  void _prepared(OwnerPublicationResult result) {
    if (!_current || !widget.isEnabled() || !result.metadataRecovered) return;
    final project = result.receipt.project;
    if (project != null)
      setState(
        () => _panel = widget.share(
          project,
          result.hasPluginPlaybackLimitations,
          null,
        ),
      );
  }

  @override
  void dispose() {
    widget.auth.removeListener(_authChanged);
    _operation?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) {
        _closing = true;
        _operation?.cancel();
      }
    },
    child:
        _panel ??
        MixroomShellDialog(
          maxWidth: 440,
          radius: 34,
          insetPadding: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(24),
          color: const Color.fromRGBO(244, 244, 244, .2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                L10n.translate(context, 'Share project'),
                style: const TextStyle(
                  fontFamily: 'Pretendard',
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              DefaultTextStyle(
                style: const TextStyle(
                  fontFamily: 'Pretendard',
                  color: Colors.white70,
                  fontSize: 14,
                ),
                child: _error == null
                    ? Row(
                        children: [
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white70,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              L10n.translate(context, 'Checking access…'),
                            ),
                          ),
                        ],
                      )
                    : Text(
                        L10n.cloudProjectMessage(
                          context,
                          cloudAccessError(_error!),
                        ),
                      ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_error != null)
                    AccountGlassAction(
                      primary: true,
                      onPressed: () {
                        setState(() => _error = null);
                        unawaited(_resolve());
                      },
                      child: Text(L10n.translate(context, 'Retry')),
                    ),
                  AccountGlassAction(
                    onPressed: _close,
                    child: Text(L10n.translate(context, 'Close')),
                  ),
                ],
              ),
            ],
          ),
        ),
  );
}
