import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/daw_tutorial_reply_tracker.dart';

void main() {
  test('detects a reply that arrives before the waiting step opens', () {
    final tracker = DawTutorialReplyTracker();
    tracker.recordReply(); // Existing chat history.
    tracker.beginRequest();
    expect(tracker.hasReply, isFalse);
    tracker
        .recordReply(); // Queued for display, not yet in the chat controller.
    expect(tracker.hasReply, isTrue);
    // Readiness survives a delayed step transition and chat-history pruning.
    expect(tracker.hasReply, isTrue);
  });

  test('replaying the tutorial requires a new reply', () {
    final tracker = DawTutorialReplyTracker();
    tracker.beginRequest();
    tracker.recordReply();
    expect(tracker.hasReply, isTrue);
    tracker.reset();
    expect(tracker.hasReply, isFalse);
    tracker.beginRequest();
    expect(tracker.hasReply, isFalse);
    tracker.recordReply();
    expect(tracker.hasReply, isTrue);
  });
}
