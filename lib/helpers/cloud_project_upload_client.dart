part of 'cloud_project_service.dart';

extension OwnerUploadClient on CloudProjectService {
  Future<Map<String, dynamic>> ownerUploadRequest({
    required CloudDownloadOperation operation,
    required String projectId,
    required String operationId,
    required String action,
    Map<String, dynamic>? payload,
    bool editor = false,
  }) async {
    operation.check();
    if (!RegExp(r'^[A-Za-z0-9_-]{1,256}$').hasMatch(projectId) ||
        !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(operationId) ||
        !{'initialize', 'status', 'complete', 'abort'}.contains(action)) {
      throw const CloudSharingException(
        'INVALID_REQUEST',
        'Invalid cloud save intent.',
      );
    }
    if ((action == 'initialize' || action == 'complete') &&
        !(editor ? editorPublicationEnabled : ownerUploadsEnabled)) {
      throw const CloudSharingException(
        'PUBLICATION_DISABLED',
        'Cloud publication is disabled. Your work is kept.',
      );
    }
    final path =
        '/v1/cloud-projects/${Uri.encodeComponent(projectId)}/upload-sessions';
    try {
      return await _sharingRequest(
        operation,
        action == 'status' ? 'GET' : 'POST',
        action == 'initialize'
            ? path
            : '$path/${Uri.encodeComponent(operationId)}${action == 'status' ? '' : '/$action'}',
        body: action == 'initialize' ? payload : null,
        publication: true,
      );
    } on CloudSharingException catch (error) {
      if (editor &&
          {
            'QUOTA_EXCEEDED',
            'STORAGE_QUOTA_EXCEEDED',
            'PROJECT_QUOTA_EXCEEDED',
            'CLOUD_CAPABILITY_REQUIRED',
            'ACCOUNTING_NOT_READY',
          }.contains(error.code)) {
        throw CloudSharingException(
          error.code,
          'The project owner’s cloud capacity or accounting prevents this save. Your device draft is kept.',
          statusCode: error.statusCode,
          retryAfterSeconds: error.retryAfterSeconds,
          retryable: error.retryable,
        );
      }
      rethrow;
    }
  }

  Future<void> putOwnerBundle({
    required CloudDownloadOperation operation,
    required OwnerUploadStatus session,
    required File bundle,
    required int sizeBytes,
  }) async {
    operation.check();
    final url = session.uploadUrl;
    final allowed = uploadStorageOrigins
        .split(',')
        .map((v) => Uri.tryParse(v.trim()))
        .whereType<Uri>()
        .where(
          (u) =>
              u.scheme == 'https' &&
              u.host.isNotEmpty &&
              u.userInfo.isEmpty &&
              !u.hasQuery &&
              !u.hasFragment &&
              (u.path.isEmpty || u.path == '/'),
        )
        .map((u) => u.origin)
        .toSet();
    if (url == null ||
        !allowed.contains(url.origin) ||
        await bundle.length() != sizeBytes) {
      throw const CloudSharingException(
        'INVALID_UPLOAD',
        'The upload destination or bundle is not valid. Your work is kept.',
      );
    }
    operation.check();
    final request = _OwnerBundleRequest(url, bundle, operation)
      ..followRedirects = false
      ..contentLength = sizeBytes
      ..headers.addAll(session.uploadHeaders);
    try {
      await Future.any<void>([
        () async {
          final response = await _httpClient.send(request);
          operation.check();
          var received = 0;
          await for (final chunk in response.stream.timeout(
            const Duration(seconds: 60),
          )) {
            received += chunk.length;
            if (received > 64 * 1024) throw const FormatException();
            operation.check();
          }
          if (response.statusCode != 200) {
            throw CloudSharingException(
              'UPLOAD_FAILED',
              'The bundle was not uploaded. Retry this save.',
              statusCode: response.statusCode,
              retryable: response.statusCode == 429 || response.statusCode >= 500,
              retryAfterSeconds: int.tryParse(response.headers['retry-after'] ?? ''),
            );
          }
        }(),
        operation.aborted.then<void>(
          (_) => operation.check(),
        ),
      ]).timeout(const Duration(minutes: 10));
      operation.check();
    } catch (error) {
      operation.cancel(retryable: error is TimeoutException || error is SocketException ||
          error is http.ClientException || (error is CloudSharingException && error.retryable));
      rethrow;
    } finally {
      request.finish();
    }
  }
}

/// The HTTP client consumes the file stream directly, applying socket
/// backpressure. No intermediate sink buffers a whole bundle.
class _OwnerBundleRequest extends http.BaseRequest with http.Abortable {
  _OwnerBundleRequest(Uri url, this.file, this.operation) : super('PUT', url);
  final File file;
  final CloudDownloadOperation operation;
  Timer? _idle;
  void _progress() {
    _idle?.cancel();
    _idle = Timer(const Duration(seconds: 60), () => operation.cancel(retryable: true));
  }

  void finish() {
    _idle?.cancel();
  }

  @override
  Future<void> get abortTrigger => operation.aborted;
  @override
  http.ByteStream finalize() {
    super.finalize();
    _progress();
    return http.ByteStream(() async* {
      try {
        await for (final chunk in file.openRead()) {
          operation.check();
          // Reset on demand from the HTTP client, including socket stalls.
          _progress();
          yield chunk;
        }
      } catch (_) {
        finish();
        rethrow;
      }
    }());
  }
}
