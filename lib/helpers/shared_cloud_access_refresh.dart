import 'dart:async';

import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_open_resolver.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/models/entitlement_models.dart';

enum SharedAccessRefreshOutcome { verified, denied, unavailable, invalid }

/// Authorization metadata only. The cached revision is never changed here.
class SharedAccessRefreshResult {
  const SharedAccessRefreshResult(this.outcome, {this.publication, this.denialCode});
  final SharedAccessRefreshOutcome outcome;
  final VerifiedCloudDownload? publication;
  final String? denialCode;
}

/// One editor-owned, cancellable request; no timers, cache writes or tokens.
class SharedCloudAccessRefresh {
  SharedCloudAccessRefresh(this.service, this.auth);
  final CloudProjectService service;
  final AuthService auth;
  Future<SharedAccessRefreshResult>? _running;
  CloudDownloadOperation? _operation;
  bool _cancelled = false, _disposed = false;

  Future<SharedAccessRefreshResult> refresh(SharedCloudCacheRecord record) {
    if (_running != null) return _running!;
    if (_disposed || !service.accessRefreshEnabled) {
      return Future.value(
        const SharedAccessRefreshResult(SharedAccessRefreshOutcome.unavailable),
      );
    }
    _cancelled = false;
    return _running = _refresh(record).whenComplete(() {
      _running = null;
    });
  }

  Future<SharedAccessRefreshResult> _refresh(
    SharedCloudCacheRecord record,
  ) async {
    final operation = CloudDownloadOperation(auth);
    _operation = operation;
    void checkSession() {
      if (_disposed ||
          _cancelled ||
          auth.signedInUser?.userId != operation.accountId ||
          auth.sessionGeneration != operation.generation) {
        throw const CloudDownloadException(
          'CANCELLED',
          'Access checking was cancelled.',
        );
      }
    }

    try {
      if (record.verified.accountId != operation.accountId) {
        throw const FormatException('Mismatched access account');
      }
      final publication = await service
          .authorizeDownload(
            project: CloudProjectAccessItem.fromJson({
              'project_id': record.verified.projectId,
              'group_id': record.verified.groupId,
              'workspace_id': record.verified.workspaceId,
              'organization_id': record.verified.organizationId,
              'user_id': record.verified.effectiveOwnerId,
              'member_kind': record.verified.memberKind,
              'name': record.baselineTitle ?? '',
              'status': 'active',
              'storage_mode': 'blob_mixroom',
            }),
            operation: operation,
          )
          .timeout(
            kCloudOpenCheckTimeout,
            onTimeout: () {
              operation.cancel();
              throw TimeoutException('Access checking timed out.');
            },
          );
      checkSession();
      operation.check();
      if (publication.accountId != record.verified.accountId ||
          publication.effectiveOwnerId != record.verified.effectiveOwnerId ||
          publication.groupId != record.verified.groupId ||
          publication.projectId != record.verified.projectId ||
          !{'editor', 'viewer'}.contains(publication.role)) {
        throw const FormatException('Mismatched project access');
      }
      return SharedAccessRefreshResult(
        SharedAccessRefreshOutcome.verified,
        publication: publication,
      );
    } catch (error) {
      // authorizeDownload cancels its guard on transport/protocol failure. That
      // is distinct from an editor/session cancellation and must remain Retryable.
      checkSession();
      if (error is CloudDownloadException && error.deniesAccess) {
        return SharedAccessRefreshResult(
          SharedAccessRefreshOutcome.denied,
          denialCode: error.code,
        );
      }
      final availableError =
          isNetworkUnavailableError(error) ||
          error is TimeoutException ||
          (error is CloudDownloadException &&
              {
                'DOWNLOADS_DISABLED',
                'DOWNLOAD_UNAVAILABLE',
                'DOWNLOAD_DEPENDENCY_FAILURE',
                'DOWNLOAD_CONTENTION',
                'PUBLICATION_NOT_READY',
              }.contains(error.code));
      return SharedAccessRefreshResult(
        availableError
            ? SharedAccessRefreshOutcome.unavailable
            : SharedAccessRefreshOutcome.invalid,
      );
    } finally {
      operation.dispose();
      if (identical(_operation, operation)) _operation = null;
    }
  }

  void cancel() {
    _cancelled = true;
    _operation?.cancel();
  }

  void dispose() {
    _disposed = true;
    cancel();
  }
}
