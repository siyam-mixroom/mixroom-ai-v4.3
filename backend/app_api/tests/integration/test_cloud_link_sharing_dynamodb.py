"""Account-required links and requests through actual DynamoDB transactions."""
import importlib
import json
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

import test_cloud_editor_sharing_dynamodb as shared
import test_cloud_upload_dynamodb as integration


@unittest.skipUnless(integration.ENDPOINT, 'Requires actual DynamoDB Local')
class LinkSharingDynamoDBTests(unittest.TestCase):
    read = shared.EditorSharingDynamoDBTests.read
    bearer_for = shared.EditorSharingDynamoDBTests.bearer_for
    invite = shared.EditorSharingDynamoDBTests.invite
    version = shared.EditorSharingDynamoDBTests.version
    remove = shared.EditorSharingDynamoDBTests.remove
    editor_upload = shared.EditorSharingDynamoDBTests.editor_upload

    def setUp(self):
        shared.EditorSharingDynamoDBTests.setUp(self)
        self.links_module = importlib.import_module('common.cloud_project_links')
        self.downloads = self.sharing.downloads
        self.links = self.sharing.links()
        for patch in [mock.patch.object(self.handler.config,'CLOUD_PROJECT_INVITATION_LINKS_ENABLED',True),
                mock.patch.object(self.handler.config,'CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME','/fixture/share-key'),
                mock.patch.object(self.handler.config,'CLOUD_PROJECT_PUBLIC_API_BASE_URL','https://app.test/dev'),
                mock.patch.object(self.links_module,'get_parameter_string',return_value='isolated-link-fixture-key-at-least-32-bytes')]:
            patch.start();self.addCleanup(patch.stop)

    def request(self,method,path,payload=None,actor='owner',token=None):
        response=self.handler.handler({'httpMethod':method,'path':path,
            'headers':{'Authorization':self.bearer_for(actor),**({'X-Mixroom-Share-Token':token} if token else {})},
            'body':json.dumps(payload) if payload else None},None)
        return response['statusCode'],json.loads(response['body'])

    def change(self,operation='create-link',mode='anyone',enabled=True,version=None):
        return self.request('PATCH','/v1/cloud-projects/groups/cp-1/link',{'operation_id':operation,
            'expected_link_version':version or self.links.settings('owner','cp-1')['link_version'],
            'general_access':mode,'enabled':enabled})

    def token(self):
        return self.links_module.token_for(self.read('cloud_project_group#cp-1')['share_link_id'])

    def create(self,kind='access',operation='request-one',token=None):
        return self.request('POST','/v1/cloud-projects/groups/cp-1/requests',{'operation_id':operation,'kind':kind},
            actor='recipient',token=token or self.token())

    def decide(self,row,decision='approve',operation='decision-one',role=None):
        return self.request('PATCH','/v1/cloud-projects/groups/cp-1/requests/'+row['request_id'],{
            'operation_id':operation,'expected_request_version':row['request_version'],'decision':decision,
            **({'role':role} if role else {})})

    def test_fresh_link_activation_and_authorized_download_without_direct_grant(self):
        source,quota=self.read('cloud_project#cp-1'),self.read('cloud_project_quota#owner')
        self.assertEqual(self.change()[0],200)
        manifest=self.downloads.initialize('recipient','cp-1','cp-1',share_token=self.token())
        self.assertEqual(manifest['role'],'viewer')
        self.assertEqual(self.downloads.authorize('recipient',{'transfer_token':manifest['transfer_token'],'method':'HEAD'})['status'],200)
        self.assertEqual(self.repo.get_cloud_project_group_grant('cp-1','recipient'),{})
        self.assertEqual(self.read('cloud_project#cp-1'),source);self.assertEqual(self.read('cloud_project_quota#owner'),quota)

    def test_concurrent_same_version_changes_only_one_wins(self):
        version=self.change()[1]['link_version']
        with ThreadPoolExecutor(max_workers=2) as pool:
            results=list(pool.map(lambda op:self.change(op,mode='restricted',version=version),['a','b']))
        self.assertEqual(sorted(code for code,_ in results),[200,409])
        self.assertEqual(self.read('cloud_project_group#cp-1')['access_version'],2)

    def test_restricted_request_approval_creates_view_grant_atomically(self):
        self.change(mode='restricted');before=self.read('cloud_project_quota#owner')
        row=self.create()[1]['request'];approved=self.decide(row)
        self.assertEqual(approved[0],200,approved);self.assertEqual(approved[1]['role'],'viewer')
        self.assertEqual(self.decide(row),approved)
        grant=self.repo.get_cloud_project_group_grant('cp-1','recipient')
        self.assertEqual(grant['role'],'viewer');self.assertEqual(grant['access_change_id'],self.read(row['request_id'])['resolved_by_operation'])
        self.assertEqual(self.read('cloud_project_quota#owner'),before)
        events=[r for r in self.table.scan(ConsistentRead=True)['Items'] if r.get('event_type')=='project_access_request_approved']
        self.assertEqual(len(events),1)

    def test_link_viewer_edit_approval_and_editor_publication(self):
        self.change();row=self.create(kind='edit')[1]['request']
        self.assertEqual(self.decide(row,role='editor')[0],200)
        api=self.editor_upload();result=api.complete('cp-1','editor-save')
        self.assertEqual(result['publication']['revision'],6)
        self.assertEqual(self.downloads.initialize('owner','cp-1','cp-1')['revision'],6)

    def test_reset_does_not_cancel_submitted_request_and_stale_link_cannot_create(self):
        self.change(mode='restricted');old=self.token();row=self.create()[1]['request']
        self.assertEqual(self.request('POST','/v1/cloud-projects/groups/cp-1/link/reset',{
            'operation_id':'reset','expected_link_version':self.links.settings('owner','cp-1')['link_version']})[0],200)
        self.assertEqual(self.create(operation='new-stale',token=old)[1]['code'],'INVALID_LINK')
        self.assertEqual(self.decide(row,role='editor')[0],200)

    def test_competing_decisions_and_reinvitation_protect_later_grant(self):
        self.change(mode='restricted');row=self.create()[1]['request']
        with ThreadPoolExecutor(max_workers=2) as pool:
            results=list(pool.map(lambda decision:self.decide(row,decision,decision),['approve','decline']))
        self.assertEqual(sorted(code for code,_ in results),[200,409])
        self.invite(operation='explicit-invite',role='editor')
        self.assertEqual(self.decide(row,operation='stale-new-decision')[0],409)

    def test_restrict_and_reset_block_link_transfer_but_preserve_direct_access(self):
        self.change();old=self.token();manifest=self.downloads.initialize('recipient','cp-1','cp-1',share_token=old)
        self.change('restrict',mode='restricted')
        with self.assertRaises(importlib.import_module('common.cloud_project_downloads').DownloadError):
            self.downloads.authorize('recipient',{'transfer_token':manifest['transfer_token'],'method':'GET','range':'bytes=0-1'})
        self.invite(role='viewer')
        self.assertEqual(self.downloads.authorize('recipient',{'transfer_token':manifest['transfer_token'],'method':'HEAD'})['status'],200)
        self.change('disable',mode='restricted',enabled=False)
        self.assertEqual(self.downloads.initialize('recipient','cp-1','cp-1',share_token=old)['role'],'viewer')

    def test_settings_change_invalidates_editor_upload_and_releases_reservation(self):
        self.invite(role='editor');self.change();api=self.editor_upload()
        self.change('restrict',mode='restricted')
        with self.assertRaises(importlib.import_module('common.cloud_upload_errors').UploadError) as raised:api.complete('cp-1','editor-save')
        self.assertEqual(raised.exception.code,'ACCESS_CHANGED')
        self.assertEqual(self.read('cloud_project_quota#owner')['reserved_bytes'],0)
        self.assertEqual(self.read('cloud_project#cp-1')['document_revision'],5)

    def test_lost_settings_response_recovers_one_locator_and_receipt(self):
        original=self.links.client.transact_write_items
        def uncertain(**args):
            original(**args)
            raise self.links_module.BotoCoreError()
        with mock.patch.object(self.links.client,'transact_write_items',side_effect=uncertain):result=self.change()
        self.assertEqual(result[0],200,result)
        records=self.table.scan(ConsistentRead=True)['Items']
        self.assertEqual(len([r for r in records if r.get('entity_type')=='cloud_project_share_link']),1)
        self.assertNotIn(self.token(),json.dumps(records,default=str))

    def test_source_deletion_during_initial_activation_cannot_recreate_source(self):
        original=self.links.client.transact_write_items;once=[False]
        def racing(**args):
            if not once[0]:
                once[0]=True;self.table.delete_item(Key={'entity_id':'cloud_project#cp-1'})
            return original(**args)
        with mock.patch.object(self.links.client,'transact_write_items',side_effect=racing):result=self.change()
        self.assertNotEqual(result[0],200);self.assertEqual(self.read('cloud_project#cp-1'),{})
        self.assertFalse(self.read('cloud_project_group#cp-1').get('share_link_enabled',False))

    def test_reset_requires_current_verified_publication_and_disable_still_works(self):
        self.assertEqual(self.change()[0], 200)
        self.table.update_item(Key={'entity_id': 'cloud_project#cp-1'},
            UpdateExpression='REMOVE document_upload_session_id')
        before = self.read('cloud_project_group#cp-1')
        def reset(operation):
            return self.request('POST', '/v1/cloud-projects/groups/cp-1/link/reset', {
                'operation_id': operation,
                'expected_link_version': self.links.settings('owner', 'cp-1')['link_version'],
            })
        response = reset('unpublished-reset')
        self.assertEqual(response[0], 409, response)
        self.assertEqual(response[1]['code'], 'PUBLICATION_NOT_READY')
        self.assertEqual(self.read('cloud_project_group#cp-1'), before)
        self.assertEqual(self.change('restrict-unpublished', mode='restricted')[0], 200)
        self.assertEqual(self.change('disable-unpublished', mode='restricted', enabled=False)[0], 200)
        response = reset('unpublished-disabled-reset')
        self.assertEqual(response[0], 409, response)
        self.assertFalse(self.read('cloud_project_group#cp-1')['share_link_enabled'])

    def test_link_aware_protected_artifact_retains_reset_requests_and_accepted_mail(self):
        import os,sys,subprocess,tempfile,tarfile,hashlib
        from pathlib import Path
        archive=Path(os.environ.get('CLOUD_LINK_SHARING_ROLLBACK_ARCHIVE',''))
        expected=os.environ.get('CLOUD_LINK_SHARING_ROLLBACK_SHA256','')
        self.assertTrue(archive.is_file(),'Provide the link-aware protected artifact')
        self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(),expected)
        self.change(mode='restricted');request=self.create()[1]['request'];old=self.token()
        self.assertEqual(self.request('POST','/v1/cloud-projects/groups/cp-1/link/reset',{
            'operation_id':'reset-retained','expected_link_version':self.links.settings('owner','cp-1')['link_version']})[0],200)
        self.change('disabled-retained',mode='restricted',enabled=False)
        event=next(row for row in self.table.scan(ConsistentRead=True)['Items'] if row.get('event_type')=='project_access_request')
        event.update(status='accepted',provider_message_id='retained-provider-acceptance');self.table.put_item(Item=event)
        before={row['entity_id']:row for row in self.table.scan(ConsistentRead=True)['Items']}
        script='''
import os,json,boto3
from common import config
from common.collaboration_repository import CollaborationRepository
from common.repository import BillingRepository
from common.cloud_project_sharing import CloudProjectSharing
from common.cloud_project_links import CloudProjectLinks
from common.cloud_project_email import CloudProjectEmailDelivery
import common.cloud_project_links as links
resource=boto3.resource('dynamodb',endpoint_url=os.environ['REPLAY_ENDPOINT'],region_name='us-east-1',aws_access_key_id='localtest',aws_secret_access_key='localtest')
repo=CollaborationRepository();repo._table=resource.Table(os.environ['REPLAY_TABLE']);repo._resource=resource
accounts=BillingRepository()
for field,name in json.loads(os.environ['REPLAY_ACCOUNTS']).items():setattr(accounts,field,resource.Table(name))
config.CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED=False
config.CLOUD_PROJECT_SHARING_ENABLED=False
config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED=False
assert CloudProjectEmailDelivery(repo,accounts).run()['disabled']
sharing=CloudProjectSharing(repo,accounts,None)
assert sharing.links().settings('owner','cp-1')['enabled'] is False
assert sharing.direct_access().mine('recipient','cp-1')['request']['request_cycle_id']==os.environ['CURRENT_CYCLE']
assert sharing.links().version(repo.get_cloud_project_group('cp-1'))==os.environ['CURRENT_VERSION']
config.CLOUD_PROJECT_SHARING_ENABLED=True
config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED=True
config.CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME='/fixture/share-key'
config.CLOUD_PROJECT_PUBLIC_API_BASE_URL='https://app.test/dev'
links.get_parameter_string=lambda _: 'isolated-link-fixture-key-at-least-32-bytes'
group=repo.get_cloud_project_group('cp-1')
restored_token=links.token_for(group['share_link_id'])
assert links.locator_id(restored_token)=='cloud_project_share_link#'+group['share_link_hash']
assert repo._get_cloud_project_record(os.environ['ACCEPTED_EVENT'])['status']=='accepted'
assert sharing.direct_access().mine('recipient','cp-1')['request']['status']=='pending'
assert repo.get_cloud_project_group_grant('cp-1','recipient')=={}
print(json.dumps({'link_disabled_preserved':True,'request_cycle_retained':True,'accepted_event_retained':True,'no_implicit_grant':True}))
'''
        with tempfile.TemporaryDirectory(prefix='link-aware-protected-replay-') as root:
            with tarfile.open(archive) as tar:tar.extractall(root,filter='data')
            env={**os.environ,'PYTHONPATH':str(Path(root)/'src'),'PYTHONDONTWRITEBYTECODE':'1',
                'REPLAY_ENDPOINT':integration.ENDPOINT,'REPLAY_TABLE':self.table.name,
                'REPLAY_ACCOUNTS':json.dumps({field:getattr(self.accounts,field).name for field in ('_users','_auth_accounts','_auth_sessions','_username_claims')}),
                'CURRENT_CYCLE':request['request_cycle_id'],'CURRENT_VERSION':self.links.settings('owner','cp-1')['link_version'],
                'ACCEPTED_EVENT':event['entity_id'],'AWS_EC2_METADATA_DISABLED':'true'}
            result=subprocess.run([sys.executable,'-c',script],cwd=root,env=env,capture_output=True,text=True,timeout=30)
            self.assertEqual(result.returncode,0,result.stderr);self.assertTrue(json.loads(result.stdout)['no_implicit_grant'])
        self.assertEqual({row['entity_id']:row for row in self.table.scan(ConsistentRead=True)['Items']},before)
        current_token = self.token()
        self.assertEqual(self.change('re-enabled-retained', mode='restricted', enabled=True)[0], 200)
        self.assertEqual(self.token(), current_token)
        self.assertEqual(self.read(event['entity_id'])['status'], 'accepted')
        # Reset does not cancel review; restoring entry permits the exact cycle.
        self.assertEqual(self.decide(request)[0],200)
        self.assertEqual(self.repo.get_cloud_project_group_grant('cp-1','recipient')['role'],'viewer')
        with self.assertRaises(importlib.import_module('common.cloud_project_sharing').SharingError):self.links.resolve('recipient',old)
