/// How long a chat wait stays on Thinking before the label becomes Working.
const Duration kChatWaitWorkingAfter = Duration(seconds: 3);

const String kChatWaitThinkingLabel = 'Thinking';
const String kChatWaitWorkingLabel = 'Working';

/// True once the wait has reached [kChatWaitWorkingAfter].
bool chatWaitShowsWorking(Duration elapsed) =>
    elapsed >= kChatWaitWorkingAfter;

/// Translation key for the visible wait word.
String chatWaitLabelKey(Duration elapsed) => chatWaitShowsWorking(elapsed)
    ? kChatWaitWorkingLabel
    : kChatWaitThinkingLabel;
