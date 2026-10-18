/// Tracks assistant arrival independently of queued chat inserts or history pruning.
class DawTutorialReplyTracker {
  int _revision = 0;
  int? _requestRevision;

  bool get hasReply =>
      _requestRevision != null && _revision > _requestRevision!;

  void beginRequest() => _requestRevision = _revision;
  void recordReply() => _revision++;
  void reset() => _requestRevision = null;
}
