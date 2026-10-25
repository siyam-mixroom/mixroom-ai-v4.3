import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/screens/audio_editor.dart';

void main() {
  bool usesCloud(Map<String, dynamic> project, {bool shared = false}) =>
      audioEditorUsesCloudComments(
        project: project,
        directory: Directory('/library/project'),
        cloudReadsEnabled: true,
        requiresSharedAccess: shared,
      );

  test('new projects keep comments local until their first cloud upload', () {
    for (final destination in [
      <String, dynamic>{},
      {'cloudWorkspaceId': 'academy', 'cloudOrganizationId': 'school'},
      {'cloud_workspace_id': 'studio', 'cloud_organization_id': 'team'},
    ]) {
      expect(usesCloud(destination), false);
      expect(usesCloud({...destination, 'cloudProjectId': 'published'}), true);
      expect(
        usesCloud({...destination, 'cloud_project_id': 'published'}),
        true,
      );
    }
  });

  test(
    'shared projects never fall back to an independent local discussion',
    () {
      expect(usesCloud({}, shared: true), true);
      expect(usesCloud({'cloudGroupId': 'group'}), true);
    },
  );
}
