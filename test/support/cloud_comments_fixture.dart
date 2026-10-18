import 'package:mixroom/models/cloud_project_comments.dart';

import 'project_comments_fixture.dart';

Map<String, dynamic> cloudCommentBinding({
  String account = 'owner',
  String project = 'cp-1',
  String canonical = 'cp-1',
  String scope = 'personal',
}) => {
  'account_user_id': account,
  'project_id': project,
  'canonical_project_id': canonical,
  'scope': scope,
  if (scope != 'workspace') 'owner_user_id': 'owner',
  if (scope == 'shared') 'group_id': 'cp-1',
  if (scope == 'workspace') ...{
    'workspace_id': 'ws-1',
    'organization_id': 'org-1',
  },
};

List<Map<String, dynamic>> cloudCommentEntries({
  String project = 'cp-1',
  String text = 'Keep the drums clear. 🎵',
  String id = '11111111-1111-4111-8111-111111111111',
}) {
  final message = {
    ...commentMessageJson(id: '$id-root', text: text),
    'authorRef': 'owner',
    'version': 1,
    'provenance': 'serverVerified',
  };
  final thread = {
    ...commentThreadJson(id: id),
    'version': 1,
    'memberRef': project,
    'creator': 'owner',
  }..remove('messages');
  return [
    {'kind': 'thread', 'thread': thread},
    {'kind': 'message', 'thread_id': id, 'message': message},
  ];
}

Map<String, dynamic> cloudCommentPage({
  Map<String, dynamic>? binding,
  List<Map<String, dynamic>>? entries,
  int revision = 1,
  String? cursor,
}) {
  final source = binding ?? cloudCommentBinding();
  return {
    'schema_version': 1,
    'document_id': cloudCommentDocumentId(
      source['canonical_project_id'] as String,
    ),
    'revision': revision,
    'project_binding': source,
    'capabilities': {
      'canReadComments': true,
      'canPostComments': true,
      'canResolveThread': true,
      'canModerateComments': true,
      'canImportComments': true,
      'operations': [
        'create_thread',
        'add_reply',
        'set_resolved',
        'edit_message',
        'delete_message',
        'delete_thread',
      ],
    },
    'entries':
        entries ?? cloudCommentEntries(project: source['project_id'] as String),
    'next_cursor': cursor,
  };
}
