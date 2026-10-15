import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:mixroom/core/security/sensitive_storage.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';

/// A retained link permits a server check; it never supplies a local role.
/// Kept outside project content, exports, and the access registry.
class CloudProjectShareCapabilities {
  CloudProjectShareCapabilities({SensitiveStorage? storage})
    : storage = storage ?? SensitiveStorage.instance;
  static final instance = CloudProjectShareCapabilities();
  final SensitiveStorage storage;
  Future<void>? _writes;
  String _key(String account, String group) =>
      'cloud_share_capability_v1_${sha256.convert(utf8.encode(jsonEncode([account, group])))}';

  Future<String?> read(
    CloudDownloadOperation operation,
    String group,
    String project,
    String? owner,
  ) async {
    operation.check();
    final pending = _writes;
    if (pending != null) await pending;
    operation.check();
    final raw = await storage.read(_key(operation.accountId, group));
    operation.check();
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw);
      bool validIdentity(dynamic value) => value is String &&
          RegExp(r'^[A-Za-z0-9_-]{1,256}$').hasMatch(value);
      if (data is! Map ||
          data['version'] != 1 ||
          data['account'] != operation.accountId ||
          data['group'] != group ||
          !validIdentity(group) || !validIdentity(project) ||
          !validIdentity(data['project']) || !validIdentity(data['owner']) ||
          (owner != null && data['owner'] != owner) ||
          !validCloudShareToken(data['token']) ||
          (data['reference'] != null &&
              !validCloudLinkReference(data['reference']))) {
        return null;
      }
      return data['token'] as String;
    } on FormatException {
      return null;
    }
  }

  Future<void> retain(
    CloudDownloadOperation operation,
    CloudShareLinkResolution resolution,
    String token,
  ) {
    if (!validCloudShareToken(token)) {
      throw const CloudSharingException(
        'INVALID_LINK',
        'Invalid project link.',
      );
    }
    Future<void> write() async {
      operation.check();
      await storage.write(
        _key(operation.accountId, resolution.target.groupId),
        jsonEncode({
          'version': 1,
          'account': operation.accountId,
          'group': resolution.target.groupId,
          'project': resolution.target.projectId,
          'owner': resolution.target.owner.userId,
          'token': token,
          if (resolution.reference != null) 'reference': resolution.reference,
        }),
      );
      operation.check();
    }

    final next = (_writes ?? Future<void>.value()).then((_) => write());
    _writes = next.catchError((Object _) {});
    return next;
  }
}
