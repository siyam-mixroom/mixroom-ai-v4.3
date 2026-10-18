import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/screens/projects.dart';

void main() {
  test('ordinary builds include the complete sharing configuration', () {
    final flags = {
      'CLOUD_PROJECTS_ENABLED': AppApiConfig.cloudProjectsEnabled,
      'CLOUD_PROJECT_COMMENTS_ENABLED':
          AppApiConfig.cloudProjectCommentsEnabled,
      'CLOUD_PROJECT_AUTHENTICATED_DOWNLOADS_ENABLED':
          AppApiConfig.authenticatedCloudDownloadsEnabled,
      'CLOUD_PROJECT_VIEW_MODE_ENABLED': cloudProjectViewModeEnabled,
      'CLOUD_PROJECT_EDITOR_OPENING_ENABLED':
          AppApiConfig.cloudProjectEditorOpeningEnabled,
      'CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED':
          AppApiConfig.cloudProjectEditorUploadsEnabled,
      'CLOUD_PROJECT_EDITOR_AUTO_UPLOADS_ENABLED':
          AppApiConfig.cloudProjectEditorAutoUploadsEnabled,
      'CLOUD_PROJECT_ACCESS_REFRESH_ENABLED':
          AppApiConfig.cloudProjectAccessRefreshEnabled,
      'CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED':
          AppApiConfig.cloudProjectUploadSessionsEnabled,
      'CLOUD_PROJECT_SHARING_ENABLED': AppApiConfig.cloudProjectSharingEnabled,
      'CLOUD_PROJECT_LIBRARY_NAVIGATION_ENABLED':
          AppApiConfig.cloudProjectLibraryNavigationEnabled,
      'CLOUD_PROJECT_INVITATION_LINKS_ENABLED':
          AppApiConfig.cloudProjectInvitationLinksEnabled,
    };
    for (final entry in flags.entries) {
      expect(
        entry.value,
        isTrue,
        reason: '${entry.key} must need no build opt-in',
      );
    }
    final profile = jsonDecode(
      File('config/cloud_project_sharing.production.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect({for (final key in flags.keys) key: profile[key]}, flags);
  });

  test('ordinary builds include the verified public HTTPS routes', () {
    final profile = jsonDecode(
      File('config/cloud_project_sharing.production.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final routes = {
      'APP_API_BASE_URL': AppApiConfig.apiBaseUrl,
      'CLOUD_PROJECT_DOWNLOAD_GATEWAY_URL':
          AppApiConfig.cloudProjectDownloadGatewayUrl,
      'CLOUD_PROJECT_UPLOAD_STORAGE_ORIGINS':
          AppApiConfig.cloudProjectUploadStorageOrigins,
      'CLOUD_PROJECT_PUBLIC_LINK_BASE_URL':
          AppApiConfig.cloudProjectPublicLinkBaseUrl,
    };
    for (final entry in routes.entries) {
      expect(entry.value, profile[entry.key], reason: entry.key);
      expect(entry.value, isNotEmpty);
      for (final value in entry.value.split(',')) {
        final route = Uri.parse(value.trim());
        expect(route.scheme, 'https');
        expect(route.host, isNotEmpty);
        expect(route.userInfo, isEmpty);
        expect(route.hasQuery || route.hasFragment, isFalse);
        if (entry.key != 'APP_API_BASE_URL') {
          expect(route.path, anyOf('', '/'));
        }
      }
    }
  });

  test('default service honors build settings and secure routing', () {
    // Also run this case with explicit false overrides to guard rollback and
    // test builds. Enabling entry never creates a permission context.
    expect(
      const ProjectsScreen().libraryNavigationEnabled,
      AppApiConfig.cloudProjectLibraryNavigationEnabled,
    );
    final service = CloudProjectService();
    addTearDown(service.close);
    final comments = ProjectCommentsService();
    addTearDown(comments.close);
    for (final enabled in [
      comments.enabled,
      comments.createThreadsEnabled,
      comments.repliesEnabled,
      comments.resolutionEnabled,
      comments.messageChangesEnabled,
      comments.historyImportsEnabled,
    ]) {
      expect(enabled, AppApiConfig.cloudProjectCommentsEnabled);
    }
    expect(
      service.authenticatedDownloadsEnabled,
      AppApiConfig.authenticatedCloudDownloadsEnabled,
    );
    expect(service.viewerDownloadsEnabled, cloudProjectViewModeEnabled);
    expect(
      service.editorOpeningEnabled,
      AppApiConfig.cloudProjectEditorOpeningEnabled,
    );
    expect(service.sharingEnabled, AppApiConfig.cloudProjectSharingEnabled);
    expect(
      service.invitationLinksEnabled,
      AppApiConfig.cloudProjectInvitationLinksEnabled,
    );
    expect(
      service.ownerUploadsEnabled,
      AppApiConfig.cloudProjectUploadSessionsEnabled,
    );
    expect(
      service.editorUploadsEnabled,
      AppApiConfig.cloudProjectEditorUploadsEnabled,
    );
    expect(
      service.editorAutoUploadsEnabled,
      AppApiConfig.cloudProjectEditorAutoUploadsEnabled,
    );
    expect(
      service.accessRefreshEnabled,
      AppApiConfig.cloudProjectAccessRefreshEnabled,
    );
    expect(
      service.downloadGatewayUrl,
      AppApiConfig.cloudProjectDownloadGatewayUrl,
    );
    expect(
      service.uploadStorageOrigins,
      AppApiConfig.cloudProjectUploadStorageOrigins,
    );
    expect(service.sharingApiBaseUrl, AppApiConfig.apiBaseUrl);
    expect(
      service.publicLinkBaseUrl,
      AppApiConfig.cloudProjectPublicLinkBaseUrl,
    );
    expect(
      service.sharingEntryEnabled,
      service.sharingEnabled &&
          service.authenticatedDownloadsEnabled &&
          service.viewerDownloadsEnabled,
    );
    expect(
      service.editorEntryEnabled,
      service.editorOpeningEnabled && service.invitationEntryEnabled,
    );
    expect(
      service.editorPublicationEnabled,
      service.editorUploadsEnabled &&
          service.ownerUploadsEnabled &&
          service.editorEntryEnabled,
    );
    expect(
      service.editorAutoPublicationEnabled,
      service.editorAutoUploadsEnabled && service.editorPublicationEnabled,
    );
    expect(DawProjectAccessPolicy.local().canEdit, isTrue);
  });
}
