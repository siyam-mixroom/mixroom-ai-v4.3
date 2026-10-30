import 'package:mixroom/l10n/l10n.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/mixroom_glass_menu_host.dart';
import 'package:uuid/uuid.dart';
import 'package:mixroom/widgets/cloud_project_access_panels.dart';
import 'package:mixroom/widgets/cloud_project_link_controls.dart';

/// Owned by the Projects session, so closing an uncertain request does not
/// silently turn Retry into another invitation.
class CloudViewerInvitationAttempt {
  final roleChanges = <String, CloudRoleChangeAttempt>{};
  final linkAttempts = <String, CloudProjectLinkAttempt>{};
  final requestDecisions = <String, CloudRequestDecisionAttempt>{};
  CloudProjectPeoplePage? cachedPeople;
  String? cachedAccount;
  int? cachedGeneration;
  String? cachedGroup;
  String recipient = '';
  String role = 'viewer';
  String operationId = const Uuid().v4();
  bool submitted = false;
  CloudViewerInvitationResult? result;

  void setRecipient(String value) {
    if (recipient.trim().toLowerCase() != value.trim().toLowerCase()) {
      operationId = const Uuid().v4();
      submitted = false;
      result = null;
    }
    recipient = value;
  }

  void newInvitation() {
    operationId = const Uuid().v4();
    submitted = false;
    result = null;
  }

  void setRole(String value) {
    if (!{'viewer', 'editor'}.contains(value)) throw ArgumentError.value(value);
    if (role != value) {
      role = value;
      newInvitation();
    }
  }
}

/// Retained only for the current Projects account/session and group.
class CloudViewerRemovalAttempt {
  CloudViewerRemovalAttempt(this.grant);
  final CloudProjectGrant grant;
  final String operationId = const Uuid().v4();
  bool submitted = false;
  CloudViewerRemovalResult? result;
}

class CloudProjectSharePanel extends StatefulWidget {
  const CloudProjectSharePanel({
    super.key,
    required this.auth,
    required this.service,
    required this.project,
    required this.attempt,
    required this.isEnabled,
    this.removalAttempts,
    this.accessReady,
    this.hasPluginPlaybackLimitations = false,
  });
  final AuthService auth;
  final Future<void>? accessReady;
  final CloudProjectService service;
  final CloudProjectAccessItem project;
  final CloudViewerInvitationAttempt attempt;
  final bool Function() isEnabled;
  final Map<String, CloudViewerRemovalAttempt>? removalAttempts;
  final bool hasPluginPlaybackLimitations;

  @override
  State<CloudProjectSharePanel> createState() => _CloudProjectSharePanelState();
}

class _CloudProjectSharePanelState extends State<CloudProjectSharePanel> {
  late final TextEditingController _recipient;
  CloudDownloadOperation? _operation;
  late final int _generation;
  late final String _account;
  bool _ready = false, _busy = false;
  late bool _destinationReady;
  bool _closing = false;
  String? _error;
  CloudDownloadOperation? _peopleOperation, _removalOperation;
  late final Map<String, CloudViewerRemovalAttempt> _removals;
  CloudProjectUserSummary? _owner;
  final _grants = <CloudProjectGrant>[];
  String? _peopleCursor, _peopleError, _removalError, _removalMessage;
  bool _peopleReady = false,
      _peopleLoading = false,
      _peopleErrorLoadMore = false,
      _removing = false;
  CloudProjectGrant? _confirming;
  CloudRoleChangeAttempt? _confirmingRole;
  final _peopleConfirmationKey = GlobalKey();

  void _revealPeopleConfirmation() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_currentSession) return;
      final target = _peopleConfirmationKey.currentContext;
      if (target == null) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: .5,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
        ),
      );
    });
  }

  Future<void> _reviewRequests() async {
    if (widget.project.isWorkspaceProject) return;
    if (!_currentSession || !_destinationReady || _removing || !_peopleReady) return;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black54,
      builder: (_) => CloudEditRequestsPanel(
        auth: widget.auth,
        service: widget.service,
        project: widget.project,
        attempts: widget.attempt.requestDecisions,
      ),
    );
    if (_closing &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true &&
        Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }
    if (_currentSession) await _loadPeople();
  }

  Future<void> _changeRole(CloudRoleChangeAttempt attempt) async {
    if (!_currentSession || !_destinationReady || _removing || _busy || !_peopleReady) return;
    final op = CloudDownloadOperation(widget.auth);
    _removalOperation = op;
    attempt.submitted = true;
    setState(() {
      _removing = true;
      _confirmingRole = null;
      _removalError = null;
      _removalMessage = null;
    });
    try {
      _check(op);
      await widget.service.changeProjectRole(
        operation: op,
        project: widget.project,
        grant: attempt.grant,
        role: attempt.role,
        operationId: attempt.operationId,
      );
      _check(op);
      attempt.settled = true;
      setState(
        () => _removalMessage =
            'Access change confirmed. Refreshing current access.',
      );
    } catch (e) {
      if (_currentSession) {
        setState(() {
          _removalError = _safeError(e);
          if (e is CloudSharingException && e.code == 'ACCESS_CHANGED') {
            widget.attempt.roleChanges.removeWhere(
              (k, v) => identical(v, attempt),
            );
          }
        });
      }
    } finally {
      op.dispose();
      if (_removalOperation == op) _removalOperation = null;
      if (_currentSession) {
        setState(() => _removing = false);
        unawaited(_loadPeople());
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _destinationReady = widget.accessReady == null;
    _generation = widget.auth.sessionGeneration;
    _account = widget.auth.signedInUser?.userId ?? '';
    _confirmedRetry = widget.attempt.result != null;
    _recipient = TextEditingController(text: widget.attempt.recipient);
    _removals = widget.removalAttempts ?? {};
    final attempt = widget.attempt;
    final cached = attempt.cachedPeople;
    if (cached != null && attempt.cachedAccount == _account &&
        attempt.cachedGeneration == _generation && attempt.cachedGroup == widget.project.groupId) {
      _owner = cached.owner;
      _grants.addAll(cached.grants);
      _peopleCursor = cached.nextCursor;
      // Cached rows are display-only until the access refresh completes.
    }
    widget.auth.addListener(_onAuthChanged);
    unawaited(_verify());
    unawaited(_loadPeople());
  }

  void _onAuthChanged() {
    if (widget.auth.sessionGeneration != _generation ||
        widget.auth.signedInUser?.userId != _account) {
      widget.attempt.cachedPeople = null;
      _removals.clear();
      widget.attempt.roleChanges.clear();
      widget.attempt.requestDecisions.clear();
      widget.attempt.linkAttempts.clear();
      _close();
    }
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    _operation?.cancel();
    _peopleOperation?.cancel();
    _removalOperation?.cancel();
    if (mounted &&
        ModalRoute.of(context)?.isCurrent == true &&
        Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _check(CloudDownloadOperation operation) {
    operation.check();
    if (!mounted || _closing || !widget.isEnabled()) {
      throw const CloudSharingException(
        'SHARING_DISABLED',
        'Project sharing is temporarily unavailable.',
      );
    }
  }

  Future<void> _verify() async {
    final operation = CloudDownloadOperation(widget.auth);
    _operation = operation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.accessReady;
      _check(operation);
      if (!_destinationReady) setState(() => _destinationReady = true);
      final access = await widget.service.authorizeDownload(
        project: widget.project,
        operation: operation,
      );
      _check(operation);
      if (!(widget.project.isWorkspaceProject ? access.canManageAccess : access.role == 'owner' && access.effectiveOwnerId == _account) ||
          access.groupId != widget.project.groupId ||
          access.projectId != widget.project.projectId) {
        throw const CloudSharingException(
          'OWNER_REQUIRED',
          'Only the project owner can invite people.',
        );
      }
      setState(() => _ready = true);
    } catch (error) {
      if (mounted) setState(() => _error = _safeError(error));
    } finally {
      operation.dispose();
      if (_operation == operation) _operation = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadPeople({bool loadMore = false}) async {
    if (!mounted ||
        _closing ||
        _removing ||
        (loadMore && _peopleCursor == null)) {
      return;
    }
    _peopleOperation?.cancel();
    final operation = CloudDownloadOperation(widget.auth);
    _peopleOperation = operation;
    setState(() {
      _peopleLoading = true;
      _peopleError = null;
    });
    try {
      _check(operation);
      final page = await widget.service.listProjectAccess(
        operation: operation,
        project: widget.project,
        cursor: loadMore ? _peopleCursor : null,
      );
      _check(operation);
      if (_peopleOperation != operation) return;
      if (!loadMore) {
        widget.attempt.cachedPeople = page;
        widget.attempt.cachedAccount = _account;
        widget.attempt.cachedGeneration = _generation;
        widget.attempt.cachedGroup = widget.project.groupId;
      }
      setState(() {
        _peopleReady = true;
        _owner = page.owner;
        if (!loadMore) _grants.clear();
        for (final grant in page.grants) {
          _grants.removeWhere(
            (old) => old.recipient.userId == grant.recipient.userId,
          );
          _grants.add(grant);
        }
        _peopleCursor = page.nextCursor;
      });
    } catch (error) {
      if (mounted && !_closing && _peopleOperation == operation) {
        setState(() {
          _peopleError = _safeError(error);
          _peopleErrorLoadMore =
              loadMore &&
              !(error is CloudSharingException &&
                  error.code == 'INVALID_CURSOR');
        });
      }
    } finally {
      operation.dispose();
      if (_peopleOperation == operation) {
        _peopleOperation = null;
        if (mounted && !_closing) setState(() => _peopleLoading = false);
      }
    }
  }

  bool get _currentSession =>
      mounted &&
      !_closing &&
      widget.isEnabled() &&
      widget.auth.sessionGeneration == _generation &&
      widget.auth.signedInUser?.userId == _account;

  Future<void> _remove(CloudProjectGrant grant) async {
    if (!_currentSession ||
        !_destinationReady ||
        !_peopleReady ||
        _removing ||
        _busy ||
        !{'viewer', 'editor'}.contains(grant.role)) {
      return;
    }
    final key = '${grant.recipient.userId}/${grant.version}';
    final attempt = _removals.putIfAbsent(
      key,
      () => CloudViewerRemovalAttempt(grant),
    );
    final retry = attempt.submitted;
    attempt.submitted = true;
    final operation = CloudDownloadOperation(widget.auth);
    _removalOperation = operation;
    setState(() {
      _removing = true;
      _confirming = null;
      _removalError = null;
      _removalMessage = null;
    });
    try {
      _check(operation);
      final result = await widget.service.removeProjectAccess(
        operation: operation,
        project: widget.project,
        recipientId: grant.recipient.userId,
        operationId: attempt.operationId,
        expectedGrantVersion: grant.version,
      );
      _check(operation);
      attempt.result = result;
      setState(() {
        _removalMessage = retry
            ? 'Previous removal confirmed. Current access may have changed.'
            : 'Removal confirmed.';
        _grants.removeWhere(
          (row) =>
              row.recipient.userId == grant.recipient.userId &&
              row.version == grant.version,
        );
      });
    } catch (error) {
      if (_currentSession) {
        setState(() {
          _removalError = _safeError(error);
          if (error is CloudSharingException &&
              {'ACCESS_CHANGED', 'UNSUPPORTED_ROLE'}.contains(error.code)) {
            _removals.remove(key);
          }
        });
      }
    } finally {
      operation.dispose();
      if (_removalOperation == operation) _removalOperation = null;
      if (_currentSession) {
        setState(() => _removing = false);
        unawaited(_loadPeople());
      }
    }
  }

  String _grantLabel(CloudProjectGrant grant) => !grant.available
      ? L10n.translate(context, 'Unavailable account')
      : grant.recipient.hasLabel
      ? grant.recipient.label
      : L10n.translate(context, 'Unknown member');

  Widget _person(
    CloudProjectUserSummary person,
    String role, {
    CloudProjectGrant? grant,
  }) {
    final label = grant != null
        ? _grantLabel(grant)
        : person.hasLabel
        ? person.label
        : L10n.translate(context, 'Owner');
    final rowRole = role == 'owner'
        ? 'Owner'
        : role == 'editor'
        ? 'Edit'
        : 'View';
    Widget roleText() => Text(
      L10n.cloudProjectMessage(context, rowRole),
      style: const TextStyle(
        fontFamily: 'Pretendard',
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: Color(0xB3F4F4F4),
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          CircleAvatar(
            key: ValueKey('cloud_person_avatar_${person.userId}'),
            radius: 14,
            foregroundImage: person.avatarUrl == null ? null : NetworkImage(person.avatarUrl!),
            onForegroundImageError: person.avatarUrl == null ? null : (_, _) {},
            backgroundColor: role == 'owner'
                ? const Color(0xFF47414F)
                : const Color(0xFF20765A),
            child: Text(
              label.startsWith('@') && label.length > 1
                  ? label[1].toUpperCase()
                  : label[0].toUpperCase(),
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              key: ValueKey('cloud_person_${person.userId}'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: 'Pretendard',
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 10),
          if (grant == null ||
              !{'viewer', 'editor'}.contains(role) ||
              _removing ||
              _busy ||
              _peopleLoading ||
              !_destinationReady ||
              !_peopleReady)
            Tooltip(
              message: L10n.translate(context, rowRole),
              child: roleText(),
            )
          else
            MixroomGlassMenuHost(
              builder: (context, controller, reduceMotion) => GlassMenu(
                controller: controller,
                key: ValueKey('cloud_person_menu_${person.userId}'),
                interactionScale: reduceMotion ? 1 : 1.02,
                stretch: reduceMotion ? 0 : 0.5,
                menuWidth: 200,
                quality: GlassQuality.standard,
                menuBorderRadius: 24,
                menuAlignment: GlassMenuAlignment.topRight,
                autoAdjustToScreen: true,
                menuPadding: const EdgeInsets.all(12),
                settings: const LiquidGlassSettings(
                  glassColor: Color(0x33F4F4F4),
                ),
                triggerBuilder: (context, toggle) => TextButton(
                  onPressed: _currentSession ? toggle : null,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    disabledForegroundColor: Colors.white38,
                    minimumSize: const Size(44, 44),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      roleText(),
                      const SizedBox(width: 10),
                      RotatedBox(
                        quarterTurns: 3,
                        child: SvgPicture.asset(
                          'assets/app_shell/cloud_access_chevron.svg',
                        ),
                      ),
                    ],
                  ),
                ),
                items: [
                  for (final nextRole in ['editor', 'viewer'])
                    if (nextRole != 'editor' ||
                        role == 'editor' ||
                        widget.service.editorEntryEnabled)
                      GlassMenuItem(
                        key: ValueKey(
                          'cloud_change_${nextRole}_${person.userId}',
                        ),
                        title: nextRole == 'editor'
                            ? L10n.translate(context, "Edit")
                            : L10n.translate(context, "View"),
                        height: 44,
                        titleStyle: TextStyle(
                          fontFamily: 'Pretendard',
                          fontSize: 14,
                          color: Colors.white,
                          fontWeight: nextRole == role
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                        icon: Icon(
                          nextRole == 'editor'
                              ? Icons.edit_outlined
                              : Icons.visibility_outlined,
                        ),
                        onTap: () {
                          if (nextRole == role) return;
                          if (_currentSession && !_removing) {
                            final id =
                                '${person.userId}/${grant.version}/$nextRole';
                            setState(() {
                              _confirmingRole = widget.attempt.roleChanges
                                  .putIfAbsent(
                                    id,
                                    () =>
                                        CloudRoleChangeAttempt(grant, nextRole),
                                  );
                              _confirming = null;
                              _removalError = null;
                            });
                            _revealPeopleConfirmation();
                          }
                        },
                      ),
                  GlassMenuItem(
                    key: ValueKey('cloud_remove_menu_${person.userId}'),
                    title: L10n.translate(context, "Remove access"),
                    icon: const Icon(
                      Icons.person_remove_outlined,
                      color: Color(0xFFED7070),
                    ),
                    height: 44,
                    titleStyle: const TextStyle(
                      fontFamily: 'Pretendard',
                      fontSize: 14,
                      color: Color(0xFFED7070),
                    ),
                    onTap: () {
                      if (_currentSession && !_removing) {
                        setState(() {
                          _confirming = grant;
                          _confirmingRole = null;
                          _removalError = null;
                        });
                        _revealPeopleConfirmation();
                      }
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _peopleSection() {
    final pending = _removals.values
        .where((attempt) => attempt.submitted && attempt.result == null)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                L10n.translate(context, "People in this Project"),
                style: TextStyle(
                  fontFamily: 'Pretendard',
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('cloud_people_refresh'),
              tooltip: L10n.translate(context, "Refresh people"),
              onPressed: _peopleLoading || _removing
                  ? null
                  : () => _loadPeople(),
              icon: const Icon(Icons.refresh, size: 20),
            ),
          ],
        ),
        if (!widget.project.isWorkspaceProject) AccountGlassAction(
          key: const Key('cloud_review_requests'),
          onPressed: _destinationReady && _peopleReady && !_removing && !_peopleLoading
              ? _reviewRequests
              : null,
          child: Text(L10n.translate(context, "Review Requests")),
        ),
        const SizedBox(height: 8),
        if (_owner != null || _grants.isNotEmpty)
          Container(
            decoration: BoxDecoration(
              color: const Color.fromRGBO(9, 9, 9, .20),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withValues(alpha: .16)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Column(
              children: [
                if (_owner != null) _person(_owner!, 'owner'),
                for (final grant in _grants)
                  _person(grant.recipient, grant.role, grant: grant),
              ],
            ),
          ),

        if (_peopleReady && _grants.isEmpty && !_peopleLoading)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              L10n.translate(context, "No collaborators yet."),
              style: TextStyle(color: Colors.white70),
            ),
          ),
        if (_peopleLoading)
          const Padding(
            padding: EdgeInsets.all(12),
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
        if (_peopleError != null) ...[
          Text(
            L10n.cloudProjectMessage(context, _peopleError!),
            key: const ValueKey('cloud_people_error'),
            style: const TextStyle(color: Color(0xffffc9cc)),
          ),
          AccountGlassAction(
            key: const ValueKey('cloud_people_retry'),
            onPressed: _peopleLoading || _removing
                ? null
                : () => _loadPeople(loadMore: _peopleErrorLoadMore),
            child: Text(L10n.translate(context, "Retry people list")),
          ),
        ] else if (_peopleCursor != null)
          AccountGlassAction(
            key: const ValueKey('cloud_people_more'),
            onPressed: _peopleLoading || _removing
                ? null
                : () => _loadPeople(loadMore: true),
            child: Text(L10n.translate(context, "Load more")),
          ),
        if (_confirming case final grant?)
          Container(
            key: _peopleConfirmationKey,
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0x33090909),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  L10n.translateWithParams(
                    context,
                    "Remove {value1} access for {label}?",
                    {
                      "value1":
                          (grant.role == 'editor'
                                  ? L10n.translate(context, "Edit")
                                  : L10n.translate(context, "View"))
                              .toString(),
                      "label": _grantLabel(grant),
                    },
                  ),
                  key: const ValueKey('cloud_remove_confirmation'),
                  style: const TextStyle(color: Colors.white),
                ),
                const SizedBox(height: 8),
                Text(
                  L10n.translate(
                    context,
                    widget.project.isWorkspaceProject
                        ? "Previously downloaded content may remain available."
                        : "This removes direct access. Anyone with an enabled View link may still view. Previously downloaded content may remain available.",
                  ),
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    AccountGlassAction(
                      key: const ValueKey('cloud_remove_cancel'),
                      onPressed: _removing
                          ? null
                          : () => setState(() => _confirming = null),
                      child: Text(L10n.translate(context, "Cancel")),
                    ),
                    AccountGlassAction(
                      key: const ValueKey('cloud_remove_confirm'),
                      danger: true,
                      onPressed: _removing ? null : () => _remove(grant),
                      child: Text(L10n.translate(context, "Remove access")),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (_removing)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        if (_confirmingRole case final attempt?)
          Container(
            key: _peopleConfirmationKey,
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0x33090909),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  L10n.translateWithParams(
                    context,
                    "Change {value1} from {value2} to {value3} access?",
                    {
                      "value1": _grantLabel(attempt.grant),
                      "value2":
                          (attempt.grant.role == 'editor'
                                  ? L10n.translate(context, "Edit")
                                  : L10n.translate(context, "View"))
                              .toString(),
                      "value3":
                          (attempt.role == 'editor'
                                  ? L10n.translate(context, "Edit")
                                  : L10n.translate(context, "View"))
                              .toString(),
                    },
                  ),
                  key: const Key('cloud_role_confirmation'),
                  style: const TextStyle(color: Colors.white),
                ),
                if (attempt.role == 'viewer')
                  Text(
                    L10n.translate(
                      context,
                      "Editing and future cloud saves will stop when access is checked. Downloaded work may remain.",
                    ),
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    AccountGlassAction(
                      onPressed: _removing
                          ? null
                          : () => setState(() => _confirmingRole = null),
                      child: Text(L10n.translate(context, "Cancel")),
                    ),
                    AccountGlassAction(
                      key: const Key('cloud_role_confirm'),
                      primary: true,
                      onPressed: _removing ? null : () => _changeRole(attempt),
                      child: Text(L10n.translate(context, "Change access")),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (_removalMessage != null)
          Text(
            L10n.cloudProjectMessage(context, _removalMessage!),
            key: const ValueKey('cloud_remove_outcome'),
            style: const TextStyle(color: Colors.white),
          ),
        if (_removalError != null)
          Text(
            L10n.cloudProjectMessage(context, _removalError!),
            key: const ValueKey('cloud_remove_error'),
            style: const TextStyle(color: Color(0xffffc9cc)),
          ),
        for (final attempt in pending)
          AccountGlassAction(
            key: ValueKey(
              'cloud_remove_retry_${attempt.grant.recipient.userId}',
            ),
            onPressed: _removing || !_peopleReady
                ? null
                : () => _remove(attempt.grant),
            child: Text(
              L10n.translateWithParams(context, "Retry removal for {value1}", {
                "value1": _grantLabel(attempt.grant),
              }),
            ),
          ),
        for (final attempt in widget.attempt.roleChanges.values.where(
          (a) => a.submitted && !a.settled,
        ))
          AccountGlassAction(
            onPressed: _removing || !_peopleReady
                ? null
                : () => _changeRole(attempt),
            child: Text(
              L10n.translateWithParams(
                context,
                "Retry access change for {value1}",
                {"value1": _grantLabel(attempt.grant)},
              ),
            ),
          ),
      ],
    );
  }

  String _safeError(Object error) {
    if (error is CloudSharingException) {
      final delay = error.retryAfterSeconds;
      return delay == null
          ? error.message
          : '${error.message} Retry in ${delay}s.';
    }
    if (error is CloudDownloadException) return error.message;
    return 'Could not verify project sharing. Please retry.';
  }

  bool get _validInput {
    final text = _recipient.text.trim();
    return text.isNotEmpty &&
        text.length <= 320 &&
        !RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(text) &&
        (text.startsWith('@') ? text.length > 1 : true) &&
        (!text.contains('@') ||
            text.startsWith('@') ||
            RegExp(r'^[^@]+@[^@]+\.[^@]+$').hasMatch(text));
  }

  Future<void> _send() async {
    if (_busy || _removing || !_ready) return;
    if (!_validInput) {
      setState(() => _error = 'Enter a username or email address.');
      return;
    }
    widget.attempt.setRecipient(_recipient.text);
    final retry = widget.attempt.submitted;
    widget.attempt.submitted = true;
    final operation = CloudDownloadOperation(widget.auth);
    _operation = operation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _check(operation);
      final result = await widget.service.inviteProjectUser(
        operation: operation,
        project: widget.project,
        operationId: widget.attempt.operationId,
        recipient: _recipient.text.trim(),
        role: widget.attempt.role,
      );
      _check(operation);
      widget.attempt.result = result;
      setState(() {
        _confirmedRetry = retry;
      });
      unawaited(_loadPeople());
    } catch (error) {
      if (mounted) setState(() => _error = _safeError(error));
    } finally {
      operation.dispose();
      if (_operation == operation) _operation = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _confirmedRetry = false;

  Widget _invitationRoleSelector() {
    final role = widget.attempt.role;
    final label = role == 'editor' ? 'Edit' : 'View';
    final enabled = _currentSession && !_busy && !_removing;
    final style = TextStyle(
      fontFamily: 'Pretendard',
      color: enabled ? Colors.white : Colors.white38,
      fontSize: 16,
      fontWeight: FontWeight.w600,
    );
    if (!widget.service.editorEntryEnabled) {
      return Tooltip(
        message: role == 'editor'
            ? L10n.translate(
                context,
                "Edit invitations are unavailable in this build.",
              )
            : L10n.translate(context, "View access"),
        child: Text(
          L10n.translate(context, label),
          key: const ValueKey('cloud_share_role'),
          style: style,
        ),
      );
    }
    return MixroomGlassMenuHost(
      builder: (context, controller, reduceMotion) => GlassMenu(
        controller: controller,
        key: const ValueKey('cloud_share_role_menu'),
        interactionScale: reduceMotion ? 1 : 1.02,
        stretch: reduceMotion ? 0 : 0.5,
        menuWidth: 160,
        quality: GlassQuality.standard,
        menuBorderRadius: 24,
        menuAlignment: GlassMenuAlignment.topRight,
        autoAdjustToScreen: true,
        menuPadding: const EdgeInsets.all(12),
        settings: const LiquidGlassSettings(glassColor: Color(0x33F4F4F4)),
        triggerBuilder: (context, toggle) => TextButton(
          key: const ValueKey('cloud_share_role'),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            minimumSize: const Size(64, 40),
          ),
          onPressed: _currentSession && !_busy && !_removing ? toggle : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(L10n.translate(context, label), style: style),
              const SizedBox(width: 8),
              Opacity(
                opacity: enabled ? 1 : .38,
                child: SizedBox(
                  width: 16.0804,
                  height: 8.93355,
                  child: RotatedBox(
                    quarterTurns: 3,
                    child: SvgPicture.asset(
                      'assets/app_shell/cloud_invitation_role_chevron.svg',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        items: [
          for (final value in ['viewer', 'editor'])
            GlassMenuItem(
              key: ValueKey('cloud_share_role_$value'),
              title: value == 'editor'
                  ? L10n.translate(context, "Edit")
                  : L10n.translate(context, "View"),
              icon: value == role
                  ? const Icon(Icons.check, size: 20)
                  : const SizedBox(width: 20),
              height: 44,
              titleStyle: const TextStyle(
                fontFamily: 'Pretendard',
                fontSize: 14,
                color: Colors.white,
              ),
              onTap: () {
                if (_currentSession && !_busy && !_removing) {
                  setState(() {
                    widget.attempt.setRole(value);
                    _error = null;
                    _confirmedRetry = false;
                  });
                }
              },
            ),
        ],
      ),
    );
  }

  Widget _invitationFields(CloudProjectInvitationResult? result) {
    final input = Expanded(
      child: TextField(
        key: const ValueKey('cloud_share_recipient'),
        controller: _recipient,
        enabled: (!_busy || !_ready) && !_removing,
        textInputAction: TextInputAction.send,
        style: const TextStyle(
          fontFamily: 'Pretendard',
          color: Colors.white,
          fontSize: 12,
        ),
        decoration: InputDecoration(
          hintText: L10n.translate(context, "Email or Username"),
          hintMaxLines: 2,
          hintStyle: TextStyle(color: Colors.white70),
          border: InputBorder.none,
        ),
        onChanged: (value) => setState(() {
          widget.attempt.setRecipient(value);
          _error = null;
        }),
        onSubmitted: (_) => _send(),
      ),
    );
    final send = IconButton(
      key: const ValueKey('cloud_share_send'),
      tooltip: widget.attempt.submitted && result == null
          ? L10n.translate(context, "Retry invitation")
          : L10n.translate(context, "Send invitation"),
      onPressed: !_ready || _busy || _removing || result != null ? null : _send,
      icon: _busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : Opacity(
              opacity: _removing || result != null ? .38 : 1,
              child: SvgPicture.asset(
                'assets/app_shell/cloud_invite_send.svg',
                width: 22.0005,
                height: 19.9949,
              ),
            ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Keep usable room for recipient text before wrapping the access selector.
        if (constraints.maxWidth < 260) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [input, send]),
              Align(
                alignment: Alignment.centerRight,
                child: _invitationRoleSelector(),
              ),
            ],
          );
        }
        return Row(
          children: [
            input,
            send,
            Container(width: 1, height: 32, color: Colors.white24),
            const SizedBox(width: 16),
            _invitationRoleSelector(),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _operation?.cancel();
    _peopleOperation?.cancel();
    _removalOperation?.cancel();
    widget.auth.removeListener(_onAuthChanged);
    _recipient.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = widget.attempt.result;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _closing = true;
          _operation?.cancel();
          _peopleOperation?.cancel();
          _removalOperation?.cancel();
        }
      },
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
            Row(
              children: [
                Expanded(
                  child: Text(
                    L10n.translate(context, "Share project"),
                    style: const TextStyle(
                      fontFamily: 'Pretendard',
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                MixroomShellRoundButton(
                  key: const ValueKey('cloud_share_close'),
                  size: 48,
                  liquidGlass: true,
                  icon: Transform.rotate(
                    angle: math.pi / 4,
                    child: SvgPicture.asset(
                      'assets/app_shell/project_selection_close.svg',
                      width: 21.7993,
                      height: 21.7993,
                    ),
                  ),
                  onTap: _close,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              widget.project.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: 'Pretendard',
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 24),
            Container(
              decoration: BoxDecoration(
                color: const Color.fromRGBO(9, 9, 9, 0.2),
                borderRadius: BorderRadius.circular(24),
              ),
              padding: const EdgeInsets.only(left: 16, right: 16),
              child: _invitationFields(result),
            ),
            if (!_ready && !_busy)
              AccountGlassAction(
                onPressed: _verify,
                child: Text(L10n.translate(context, 'Retry')),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  L10n.cloudProjectMessage(context, _error!),
                  key: const ValueKey('cloud_share_error'),
                  style: const TextStyle(
                    color: Color(0xffffc9cc),
                    fontSize: 13,
                  ),
                ),
              ),
            if (result != null) ...[
              const SizedBox(height: 16),
              Text(
                _confirmedRetry
                    ? L10n.translate(
                        context,
                        "Invitation confirmed. Current access may have changed since this invitation.",
                      )
                    : result.outcome == 'already_has_access'
                    ? L10n.translateWithParams(
                        context,
                        "This account already has {value1} access.",
                        {
                          "value1":
                              (result.role == 'editor'
                                      ? L10n.translate(context, "Edit")
                                      : L10n.translate(context, "View"))
                                  .toString(),
                        },
                      )
                    : L10n.translateWithParams(
                        context,
                        "{value1} access granted.",
                        {
                          "value1":
                              (result.role == 'editor'
                                      ? L10n.translate(context, "Edit")
                                      : L10n.translate(context, "View"))
                                  .toString(),
                        },
                      ),
                key: const ValueKey('cloud_share_outcome'),
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
              AccountGlassAction(
                onPressed: () => setState(widget.attempt.newInvitation),
                child: Text(L10n.translate(context, "New invitation")),
              ),
            ],
            if (widget.hasPluginPlaybackLimitations) ...[
              const SizedBox(height: 12),
              Text(
                L10n.translate(context, 'On devices missing plugins, the affected instruments are silent and effects are skipped. Prepare audio to share the full sound.'),
                key: const ValueKey('cloud_share_plugin_playback_notice'),
                style: const TextStyle(fontFamily: 'Pretendard', color: Colors.white70, fontSize: 13, height: 1.4),
              ),
            ],
            if (widget.service.invitationEntryEnabled && !widget.project.isWorkspaceProject)
              CloudProjectLinkControls(
                auth: widget.auth,
                service: widget.service,
                project: widget.project,
                attempts: widget.attempt.linkAttempts,
                isCurrent: () => _currentSession,
                enabled: _destinationReady,
              ),
            const SizedBox(height: 20),
            _peopleSection(),
          ],
        ),
      ),
    );
  }
}
