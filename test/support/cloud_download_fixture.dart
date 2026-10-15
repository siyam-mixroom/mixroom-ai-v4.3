import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/cognito_auth_client.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/models/entitlement_models.dart';

AuthUserProfile downloadUser(String id) => AuthUserProfile(
  userId: id,
  email: '$id@example.com',
  displayName: id,
  provider: AuthProviderType.email,
  emailVerified: true,
  createdAt: DateTime.utc(2026),
);
CognitoTokens downloadTokens({
  String session = 'owner',
  String access = 'access',
}) => CognitoTokens(
  accessToken: access,
  idToken: 'id',
  refreshToken: 'rt_${session}_secret',
  expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 2)),
);
AuthService downloadAuth() => AuthService(restoreSessionOnInit: false)
  ..debugPrimeSession(user: downloadUser('owner'), tokens: downloadTokens());
CloudProjectAccessItem downloadProject([
  Map<String, dynamic> overrides = const {},
]) => CloudProjectAccessItem.fromJson({
  'project_id': 'cp-1',
  'user_id': 'owner',
  'name': 'Original',
  'group_id': 'cp-1',
  'member_kind': 'original',
  'document_revision': 4,
  'document_size_bytes': 2,
  'status': 'active',
  'storage_mode': 'blob_mixroom',
  'can_write': false,
  'document_upload_session_id': 'old-listing-receipt',
  ...overrides,
});
Map<String, dynamic> downloadManifest(
  List<int> bytes, [
  Map<String, dynamic> overrides = const {},
]) => {
  'project_id': 'cp-1',
  'group_id': 'cp-1',
  'owner_user_id': 'owner',
  'role': 'owner',
  'revision': 5,
  'size_bytes': bytes.length,
  'content_md5': base64Encode(md5.convert(bytes).bytes),
  'etag': '"verified-object"',
  'expires_at_epoch': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
  'download_path': '/v1/cloud-projects/downloads/content',
  'transfer_token': 'transfer-secret',
  ...overrides,
};
http.StreamedResponse downloadJson(
  Map<String, dynamic> body, {
  int status = 200,
}) {
  final bytes = utf8.encode(jsonEncode(body));
  return http.StreamedResponse(
    Stream.value(bytes),
    status,
    headers: {
      'content-type': 'application/json',
      'content-length': '${bytes.length}',
    },
  );
}

http.StreamedResponse downloadContent(
  List<int> bytes,
  Map<String, dynamic> manifest, {
  Stream<List<int>>? stream,
  Map<String, String> headers = const {},
  int status = 200,
}) => http.StreamedResponse(
  stream ?? Stream.value(bytes),
  status,
  headers: {
    'content-length': '${manifest['size_bytes']}',
    'etag': manifest['etag'] as String,
    'x-mixroom-revision': '${manifest['revision']}',
    'x-mixroom-content-md5': manifest['content_md5'] as String,
    ...headers,
  },
);

class DownloadTestClient extends http.BaseClient {
  DownloadTestClient(this.handler);
  final FutureOr<http.StreamedResponse> Function(http.BaseRequest) handler;
  final requests = <http.BaseRequest>[];
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return await handler(request);
  }
}
