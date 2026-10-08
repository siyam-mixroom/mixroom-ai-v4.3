// Reuse the real mobile workflow with explicit Android opt-in and offline
// fixtures. No separate production-only test interfaces or alternate UI.
// Run flutter drive with --keep-app-running: its default cleanup uninstalls the
// package (including local data), not merely the diagnostic process.
import 'ipad_ui_audit_test.dart' as walkthrough;

void main() => walkthrough.main();
