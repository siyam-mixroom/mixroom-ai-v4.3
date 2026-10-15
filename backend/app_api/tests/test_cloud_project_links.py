"""Link lifecycle and authorization; transaction expressions also run on Local."""
import copy
import json
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

from test_cloud_project_sharing import SharingFixture
from src.common import cloud_project_links as module
from src.common.cloud_project_downloads import DownloadError
from src.common.cloud_project_destinations import share_landing


class LinkFixture(SharingFixture):
    def setUp(self):
        super().setUp()
        self.client.transact_get_items = self.table.transact_get_items
        self.links = self.sharing.links()
        def query(**args):
            prefix = (args.get('ExpressionAttributeValues') or {}).get(':prefix')
            if prefix:
                return {'Items':[{'entity_id':r['entity_id'],'group_id':r['group_id']} for r in self.table.items.values()
                    if r['entity_id'].startswith(prefix) and r.get('group_id') == args['ExpressionAttributeValues'].get(':g', args['ExpressionAttributeValues'].get(':group'))]}
            return self.list_candidates(**args)
        self.table.query.side_effect = query
        for name,value in [('CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME','/test/share-key'),
                ('CLOUD_PROJECT_PUBLIC_API_BASE_URL','https://app.test/dev'),
                ('CLOUD_PROJECT_SHARING_ENABLED',True),('CLOUD_PROJECT_INVITATION_LINKS_ENABLED',True)]:
            p=mock.patch.object(module.config,name,value);p.start();self.addCleanup(p.stop)
        p=mock.patch.object(module,'get_parameter_string',return_value='isolated-share-key-with-at-least-32-bytes');p.start();self.addCleanup(p.stop)

    def change(self,operation='link-one',mode='anyone',enabled=True,version=None):
        return self.links.change('owner','owner-session','cp-1',{'operation_id':operation,
            'expected_link_version':version or self.links.settings('owner','cp-1')['link_version'],
            'general_access':mode,'enabled':enabled})

    def token(self):
        return module.token_for(self.table.items['cloud_project_group#cp-1']['share_link_id'])


class LinkTests(LinkFixture):
    def test_branded_url_is_additive_and_preserves_existing_link_identity(self):
        original = self.change()
        before = copy.deepcopy(self.table.items)
        with mock.patch.object(module.config, 'CLOUD_PROJECT_PUBLIC_LINK_BASE_URL',
                'https://www.mixroom.ai', create=True):
            current = self.links.settings('owner', 'cp-1')
        self.assertEqual(current['share_url'], original['share_url'])
        self.assertEqual(current['branded_share_url'], 'https://www.mixroom.ai/share#' + self.token())
        self.assertEqual(current['link_version'], original['link_version'])
        self.assertEqual(self.table.items, before)
        self.assertNotIn('branded_share_url', self.links.settings('owner', 'cp-1'))

    def test_invalid_branded_origin_never_returns_an_untrusted_link(self):
        self.change()
        for base in ['http://www.mixroom.ai', 'https://user@www.mixroom.ai',
                'https://www.mixroom.ai/path', 'https://www.mixroom.ai?x=1',
                'https://www.mixroom.ai#fragment', 'https://www.mixroom.ai\n']:
            with self.subTest(base=base), mock.patch.object(module.config,
                    'CLOUD_PROJECT_PUBLIC_LINK_BASE_URL', base, create=True):
                self.failure('LINK_NOT_CONFIGURED', lambda: self.links.settings('owner', 'cp-1'))

    def test_exact_member_resolution_honors_current_link_and_direct_precedence(self):
        self.change()
        token = self.token()
        result = self.sharing.resolve('recipient', 'cp-1', 'cp-1', share_token=token)
        self.assertEqual(result['cloud_project']['role'], 'viewer')
        self.objects.get.assert_not_called() if hasattr(self.objects, 'get') else None
        self.change('restrict-resolution', mode='restricted')
        self.failure('ACCESS_DENIED', lambda: self.sharing.resolve('recipient', 'cp-1', 'cp-1', share_token=token))
        self.invite()
        self.change('disable-resolution', mode='restricted', enabled=False)
        self.assertEqual(self.sharing.resolve('recipient', 'cp-1', 'cp-1', share_token=token)['cloud_project']['role'], 'viewer')
        self.links.change('owner', 'owner-session', 'cp-1', {'operation_id': 'reset-exact-resolution',
            'expected_link_version': self.links.settings('owner', 'cp-1')['link_version']}, reset=True)
        self.assertEqual(self.sharing.resolve('recipient', 'cp-1', 'cp-1', share_token=token)['cloud_project']['role'], 'viewer')
        self.failure('ACCESS_DENIED', lambda: self.sharing.resolve('other', 'cp-1', 'cp-1', share_token=token))

    def test_removal_email_is_accurate_while_anyone_link_still_authorizes_view(self):
        from src.common import cloud_project_email as email
        self.change(); self.invite()
        version = self.sharing.access('owner', 'cp-1')['grants'][0]['grant_version']
        source = copy.deepcopy(self.project())
        self.sharing.remove('owner', 'owner-session', 'cp-1', 'recipient',
            {'operation_id': 'remove-with-link', 'expected_grant_version': version})
        current = self.downloads.initialize('recipient', 'cp-1', 'cp-1', share_token=self.token())
        self.assertEqual((current['role'], current['access_source']), ('viewer', 'link'))
        send = mock.Mock(return_value='fixture-accepted-removal')
        event = next(row for row in self.records('cloud_project_email_event') if row['event_type'] == 'project_access_removed')
        with mock.patch.object(email.config, 'CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED', True), \
                mock.patch.object(email.config, 'APP_AUTH_EMAIL_FROM_ADDRESS', 'contact@mixroom.test'):
            delivery = email.CloudProjectEmailDelivery(self.repository, self.accounts, send)
            delivery.client = self.client
            self.assertEqual(delivery.process(event['entity_id']), 'accepted')
            self.assertEqual(delivery.process(event['entity_id']), 'ignored')
        self.assertIn('direct access', send.call_args.args[0]['TextBody'])
        self.assertIn('enabled Anyone link', send.call_args.args[0]['TextBody'])
        self.assertEqual(self.project(), source)
        send.assert_called_once()

    def test_inconsistent_request_provenance_cannot_be_approved_or_emailed(self):
        self.change(mode='restricted')
        row=self.request_access()['request']
        stored=self.table.items[row['request_id']]
        for change in [{'schema_version':1}, {'access_source':'invented'}, {'link_reference':{}}, {'granted_role':'owner'}]:
            malformed={**stored,**change}
            self.failure('REQUEST_STATE_INVALID',lambda:self.sharing.direct_access()._request(malformed))
        malformed={**stored,'link_reference':{}}
        self.assertFalse(self.sharing.direct_access()._captured_grant_valid(malformed,{}))

    def test_direct_access_survives_link_key_failure_but_link_only_fails_closed(self):
        self.change();token=self.token();self.invite()
        with mock.patch.object(module,'get_parameter_string',side_effect=module.BotoCoreError()):
            self.assertEqual(self.downloads.initialize('recipient','cp-1','cp-1',share_token=token)['role'],'viewer')
            self.failure('LINK_UNAVAILABLE',lambda:self.downloads.initialize('other','cp-1','cp-1',share_token=token))

    def test_read_does_not_prepare_or_change_records(self):
        before=copy.deepcopy(self.table.items)
        self.assertFalse(self.links.settings('owner','cp-1')['has_link'])
        self.assertEqual(self.table.items,before)
        self.failure('OWNER_REQUIRED',lambda:self.links.settings('recipient','cp-1'))

    def test_first_link_activates_without_grant_content_or_quota_change(self):
        source,quota=copy.deepcopy(self.project()),copy.deepcopy(self.table.items['cloud_project_quota#owner'])
        self.change();self.assertEqual(self.table.items['cloud_project_group#cp-1']['status'],'active')
        self.assertEqual(self.project(),source);self.assertEqual(self.table.items['cloud_project_quota#owner'],quota)
        self.assertEqual(self.records('cloud_project_grant'),[])
        result=self.links.resolve('recipient',self.token())
        self.assertEqual(result['cloud_project']['role'],'viewer');self.assertFalse(result['cloud_project']['can_write'])
        self.assertEqual(self.sharing.shared('recipient')['cloud_projects'],[])

    def test_restricted_link_has_only_request_state_and_no_download(self):
        self.change(mode='restricted')
        result=self.links.resolve('recipient',self.token())
        self.assertEqual(result['state'],'access_required')
        for field in ['name','document_revision','document_key','document_size_bytes','storage_mode']:
            self.assertNotIn(field,result)
        self.failure('ACCESS_DENIED',lambda:self.downloads.initialize('recipient','cp-1','cp-1',share_token=self.token()))

    def test_identical_retry_and_lost_response_do_not_change_link(self):
        version=self.links.settings('owner','cp-1')['link_version']
        self.client.after=lambda:(_ for _ in ()).throw(module.BotoCoreError())
        result=self.change(version=version)
        self.assertEqual(self.change(version=version),result)
        self.assertEqual(len(self.records('cloud_project_share_link')),1)
        self.failure('OPERATION_ID_CONFLICT',lambda:self.change(mode='restricted',version=version))
        self.assertNotIn(self.token(),json.dumps(list(self.table.items.values())))

    def test_reset_invalidates_link_but_not_direct_grants_and_old_retry(self):
        initial=self.links.settings('owner','cp-1')['link_version']
        old=self.change(version=initial);token=self.token();self.invite()
        reset=self.links.change('owner','owner-session','cp-1',{'operation_id':'reset',
            'expected_link_version':self.links.settings('owner','cp-1')['link_version']},reset=True)
        self.failure('INVALID_LINK',lambda:self.links.resolve('recipient',token))
        self.assertEqual(self.downloads.initialize('recipient','cp-1','cp-1',share_token=token)['role'],'viewer')
        self.assertNotEqual(reset['share_url'],old['share_url'])
        self.assertEqual(self.change(version=initial),old)
        self.assertEqual(self.links.settings('owner','cp-1')['share_url'],reset['share_url'])

    def test_reset_requires_verified_publication_but_restriction_and_disable_do_not(self):
        self.change()
        self.project().pop('document_upload_session_id')
        before = copy.deepcopy(self.table.items)
        self.failure('PUBLICATION_NOT_READY', lambda: self.links.change(
            'owner', 'owner-session', 'cp-1', {
                'operation_id': 'reset-unpublished',
                'expected_link_version': self.links.settings('owner', 'cp-1')['link_version'],
            }, reset=True))
        self.assertEqual(self.table.items, before)
        self.assertEqual(self.change('restrict-unpublished', mode='restricted')['outcome'], 'changed')
        self.assertEqual(self.change('disable-unpublished', mode='restricted', enabled=False)['outcome'], 'changed')
        self.failure('PUBLICATION_NOT_READY', lambda: self.links.change(
            'owner', 'owner-session', 'cp-1', {
                'operation_id': 'reset-disabled-unpublished',
                'expected_link_version': self.links.settings('owner', 'cp-1')['link_version'],
            }, reset=True))

    def test_disable_and_reenable_keep_identity_but_deny_new_requests(self):
        self.change();token=self.token();self.change('disable',mode='restricted',enabled=False)
        self.failure('INVALID_LINK',lambda:self.links.resolve('recipient',token))
        self.failure('ACCESS_DENIED',lambda:self.downloads.initialize('recipient','cp-1','cp-1',share_token=token))
        self.change('enable');self.assertEqual(self.token(),token)
        self.assertEqual(self.links.resolve('recipient',token)['state'],'authorized')

    def test_every_content_request_checks_link_and_keeps_revision_pinned(self):
        self.change();m=self.downloads.initialize('recipient','cp-1','cp-1',share_token=self.token())
        self.assertEqual(m['access_source'],'link')
        self.assertEqual(self.read(m,user='recipient')['status'],200)
        self.change('restrict',mode='restricted')
        for method in ['GET','HEAD']:
            self.failure('ACCESS_DENIED',lambda:self.read(m,user='recipient',method=method))
        self.assertEqual(self.read()['status'],200)

    def test_direct_editor_is_not_downgraded_to_link_viewer(self):
        self.change();self.invite(role='editor')
        self.failure('UNSUPPORTED_ROLE',lambda:self.links.resolve('recipient',self.token()))
        self.assertEqual(self.links.resolve('recipient',self.token(),include_editor=True)['cloud_project']['role'],'editor')

    def test_removal_can_fall_back_only_when_transfer_retained_valid_link(self):
        self.change();self.invite();m=self.downloads.initialize('recipient','cp-1','cp-1',share_token=self.token())
        self.sharing.remove('owner','owner-session','cp-1','recipient',{'operation_id':'remove',
            'expected_grant_version':self.sharing.grant_version(self.repository.get_cloud_project_group_grant('cp-1','recipient'))})
        self.assertEqual(self.read(m,user='recipient')['manifest']['role'],'viewer')
        self.change('restrict',mode='restricted')
        self.failure('ACCESS_DENIED',lambda:self.read(m,user='recipient'))

    def test_malformed_grant_or_database_error_is_not_link_fallback(self):
        self.change();key=self.repository._cloud_project_grant_entity_id('cp-1','recipient')
        self.table.items[key]={'entity_id':key,'role':'editor'}
        self.failure('ACCESS_STATE_INVALID',lambda:self.downloads.initialize('recipient','cp-1','cp-1',share_token=self.token()))
        with mock.patch.object(self.client,'transact_get_items',side_effect=RuntimeError('database')):
            with self.assertRaises(RuntimeError):self.links.resolve('other',self.token())

    def test_preparing_prior_activity_and_stale_settings_rejected(self):
        self.table.items['cloud_project_group#cp-1']['access_version']=1
        self.failure('GROUP_NOT_READY',self.change)
        self.table.items['cloud_project_group#cp-1']['access_version']=0
        old=self.change();self.change('restrict',mode='restricted')
        self.failure('LINK_CHANGED',lambda:self.change('late',version=old['link_version']))

    def test_public_page_is_generic_and_side_effect_free(self):
        self.change();before=copy.deepcopy(self.table.items)
        result=share_landing({'token':self.token()})
        self.assertIn('mixroom://share/',result['body']);self.assertNotIn(self.project()['name'],result['body'])
        self.assertEqual(self.table.items,before);self.assertEqual(result['headers']['Referrer-Policy'],'no-referrer')
        self.failure('INVALID_LINK',lambda:share_landing({'token':self.token(),'extra':'x'}))

    def test_unchanged_settings_no_access_version_increment(self):
        self.change();version=self.table.items['cloud_project_group#cp-1']['access_version']
        self.assertEqual(self.change('same')['outcome'],'unchanged')
        self.assertEqual(self.table.items['cloud_project_group#cp-1']['access_version'],version)

    def test_concurrent_settings_same_version_one_transition(self):
        initial=self.change()['link_version']
        def change(op):
            try:return self.change(op,mode='restricted',version=initial)['outcome']
            except DownloadError as e:return e.code
        with ThreadPoolExecutor(max_workers=2) as pool:outcomes=list(pool.map(change,['one','two']))
        self.assertCountEqual(outcomes,['changed','LINK_CHANGED'])

    def request_access(self,kind='access',operation='request-one'):
        self.accounts._auth_sessions.items['recipient-session']={'session_id':'recipient-session','user_id':'recipient'}
        return self.sharing.direct_access().create_request('recipient','recipient-session','cp-1',
            {'operation_id':operation,'kind':kind},share_token=self.token())

    def decide(self,row,decision='approve',role=None,operation='decision-one'):
        return self.sharing.direct_access().decide('owner','owner-session','cp-1',row['request_id'],
            {'operation_id':operation,'decision':decision,'expected_request_version':row['request_version'],
                **({'role':role} if role else {})})

    def test_no_access_request_approve_defaults_view_and_is_discoverable(self):
        self.change(mode='restricted');r=self.request_access()['request']
        self.assertEqual(r['kind'],'access');self.assertIsNone(self.links.resolve('recipient',self.token()).get('cloud_project'))
        approved=self.decide(r);self.assertEqual(approved['role'],'viewer')
        self.assertEqual(self.decide(r),approved)
        self.assertEqual(self.sharing.shared('recipient')['cloud_projects'][0]['role'],'viewer')
        self.assertEqual(self.sharing.direct_access().mine('recipient','cp-1')['request']['status'],'approved')

    def test_decline_rerequest_and_approval_after_link_reset(self):
        self.change(mode='restricted');r=self.request_access()['request']
        declined=self.decide(r,'decline');self.assertEqual(declined['role'],'none')
        newer=self.request_access(operation='request-two')['request']
        self.links.change('owner','owner-session','cp-1',{'operation_id':'reset',
            'expected_link_version':self.links.settings('owner','cp-1')['link_version']},reset=True)
        self.assertEqual(self.decide(newer,role='editor',operation='approve-two')['role'],'editor')
        self.assertEqual(self.decide(r,'decline'),declined)

    def test_link_viewer_edit_request_creates_direct_editor_only_on_approval(self):
        self.change();r=self.request_access(kind='edit')['request']
        self.assertEqual(self.records('cloud_project_grant'),[])
        self.failure('INVALID_REQUEST',lambda:self.decide(r,role='viewer'))
        self.assertEqual(self.decide(r,role='editor',operation='approve-edit')['role'],'editor')
        self.assertEqual(self.links.resolve('recipient',self.token(),include_editor=True)['cloud_project']['role'],'editor')

    def test_pending_request_no_duplicate_email_and_manual_invite_fulfills(self):
        self.change(mode='restricted');r=self.request_access()['request'];count=len(self.records('cloud_project_email_event'))
        self.assertEqual(self.request_access(operation='duplicate')['request']['request_cycle_id'],r['request_cycle_id'])
        self.assertEqual(len(self.records('cloud_project_email_event')),count)
        self.invite()
        self.assertEqual(self.sharing.direct_access().mine('recipient','cp-1')['request']['status'],'fulfilled')
        self.failure('REQUEST_CHANGED',lambda:self.decide(r))

    def test_reset_stops_new_request_but_does_not_close_existing_request(self):
        self.change(mode='restricted');token=self.token();r=self.request_access()['request']
        self.links.change('owner','owner-session','cp-1',{'operation_id':'reset',
            'expected_link_version':self.links.settings('owner','cp-1')['link_version']},reset=True)
        self.assertEqual(self.sharing.direct_access().pending('owner','cp-1')['requests'][0]['request_id'],r['request_id'])
        self.failure('INVALID_LINK',lambda:self.sharing.direct_access().create_request('recipient','recipient-session','cp-1',
            {'operation_id':'stale-new','kind':'access'},share_token=token))

from test_cloud_project_email import EmailFixture

class LinkEmailTests(EmailFixture):
    def setUp(self):
        super().setUp()
        self.direct = self.sharing.direct_access()
        self.accounts._auth_sessions.items['recipient-session']={'session_id':'recipient-session','user_id':'recipient'}
        for name,value in [('CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME','/test/share-key'),
                ('CLOUD_PROJECT_SHARING_ENABLED',True),('CLOUD_PROJECT_INVITATION_LINKS_ENABLED',True)]:
            p=mock.patch.object(module.config,name,value);p.start();self.addCleanup(p.stop)
        p=mock.patch.object(module,'get_parameter_string',return_value='isolated-share-key-with-at-least-32-bytes');p.start();self.addCleanup(p.stop)
        self.remove()
        links=self.sharing.links()
        links.change('owner','owner-session','cp-1',{'operation_id':'link',
            'expected_link_version':links.settings('owner','cp-1')['link_version'],
            'general_access':'restricted','enabled':True})
        self.share_token=module.token_for(self.table.items['cloud_project_group#cp-1']['share_link_id'])

    def linked_request(self):
        return self.direct.create_request('recipient','recipient-session','cp-1',{'operation_id':'access-request','kind':'access'},
            share_token=self.share_token)['request']

    def test_access_request_and_view_approval_email(self):
        row=self.linked_request()
        self.assertEqual(self.process('project_access_request'),'accepted')
        self.assertIn('requested access',self.send.call_args.args[0]['TextBody'])
        result=self.direct.decide('owner','owner-session','cp-1',row['request_id'],{'operation_id':'approve-access',
            'expected_request_version':row['request_version'],'decision':'approve'})
        self.assertEqual(result['role'],'viewer')
        self.assertEqual(self.process('project_access_request_approved'),'accepted')
        self.assertIn('View access',self.send.call_args.args[0]['TextBody'])
        self.assertEqual(self.process('project_access_request_approved'),'ignored')

    def test_decline_email_does_not_reveal_private_project_title(self):
        row=self.linked_request()
        self.direct.decide('owner','owner-session','cp-1',row['request_id'],{'operation_id':'decline-access',
            'expected_request_version':row['request_version'],'decision':'decline'})
        self.assertEqual(self.process('project_access_request'),'skipped')
        self.assertEqual(self.process('project_access_request_declined'),'accepted')
        self.assertNotIn(self.project()['name'],self.send.call_args.args[0]['TextBody'])

    # Inherited direct-Viewer email scenarios are exercised in their original class.
