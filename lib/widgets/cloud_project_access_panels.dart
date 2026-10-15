import 'package:mixroom/l10n/l10n.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:uuid/uuid.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

class CloudRoleChangeAttempt {
  CloudRoleChangeAttempt(this.grant, this.role);
  final CloudProjectGrant grant;
  final String role;
  final operationId = const Uuid().v4();
  bool submitted = false, settled = false;
}

class CloudRequestDecisionAttempt {
  CloudRequestDecisionAttempt(this.request, this.decision, {String? role})
    : role = role ?? (request.kind == 'access' ? 'viewer' : 'editor');
  final CloudEditRequest request;
  final String decision, role;
  final operationId = const Uuid().v4();
  bool submitted = false, settled = false;
}

class CloudEditRequestAttempt {
  String operationId = const Uuid().v4();
  bool submitted = false, settled = false;
  String? shareToken;
  bool tokenCaptured = false;
  void newRequest() {
    operationId = const Uuid().v4();
    submitted = false;
    settled = false;
    shareToken = null;
    tokenCaptured = false;
  }
}

String cloudAccessError(Object error) => error is CloudSharingException
    ? '${error.message}${error.retryAfterSeconds == null ? '' : ' Retry in ${error.retryAfterSeconds}s.'}'
    : error is CloudDownloadException
    ? error.message
    : 'Project access is unavailable. Please retry.';

/// Figma Project Access surface; requests never change the cached permission.
class CloudViewerAccessPanel extends StatefulWidget {
  const CloudViewerAccessPanel({
    super.key,
    required this.auth,
    required this.service,
    required this.project,
    required this.attempt,
    this.onCopy,
    this.isCurrent,
    this.shareToken,
  }) : target = null;
  const CloudViewerAccessPanel.noAccess({
    super.key,
    required this.auth,
    required this.service,
    required this.target,
    required this.shareToken,
    required this.attempt,
    this.isCurrent,
  }) : project = null,
       onCopy = null;
  final AuthService auth;
  final CloudProjectService service;
  final CloudProjectAccessItem? project;
  final CloudProjectRequestTarget? target;
  final String? shareToken;
  final CloudEditRequestAttempt attempt;
  final Future<void> Function()? onCopy;
  final bool Function()? isCurrent;
  @override
  State<CloudViewerAccessPanel> createState() => _CloudViewerAccessPanelState();
}

class _CloudViewerAccessPanelState extends State<CloudViewerAccessPanel> {
  late final int generation;
  late final String account;
  CloudDownloadOperation? operation;
  CloudEditRequest? request;
  bool loading = true, sending = false, closing = false;
  String? error;
  bool get current =>
      mounted &&
      !closing &&
      widget.auth.sessionGeneration == generation &&
      widget.auth.signedInUser?.userId == account &&
      (widget.isCurrent?.call() ?? true);
  void check(CloudDownloadOperation op) {
    op.check();
    if (!current) {
      throw const CloudDownloadException(
        'CANCELLED',
        'Access request cancelled.',
      );
    }
  }

  @override
  void initState() {
    super.initState();
    generation = widget.auth.sessionGeneration;
    account = widget.auth.signedInUser?.userId ?? '';
    widget.auth.addListener(sessionChanged);
    unawaited(load());
  }

  void sessionChanged() {
    if (widget.auth.sessionGeneration != generation ||
        widget.auth.signedInUser?.userId != account) {
      close();
    }
  }

  void close([String? result]) {
    closing = true;
    operation?.cancel();
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(result);
    }
  }

  Future<void> load() async {
    operation?.cancel();
    final op = CloudDownloadOperation(widget.auth);
    operation = op;
    if (current) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      check(op);
      final result = widget.target != null
          ? await widget.service.myAccessRequest(
              operation: op,
              target: widget.target!,
            )
          : await widget.service.myEditRequest(
              operation: op,
              project: widget.project!,
            );
      check(op);
      setState(() => request = result);
    } catch (e) {
      if (current && operation == op) {
        setState(() => error = cloudAccessError(e));
      }
    } finally {
      op.dispose();
      if (operation == op) {
        operation = null;
        if (current) setState(() => loading = false);
      }
    }
  }

  Future<void> send() async {
    if (!current || loading || sending || request?.pending == true) return;
    if (widget.attempt.settled) widget.attempt.newRequest();
    final op = CloudDownloadOperation(widget.auth);
    operation = op;
    widget.attempt.submitted = true;
    setState(() {
      sending = true;
      error = null;
    });
    try {
      check(op);
      if (!widget.attempt.tokenCaptured) {
        final token =
            widget.shareToken ??
            (widget.project == null
                ? null
                : await widget.service.retainedShareToken(op, widget.project!));
        check(op);
        widget.attempt.shareToken = token;
        widget.attempt.tokenCaptured = true;
      }
      if (widget.target != null) {
        await widget.service.requestProjectAccess(
          operation: op,
          target: widget.target!,
          shareToken: widget.attempt.shareToken!,
          operationId: widget.attempt.operationId,
        );
      } else {
        await widget.service.requestEditAccess(
          operation: op,
          project: widget.project!,
          operationId: widget.attempt.operationId,
          shareToken: widget.attempt.shareToken,
        );
      }
      check(op);
      widget.attempt.settled = true;
      // A durable receipt is historical: read current status before displaying it.
      final result = widget.target != null
          ? await widget.service.myAccessRequest(
              operation: op,
              target: widget.target!,
            )
          : await widget.service.myEditRequest(
              operation: op,
              project: widget.project!,
            );
      check(op);
      setState(() => request = result);
    } catch (e) {
      if (current) setState(() => error = cloudAccessError(e));
    } finally {
      op.dispose();
      if (operation == op) operation = null;
      if (current) setState(() => sending = false);
    }
  }

  @override
  void dispose() {
    closing = true;
    operation?.cancel();
    widget.auth.removeListener(sessionChanged);
    super.dispose();
  }

  Widget _requestControl() {
    final label = request?.pending == true
        ? 'Pending…'
        : widget.attempt.submitted && !widget.attempt.settled
        ? 'Retry request'
        : request?.status == 'declined'
        ? 'Request again'
        : {'approved', 'fulfilled'}.contains(request?.status)
        ? (request?.grantedRole == 'viewer'
              ? 'View access granted'
              : 'Edit access granted')
        : (widget.target != null ? 'Request access' : 'Request Edit Access');
    if (request?.pending == true ||
        {'approved', 'fulfilled'}.contains(request?.status)) {
      return Semantics(
        key: const Key('cloud_request_edit'),
        liveRegion: true,
        child: AccountGlassSurface(
          radius: 24,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          alignment: Alignment.center,
          child: Text(
            L10n.translate(context, label),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontFamily: 'Pretendard',
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }
    return AccountGlassAction(
      key: const Key('cloud_request_edit'),
      primary: true,
      onPressed:
          sending ||
              (widget.target == null && !widget.service.editorEntryEnabled)
          ? null
          : send,
      child: Text(L10n.translate(context, label), textAlign: TextAlign.center),
    );
  }

  @override
  Widget build(BuildContext context) => _AccessSurface(
    title: L10n.translate(context, "Project Access"),
    onClose: close,
    children: [
      Text(
        widget.project?.name ?? L10n.translate(context, "Shared project"),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 16),
      ),
      const SizedBox(height: 18),
      if (loading || sending)
        const Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.white,
            ),
          ),
        ),
      if (!loading) ...[
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: _requestControl(),
        ),
        const SizedBox(height: 10),
        Text(
          {'approved', 'fulfilled'}.contains(request?.status)
              ? L10n.translate(
                  context,
                  "Access was granted. Reopen the project to verify and use it.",
                )
              : request?.status == 'declined'
              ? (widget.target != null
                    ? L10n.translate(
                        context,
                        'The Owner declined your access request.',
                      )
                    : L10n.translate(
                        context,
                        'The Owner declined your request. Current View access depends on sharing settings.',
                      ))
              : request?.status == 'closed'
              ? L10n.translate(
                  context,
                  "Your previous request is closed. Current access is checked before a new request.",
                )
              : (widget.target != null
                    ? L10n.translate(
                        context,
                        'Ask the Owner for access to this project.',
                      )
                    : L10n.translate(
                        context,
                        'Ask the Owner for permission to edit this project.',
                      )),
          key: const Key('cloud_request_status'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ],
      if (error != null) ...[
        const SizedBox(height: 12),
        Text(
          L10n.cloudProjectMessage(context, error!),
          key: const Key('cloud_request_error'),
          style: const TextStyle(color: Color(0xffffc9cc)),
        ),
        const SizedBox(height: 8),
        AccountGlassAction(
          onPressed: sending || loading ? null : load,
          child: Text(L10n.translate(context, "Refresh request status")),
        ),
      ],
      if (widget.target != null &&
          {'approved', 'fulfilled'}.contains(request?.status)) ...[
        const SizedBox(height: 12),
        AccountGlassAction(
          key: const Key('cloud_access_open'),
          primary: true,
          onPressed: () => close('open'),
          child: Text(L10n.translate(context, "Open project")),
        ),
      ],
      if (widget.target != null) ...[
        const SizedBox(height: 8),
        AccountGlassAction(
          key: const Key('cloud_access_switch_account'),
          onPressed: () => close('switch'),
          child: Text(L10n.translate(context, "Switch account")),
        ),
      ],
      if (widget.onCopy != null) ...[
        const SizedBox(height: 18),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: AccountGlassAction(
            key: const Key('cloud_request_copy'),
            onPressed: sending
                ? null
                : () async {
                    final copy = widget.onCopy!;
                    close();
                    await copy();
                  },
            child: Text(
              L10n.translate(context, "Save a copy"),
              textAlign: TextAlign.center,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          L10n.translate(context, "Save an independent copy to keep editing."),
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ],
    ],
  );
}

class CloudEditRequestsPanel extends StatefulWidget {
  const CloudEditRequestsPanel({
    super.key,
    required this.auth,
    required this.service,
    required this.project,
    required this.attempts,
  });
  final AuthService auth;
  final CloudProjectService service;
  final CloudProjectAccessItem project;
  final Map<String, CloudRequestDecisionAttempt> attempts;
  @override
  State<CloudEditRequestsPanel> createState() => _CloudEditRequestsPanelState();
}

class _CloudEditRequestsPanelState extends State<CloudEditRequestsPanel> {
  late final int generation;
  late final String account;
  final rows = <CloudEditRequest>[];
  CloudDownloadOperation? operation;
  bool loading = false, busy = false, closing = false, retryMore = false;
  String? cursor, error, message;
  CloudRequestDecisionAttempt? confirmation;
  final _decisionConfirmationKey = GlobalKey();

  void _revealDecisionConfirmation() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!current) return;
      final target = _decisionConfirmationKey.currentContext;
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

  bool get current =>
      mounted &&
      !closing &&
      widget.auth.sessionGeneration == generation &&
      widget.auth.signedInUser?.userId == account;
  void check(CloudDownloadOperation op) {
    op.check();
    if (!current) {
      throw const CloudDownloadException(
        'CANCELLED',
        'Request review cancelled.',
      );
    }
  }

  @override
  void initState() {
    super.initState();
    generation = widget.auth.sessionGeneration;
    account = widget.auth.signedInUser?.userId ?? '';
    widget.auth.addListener(sessionChanged);
    unawaited(load());
  }

  void sessionChanged() {
    if (widget.auth.sessionGeneration != generation ||
        widget.auth.signedInUser?.userId != account) {
      widget.attempts.clear();
      close();
    }
  }

  void close() {
    closing = true;
    operation?.cancel();
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  Future<void> load({bool more = false}) async {
    if (!current || busy || (more && cursor == null)) return;
    operation?.cancel();
    final op = CloudDownloadOperation(widget.auth);
    operation = op;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      check(op);
      final page = await widget.service.listEditRequests(
        operation: op,
        project: widget.project,
        cursor: more ? cursor : null,
      );
      check(op);
      if (operation != op) return;
      setState(() {
        if (!more) rows.clear();
        for (final row in page.requests) {
          rows.removeWhere((r) => r.id == row.id);
          rows.add(row);
        }
        cursor = page.nextCursor;
      });
    } catch (e) {
      if (current && operation == op) {
        setState(() {
          error = cloudAccessError(e);
          retryMore =
              more &&
              !(e is CloudSharingException && e.code == 'INVALID_CURSOR');
        });
      }
    } finally {
      op.dispose();
      if (operation == op) {
        operation = null;
        if (current) setState(() => loading = false);
      }
    }
  }

  void confirm(CloudEditRequest row, String decision, {String? role}) {
    if (!current || busy || loading) return;
    final effectiveRole = role ?? (row.kind == 'access' ? 'viewer' : 'editor');
    final key = '${row.id}/${row.version}/$decision/$effectiveRole';
    setState(
      () => confirmation = widget.attempts.putIfAbsent(
        key,
        () => CloudRequestDecisionAttempt(row, decision, role: effectiveRole),
      ),
    );
    _revealDecisionConfirmation();
  }

  Future<void> decide(CloudRequestDecisionAttempt attempt) async {
    if (!current || busy || loading) return;
    final op = CloudDownloadOperation(widget.auth);
    operation = op;
    attempt.submitted = true;
    setState(() {
      busy = true;
      confirmation = null;
      error = null;
      message = null;
    });
    try {
      check(op);
      await widget.service.decideEditRequest(
        operation: op,
        project: widget.project,
        request: attempt.request,
        decision: attempt.decision,
        operationId: attempt.operationId,
        role: attempt.request.kind == 'access' && attempt.decision == 'approve'
            ? attempt.role
            : null,
      );
      check(op);
      attempt.settled = true;
      setState(
        () =>
            message = 'Decision confirmed. The list reflects current requests.',
      );
    } catch (e) {
      if (current) {
        setState(() {
          error = cloudAccessError(e);
          if (e is CloudSharingException && e.code == 'REQUEST_CHANGED') {
            widget.attempts.removeWhere((k, v) => identical(v, attempt));
          }
        });
      }
    } finally {
      op.dispose();
      if (operation == op) operation = null;
      if (current) {
        setState(() => busy = false);
        unawaited(load());
      }
    }
  }

  @override
  void dispose() {
    closing = true;
    operation?.cancel();
    widget.auth.removeListener(sessionChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _AccessSurface(
    title: L10n.translate(context, "Review Requests"),
    onClose: close,
    children: [
      Text(widget.project.name, style: const TextStyle(color: Colors.white)),
      Align(
        alignment: Alignment.centerRight,
        child: AccountGlassAction(
          onPressed: loading || busy ? null : load,
          child: Text(L10n.translate(context, "Refresh")),
        ),
      ),
      if (!loading && rows.isEmpty && error == null)
        Text(
          L10n.translate(context, "No pending requests."),
          style: TextStyle(color: Colors.white70),
        ),
      for (final row in rows)
        Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0x33090909),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                row.requester.hasLabel
                    ? row.requester.label
                    : L10n.translate(context, 'Unknown member'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                key: ValueKey('cloud_edit_request_${row.requester.userId}'),
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                row.kind == 'access'
                    ? L10n.translate(context, "Requests access")
                    : L10n.translate(context, "Requests Edit access"),
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              if (confirmation?.request.id != row.id)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    AccountGlassAction(
                      key: ValueKey(
                        'cloud_edit_decline_${row.requester.userId}',
                      ),
                      onPressed: busy || loading
                          ? null
                          : () => confirm(row, 'decline'),
                      child: Text(L10n.translate(context, "Decline")),
                    ),
                    AccountGlassAction(
                      key: ValueKey(
                        'cloud_edit_approve_${row.requester.userId}',
                      ),
                      primary: true,
                      onPressed:
                          busy ||
                              loading ||
                              row.kind == 'edit' &&
                                  !widget.service.editorEntryEnabled
                          ? null
                          : () => confirm(row, 'approve'),
                      child: Text(L10n.translate(context, "Approve")),
                    ),
                  ],
                ),
            ],
          ),
        ),
      if (confirmation case final attempt?)
        Container(
          key: _decisionConfirmationKey,
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0x33090909),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (attempt.request.kind == 'access' &&
                  attempt.decision == 'approve')
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final role in ['viewer', 'editor'])
                      ChoiceChip(
                        label: Text(
                          role == 'viewer'
                              ? L10n.translate(context, "View")
                              : L10n.translate(context, "Edit"),
                        ),
                        labelStyle: const TextStyle(
                          fontFamily: 'Pretendard',
                          color: Colors.white,
                        ),
                        selectedColor: const Color(0x33F4F4F4),
                        backgroundColor: const Color(0x33090909),
                        checkmarkColor: Colors.white,
                        shape: const StadiumBorder(),
                        side: const BorderSide(color: Colors.white24),
                        selected: attempt.role == role,
                        onSelected:
                            busy ||
                                role == 'editor' &&
                                    !widget.service.editorEntryEnabled
                            ? null
                            : (_) => confirm(
                                attempt.request,
                                attempt.decision,
                                role: role,
                              ),
                      ),
                  ],
                ),
              Text(
                attempt.decision == 'approve'
                    ? L10n.translateWithParams(
                        context,
                        'Grant {role} access to {name}?',
                        {
                          'role': L10n.translate(
                            context,
                            attempt.role == 'viewer' ? 'View' : 'Edit',
                          ),
                          'name': attempt.request.requester.hasLabel
                              ? attempt.request.requester.label
                              : L10n.translate(context, 'Unknown member'),
                        },
                      )
                    : L10n.translateWithParams(
                        context,
                        'Decline the request from {name}?',
                        {'name': attempt.request.requester.label},
                      ),
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  AccountGlassAction(
                    onPressed: busy
                        ? null
                        : () => setState(() => confirmation = null),
                    child: Text(L10n.translate(context, "Cancel")),
                  ),
                  AccountGlassAction(
                    key: const Key('cloud_edit_decision_confirm'),
                    primary: attempt.decision == 'approve',
                    onPressed: busy ? null : () => decide(attempt),
                    child: Text(
                      attempt.decision == 'approve'
                          ? L10n.translate(context, "Approve")
                          : L10n.translate(context, "Decline"),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      if (loading || busy)
        const Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.white,
            ),
          ),
        ),
      if (message != null)
        Text(
          L10n.cloudProjectMessage(context, message!),
          style: const TextStyle(color: Colors.white),
        ),
      if (error != null) ...[
        Text(
          L10n.cloudProjectMessage(context, error!),
          key: const Key('cloud_edit_requests_error'),
          style: const TextStyle(color: Color(0xffffc9cc)),
        ),
        AccountGlassAction(
          onPressed: loading || busy ? null : () => load(more: retryMore),
          child: Text(L10n.translate(context, "Retry request list")),
        ),
      ] else if (cursor != null)
        AccountGlassAction(
          onPressed: loading || busy ? null : () => load(more: true),
          child: Text(L10n.translate(context, "Load more")),
        ),
      for (final attempt in widget.attempts.values.where(
        (a) => a.submitted && !a.settled,
      ))
        AccountGlassAction(
          onPressed: busy || loading ? null : () => decide(attempt),
          child: Text(
            L10n.translateWithParams(context, "Retry {decision} for {value1}", {
              "decision": L10n.translate(context, attempt.decision),
              "value1": (attempt.request.requester.hasLabel
                  ? attempt.request.requester.label
                  : L10n.translate(context, 'Unknown member')),
            }),
          ),
        ),
    ],
  );
}

class _AccessSurface extends StatelessWidget {
  const _AccessSurface({
    required this.title,
    required this.onClose,
    required this.children,
  });
  final String title;
  final VoidCallback onClose;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => MixroomShellDialog(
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
                title,
                style: const TextStyle(
                  fontFamily: 'Pretendard',
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            MixroomShellRoundButton(
              key: const Key('cloud_access_panel_close'),
              size: 48,
              liquidGlass: true,
              onTap: onClose,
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
        const SizedBox(height: 12),
        ...children,
      ],
    ),
  );
}
