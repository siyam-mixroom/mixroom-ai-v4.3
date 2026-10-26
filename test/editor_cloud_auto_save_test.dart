import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/editor_cloud_auto_save.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';

import 'support/cloud_download_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late EditorCloudAutoSave schedule;
  setUp(() {
    now = DateTime.utc(2026, 10, 11);
    schedule = EditorCloudAutoSave(now: () => now);
  });

  test('legacy editor and library pause quota and permission errors, but retry transient failures', () {
    for (final status in [400, 401, 403, 409, 413]) {
      expect(
        cloudAutoSyncFailureIsPermanent(
          CloudProjectApiException(
            path: '/upload',
            statusCode: status,
            body: '',
            message: '',
          ),
        ),
        true,
      );
    }
    for (final status in [408, 429, 500, 503]) {
      expect(
        cloudAutoSyncFailureIsPermanent(
          CloudProjectApiException(
            path: '/upload',
            statusCode: status,
            body: '',
            message: '',
          ),
        ),
        false,
      );
    }
    expect(
      cloudAutoSyncFailureIsPermanent(
        const CloudSharingException('QUOTA_EXCEEDED', 'Full'),
      ),
      true,
    );
    expect(
      cloudAutoSyncFailureIsPermanent(
        const CloudSharingException('ACCESS_DENIED', 'No access'),
      ),
      true,
    );
    expect(cloudAutoSyncFailureIsPermanent(const CloudDownloadException('LOCAL_WORK_CHANGED', 'New edits')), false);
    expect(
      cloudAutoSyncFailureIsPermanent(const SocketException('Offline')),
      false,
    );
  });

  test('library failures describe saved local work and distinguish plan limits', () {
    const race = CloudDownloadException('LOCAL_WORK_CHANGED',
      'The project changed. Reopen it before syncing.');
    expect(cloudSaveInterruptedByLocalChanges(race), true);
    expect(cloudLibrarySaveFailureLabel(race), cloudSavePendingLabel);
    expect(cloudLibrarySaveFailureLabel(const CloudProjectApiException(
      path: '/v1/cloud-projects/me', statusCode: 403,
      body: '{"error":"Cloud project limit reached for your current plan."}',
      message: 'Cloud project limit reached for your current plan.')),
      'Saved on this device · Cloud project limit reached');
    expect(cloudLibrarySaveFailureLabel(const CloudProjectApiException(
      path: '/upload', statusCode: 403, body: 'Cloud storage limit reached', message: 'Full')),
      'Saved on this device · Cloud storage full');
    expect(cloudLibrarySaveFailureLabel(const SocketException('Offline')), cloudSavePendingLabel);
  });

  test('clean opening schedules nothing; settled draft uses sixty seconds', () {
    expect(schedule.delay, isNull);
    schedule.changed();
    now = now.add(const Duration(seconds: 59));
    expect(schedule.delay, const Duration(seconds: 1));
    now = now.add(const Duration(seconds: 1));
    expect(schedule.delay, Duration.zero);
  });
  test('rapid edits coalesce and restart the quiet period', () {
    schedule.changed();
    now = now.add(const Duration(seconds: 40));
    schedule.changed();
    now = now.add(const Duration(seconds: 40));
    expect(schedule.delay, const Duration(seconds: 20));
  });
  test('Back flushes a changed draft before the quiet timer expires', () {
    expect(schedule.canFlushOnExit, false);
    schedule.changed();
    expect(schedule.delay, const Duration(seconds: 60));
    expect(schedule.canFlushOnExit, true);
    schedule.started();
    expect(schedule.canFlushOnExit, false);
    schedule.completed(newerDraft: false);
    expect(schedule.canFlushOnExit, false);
  });
  test('Back cannot bypass a terminal pause or a retry delay', () {
    schedule.changed();
    schedule.pause('REVISION_CONFLICT');
    expect(schedule.canFlushOnExit, false);
    schedule.explicitRetry();
    schedule.failed(TimeoutException('test'));
    expect(schedule.canFlushOnExit, false);
    now = now.add(const Duration(minutes: 2));
    expect(schedule.canFlushOnExit, true);
  });
  test(
    'in-flight edits produce one settled follow-up after acknowledgement',
    () {
      schedule.changed();
      schedule.started();
      expect(schedule.delay, isNull);
      for (var i = 0; i < 20; i++) {
        schedule.changed();
      }
      schedule.completed(newerDraft: true);
      expect(schedule.delay, const Duration(seconds: 60));
      schedule.started();
      schedule.completed(newerDraft: false);
      expect(schedule.delay, isNull);
    },
  );
  test('unchanged acknowledgement clears pending hints', () {
    schedule.changed();
    schedule.started();
    schedule.changed();
    schedule.completed(newerDraft: false);
    expect(schedule.dirty, false);
    expect(schedule.delay, isNull);
  });
  test('device edits cannot shorten retry backoff', () {
    schedule.changed();
    schedule.failed(
      const CloudSharingException(
        'UPLOAD_UNAVAILABLE',
        'retry',
        retryable: true,
      ),
    );
    now = now.add(const Duration(seconds: 10));
    schedule.changed();
    expect(schedule.delay, const Duration(seconds: 110));
  });
  test('transient backoff grows and caps at fifteen minutes', () {
    for (final minutes in [2, 4, 8, 15, 15]) {
      schedule.failed(TimeoutException('test'));
      expect(schedule.delay, Duration(minutes: minutes));
      expect(schedule.retryScheduled, true);
    }
    schedule.completed(newerDraft: true);
    expect(schedule.retryScheduled, false);
    schedule.failed(TimeoutException('test'));
    expect(schedule.delay, const Duration(minutes: 2));
  });
  test('longer Retry-After survives edits and eligibility deferral', () {
    schedule.failed(
      const CloudSharingException(
        'RATE_LIMITED',
        'wait',
        retryable: true,
        retryAfterSeconds: 1800,
      ),
    );
    now = now.add(const Duration(minutes: 5));
    schedule.changed();
    expect(schedule.delay, const Duration(minutes: 25));
  });
  test(
    'terminal pause survives persistence; only explicit cloud Retry clears it',
    () {
      schedule.failed(const CloudSharingException('REVISION_CONFLICT', 'kept'));
      schedule.changed();
      now = now.add(const Duration(hours: 1));
      expect(schedule.delay, isNull);
      expect(schedule.pausedCode, 'REVISION_CONFLICT');
      schedule.explicitRetry();
      expect(schedule.delay, Duration.zero);
    },
  );
  test(
    'intentional preparation deferral keeps draft without a terminal pause',
    () {
      schedule.started();
      schedule.failed(
        const CloudSharingException('LOCAL_WORK_CHANGED', 'deferred'),
      );
      expect(schedule.pausedCode, isNull);
      expect(schedule.dirty, true);
      expect(schedule.delay, const Duration(seconds: 60));
    },
  );
  test('Cancel remains paused even if the completed receipt wins', () {
    schedule.pause('CANCELLED');
    schedule.completed(newerDraft: true);
    expect(schedule.delay, isNull);
    schedule.explicitRetry();
    expect(schedule.delay, const Duration(seconds: 60));
  });
  for (final code in [
    'REVISION_CONFLICT',
    'ACCESS_CHANGED',
    'ACCESS_DENIED',
    'AUTHENTICATION_REQUIRED',
    'ACCOUNTING_NOT_READY',
    'QUOTA_EXCEEDED',
    'PUBLICATION_DISABLED',
    'INVALID_RESPONSE',
    'INVALID_UPLOAD',
    'INTENT_RECOVERY_REQUIRED',
    'DRAFT_RECOVERY_REQUIRED',
    'SESSION_CLOSED',
  ]) {
    test('$code cannot gain retry authority from a transient status', () {
      expect(
        editorCloudAutoRetryDelay(
          CloudSharingException(code, 'kept', retryable: true, statusCode: 503),
          1,
        ),
        isNull,
      );
    });
  }
  test(
    'unknown errors and invalid upload destinations are not transport retries',
    () {
      expect(editorCloudAutoRetryDelay(StateError('unknown'), 1), isNull);
      expect(
        editorCloudAutoRetryDelay(
          const CloudSharingException(
            'UPLOAD_UNAVAILABLE',
            'bad configuration',
          ),
          1,
        ),
        isNull,
      );
      expect(
        editorCloudAutoRetryDelay(const SocketException('offline'), 1),
        const Duration(minutes: 2),
      );
    },
  );
  test('retryable timeout cancellation never authorizes a changed session', () {
    final auth = downloadAuth()
      ..debugPrimeSession(
        user: downloadUser('recipient'),
        tokens: downloadTokens(),
      );
    addTearDown(auth.dispose);
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);
    operation.cancel(retryable: true);
    expect(
      operation.check,
      throwsA(
        isA<CloudDownloadException>().having(
          (e) => e.retryable,
          'retryable',
          true,
        ),
      ),
    );
    auth.debugPrimeSession(
      user: downloadUser('other'),
      tokens: downloadTokens(),
    );
    expect(
      operation.check,
      throwsA(
        isA<CloudDownloadException>().having(
          (e) => e.retryable,
          'retryable',
          false,
        ),
      ),
    );
  });
  for (final missing in [
    'auto',
    'upload',
    'editor',
    'entry',
    'download',
    'viewer',
    'sharing',
    'link',
  ]) {
    test('Auto requires $missing gate while preserving manual eligibility', () {
      final service = CloudProjectService(
        editorAutoUploadsEnabled: missing != 'auto',
        ownerUploadsEnabled: missing != 'upload',
        editorUploadsEnabled: missing != 'editor',
        editorOpeningEnabled: missing != 'entry',
        authenticatedDownloadsEnabled: missing != 'download',
        viewerDownloadsEnabled: missing != 'viewer',
        sharingEnabled: missing != 'sharing',
        invitationLinksEnabled: missing != 'link',
      );
      addTearDown(service.close);
      expect(service.editorAutoPublicationEnabled, false);
      if (missing == 'auto') expect(service.editorPublicationEnabled, true);
    });
  }
}
