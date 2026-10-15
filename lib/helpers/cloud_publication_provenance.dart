/// Merge only a confirmed Owner publication into queued saves of the same local
/// project. Verified downloads retain their existing stale-editor rejection.
void preserveCloudPublication(Map<String, dynamic> state, Map current) {
  if ((current['cloudGroupId'] ?? '').toString().isEmpty) return;
  if (state['projectId'] != current['projectId'] ||
      ['cloudProjectId', 'cloudAccountId', 'cloudGroupId'].any(
        (k) => (state[k] ?? '').toString().isNotEmpty && state[k] != current[k],
      )) {
    throw StateError('The cloud association changed. Reopen before saving.');
  }
  final old = state['cloudDocumentRevision'],
      accepted = current['cloudDocumentRevision'];
  if (old != accepted &&
      !((current['cloudPublicationId'] ?? '').toString().isNotEmpty &&
          accepted is int &&
          (old == null || old is int && old <= accepted))) {
    throw StateError(
      'The project was updated from cloud. Reopen before saving.',
    );
  }
  for (final key in [
    'cloudProjectId',
    'cloudAccountId',
    'cloudGroupId',
    'cloudMemberKind',
    'cloudDocumentRevision',
    'cloudSyncedAt',
    'cloudChangeFingerprint',
    'cloudSourceFingerprint',
    'cloudPublicationId',
    'cloudPublishedName',
    'cloudPublishedAssetsFingerprint',
  ]) {
    if (current.containsKey(key)) state[key] = current[key];
  }
}
