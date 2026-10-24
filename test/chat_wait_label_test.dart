import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/chat_wait_label.dart';

void main() {
  test('the wait label stays Thinking until 3 seconds', () {
    expect(kChatWaitWorkingAfter, const Duration(seconds: 3));
    expect(chatWaitShowsWorking(const Duration(seconds: 2)), isFalse);
    expect(
      chatWaitShowsWorking(kChatWaitWorkingAfter - const Duration(milliseconds: 1)),
      isFalse,
    );
    expect(chatWaitLabelKey(const Duration(seconds: 2)), kChatWaitThinkingLabel);
  });

  test('the wait label becomes Working at 3 seconds', () {
    expect(chatWaitShowsWorking(kChatWaitWorkingAfter), isTrue);
    expect(chatWaitShowsWorking(const Duration(seconds: 15)), isTrue);
    expect(chatWaitLabelKey(kChatWaitWorkingAfter), kChatWaitWorkingLabel);
  });
}
