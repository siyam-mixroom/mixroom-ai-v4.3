// Native rendering/interaction coverage independent of DAW audio startup.
// This reuses the production-widget scenarios; it is not editor/playback proof.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/project_comment_assistance_view_test.dart' as assistance;
import '../test/project_comment_translation_ui_test.dart' as translation;
import '../test/project_comments_privacy_ui_test.dart' as privacy;
import '../test/project_comments_ui_test.dart' as comments;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Widget scenarios explicitly pump their first frame and inject text. Keep
  // native rendering, while retaining those test-only frame/input boundaries.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  setUp(binding.testTextInput.register);
  tearDown(binding.testTextInput.unregister);
  group('Native comments widgets', comments.main);
  group('Native private assistance', assistance.main);
  group('Native translation', translation.main);
  group('Native comment privacy', privacy.main);
}
