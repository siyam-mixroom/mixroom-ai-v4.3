"""Direct access and request transitions on actual DynamoDB Local."""
import copy
import json
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

import test_cloud_editor_sharing_dynamodb as sharing_tests
import test_cloud_upload_dynamodb as integration


@unittest.skipUnless(integration.ENDPOINT, 'Requires actual DynamoDB Local')
class DirectAccessDynamoDBTests(unittest.TestCase):
    setUp = sharing_tests.EditorSharingDynamoDBTests.setUp
    read = sharing_tests.EditorSharingDynamoDBTests.read
    bearer_for = sharing_tests.EditorSharingDynamoDBTests.bearer_for
    request = sharing_tests.EditorSharingDynamoDBTests.request
    invite = sharing_tests.EditorSharingDynamoDBTests.invite
    version = sharing_tests.EditorSharingDynamoDBTests.version
    remove = sharing_tests.EditorSharingDynamoDBTests.remove
    editor_upload = sharing_tests.EditorSharingDynamoDBTests.editor_upload

    def viewer(self):
        self.assertEqual(self.invite(role='viewer')[0], 200)

    def create(self, operation='request-1'):
        return self.request('POST', '/v1/cloud-projects/groups/cp-1/requests',
            {'operation_id': operation, 'kind': 'edit'}, actor='recipient')

    def change(self, role, operation='change-1', expected=None):
        return self.request('PATCH', '/v1/cloud-projects/groups/cp-1/grants/recipient',
            {'operation_id': operation, 'role': role, 'expected_grant_version': expected or self.version()})

    def decide(self, row, decision='approve', operation='decision-1'):
        return self.request('PATCH', '/v1/cloud-projects/groups/cp-1/requests/'+row['request_id'],
            {'operation_id': operation, 'decision': decision, 'expected_request_version': row['request_version']})

    def test_real_request_decline_retry_approval_and_unchanged_quota(self):
        self.viewer()
        before = self.read('cloud_project_quota#owner')
        source = self.read('cloud_project#cp-1')
        first = self.create()[1]['request']
        self.assertEqual(self.create()[1]['outcome'], 'requested')
        self.assertEqual(self.create('duplicate')[1]['outcome'], 'already_pending')
        self.assertEqual(len(self.request('GET', '/v1/cloud-projects/groups/cp-1/requests')[1]['requests']), 1)
        declined = self.decide(first, 'decline')[1]
        second = self.create('request-2')[1]['request']
        self.assertEqual(self.decide(first, 'decline')[1], declined)
        self.assertEqual(self.decide(first, operation='stale')[0], 409)
        self.assertEqual(self.decide(second, operation='approve-2')[0], 200)
        self.assertEqual(self.read('cloud_project_quota#owner'), before)
        self.assertEqual(self.read('cloud_project#cp-1'), source)
        self.assertEqual(self.repo.get_cloud_project_group_grant('cp-1', 'recipient')['role'], 'editor')
        self.assertEqual(self.request('GET', '/v1/cloud-projects/groups/cp-1/requests')[1]['requests'], [])

    def test_competing_decisions_and_same_id_retries(self):
        self.viewer()
        row = self.create()[1]['request']
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda d:self.decide(row, d, d), ['approve', 'decline']))
        self.assertEqual(sorted(code for code, _ in results), [200, 409])
        winner = next(result for code,result in results if code==200)
        self.assertEqual(self.decide(row, 'approve' if winner['outcome']=='approved' else 'decline',
            'approve' if winner['outcome']=='approved' else 'decline')[1], winner)

    def test_concurrent_request_creation_has_one_pending_cycle_and_email(self):
        self.viewer()
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(self.create, ['a','b']))
        self.assertTrue(all(code == 200 for code,_ in results))
        self.assertEqual({row['request']['request_cycle_id'] for _,row in results}.__len__(), 1)
        events = self.table.scan(ConsistentRead=True)['Items']
        self.assertEqual(len([r for r in events if r.get('event_type') == 'project_edit_request']), 1)

    def test_pending_request_closes_on_removal_and_cannot_upgrade_reinvitation(self):
        self.viewer()
        row = self.create()[1]['request']
        self.assertEqual(self.remove()[0], 200)
        self.assertEqual(self.invite(operation='later', role='viewer')[0], 200)
        self.assertEqual(self.decide(row)[0], 409)
        self.assertEqual(self.repo.get_cloud_project_group_grant('cp-1', 'recipient')['role'], 'viewer')
        self.assertEqual(self.request('GET','/v1/cloud-projects/groups/cp-1/requests/me',actor='recipient')[1]['request']['status'],'closed')

    def test_role_cycle_invalidates_old_confirmation_and_preserves_title(self):
        self.viewer()
        old=self.version()
        up=self.change('editor',expected=old)[1]
        self.table.update_item(Key={'entity_id':'cloud_project_group#cp-1'},UpdateExpression='SET title=:title',
            ExpressionAttributeValues={':title':'Latest title'})
        self.assertEqual(self.change('viewer','down')[0],200)
        self.assertEqual(self.change('editor','delayed',old)[1]['code'],'ACCESS_CHANGED')
        self.assertEqual(self.change('editor',expected=old)[1],up)
        self.assertEqual(self.read('cloud_project_group#cp-1')['title'],'Latest title')

    def test_role_change_closes_editor_reservation_once_and_winner_survives(self):
        self.invite(role='editor')
        api=self.editor_upload()
        reserved=self.read('cloud_project_quota#owner')['reserved_bytes']
        self.assertGreater(reserved,0)
        self.change('viewer')
        with self.assertRaises(Exception):api.complete('cp-1','editor-save')
        self.assertEqual(self.read('cloud_project_quota#owner')['reserved_bytes'],0)
        self.assertEqual(self.read('cloud_project#cp-1')['document_revision'],5)

    def test_missing_email_profile_and_source_for_reductions_and_decline(self):
        self.viewer()
        row=self.create()[1]['request']
        self.accounts._users.delete_item(Key={'user_id':'recipient'})
        self.assertEqual(self.decide(row,'decline')[0],200)
        self.assertEqual(self.change('editor')[1]['code'],'RECIPIENT_UNAVAILABLE')

    def test_filtered_pagination_cursor_and_owner_access(self):
        self.viewer()
        row=self.create()[1]['request']
        self.decide(row,'decline')
        direct=self.sharing.direct_access()
        original=self.table.query
        with mock.patch.object(self.table,'query',return_value={'Items':[], 'LastEvaluatedKey':{'entity_id':row['request_id'],'group_id':'cp-1'}}):
            page=direct.pending('owner','cp-1')
        self.assertEqual(page['requests'],[])
        self.assertTrue(page['next_cursor'])
        self.assertEqual(self.request('GET','/v1/cloud-projects/groups/cp-1/requests',actor='recipient')[0],403)
        self.assertEqual(self.request('GET','/v1/cloud-projects/groups/cp-1/requests/me',actor='owner')[1]['request'],None)
        direct.pending('owner','cp-1',cursor=page['next_cursor'])
        with self.assertRaises(Exception):direct.pending('owner','cp-1',cursor=page['next_cursor']+'x')

    def test_lost_successful_response_recovers_receipt_and_later_request_is_untouched(self):
        self.viewer();old=self.version();direct=self.sharing.direct_access()
        client=direct.client;write=client.transact_write_items;once=[True]
        def lost(**kwargs):
            result=write(**kwargs)
            if once[0]:
                once[0]=False
                raise self.module.BotoCoreError()
            return result
        with mock.patch.object(client,'transact_write_items',side_effect=lost):
            result=self.change('editor',expected=old)
        self.assertEqual(result[0],200)
        self.change('viewer','down')
        row=self.create()[1]['request']
        self.assertEqual(self.change('editor',expected=old)[1],result[1])
        self.assertEqual(self.request('GET','/v1/cloud-projects/groups/cp-1/requests/me',actor='recipient')[1]['request']['request_cycle_id'],row['request_cycle_id'])

    def test_session_deletion_and_source_deletion_race_cannot_change_access(self):
        self.viewer();row=self.create()[1]['request']
        self.accounts._auth_sessions.delete_item(Key={'session_id':'owner'})
        self.assertEqual(self.decide(row)[0],401)
        self.accounts._auth_sessions.put_item(Item={'session_id':'owner','user_id':'owner'})
        self.table.delete_item(Key={'entity_id':'cloud_project#cp-1'})
        self.assertEqual(self.decide(row)[1]['code'],'PROJECT_UNAVAILABLE')
        self.assertEqual(self.repo.get_cloud_project_group_grant('cp-1','recipient')['role'],'viewer')

    def test_approved_self_status_is_closed_after_downgrade_and_retry_cannot_resolve_new_request(self):
        self.viewer();row=self.create()[1]['request'];approved=self.decide(row)[1]
        self.change('viewer','down')
        self.assertEqual(self.request('GET','/v1/cloud-projects/groups/cp-1/requests/me',actor='recipient')[1]['request']['status'],'closed')
        later=self.create('next-cycle')[1]['request'];self.assertEqual(self.decide(row)[1],approved)
        self.assertEqual(self.request('GET','/v1/cloud-projects/groups/cp-1/requests/me',actor='recipient')[1]['request']['request_cycle_id'],later['request_cycle_id'])

    def test_protected_artifact_preserves_requests_receipts_email_and_pending_owner_reservation(self):
        import os,sys,subprocess,tarfile,tempfile,hashlib
        from pathlib import Path
        archive=Path(os.environ.get('CLOUD_DIRECT_ACCESS_ROLLBACK_ARCHIVE',''))
        self.assertTrue(archive.is_file(),'Set the tested direct-access rollback archive')
        self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(),'5ceefb4f610e18dd6062af242a783a9a989efcc66ff4b11644dc7d2e6b9beaf8')
        self.viewer();row=self.create()[1]['request'];approved=self.decide(row)[1]
        api=self.editor_upload('pending-save')
        version=self.version();down=self.change('viewer','down-for-rollback',version)[1]
        current=self.create('new-pending-cycle')[1]['request']
        event=next(r for r in self.table.scan(ConsistentRead=True)['Items'] if r.get('event_type')=='project_edit_request_approved')
        event.update(status='accepted',provider_message_id='retained-acceptance');self.table.put_item(Item=event)
        before={r['entity_id']:r for r in self.table.scan(ConsistentRead=True)['Items']}
        script='''
import os,json,boto3
from common import config
from common.collaboration_repository import CollaborationRepository
from common.repository import BillingRepository
from common.cloud_project_sharing import CloudProjectSharing
from common.cloud_project_email import CloudProjectEmailDelivery
resource=boto3.resource('dynamodb',endpoint_url=os.environ['REPLAY_ENDPOINT'],region_name='us-east-1',aws_access_key_id='localtest',aws_secret_access_key='localtest')
repo=CollaborationRepository.__new__(CollaborationRepository);repo._table=resource.Table(os.environ['REPLAY_TABLE'])
accounts=BillingRepository.__new__(BillingRepository)
for field,name in json.loads(os.environ['REPLAY_ACCOUNTS']).items():setattr(accounts,field,resource.Table(name))
sharing=CloudProjectSharing(repo,accounts);direct=sharing.direct_access()
assert direct.mine('recipient','cp-1')['request']['request_cycle_id']==os.environ['CURRENT_CYCLE']
assert direct.decide('owner','owner','cp-1',os.environ['OLD_REQUEST'],{'operation_id':'decision-1','decision':'approve','expected_request_version':os.environ['OLD_REQUEST_VERSION']})['outcome']=='approved'
assert direct.change_role('owner','owner','cp-1','recipient',{'operation_id':'down-for-rollback','role':'viewer','expected_grant_version':os.environ['OLD_GRANT_VERSION']})['outcome']=='changed'
assert direct.mine('recipient','cp-1')['request']['request_cycle_id']==os.environ['CURRENT_CYCLE']
assert repo.get_cloud_project_group_grant('cp-1','recipient')['role']=='viewer'
def forbidden(payload):raise AssertionError('An accepted email must not send again')
assert CloudProjectEmailDelivery(repo,accounts,forbidden).process(os.environ['ACCEPTED_EVENT'])=='ignored'
config.CLOUD_PROJECT_SHARING_ENABLED=False;config.CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED=False
from handlers import api_cloud_project_sharing as handler
from common import auth
from common import app_auth_tokens
app_auth_tokens.load_app_auth_secret=lambda:'isolated-direct-access-replay-signing-secret'
mint_token=app_auth_tokens.mint_token
handler.repo=repo;handler.accounts=accounts;handler.rate_limiter=None;auth._repo=accounts
event={'httpMethod':'GET','path':'/v1/cloud-projects/groups/cp-1/requests/me','headers':{'Authorization':'Bearer '+mint_token({'sub':'recipient','sid':'recipient'})}}
assert handler.handler(event,None)['statusCode']==503
config.CLOUD_PROJECT_SHARING_ENABLED=True
response=handler.handler(event,None)
assert response['statusCode']==200 and json.loads(response['body'])['request']['status']=='pending'
print(json.dumps({'retained_request':True,'historical_receipts':True,'accepted_event_not_resent':True,'role_preserved':True}))
'''
        with tempfile.TemporaryDirectory(prefix='direct-access-protected-replay-') as root:
            with tarfile.open(archive) as tar:tar.extractall(root,filter='data')
            env={**os.environ,'PYTHONPATH':str(Path(root)/'src'),'PYTHONDONTWRITEBYTECODE':'1',
                'REPLAY_ENDPOINT':integration.ENDPOINT,'REPLAY_TABLE':self.table.name,
                'REPLAY_ACCOUNTS':json.dumps({f:getattr(self.accounts,f).name for f in ('_users','_auth_accounts','_auth_sessions','_username_claims')}),
                'CURRENT_CYCLE':current['request_cycle_id'],'OLD_REQUEST':row['request_id'],'OLD_REQUEST_VERSION':row['request_version'],
                'OLD_GRANT_VERSION':version,'ACCEPTED_EVENT':event['entity_id'],'AWS_EC2_METADATA_DISABLED':'true'}
            result=subprocess.run([sys.executable,'-c',script],cwd=root,env=env,capture_output=True,text=True,timeout=30)
            self.assertEqual(result.returncode,0,result.stderr);self.assertTrue(json.loads(result.stdout)['role_preserved'])
        self.assertEqual({r['entity_id']:r for r in self.table.scan(ConsistentRead=True)['Items']},before)
        self.assertGreater(before['cloud_project_quota#owner']['reserved_bytes'],0)
        api.abort('cp-1','pending-save')
        self.assertEqual(self.read('cloud_project_quota#owner')['reserved_bytes'],0)
