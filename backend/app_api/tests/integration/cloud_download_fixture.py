"""Loopback-only RPC/storage fixture for the real Workers runtime integration.

SSM and storage are controlled fixtures; publication and authorization use real
DynamoDB Local transactions. No live provider or cloud credentials are used.
"""
import base64
import faulthandler
import hashlib
import importlib
import json
import os
import signal
from pathlib import Path
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest import mock
from urllib.parse import urlsplit, parse_qs

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_cloud_download_dynamodb import CloudDownloadDynamoDBTests, ENDPOINT

if not ENDPOINT:
    raise RuntimeError('This fixture requires DynamoDB Local on loopback.')

fixture_epoch = int(__import__('time').time())
families = os.environ.get('OWNER_DOWNLOAD_FAMILIES') == 'true'
legacy_compatibility = os.environ.get('OWNER_DOWNLOAD_LEGACY_COMPATIBILITY') == 'true'
fail_member_completions = False
real_invitations = os.environ.get('OWNER_DOWNLOAD_REAL_INVITATIONS') == 'true'
device_only = os.environ.get('OWNER_DOWNLOAD_DEVICE_ONLY') == 'true'
project_id = None if device_only else 'cp-1'
fixture = CloudDownloadDynamoDBTests()
owner_publication = os.environ.get('OWNER_DOWNLOAD_APP_PUBLICATION') == 'true'
editor_publication = os.environ.get('OWNER_DOWNLOAD_EDITOR_PUBLICATION') == 'true'
editor_opening = os.environ.get('OWNER_DOWNLOAD_EDITOR_OPENING') == 'true'
if owner_publication:
    from test_cloud_upload_dynamodb import CloudUploadDynamoDBTests
    CloudUploadDynamoDBTests.setUp(fixture)
else:
    fixture.setUp()
fixture.fixture.clock = fixture_epoch
if os.environ.get('OWNER_DOWNLOAD_WORKSPACE') == 'true':
    # The same publication/delivery fixture exercises the real gateway with
    # trusted scoped records. No production routing or storage bypass is added.
    scope = {'workspace_id': 'classroom', 'organization_id': 'school'}
    for record in fixture.table.scan(ConsistentRead=True)['Items']:
        if record.get('entity_type') in {'cloud_project', 'cloud_project_group', 'cloud_project_upload'}:
            record.update(scope)
            for key in ('result', 'source_snapshot', 'group_snapshot'):
                if isinstance(record.get(key), dict):
                    record[key].update(scope)
            fixture.table.put_item(Item=record)
    for record in [
        {'entity_id': 'workspace#classroom', 'entity_type': 'workspace', **scope,
            'user_id': 'owner', 'status': 'active', 'visibility': 'organization', 'default_project_privacy': 'workspace'},
        {'entity_id': 'organization#school', 'entity_type': 'organization', 'organization_id': 'school',
            'status': 'active', 'plan_code': 'education', 'shared_workspace_enabled': True},
        *({'entity_id': 'membership#school:' + user, 'entity_type': 'membership', 'organization_id': 'school',
            'user_id': user, 'role': 'teacher' if user == 'owner' else 'student', 'status': 'active'}
            for user in ('owner', 'recipient')),
    ]:
        fixture.table.put_item(Item=record)
    for namespace in ('src.common', 'common'):
        quota = importlib.import_module(namespace + '.cloud_project_workspace_quota')
        quota.WorkspaceProjectQuota.entitlement = lambda *_: {
            'capabilities': {'cloud_projects': True}, 'limits': {'cloud_projects': 'custom', 'storage_gb': 'custom'}}
if device_only:
    if not owner_publication or not real_invitations:
        raise RuntimeError('Device-only fixtures require the production upload boundary and real invitations.')
    fixture.table.delete_item(Key={'entity_id': 'cloud_project#cp-1'})
    fixture.repo.reconcile_cloud_project_owner_quota('owner')
if os.environ.get('OWNER_DOWNLOAD_OWNER_ONLY') != 'true' and not real_invitations:
    fixture.grant()
bundle_root = (Path(os.environ['OWNER_DOWNLOAD_FIXTURE_ROOT']).resolve()
    if os.environ.get('OWNER_DOWNLOAD_FIXTURE_ROOT') else
    Path(os.environ['OWNER_DOWNLOAD_BUNDLE']).resolve().parent
    if os.environ.get('OWNER_DOWNLOAD_BUNDLE') else None)
counts = {'authorization': 0, 'objects': 0, 'app_upload_requests': 0}

def publish(payload, operation):
    fixture.fixture.body = payload
    base = int(fixture.repo.get_cloud_project(project_id)['document_revision'])
    if editor_publication or editor_opening:
        publish_through_handler(payload, operation, 'owner', base)
    else:
        fixture.fixture.upload(project_id=project_id, operation_id=operation, expected_revision=base, size_bytes=len(payload),
            content_md5=base64.b64encode(hashlib.md5(payload).digest()).decode())
        fixture.fixture.complete(operation)

handler_module = importlib.import_module('src.handlers.cloud_project_download_authorization')
native_auth = importlib.import_module('common.auth')
native_tokens = importlib.import_module('common.app_auth_tokens')
native_tokens.load_app_auth_secret = lambda: 'local-download-secret'
handler_module.repo = fixture.repo
handler_module.config.CLOUD_PROJECT_AUTHENTICATED_DOWNLOADS_ENABLED = True
handler_module.config.CLOUD_PROJECT_DOWNLOAD_GATEWAY_KEY_PARAMETER_NAME = '/local/gateway'
handler_module.config.CLOUD_PROJECT_DOCUMENTS_BUCKET = 'projects'
handler_module.config.CLOUD_PROJECT_STORAGE_PROVIDER = 's3'
handler_module.get_parameter_string = lambda _: 'service-secret'
native_auth._repo = mock.Mock()
revoked_sessions = set()
native_auth._repo.get_auth_session.side_effect = lambda sid, **_: None if sid in revoked_sessions else {'user_id': sid}
native_auth._repo.get_auth_account.side_effect = lambda user, **_: {'user_id': user}
bearers = {user: native_tokens.mint_token({'sub': user, 'sid': user}) for user in ('owner', 'recipient')}
upload_handler = None
sharing_handler = None
email_delivery = None
email_messages = []
legacy_handler = None
if real_invitations:
    import boto3
    from test_cloud_sharing_dynamodb import create_identity_tables
    resource = boto3.resource('dynamodb', endpoint_url=ENDPOINT, region_name='us-east-1',
        aws_access_key_id='localtest', aws_secret_access_key='localtest')
    accounts = create_identity_tables(resource, fixture.addCleanup)
    native_auth._repo = accounts
    if owner_publication or editor_publication or editor_opening:
        upload_handler = importlib.import_module('src.handlers.api_cloud_project_uploads')
        upload_handler.repo, upload_handler.accounts = fixture.repo, accounts
        upload_handler.config.CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED = True
        upload_handler.config.CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED = editor_publication
    if editor_publication or editor_opening:
        accounts._auth_accounts.put_item(Item={'user_id': 'editor', 'email': 'editor@example.com',
            'email_lc': 'editor@example.com', 'email_verified': True})
        accounts._users.put_item(Item={'user_id': 'editor', 'username': 'editor', 'username_lc': 'editor',
            'display_name': 'Editor', 'profile_status': 'active'})
        accounts._username_claims.put_item(Item={'username_lc': 'editor', 'user_id': 'editor'})
        accounts._auth_sessions.put_item(Item={'session_id': 'editor', 'user_id': 'editor'})
        bearers['editor'] = native_tokens.mint_token({'sub': 'editor', 'sid': 'editor'})
    sharing_handler = importlib.import_module('src.handlers.api_cloud_project_sharing')
    sharing_handler.repo, sharing_handler.accounts = fixture.repo, accounts
    sharing_handler.config.CLOUD_PROJECT_SHARING_ENABLED = True
    if os.environ.get('OWNER_DOWNLOAD_LINK_SHARING') == 'true':
        link_module = importlib.import_module('common.cloud_project_links')
        link_module.config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED = True
        link_module.config.CLOUD_PROJECT_PUBLIC_API_BASE_URL = 'https://api.test'
        link_module.config.CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME = '/local/share-key'
        link_module.get_parameter_string = lambda _: 'isolated-native-share-link-signing-key-32-bytes'
    if editor_opening:
        sharing_handler.config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED = True
    if os.environ.get('OWNER_DOWNLOAD_REAL_EMAILS') == 'true':
        email_module = importlib.import_module('common.cloud_project_email')
        email_handler = importlib.import_module('src.handlers.cloud_project_email_delivery')
        email_handler.repo, email_handler.accounts = fixture.repo, accounts
        email_module.config.CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED = True
        email_module.config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED = True
        email_module.config.CLOUD_PROJECT_PUBLIC_API_BASE_URL = 'https://api.test'
        email_module.config.APP_AUTH_EMAIL_FROM_ADDRESS = 'contact@mixroom.test'
        email_module.config.POSTMARK_API_BASE_URL = 'https://postmark.test'
        email_module.load_postmark_server_token = lambda: 'synthetic-postmark-secret'
        # TLS-to-loopback transport exists only in this isolated fixture. The
        # production adapter still checks HTTPS and rejects redirects.
        real_build_opener = email_module.urllib.request.build_opener
        class LocalPostmarkOpener:
            def __init__(self, *handlers): self.opener = real_build_opener(*handlers)
            def open(self, request, **options):
                if request.full_url != 'https://postmark.test/email':
                    raise AssertionError('Unexpected email fixture origin')
                mapped = email_module.urllib.request.Request(f'http://127.0.0.1:{server.server_port}/provider/email',
                    data=request.data, headers=dict(request.headers), method=request.method)
                return self.opener.open(mapped, **options)
        email_module.urllib.request.build_opener = LocalPostmarkOpener
        email_delivery = email_handler
    # Rate-limit storage is a fixture seam; all identity/session/grant checks use real tables.
    sharing_handler.rate_limiter = None

if legacy_compatibility:
    # Opt-in release-source contract checks use the real legacy handler and
    # repository on the same isolated upgraded database. Billing/storage remain
    # the existing fixture seams; no routing switch exists in production.
    legacy_handler = importlib.import_module('src.handlers.api_collaboration')
    legacy_handler.repo = fixture.repo
    fixture.repo._list_by_index = type(fixture.repo)._list_by_index.__get__(fixture.repo)
    # The existing upload fake previously needed only HEAD/copy. Legacy JSON
    # inspection also needs GET; use the same owned object map, without network.
    from botocore.exceptions import ClientError
    def legacy_get_object(*, Bucket, Key, **_):
        body = fixture.fixture.objects.objects.get((Bucket, Key))
        if body is None:
            raise ClientError({'Error': {'Code': 'NoSuchKey'}}, 'GetObject')
        return {'Body': __import__('io').BytesIO(body)}
    fixture.fixture.objects.get_object = legacy_get_object
    legacy_handler._effective_entitlement_for_cloud = lambda user_id, **_: fixture.repo._personal_cloud_quota_entitlement(user_id)
    legacy_handler._personal_entitlement_for_cloud = lambda user_id, **_: fixture.repo._personal_cloud_quota_entitlement(user_id)
    legacy_handler.billing_repo.get_user_profile = lambda user_id: accounts.get_user_profile(user_id) or {}
    # Dependency diagnostics show stack locations only, never request/response
    # bodies, credentials, signed URLs, or addresses.
    legacy_handler.capture_exception = lambda error, **_: __import__('traceback').print_tb(error.__traceback__)


def legacy_response(method, path, body='', headers=None):
    return legacy_handler.handler({'httpMethod': method, 'path': urlsplit(path).path,
        'headers': headers or {}, 'body': body}, None)



def sharing_response(method, path, body='', headers=None):
    parsed = urlsplit(path)
    return sharing_handler.handler({'httpMethod': method, 'path': parsed.path,
        'queryStringParameters': {k: v[0] for k, v in parse_qs(parsed.query, keep_blank_values=True).items()},
        'multiValueQueryStringParameters': parse_qs(parsed.query, keep_blank_values=True),
        'rawQueryString': parsed.query,
        'headers': headers or {}, 'body': body}, None)


def publish_through_handler(payload, operation, actor, base):
    headers = {'Authorization': 'Bearer ' + bearers[actor]}
    path = f'/v1/cloud-projects/{project_id}/upload-sessions'
    request = {'operation_id': operation, 'expected_revision': base, 'name': 'Second mix',
        'size_bytes': len(payload), 'content_md5': base64.b64encode(hashlib.md5(payload).digest()).decode()}
    group = fixture.repo.get_cloud_project_group(project_id)
    if families and actor == 'owner' and group.get('status') == 'preparing' and 'family_version' not in group:
        # Existing-source Dart fixtures explicitly prepare their empty family
        # through the production Owner protocol. Device-only native fixtures
        # start without a source and prepare the real saved inventory in UI.
        request['required_frozen'] = []
    result = upload_handler.handler({'httpMethod': 'POST', 'path': path,
        'headers': headers, 'body': json.dumps(request)}, None)
    if result['statusCode'] != 200:
        raise RuntimeError('Fixture publication initialization failed: ' + str(result['statusCode']))
    initialized = json.loads(result['body'])
    if initialized['status'] == 'pending':
        fixture.fixture.objects.upload(initialized['upload_url'], payload)
    result = upload_handler.handler({'httpMethod': 'POST', 'path': path + '/' + operation + '/complete',
        'headers': headers}, None)
    if result['statusCode'] != 200:
        raise RuntimeError('Fixture publication completion failed: ' + str(result['statusCode']))
    return json.loads(result['body'])


if os.environ.get('OWNER_DOWNLOAD_BUNDLE'):
    publish(Path(os.environ['OWNER_DOWNLOAD_BUNDLE']).read_bytes(), 'owner-bundle')


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def respond(self, status, data, headers=None):
        body = data if isinstance(data, bytes) else json.dumps(data).encode()
        self.send_response(status)
        for key, value in (headers or {'Content-Type': 'application/json', 'Content-Length': str(len(body))}).items():
            self.send_header(key, str(value))
        self.end_headers()
        if self.command != 'HEAD':
            self.wfile.write(body)

    def do_POST(self):
        global fail_member_completions
        global project_id
        if '/upload-sessions' in self.path:
            counts['app_upload_requests'] += 1
        raw = self.rfile.read(int(self.headers.get('Content-Length') or 0))
        if legacy_handler and (self.path == '/v1/cloud-projects/me' or self.path.endswith('/complete')):
            response = legacy_response('POST', self.path, raw.decode(), dict(self.headers))
            self.respond(response['statusCode'], response['body'].encode(), response['headers'])
        elif email_delivery and self.path == '/provider/email':
            if self.headers.get('X-Postmark-Server-Token') != 'synthetic-postmark-secret':
                self.respond(401, {'ErrorCode': 10})
                return
            email_messages.append(json.loads(raw))
            self.respond(200, {'ErrorCode': 0, 'MessageID': 'fixture-email-' + str(len(email_messages))})
        elif email_delivery and self.path == '/control/deliver-emails':
            self.respond(200, email_delivery.handler({}, None))
        elif families and self.path == '/control/fail-member-publication':
            fail_member_completions = True
            self.respond(200, {'enabled': True})
        elif families and self.path == '/control/restore-member-publication':
            fail_member_completions = False
            self.respond(200, {'enabled': True})
        elif upload_handler and '/upload-sessions' in self.path:
            if families and fail_member_completions and urlsplit(self.path).path.endswith('/complete'):
                session_operation = urlsplit(self.path).path.split('/')[-2]
                caller = 'editor' if self.headers.get('Authorization') == 'Bearer ' + bearers['editor'] else 'owner'
                session = upload_handler.CloudProjectOwnerUploads(fixture.repo, accounts, self.headers.get('Authorization', '')).sessions._read(caller, session_operation)
                if session.get('source_mode') == 'create_member':
                    self.respond(503, {'code': 'UPLOAD_UNAVAILABLE', 'error': 'Controlled member transfer interruption.'})
                    return
            response = upload_handler.handler({'httpMethod':'POST','path':urlsplit(self.path).path,'headers':dict(self.headers),'body':raw.decode()},None)
            if device_only and response['statusCode'] == 200 and json.loads(raw or b'{}').get('source_mode') == 'create_original':
                project_id = urlsplit(self.path).path.split('/')[3]
            self.respond(response['statusCode'],response['body'].encode(),response['headers'])
        elif upload_handler and self.path == '/control/disable-publication':
            upload_handler.config.CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED = False
            self.respond(200,{'disabled':True})
        elif upload_handler and self.path == '/control/enable-publication':
            upload_handler.config.CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED = True
            self.respond(200,{'enabled':True})
        elif upload_handler and self.path == '/control/existing-original':
            path = Path(json.loads(raw)['bundle_path']).resolve()
            source = fixture.repo.get_cloud_project(project_id)
            if not bundle_root or path.parent != bundle_root or path.suffix != '.mixroom' or source.get('group_id'):
                self.respond(400, {'error': 'Initial Original must belong to the test directory.'}); return
            payload = path.read_bytes()
            fixture.fixture.objects.objects[(source['document_bucket'],source['document_key'])] = payload
            source['document_size_bytes'] = len(payload)
            fixture.repo._table.put_item(Item=source,
                ConditionExpression='attribute_not_exists(group_id) AND document_revision = :revision',
                ExpressionAttributeValues={':revision':source['document_revision']})
            fixture.repo.reconcile_cloud_project_owner_quota('owner')
            self.respond(200, {'revision':int(source['document_revision']), 'size_bytes':len(payload)})
        elif real_invitations and (self.path.startswith('/v1/cloud-projects/groups/') or urlsplit(self.path).path == '/v1/cloud-projects/share/resolve'):
            response = sharing_response('POST', self.path, raw.decode(), dict(self.headers))
            self.respond(response['statusCode'], response['body'].encode(), response['headers'])
        elif real_invitations and self.path == '/control/disable-sharing':
            sharing_handler.config.CLOUD_PROJECT_SHARING_ENABLED = False
            self.respond(200, {'disabled': True})
        elif real_invitations and self.path == '/control/enable-sharing':
            sharing_handler.config.CLOUD_PROJECT_SHARING_ENABLED = True
            self.respond(200, {'enabled': True})
        elif self.path in {'/control/publish', '/control/editor-publish'}:
            payload = b'new revision with distinct audio and project bytes'
            options = json.loads(raw or b'{}')
            if options.get('bundle_path'):
                path = Path(options['bundle_path']).resolve()
                if not bundle_root or path.parent != bundle_root or path.suffix != '.mixroom':
                    self.respond(400, {'error': 'Fixture bundle must belong to the test directory.'})
                    return
                payload = path.read_bytes()
            operation = options.get('operation_id', 'second')
            if not isinstance(operation, str) or not operation or len(operation) > 128:
                self.respond(400, {'error': 'Invalid fixture operation ID.'})
                return
            if self.path == '/control/editor-publish':
                if not editor_publication:
                    self.respond(404, {'error': 'Editor fixture disabled'}); return
                group = fixture.repo.get_cloud_project_group(project_id)
                if group['status'] == 'preparing':
                    response = sharing_response('POST', f'/v1/cloud-projects/groups/{project_id}/grants',
                        json.dumps({'operation_id': 'editor-fixture-viewer', 'recipient': 'recipient', 'role': 'viewer'}),
                        {'Authorization': 'Bearer ' + bearers['owner']})
                    if response['statusCode'] != 200:
                        self.respond(503, {'error': 'Fixture activation failed'}); return
                fixture.repo.set_cloud_project_group_grant('owner', project_id, 'editor', 'editor')
                receipt = publish_through_handler(payload, operation, 'editor',
                    int(fixture.repo.get_cloud_project(project_id)['document_revision']))
                self.respond(200, {'published': True, 'publication': receipt['publication'],
                    'owner_user_id': receipt['owner_user_id'], 'uploader_user_id': receipt['uploader_user_id']})
            else:
                publish(payload, operation)
                self.respond(200, {'published': True})
        elif editor_opening and self.path in {'/control/grant-editor', '/control/downgrade-editor', '/control/revoke-editor'}:
            if self.path == '/control/grant-editor':
                group = fixture.repo.get_cloud_project_group(project_id)
                if group['status'] == 'preparing':
                    result = sharing_response('POST', f'/v1/cloud-projects/groups/{project_id}/grants',
                        json.dumps({'operation_id': 'editor-opening-activation', 'recipient': 'recipient', 'role': 'viewer'}),
                        {'Authorization': 'Bearer ' + bearers['owner']})
                    if result['statusCode'] != 200:
                        self.respond(503, {'error': 'Fixture activation failed'}); return
                role = 'editor'
            else:
                role = 'viewer' if self.path == '/control/downgrade-editor' else None
            fixture.repo.set_cloud_project_group_grant('owner', project_id, 'editor', role)
            self.respond(200, {'changed': True})
        elif editor_opening and self.path == '/control/revoke-editor-session':
            accounts._auth_sessions.delete_item(Key={'session_id': 'editor'})
            self.respond(200, {'revoked': True})
        elif editor_publication and self.path == '/control/revoke-editor':
            fixture.repo.set_cloud_project_group_grant('owner', project_id, 'editor', None)
            source = fixture.repo.get_cloud_project(project_id)
            response = upload_handler.handler({'httpMethod': 'POST', 'path': f'/v1/cloud-projects/{project_id}/upload-sessions',
                'headers': {'Authorization': 'Bearer ' + bearers['editor']},
                'body': json.dumps({'operation_id': 'denied-editor', 'expected_revision': int(source['document_revision']),
                    'name': source['name'], 'size_bytes': 1, 'content_md5': base64.b64encode(hashlib.md5(b'x').digest()).decode()})}, None)
            self.respond(200, {'denied_status': response['statusCode'], 'code': json.loads(response['body']).get('code')})
        elif self.path == '/control/disable':
            handler_module.config.CLOUD_PROJECT_AUTHENTICATED_DOWNLOADS_ENABLED = False
            self.respond(200, {'disabled': True})
        elif self.path == '/control/enable':
            handler_module.config.CLOUD_PROJECT_AUTHENTICATED_DOWNLOADS_ENABLED = True
            self.respond(200, {'enabled': True})
        elif self.path == '/control/restore-backend':
            # Fresh repository on the same retained table, as in code rollback.
            # Source/artifact compatibility is also checked by the extracted
            # baseline's DynamoDB rollback suite.
            handler_module.repo = type(fixture.repo)()
            handler_module.repo._table = fixture.table
            handler_module.repo._object_client = fixture.fixture.repository._object_client
            self.respond(200, {'restored': True})
        elif self.path == '/control/revoke-owner-session':
            revoked_sessions.add('owner')
            if real_invitations:
                accounts._auth_sessions.delete_item(Key={'session_id': 'owner'})
            self.respond(200, {'revoked': True})
        elif self.path == '/control/revoke':
            fixture.repo.set_cloud_project_group_grant('owner', project_id, 'recipient', None)
            self.respond(200, {'revoked': True})
        elif self.path == '/control/restore-grant':
            if real_invitations:
                response = sharing_response('POST', f'/v1/cloud-projects/groups/{project_id}/grants',
                    json.dumps({'operation_id': 'restore-' + __import__('uuid').uuid4().hex,
                        'recipient': 'recipient', 'role': 'viewer'}), {'Authorization': 'Bearer ' + bearers['owner']})
                self.respond(response['statusCode'], response['body'].encode(), response['headers'])
            else:
                fixture.repo.set_cloud_project_group_grant('owner', project_id, 'recipient', 'viewer')
                self.respond(200, {'restored': True})
        elif self.path == '/control/revoke-recipient-session':
            revoked_sessions.add('recipient')
            if real_invitations:
                accounts._auth_sessions.delete_item(Key={'session_id': 'recipient'})
            self.respond(200, {'revoked': True})
        else:
            counts['authorization'] += 1
            response = handler_module.handler({'httpMethod': 'POST', 'headers': dict(self.headers), 'body': raw.decode()}, None)
            self.respond(response['statusCode'], response['body'].encode(), response['headers'])

    def do_PUT(self):
        url = 'https://objects.example' + urlsplit(self.path).path
        params = fixture.fixture.objects.urls.get(url)
        if legacy_handler and params and not params.get('ContentMD5') and not self.headers.get('Authorization'):
            raw = self.rfile.read(int(self.headers.get('Content-Length') or 0))
            fixture.fixture.objects.objects[(params['Bucket'], params['Key'])] = raw
            self.respond(200, b''); return
        if not upload_handler or not params or not params.get('ContentMD5') or self.headers.get('Authorization'):
            self.respond(403, b'Forbidden'); return
        raw = self.rfile.read(int(self.headers.get('Content-Length') or 0))
        if self.headers.get('Content-MD5') != params['ContentMD5'] or base64.b64encode(hashlib.md5(raw).digest()).decode() != params['ContentMD5']:
            self.respond(400,b'Bad checksum'); return
        fixture.fixture.objects.upload(url, raw)
        self.respond(200,b'')

    def do_HEAD(self):
        self.do_GET()

    def do_DELETE(self):
        raw = self.rfile.read(int(self.headers.get('Content-Length') or 0))
        if real_invitations and self.path.startswith('/v1/cloud-projects/groups/'):
            response = sharing_response('DELETE', self.path, raw.decode(), dict(self.headers))
            self.respond(response['statusCode'], response['body'].encode(), response['headers'])
        elif legacy_handler and self.path.startswith('/v1/cloud-projects/'):
            response = legacy_response('DELETE', self.path, raw.decode(), dict(self.headers))
            self.respond(response['statusCode'], response['body'].encode(), response['headers'])
        else:
            self.respond(404, {'error': 'Unknown fixture route.'})

    def do_PATCH(self):
        raw = self.rfile.read(int(self.headers.get('Content-Length') or 0))
        if real_invitations and self.path.startswith('/v1/cloud-projects/groups/'):
            response = sharing_response('PATCH', self.path, raw.decode(), dict(self.headers))
            self.respond(response['statusCode'], response['body'].encode(), response['headers'])
        else:
            self.respond(404, {'error': 'Unknown fixture route.'})

    def do_GET(self):
        if legacy_handler and (self.path == '/v1/cloud-projects/me' or self.path.endswith('/download')):
            response = legacy_response('GET', self.path, headers=dict(self.headers))
            self.respond(response['statusCode'], response['body'].encode(), response['headers']); return
        if upload_handler and '/upload-sessions/' in self.path:
            response = upload_handler.handler({'httpMethod':'GET','path':urlsplit(self.path).path,'headers':dict(self.headers)},None)
            self.respond(response['statusCode'],response['body'].encode(),response['headers']); return
        if email_delivery and self.path == '/control/email-messages':
            self.respond(200, {'messages': [{k: v for k, v in message.items() if k not in {'From', 'To', 'ReplyTo'}} for message in email_messages]})
            return
        if real_invitations and (self.path.startswith('/v1/cloud-projects/open?') or self.path.startswith('/v1/cloud-projects/share/open?')):
            response = sharing_response('GET', self.path)
            self.respond(response['statusCode'], response['body'].encode(), response['headers'])
            return
        if real_invitations and self.path.startswith('/v1/cloud-projects/groups/'):
            response = sharing_response('GET', self.path, headers=dict(self.headers))
            self.respond(response['statusCode'], response['body'].encode(), response['headers'])
            return
        if self.path == '/control/state':
            source = fixture.repo.get_cloud_project(project_id)
            # Only the public listing descriptor and aggregate counts leave the
            # fixture: never expose a storage key, receipt body or bearer token.
            fields = ('project_id', 'user_id', 'name', 'group_id', 'member_kind',
                'document_revision', 'document_size_bytes', 'status', 'storage_mode',
                'document_upload_session_id', 'created_at', 'updated_at', 'local_project_id')
            project = {key: source[key] for key in fields if key in source}
            for key in ('document_revision', 'document_size_bytes'):
                project[key] = int(project.get(key, 0))
            project['can_write'] = not bool(source.get('group_id'))
            project['owner_profile'] = {'user_id': 'owner', 'display_name': 'Samuel'}
            facts = None
            if editor_opening:
                quota = fixture.table.get_item(Key={'entity_id': 'cloud_project_quota#owner'}, ConsistentRead=True).get('Item', {})
                records = fixture.table.scan(ConsistentRead=True)['Items']
                receipts = [row for row in records
                    if row.get('entity_type') == 'cloud_project_upload' and row.get('status') == 'completed']
                facts = {'owner_quota': {key: int(quota.get(key, 0)) for key in
                    ('mutation_version', 'project_count', 'published_bytes', 'reserved_bytes')},
                    'completed_receipts': len(receipts),
                    'active_grants': sum(row.get('entity_type') == 'cloud_project_grant' and
                        row.get('group_id') == project_id and row.get('status') == 'active' for row in records)}
            projects = [project] if source else []
            if families:
                group = fixture.repo.get_cloud_project_group(project_id) if project_id else {}
                records = fixture.table.scan(ConsistentRead=True)['Items']
                projects = [{**{key: row[key] for key in fields if key in row}, 'can_write': False,
                    'owner_profile': {'user_id': 'owner', 'display_name': 'Samuel'}}
                    for row in records if row.get('entity_type') == 'cloud_project' and row.get('group_id') == project_id
                    and row.get('status') == 'active' and group.get('status') in {'active', 'preparing'}]
                for row in projects:
                    for key in ('document_revision', 'document_size_bytes'):
                        row[key] = int(row.get(key, 0))
                if facts is not None:
                    facts['group'] = {key: int(group[key]) if key in {'published_member_count', 'published_bytes', 'content_version'} else group[key]
                        for key in ('group_id', 'status', 'original_project_id', 'default_project_id', 'published_member_count', 'published_bytes', 'content_version', 'remaining_frozen') if key in group}
                    facts['live_members'] = len(projects)
            self.respond(200, {'cloud_projects': projects, 'counts': dict(counts), 'cloud_facts': facts})
            return
        url = 'https://objects.example' + urlsplit(self.path).path
        params = fixture.fixture.objects.urls.get(url)
        if not params:
            self.respond(404, b'not found')
            return
        body = fixture.fixture.objects.objects.get((params['Bucket'], params['Key']))
        if body is None:
            self.respond(404, b'not found')
            return
        etag = fixture.fixture.objects._head(Bucket=params['Bucket'], Key=params['Key'])['ETag']
        if not legacy_handler and self.headers.get('If-Match') != etag:
            self.respond(412, b'changed')
            return
        counts['objects'] += 1
        headers = {'ETag': etag, 'Content-Length': str(len(body))}
        status = 200
        if params.get('Range'):
            assert self.headers.get('Range') == params['Range']
            start, end = map(int, params['Range'][6:].split('-'))
            headers.update({'Content-Range': f'bytes {start}-{end}/{len(body)}', 'Content-Length': str(end - start + 1)})
            body, status = body[start:end + 1], 206
        self.respond(status, body, headers)


faulthandler.register(signal.SIGUSR1)
server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
signal.signal(signal.SIGTERM, lambda *_: threading.Thread(target=server.shutdown, daemon=True).start())
print(json.dumps({'port': server.server_port, 'bearers': bearers}), flush=True)
try:
    server.serve_forever()
finally:
    server.server_close()
    fixture.doCleanups()
