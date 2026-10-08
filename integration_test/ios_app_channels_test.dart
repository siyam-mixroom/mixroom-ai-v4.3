import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('custom iOS channels are available on cold engine startup', (
    tester,
  ) async {
    if (!Platform.isIOS) return;
    // Safe queries only: no projects, exports, or security-scoped files are
    // created/modified by this test. Run on a clean diagnostic launch.
    const files = MethodChannel('mixroom/open_file');
    expect(await files.invokeMethod<String>('getInitialMixroomPath'), isNull);
    expect(await files.invokeMethod<String>('getInitialMixroomUrl'), isNull);
    const exports = MethodChannel('mixroom/saved_exports');
    expect(await exports.invokeMethod<bool>('openSavedExport', {}), false);
    expect(await exports.invokeMethod<bool>('shareSavedExport', {}), false);
    const samples = MethodChannel('mixroom/sample_browser_access');
    await samples.invokeMethod<void>('releaseAccess');

    const edges = MethodChannel('mixroom/edge_gestures');
    try {
      for (var repeat = 0; repeat < 3; repeat++) {
        await edges.invokeMethod<void>('setDeferred', {'enabled': true});
        await tester.pump();
        await edges.invokeMethod<void>('setDeferred', {'enabled': false});
        await tester.pump();
      }
    } finally {
      await edges.invokeMethod<void>('setDeferred', {'enabled': false});
    }
    await const MethodChannel('mixroom/haptics')
        .invokeMethod<void>('impact', {'style': 'light'});
    expect(tester.takeException(), isNull);
  });
}
