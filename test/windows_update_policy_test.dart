import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixroom/config/app_update_config.dart';
import 'package:mixroom/helpers/app_update_prompt_service.dart';
import 'package:mixroom/models/app_update_policy.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Mixroom',
      packageName: 'com.mixroom.mixroomapp',
      version: '1.4.1',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  test(
    'Windows policy offers the stable installer without forcing an exit',
    () async {
      final service = AppUpdatePromptService(
        platformOverride: TargetPlatform.windows,
        httpClient: MockClient(
          (_) async => http.Response(
            '{"windows":{"latestVersion":"1.4.2","minSupportedVersion":"9.0.0",'
            '"storeUrl":"https://example.com/installer.exe","promptCadenceHours":24}}',
            200,
          ),
        ),
      );
      final decision = await service.evaluate();
      expect(decision?.type, AppUpdatePromptType.soft);
      expect(decision?.storeUrl, AppUpdateConfig.windowsDownloadUrl);
      expect((await service.getVersionStatus())?.isUpdateAvailable, isTrue);
      await service.markPromptShown(decision!);
      expect(await service.evaluate(), isNull);
    },
  );

  test('Windows ignores a policy without a Windows release', () async {
    final service = AppUpdatePromptService(
      platformOverride: TargetPlatform.windows,
      httpClient: MockClient(
        (_) async => http.Response('{"macos":{"latestVersion":"9.0.0"}}', 200),
      ),
    );
    expect(await service.evaluate(), isNull);
  });
}
