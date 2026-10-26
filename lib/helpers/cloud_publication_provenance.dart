/// Keep confirmed sync metadata when a queued editor snapshot predates upload.
/// Grouped downloads retain their existing stale-editor rejection.
void preserveCloudPublication(Map<String, dynamic> state, Map current) {
  // A queued local save can predate destination selection, even before the
  // first upload has produced cloud publication metadata.
  if (state['projectId'] == current['projectId']) {
    for (final key in ['cloudWorkspaceId', 'cloudOrganizationId']) {
      if (!state.containsKey(key) && current.containsKey(key)) {
        state[key] = current[key];
      }
    }
  }
  final grouped = (current['cloudGroupId'] ?? '').toString().isNotEmpty;
  final legacy =
      !grouped &&
      [
        'cloudProjectId',
        'cloudAccountId',
        'cloudPublishedAssetsFingerprint',
      ].every((key) => (current[key] ?? '').toString().isNotEmpty);
  if (!grouped && !legacy) return;
  if (state['projectId'] != current['projectId'] ||
      ['cloudProjectId', 'cloudAccountId', 'cloudGroupId'].any(
        (k) => (state[k] ?? '').toString().isNotEmpty && state[k] != current[k],
      )) {
    throw StateError('The cloud association changed. Reopen before saving.');
  }
  final old = state['cloudDocumentRevision'],
      accepted = current['cloudDocumentRevision'];
  if (old != accepted &&
      !((legacy ||
              (current['cloudPublicationId'] ?? '').toString().isNotEmpty) &&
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
    if (legacy) ...['cloudWorkspaceId', 'cloudOrganizationId'],
  ]) {
    if (current.containsKey(key)) {
      state[key] = current[key];
    } else if (legacy) {
      state.remove(key);
    }
  }
}
