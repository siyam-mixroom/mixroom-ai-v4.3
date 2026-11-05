/// Shares an active media access request with concurrent callers.
class AndroidMediaAccessRequest {
  Future<bool>? _pending;

  Future<bool> run(Future<bool> Function() request) async {
    final pending = _pending;
    if (pending != null) return pending;

    final future = Future<bool>.sync(request);
    _pending = future;
    try {
      return await future;
    } finally {
      _pending = null;
    }
  }
}
