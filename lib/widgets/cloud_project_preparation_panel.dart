import 'package:mixroom/l10n/l10n.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/cloud_project_family_preparation.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

class CloudProjectPreparationPanel extends StatefulWidget {
  const CloudProjectPreparationPanel({
    super.key,
    required this.auth,
    required this.service,
    required this.projectId,
    required this.directory,
    required this.title,
    this.prepared = false,
    this.createOriginal = false,
    this.flush,
    this.onPublishingChanged,
    this.onPublished,
    this.onPrepared,
    this.startImmediately = false,
    this.prepareAudio,
    this.workspaceProject,
  });
  final CloudProjectAccessItem? workspaceProject;
  final AuthService auth;
  final CloudProjectService service;
  final String projectId, title;
  final Directory directory;
  final bool prepared, createOriginal;
  final Future<void> Function()? flush;
  final void Function(bool publishing)? onPublishingChanged;
  final Future<void> Function(OwnerPublicationResult result)? onPublished;

  /// Continue directly to access management on the same dialog surface.
  final ValueChanged<OwnerPublicationResult>? onPrepared;

  /// The user already chose Share; no second publication confirmation is needed.
  final bool startImmediately;
  final CloudShareAudioPreparation? prepareAudio;
  @override
  State<CloudProjectPreparationPanel> createState() => _PreparationState();
}

class _PreparationState extends State<CloudProjectPreparationPanel> {
  late final int _generation;
  late final String? _account;
  CloudDownloadOperation? _operation;
  bool _busy = false;
  bool _closing = false;
  String? _error;
  String _progress = '';
  String? _activeMember;
  bool _conflict = false;
  @override
  void initState() {
    super.initState();
    _generation = widget.auth.sessionGeneration;
    _account = widget.auth.signedInUser?.userId;
    widget.auth.addListener(_authChanged);
    if (widget.startImmediately && widget.service.ownerUploadsEnabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_closing &&
            widget.auth.isSignedIn &&
            widget.auth.sessionGeneration == _generation &&
            widget.auth.signedInUser?.userId == _account) {
          unawaited(_publish());
        }
      });
    }
  }

  void _authChanged() {
    if (!_closing &&
        (widget.auth.sessionGeneration != _generation ||
            widget.auth.signedInUser?.userId != _account)) {
      _closing = true;
      _operation?.cancel();
      if (mounted &&
          ModalRoute.of(context)?.isCurrent == true &&
          Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }
  }

  Future<void> _publish() async {
    if (_busy || _closing) return;
    final operation = CloudDownloadOperation(widget.auth);
    _operation = operation;
    setState(() {
      _busy = true;
      _error = null;
      _progress = 'Preparing cloud save…';
    });
    OwnerPublicationResult? committed;
    try {
      widget.onPublishingChanged?.call(true);
      void progress(String value) {
        if (mounted && operation == _operation) {
          setState(() => _progress = value);
        }
      }

      final result = !widget.prepared
          ? await CloudProjectFamilyPreparation(widget.service).prepare(
              auth: widget.auth,
              workspaceProject: widget.workspaceProject,
              original: widget.directory,
              cloudProjectId: widget.projectId,
              operation: operation,
              createOriginal: widget.createOriginal,
              flush: widget.flush,
              onProgress: progress,
              onActiveMember: (project) => _activeMember = project,
              prepareAudio: widget.prepareAudio,
            )
          : await OwnerCloudPublication(widget.service).publish(
              auth: widget.auth,
              workspaceProject: widget.workspaceProject,
              directory: widget.directory,
              cloudProjectId: widget.projectId,
              createOriginal: widget.createOriginal,
              operation: operation,
              requireCompatibility: true,
              flush: () async {
                await widget.flush?.call();
                operation.check();
                await widget.prepareAudio?.call(widget.directory, operation, progress);
                operation.check();
              },
              onProgress: (value) {
                if (mounted && operation == _operation) {
                  setState(() => _progress = value);
                }
              },
            );
      committed = result;
      operation.check();
      if (!mounted) return;
      if (result != null && result.metadataRecovered) {
        await widget.onPublished?.call(result);
      }
      operation.check();
      if (!mounted) return;
      if (result != null && !result.metadataRecovered) {
        setState(
          () => _error = 'Published; local sync metadata needs recovery. Retry to record the confirmed result.',
        );
      } else {
        if (result != null && widget.onPrepared != null) {
          widget.onPrepared!(result);
        } else {
          Navigator.of(context).pop(result);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _conflict =
              e is CloudSharingException && e.code == 'REVISION_CONFLICT';
          _error = committed != null && committed.metadataRecovered
              ? 'Published. Reopen the project to refresh this editor’s cloud status.'
              : e is CloudSharingException
              ? e.message
              : 'This save could not be confirmed. Retry to check its outcome. Your local work is kept.';
        });
      }
    } finally {
      widget.onPublishingChanged?.call(false);
      operation.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    final publisher = OwnerCloudPublication(widget.service),
        auth = widget.auth,
        project = _activeMember ?? widget.projectId;
    final wasBusy = _busy;
    _operation?.cancel();
    Navigator.of(context).pop();
    if (wasBusy && auth.isSignedIn) {
      // Conditional closure cannot undo a completed publication. Its durable
      // receipt is recovered by the next same-account retry.
      unawaited(
        publisher
            .cancel(auth: auth, cloudProjectId: project)
            .catchError((_) => null),
      );
    }
  }

  @override
  void dispose() {
    widget.auth.removeListener(_authChanged);
    _operation?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: MixroomShellDialog(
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
            _busy
                ? L10n.translate(context, widget.prepared
                    ? 'Saving to cloud…' : 'Preparing to share…')
                : widget.prepared
                ? L10n.translate(context, "Published project")
                : L10n.translate(context, "Share project"),
            style: TextStyle(
              fontFamily: 'Pretendard',
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          if (_busy) ...[
            const LinearProgressIndicator(key: ValueKey('cloud_preparation_progress')),
            const SizedBox(height: 12),
          ],
          Tooltip(
            message: widget.title,
            child: Text(
              widget.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Pretendard',
                color: _busy ? Colors.white70 : Colors.white,
                fontSize: _busy ? 14 : 16,
                fontWeight: _busy ? FontWeight.w400 : FontWeight.w600,
              ),
            ),
          ),
          if (!_busy && _error == null) ...[
            const SizedBox(height: 16),
            Text(
              widget.prepared
                  ? L10n.translate(
                      context,
                      "The published snapshot can be shared. Local changes are uploaded only when you choose to save.",
                    )
                  : L10n.translate(
                      context,
                      "Publish this Original and its saved Frozen mixes before inviting people. Preparing does not grant access.",
                    ),
              style: const TextStyle(color: Colors.white70),
            ),
          ],
          const SizedBox(height: 16),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                L10n.cloudProjectMessage(context, _error!),
                key: const ValueKey('cloud_preparation_error'),
                style: const TextStyle(color: Colors.white),
              ),
            ),
          if (_error != null && !widget.prepared && _progress.isNotEmpty)
            Text(
              L10n.translateWithParams(
                context,
                "{_progress}\nAny completed mixes are kept. Retry continues the unfinished preparation.",
                {"_progress": L10n.cloudProjectMessage(context, _progress)},
              ),
              key: const ValueKey('cloud_preparation_retained_progress'),
              style: const TextStyle(color: Colors.white70),
            ),
          if (_conflict && !_busy) ...[
            AccountGlassAction(
              onPressed: () => Navigator.of(context).pop('latest'),
              child: Text(L10n.translate(context, "Open latest")),
            ),
            const SizedBox(height: 8),
            AccountGlassAction(
              onPressed: () => Navigator.of(context).pop('copy'),
              child: Text(L10n.translate(context, "Save a copy")),
            ),
          ],
          if (!_conflict && !_busy && widget.service.ownerUploadsEnabled)
            AccountGlassAction(
              primary: true,
              key: const ValueKey('cloud_prepare_publish'),
              onPressed: _publish,
              child: Text(
                _error != null
                    ? L10n.translate(context, "Retry")
                    : widget.prepared
                    ? L10n.translate(context, "Upload latest changes")
                    : L10n.translate(context, "Prepare for sharing"),
                textAlign: TextAlign.center,
              ),
            ),
          if (!_busy && widget.prepared) ...[
            const SizedBox(height: 8),
            AccountGlassAction(
              key: const ValueKey('cloud_prepare_manage'),
              onPressed: () => Navigator.of(context).pop('manage'),
              child: Text(L10n.translate(context, "Manage access")),
            ),
          ],
          const SizedBox(height: 8),
          AccountGlassAction(
            key: const ValueKey('cloud_prepare_cancel'),
            onPressed: _close,
            child: Text(
              _busy
                  ? L10n.translate(context, "Cancel upload")
                  : L10n.translate(context, "Close"),
            ),
          ),
        ],
      ),
    ),
  );
}
