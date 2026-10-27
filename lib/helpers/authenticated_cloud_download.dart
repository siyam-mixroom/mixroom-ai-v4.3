import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_bundle_limits.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';

class CloudDownloadException implements Exception {
  const CloudDownloadException(this.code, this.message, {this.retryable = false});
  final String code;
  final String message;
  final bool retryable;
  bool get deniesAccess => const {
    'ACCESS_DENIED',
    'AUTHENTICATION_REQUIRED',
    'GROUP_NOT_FOUND',
    'PROJECT_NOT_FOUND',
  }.contains(code);
  @override
  String toString() => message;
}

/// Kept alive through import/navigation, not just the HTTP request.
class CloudDownloadOperation {
  CloudDownloadOperation(this.auth)
    : accountId = auth.signedInUser?.userId ?? '',
      generation = auth.sessionGeneration {
    auth.addListener(_onAuthChanged);
    try {
      check();
    } catch (_) {
      auth.removeListener(_onAuthChanged);
      rethrow;
    }
  }
  final AuthService auth;
  final String accountId;
  final int generation;
  final _abort = Completer<void>();
  bool _disposed = false;
  bool _retryableCancellation = false;
  Future<void> get aborted => _abort.future;
  void _onAuthChanged() {
    if (auth.sessionGeneration != generation ||
        auth.signedInUser?.userId != accountId) {
      cancel();
    }
  }

  void cancel({bool retryable = false}) {
    if (!_abort.isCompleted) {
      _retryableCancellation = retryable;
      _abort.complete();
    }
  }

  void check() {
    if (_disposed ||
        _abort.isCompleted ||
        accountId.isEmpty ||
        auth.signedInUser?.userId != accountId ||
        auth.sessionGeneration != generation) {
      cancel();
      throw CloudDownloadException(
        'CANCELLED',
        'Cloud opening was cancelled. Please try again.',
        retryable: !_disposed && _retryableCancellation &&
            auth.signedInUser?.userId == accountId &&
            auth.sessionGeneration == generation,
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    cancel();
    auth.removeListener(_onAuthChanged);
    _disposed = true;
  }
}

/// Contains verified public provenance only; no bearer or transfer token.
class VerifiedCloudDownload {
  const VerifiedCloudDownload({
    required this.accountId,
    required this.groupId,
    required this.projectId,
    required this.revision,
    required this.sizeBytes,
    required this.contentMd5,
    required this.etag,
    this.ownerId = '',
    this.displayName = '',
    this.role = 'owner',
    this.memberKind = 'original',
    this.accessSource = 'direct',
    this.linkReference,
    this.workspaceId = '',
    this.organizationId = '',
    this.canManageAccess = false,
    this.workspaceCanWrite = true,
  });
  final String accountId, groupId, projectId, contentMd5, etag;
  final String workspaceId, organizationId;
  final bool canManageAccess;
  final bool workspaceCanWrite;
  final String displayName;
  final String ownerId, role, accessSource, memberKind;
  final Map<String,dynamic>? linkReference;
  String get effectiveOwnerId => ownerId.isEmpty ? accountId : ownerId;
  bool get isViewer => role == 'viewer';
  bool get isEditor => role == 'editor';
  final int revision, sizeBytes;

  static VerifiedCloudDownload parse(
    Map<String, dynamic> data,
    CloudProjectAccessItem project,
    String accountId, {
    bool allowViewer = false,
    bool allowEditor = false,
  }) {
    final revision = data['revision'];
    final size = data['size_bytes'];
    final expiry = data['expires_at_epoch'];
    final checksum = data['content_md5'];
    final etag = data['etag'];
    bool validMd5 = false;
    if (checksum is String) {
      try {
        final bytes = base64Decode(checksum);
        validMd5 = bytes.length == 16 && base64Encode(bytes) == checksum;
      } catch (_) {}
    }
    final owner = data['owner_user_id'];
    // A workspace lifecycle restriction caps Edit even if a server retains
    // the historical role. Route it through the existing Viewer reduction path.
    final role = project.isWorkspaceProject && data['workspace_can_write'] == false &&
        data['role'] == 'editor' ? 'viewer' : data['role'];
    final accessSource = data['access_source'] ?? 'direct';
    final reference = data['link_reference'];
    if (project.isWorkspaceProject && accessSource != 'direct' ||
        !{'direct','link'}.contains(accessSource) ||
        (accessSource=='link' && (role!='viewer' || !validCloudLinkReference(reference))) ||
        (reference!=null && !validCloudLinkReference(reference))) {
      throw const CloudDownloadException('INVALID_MANIFEST','Invalid shared access provenance.');
    }
    if (role == 'editor' && !allowEditor) {
      throw const CloudDownloadException(
        'UNSUPPORTED_ROLE',
        'Shared editing is not available in this build. Your local work is kept.',
      );
    }
    if (!validCloudProjectScope(data) ||
        (project.isWorkspaceProject && data['workspace_can_write'] is! bool) ||
        (data['workspace_id'] ?? '') != project.workspaceId ||
        (data['organization_id'] ?? '') != project.organizationId ||
        owner is! String ||
        (data.containsKey('account_user_id') && data['account_user_id'] != accountId) ||
        owner.trim().isEmpty ||
        !((role == 'owner' && owner == accountId) ||
            (allowViewer && role == 'viewer' && owner != accountId) ||
            (allowEditor && role == 'editor' && owner != accountId)) ||
        owner != project.ownerUserId ||
        data['group_id'] != project.groupId ||
        data['project_id'] != project.projectId ||
        !{'original', 'frozen'}.contains(project.memberKind) ||
        (data['member_kind'] ?? 'original') != project.memberKind ||
        revision is! int ||
        revision < 1 ||
        size is! int ||
        size < 1 ||
        expiry is! int ||
        expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 ||
        !validMd5 ||
        etag is! String ||
        etag.isEmpty ||
        etag.length > 1024 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(etag) ||
        data['download_path'] != '/v1/cloud-projects/downloads/content') {
      throw const CloudDownloadException(
        'INVALID_MANIFEST',
        'The cloud download manifest was invalid. Please retry.',
      );
    }
    if (size > ProjectBundleLimits.compressedBytes) {
      throw const CloudDownloadException(
        'BUNDLE_TOO_LARGE',
        'This project exceeds the app’s safe bundle import limit (512 MiB).',
      );
    }
    return VerifiedCloudDownload(
      accountId: accountId,
      workspaceId: project.workspaceId,
      organizationId: project.organizationId,
      canManageAccess: data['can_manage_access'] == true,
      workspaceCanWrite: data['workspace_can_write'] != false,
      groupId: project.groupId,
      projectId: project.projectId,
      revision: revision,
      sizeBytes: size,
      contentMd5: checksum as String,
      etag: etag,
      ownerId: owner,
      displayName: data['display_name'] is String && (data['display_name'] as String).trim().isNotEmpty
          ? data['display_name'] as String : '',
      role: role as String,
      memberKind: project.memberKind,
      accessSource: accessSource as String,
      linkReference: reference==null?null:Map<String,dynamic>.unmodifiable(reference as Map),
    );
  }
}

class AuthenticatedCloudDownloadResult {
  const AuthenticatedCloudDownloadResult(
    this.file,
    this.directory,
    this.verified,
  );
  final File file;
  final Directory directory;
  final VerifiedCloudDownload verified;
}

class AuthenticatedCloudDownloader {
  AuthenticatedCloudDownloader(
    this.client,
    this.gatewayUrl, {
    this.headerTimeout = const Duration(seconds: 20),
    this.idleTimeout = const Duration(seconds: 60),
    this.viewerEnabled = cloudProjectViewModeEnabled,
    this.editorEnabled = false,
    this.shareToken,
  });
  final http.Client client;
  final String gatewayUrl;
  final Duration headerTimeout, idleTimeout;
  final bool viewerEnabled;
  final bool editorEnabled;
  final String? shareToken;

  Uri _gateway() {
    final url = Uri.tryParse(gatewayUrl);
    if (url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment ||
        (url.path.isNotEmpty && url.path != '/')) {
      throw const CloudDownloadException(
        'DOWNLOAD_UNAVAILABLE',
        'Authenticated cloud downloads are not configured.',
      );
    }
    return url;
  }

  Future<http.StreamedResponse> _send(
    CloudDownloadOperation operation,
    String method,
    Uri url, {
    String? transfer,
  }) async {
    for (final refresh in [false, true]) {
      operation.check();
      final tokens = await operation.auth.getRequestTokenCandidates(
        forceRefresh: refresh,
      );
      operation.check();
      for (final token in tokens) {
        operation.check();
        final request =
            http.AbortableRequest(method, url, abortTrigger: operation.aborted)
              ..followRedirects = false
              ..headers.addAll({
                'Authorization': 'Bearer $token',
                'Accept': method == 'POST'
                    ? 'application/json'
                    : 'application/octet-stream',
                'Accept-Encoding': 'identity',
                if (transfer != null) 'X-Mixroom-Download-Token': transfer,
                if(method=='POST' && shareToken!=null) 'X-Mixroom-Share-Token':shareToken!,
              });
        final response = await client
            .send(request)
            .timeout(
              headerTimeout,
              onTimeout: () {
                operation.cancel();
                throw TimeoutException('Cloud response timed out.');
              },
            );
        try {
          operation.check();
        } catch (_) {
          await response.stream.listen(null).cancel();
          rethrow;
        }
        if (response.statusCode != 401) return response;
        await response.stream.listen(null).cancel();
      }
    }
    throw const CloudDownloadException(
      'AUTHENTICATION_REQUIRED',
      'Please sign in again to download this project.',
    );
  }

  Future<CloudDownloadException> _error(http.StreamedResponse response) async {
    String code = switch (response.statusCode) {
      403 || 404 => 'DOWNLOAD_UNAVAILABLE',
      >= 500 || 429 => 'DOWNLOAD_UNAVAILABLE',
      _ => 'INVALID_RESPONSE',
    };
    try {
      final bytes = await _smallBody(response, 16384);
      final body = jsonDecode(utf8.decode(bytes));
      if (body is Map &&
          body['code'] is String &&
          RegExp(r'^[A-Z_]{1,64}$').hasMatch(body['code'] as String)) {
        final reported = body['code'] as String;
        if (response.statusCode == 403) {
          if (reported == 'ACCESS_DENIED') code = reported;
        } else if (response.statusCode == 404) {
          if ({'GROUP_NOT_FOUND', 'PROJECT_NOT_FOUND', 'OBJECT_NOT_FOUND', 'CONTENT_NOT_FOUND'}.contains(reported)) code = reported;
        } else if (!(response.statusCode >= 300 && response.statusCode < 400) &&
            !CloudDownloadException(reported, '').deniesAccess) {
          code = reported;
        }
      }
    } catch (_) {}
    final message = switch (code) {
      'DOWNLOADS_DISABLED' => 'Authenticated cloud downloads are temporarily disabled. Your local project is still available.',
      'ACCESS_DENIED' => 'This account cannot download this project.',
      'PUBLICATION_NOT_READY' =>
        'This project needs a verified cloud publication before downloading.',
      'NOT_FOUND' ||
      'CONTENT_NOT_FOUND' => 'This cloud project is no longer available.',
      'EXPIRED_TRANSFER' => 'The download expired. Please retry.',
      _ => 'Cloud download failed. Please retry.',
    };
    return CloudDownloadException(code, message);
  }

  Future<List<int>> _smallBody(
    http.StreamedResponse response,
    int limit,
  ) async {
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(headerTimeout)) {
      if (bytes.length + chunk.length > limit) {
        throw const FormatException('Response too large');
      }
      bytes.addAll(chunk);
    }
    return bytes;
  }

  Future<({VerifiedCloudDownload verified, String transfer})> _initialize(
    CloudProjectAccessItem project,
    CloudDownloadOperation operation,
  ) async {
    operation.check();
    if(shareToken!=null && !validCloudShareToken(shareToken)){
      throw const CloudDownloadException('INVALID_LINK','Invalid project link.');
    }
    if (!project.isGrouped ||
        !project.isBundleStorage ||
        project.status != 'active' ||
        !{'original', 'frozen'}.contains(project.memberKind) ||
        !validCloudProjectScope({'workspace_id': project.workspaceId, 'organization_id': project.organizationId}) ||
        (!viewerEnabled && project.ownerUserId != operation.accountId)) {
      throw const CloudDownloadException(
        'UNSUPPORTED_PROJECT',
        'This project is not available for authenticated download.',
      );
    }
    final gateway = _gateway();
    final path =
        '/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/members/${Uri.encodeComponent(project.projectId)}/downloads';
    final manifestResponse = await _send(
      operation,
      'POST',
      gateway.resolve(path),
    );
    if (manifestResponse.statusCode != 200) {
      throw await _error(manifestResponse);
    }
    final raw = jsonDecode(
      utf8.decode(await _smallBody(manifestResponse, 65536)),
    );
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('Invalid manifest');
    }
    final verified = VerifiedCloudDownload.parse(
      raw,
      project,
      operation.accountId,
      allowViewer: viewerEnabled,
      allowEditor: editorEnabled,
    );
    final transfer = raw['transfer_token'];
    if (transfer is! String ||
        transfer.isEmpty ||
        transfer.length > 8192 ||
        RegExp(r'[^\x21-\x7e]').hasMatch(transfer)) {
      throw const FormatException('Invalid transfer');
    }
    operation.check();
    return (verified: verified, transfer: transfer);
  }

  Future<VerifiedCloudDownload> authorize(
    CloudProjectAccessItem project,
    CloudDownloadOperation operation,
  ) async {
    try {
      return (await _initialize(project, operation)).verified;
    } catch (error) {
      // A finished authoritative denial must remain actionable for cache guards.
      // Timeouts, malformed responses and user/session cancellation still abort.
      if (error is! CloudDownloadException || !error.deniesAccess) {
        operation.cancel();
      }
      if (error is CloudDownloadException) rethrow;
      if (error is SocketException ||
          error is TimeoutException ||
          error is http.ClientException) {
        throw const CloudDownloadException(
          'DOWNLOAD_UNAVAILABLE',
          'Cloud access is temporarily unavailable. Please retry.',
        );
      }
      throw const CloudDownloadException(
        'DOWNLOAD_FAILED',
        'Cloud authorization failed. Please retry.',
      );
    }
  }

  Future<AuthenticatedCloudDownloadResult> download(
    CloudProjectAccessItem project,
    CloudDownloadOperation operation,
  ) async {
    Directory? directory;
    try {
      final manifest = await _initialize(project, operation);
      final verified = manifest.verified;
      final transfer = manifest.transfer;
      final gateway = _gateway();
      operation.check();
      final response = await _send(
        operation,
        'GET',
        gateway.resolve('/v1/cloud-projects/downloads/content'),
        transfer: transfer,
      );
      if (response.statusCode != 200) throw await _error(response);
      final headers = response.headers;
      if (headers['etag'] != verified.etag ||
          headers['content-length'] != '${verified.sizeBytes}' ||
          headers['x-mixroom-revision'] != '${verified.revision}' ||
          headers['x-mixroom-content-md5'] != verified.contentMd5 ||
          headers.containsKey('content-range') ||
          (headers['content-encoding'] != null &&
              headers['content-encoding'] != 'identity')) {
        await response.stream.listen(null).cancel();
        throw const CloudDownloadException(
          'INTEGRITY_FAILED',
          'Cloud download metadata did not match. Please retry.',
        );
      }
      directory = await (await getTemporaryDirectory()).createTemp(
        'mixroom_verified_cloud_',
      );
      final partial = File('${directory.path}/bundle.part');
      final output = await partial.open(mode: FileMode.write);
      final digest = _DigestSink();
      final checksum = md5.startChunkedConversion(digest);
      var received = 0;
      try {
        await for (final chunk in response.stream.timeout(idleTimeout)) {
          operation.check();
          received += chunk.length;
          if (received > verified.sizeBytes) {
            throw const FormatException('Excess bytes');
          }
          checksum.add(chunk);
          await output.writeFrom(chunk);
        }
        checksum.close();
        await output.flush();
      } finally {
        await output.close();
      }
      operation.check();
      if (received != verified.sizeBytes ||
          base64Encode(digest.value!.bytes) != verified.contentMd5) {
        throw const CloudDownloadException(
          'INTEGRITY_FAILED',
          'The cloud project download was incomplete or corrupted. Please retry.',
        );
      }
      final file = await partial.rename('${directory.path}/bundle.mixroom');
      operation.check();
      return AuthenticatedCloudDownloadResult(file, directory, verified);
    } catch (error) {
      // A finished authoritative denial must remain actionable for cache guards.
      // Timeouts, malformed responses and user/session cancellation still abort.
      if (error is! CloudDownloadException || !error.deniesAccess) {
        operation.cancel();
      }
      if (directory != null) {
        try {
          await directory.delete(recursive: true);
        } catch (_) {}
      }
      if (error is CloudDownloadException) rethrow;
      throw const CloudDownloadException(
        'DOWNLOAD_FAILED',
        'Cloud download failed. Please retry.',
      );
    }
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}
