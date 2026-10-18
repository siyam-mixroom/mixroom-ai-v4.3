/// Human discussions and private generated text have a dedicated consent path.
/// Strip them recursively from broad music snapshots and inference telemetry.
bool isCommentCaptureKey(String key) {
  final normalized = key.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  return normalized.contains('comment') ||
      normalized.contains('translat') ||
      normalized.contains('assistance') ||
      const {
        'originaltext',
        'authorref',
        'authordisplaysnapshot',
        'authorprofiles',
        'savedsuggestions',
        'draftsbytarget',
        'draftsbymember',
        'replydraftsbymember',
      }.contains(normalized);
}

Object? redactCommentCaptureData(Object? value) => value is Map
    ? <String, dynamic>{
        for (final e in value.entries)
          if (!isCommentCaptureKey(e.key.toString()))
            e.key.toString(): redactCommentCaptureData(e.value),
      }
    : value is List
    ? value.map(redactCommentCaptureData).toList()
    : value;
