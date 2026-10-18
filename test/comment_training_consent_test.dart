import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixroom/core/privacy/comment_training_consent.dart';
import 'package:mixroom/core/privacy/privacy_preferences.dart';
import 'package:mixroom/helpers/app_user_service.dart';
import 'package:mixroom/helpers/project_comment_capture.dart';
import 'package:mixroom/models/app_user_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';

class _Users extends AppUserService {
  _Users(http.Client client) : super(httpClient: client);
  @override
  bool get supportsRemoteProfileEdits => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('comment text capture is default off, account scoped, and gated by diagnostics', () async {
    expect(await commentCaptureAllowed(accountId: 'owner'), false);
    await CommentTrainingConsent.setEnabled(true, accountId: 'owner');
    expect(await commentCaptureAllowed(accountId: 'owner'), true);
    expect(await commentCaptureAllowed(accountId: 'other'), false);
    expect(await commentCaptureAllowed(), false);
    await PrivacyPreferences.setAnalyticsAndCrashDiagnosticsEnabled(false);
    expect(await commentCaptureAllowed(accountId: 'owner'), false);
  });
  test('missing account field stays off and a server grant never enrolls a new device', () async {
    final auth = downloadAuth();
    final profile = {
      ...AppUserSnapshot.fromAuthUser(downloadUser('owner')).toJson(),
      'comment_training_enabled': true,
    };
    final users = _Users(
      MockClient(
        (r) async => http.Response(
          jsonEncode(profile),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    users.bindAuth(auth);
    await users.refresh(force: true);
    expect(await CommentTrainingConsent.isEnabled(accountId: 'owner'), false);
    expect(
      AppUserSnapshot.fromAuthUser(downloadUser('owner'))
          .commentTrainingEnabled,
      false,
    );
    users.dispose();
    auth.dispose();
  });
  test('explicit enable requires a confirmed account response; revocation fails closed offline', () async {
    final auth = downloadAuth();
    var enabled = false, offline = false;
    final users = _Users(
      MockClient((r) async {
        if (offline) throw StateError('fixture offline');
        if (r.method == 'PATCH') {
          expect(r.followRedirects, false);
          enabled = jsonDecode(r.body)['comment_training_enabled'];
        }
        return http.Response(
          jsonEncode({
            ...AppUserSnapshot.fromAuthUser(downloadUser('owner')).toJson(),
            'comment_training_enabled': enabled,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    users.bindAuth(auth);
    await users.refresh(force: true);
    await users.updateCommentTrainingPreference(true);
    expect(await CommentTrainingConsent.isEnabled(accountId: 'owner'), true);
    offline = true;
    await expectLater(
      users.updateCommentTrainingPreference(false),
      throwsA(anything),
    );
    expect(await CommentTrainingConsent.isEnabled(accountId: 'owner'), false);
    users.dispose();
    auth.dispose();
  });
}
