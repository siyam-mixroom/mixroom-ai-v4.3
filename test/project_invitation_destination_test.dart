import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_invitation_destination.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';
import 'cloud_project_sharing_service_test.dart' show sharedRow;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('group-only destination stays typed through retention and relaunch', () async {
    const target = ProjectInvitationDestination.group('group:a');
    final parsed = IncomingMixroomUrl.parse(target.uri.toString())!;
    expect(parsed.project!.isGroup, true); expect(parsed.educationToken, isNull);
    final first = ProjectInvitationDestinations();
    await first.accept(target);
    final second = ProjectInvitationDestinations();
    await second.initialize();
    expect(second.pending!.identity, target.identity); expect(second.pending!.isGroup, true);
    await second.clear(target); first.dispose(); second.dispose();
  });
  test('typed identifiers round trip without permissions', () {
    const target = ProjectInvitationDestination('group:a', 'project b');
    final parsed = IncomingMixroomUrl.parse(target.uri.toString())!;
    expect(parsed.project!.identity, target.identity);
    expect(parsed.educationToken, isNull);
    expect(
      IncomingMixroomUrl.parse('mixroom://education/invites/abc_123')!
          .educationToken,
      'abc_123',
    );
  });
  for (final url in [
    'https://other.test/invites/a',
    'mixroom://unrelated/invites/a',
    'mixroom://projects/g/members/p?role=owner',
    'mixroom://projects/g/members/p#x',
    'mixroom://user@projects/g/members/p',
    'mixroom://projects:443/g/members/p',
    'mixroom://projects/g/members',
    'mixroom://projects/g%2Fp/members/p',
    'mixroom://projects/g/members/p/extra',
    'mixroom://education/invites/a?invite=b',
    'mixroom://education/invites/a/extra',
    'mixroom://projects/g/members/%0A',
  ]) {
    test(
      'reject unrelated or malformed URL: $url',
      () => expect(IncomingMixroomUrl.parse(url), isNull),
    );
  }
  test(
    'retained handoff survives a fresh instance and contains identifiers only',
    () async {
      final store = ProjectInvitationDestinations();
      const target = ProjectInvitationDestination('g', 'p');
      await store.accept(target);
      final restored = ProjectInvitationDestinations();
      await restored.initialize();
      expect(restored.pending!.identity, target.identity);
      final preferences = await SharedPreferences.getInstance();
      expect(
        jsonDecode(
          preferences.getString(ProjectInvitationDestinations.preferenceKey)!,
        ),
        {'version': 1, 'group_id': 'g', 'project_id': 'p', 'time': isA<int>()},
      );
      store.dispose();
      restored.dispose();
    },
  );
  test(
    'duplicate does not restart; stale completion cannot clear a newer target',
    () async {
      final store = ProjectInvitationDestinations();
      const first = ProjectInvitationDestination('g', 'p');
      const second = ProjectInvitationDestination('g', 'other');
      await store.accept(first);
      final generation = store.generation;
      await store.accept(const ProjectInvitationDestination('g', 'p'));
      expect(store.generation, generation);
      await store.accept(second);
      await store.clear(first);
      expect(store.pending, same(second));
      await store.clear(second);
      expect(store.pending, isNull);
      store.dispose();
    },
  );
  test('retained target expires while the app stays running', () async {
    var now = DateTime.utc(2026, 10, 10);
    final store = ProjectInvitationDestinations(now: () => now);
    await store.accept(const ProjectInvitationDestination('g', 'p'));
    now = now.add(const Duration(hours: 24));
    expect(store.pending, isNull);
    store.dispose();
  });
  test('a listener-cleared duplicate cannot return after relaunch', () async {
    final store = ProjectInvitationDestinations();
    Future<void>? cleared;
    store.addListener(() {
      final target = store.pending;
      if (target != null) cleared = store.clear(target);
    });
    await store.accept(const ProjectInvitationDestination('g', 'p'));
    await cleared;
    final relaunched = ProjectInvitationDestinations();
    await relaunched.initialize();
    expect(relaunched.pending, isNull);
    store.dispose();
    relaunched.dispose();
  });
  for (final raw in [
    'invalid',
    false,
    jsonEncode({'version': 2}),
    jsonEncode({
      'version': 1,
      'group_id': 'g',
      'project_id': 'p',
      'time': DateTime.now()
          .subtract(const Duration(hours: 25))
          .millisecondsSinceEpoch,
    }),
    jsonEncode({
      'version': 1,
      'group_id': 'g',
      'project_id': 'p',
      'time': DateTime.now()
          .add(const Duration(days: 1))
          .millisecondsSinceEpoch,
    }),
  ]) {
    test(
      'invalid or expired preference cannot confer a destination: $raw',
      () async {
        SharedPreferences.setMockInitialValues({
          ProjectInvitationDestinations.preferenceKey: raw,
        });
        final store = ProjectInvitationDestinations();
        await store.initialize();
        expect(store.pending, isNull);
        store.dispose();
      },
    );
  }
  test(
    'exact resolution validates Viewer and account-bound Owner descriptors',
    () async {
      final auth = downloadAuth()
        ..debugPrimeSession(
          user: downloadUser('recipient'),
          tokens: downloadTokens(session: 'recipient'),
        );
      final operation = CloudDownloadOperation(auth);
      final client = DownloadTestClient((request) {
        expect(
          request.url.path,
          '/prod/v1/cloud-projects/groups/cp-1/members/cp-1',
        );
        expect(request.headers['Authorization'], startsWith('Bearer '));
        return downloadJson({'cloud_project': sharedRow()});
      });
      final service = CloudProjectService(
        httpClient: client,
        sharingEnabled: true,
        invitationLinksEnabled: true,
        authenticatedDownloadsEnabled: true,
        viewerDownloadsEnabled: true,
        sharingApiBaseUrl: 'https://api.test/prod',
      );
      expect(
        (await service.resolveInvitation(
          operation: operation,
          groupId: 'cp-1',
          projectId: 'cp-1',
        )).ownerUserId,
        'owner',
      );
      expect(
        () => CloudInvitationProject.parse(
          {
            'cloud_project': sharedRow({'role': 'editor'}),
          },
          'recipient',
          'cp-1',
          'cp-1',
        ),
        throwsA(isA<CloudSharingException>()),
      );
      expect(
        () => CloudInvitationProject.parse(
          {'cloud_project': sharedRow()},
          'recipient',
          'other',
          'cp-1',
        ),
        throwsA(isA<CloudSharingException>()),
      );
      expect(
        CloudInvitationProject.parse(
          {
            'cloud_project': sharedRow({'role': 'owner'}),
          },
          'owner',
          'cp-1',
          'cp-1',
        ).ownerUserId,
        'owner',
      );
      operation.dispose();
      auth.dispose();
      service.close();
    },
  );
  test('disabled entry fetches nothing', () async {
    final auth = downloadAuth()
      ..debugPrimeSession(
        user: downloadUser('recipient'),
        tokens: downloadTokens(session: 'recipient'),
      );
    final operation = CloudDownloadOperation(auth);
    final service = CloudProjectService(
      httpClient: DownloadTestClient((_) => throw StateError('No request')),
      sharingEnabled: true,
      authenticatedDownloadsEnabled: true,
      viewerDownloadsEnabled: true,
    );
    await expectLater(
      service.resolveInvitation(
        operation: operation,
        groupId: 'g',
        projectId: 'p',
      ),
      throwsA(isA<CloudSharingException>()),
    );
    operation.dispose();
    auth.dispose();
    service.close();
  });
}
