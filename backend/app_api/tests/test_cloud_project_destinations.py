import copy
import importlib
import json
from unittest import mock

from test_cloud_project_sharing import SharingFixture
from src.common import cloud_project_destinations as destinations
from src.common.cloud_project_sharing import DownloadError


class DestinationTests(SharingFixture):
    def test_branded_group_and_member_destinations_preserve_encoded_identity(self):
        base = 'https://www.mixroom.ai'
        self.assertEqual(destinations.https_destination('https://api.test/prod', 'group:a',
            public_base=base), base + '/projects/group%3Aa')
        self.assertEqual(destinations.https_destination('https://api.test/prod', 'group:a',
            'project b', public_base=base), base + '/projects/group%3Aa/members/project%20b')
        for invalid in ['http://www.mixroom.ai', 'https://user@www.mixroom.ai',
                'https://www.mixroom.ai/path', 'https://www.mixroom.ai?x=1']:
            with self.subTest(base=invalid), self.assertRaises(ValueError):
                destinations.https_destination('https://api.test/prod', 'g', public_base=invalid)

    def test_links_encode_identifiers_and_preserve_stage(self):
        self.assertEqual(destinations.app_destination("group:a", "project b"),
            "mixroom://projects/group%3Aa/members/project%20b")
        self.assertEqual(destinations.https_destination("https://api.test/prod/", "group:a", "project b"),
            "https://api.test/prod/v1/cloud-projects/open?group_id=group%3Aa&project_id=project+b")

    def test_bad_identifiers_and_origins_fail(self):
        for value in (None, "", " x", "x/y", "x\\y", "x?y", "x#y", "x\n", "x" * 257):
            with self.assertRaises(DownloadError):
                destinations.app_destination(value, "p")
        for base in ("", "http://api.test", "https://u:p@api.test", "https://api.test?x", "https://api.test/#x"):
            with self.assertRaises(ValueError):
                destinations.https_destination(base, "g", "p")

    def test_landing_is_generic_escaped_and_has_no_automatic_launch(self):
        response = destinations.landing({"group_id": "<&", "project_id": "p"})
        self.assertEqual(response["statusCode"], 200)
        self.assertIn("mixroom://projects/%3C%26/members/p", response["body"])
        self.assertIn("Open in Mixroom", response["body"])
        self.assertIn("Get Mixroom", response["body"])
        self.assertNotIn("<script", response["body"])
        self.assertNotIn("refresh", response["body"])
        self.assertEqual(response["headers"]["Referrer-Policy"], "no-referrer")
        group = destinations.landing({"group_id": "g"})
        self.assertIn('href="mixroom://projects/g"', group["body"])
        self.assertEqual(destinations.https_destination("https://api.test/prod", "g"),
            "https://api.test/prod/v1/cloud-projects/open?group_id=g")
        for query in ({}, {"group_id": "g", "project_id": "p", "token": "x"}):
            with self.assertRaises(DownloadError): destinations.landing(query)

    def test_exact_resolution_owner_viewer_and_revocation(self):
        before = copy.deepcopy(self.project())
        self.assertEqual(self.sharing.resolve("owner", "cp-1", "cp-1")["cloud_project"]["role"], "owner")
        self.invite()
        project = self.sharing.resolve("recipient", "cp-1", "cp-1")["cloud_project"]
        self.assertEqual(project["role"], "viewer")
        self.assertEqual(project["owner_profile"]["user_id"], "owner")
        self.assertEqual(self.project(), before)
        for private in ("document_key", "document_bucket", "transfer_token", "download_url"):
            self.assertNotIn(private, json.dumps(project))
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", None)
        self.failure("ACCESS_DENIED", lambda: self.sharing.resolve("recipient", "cp-1", "cp-1"))

    def test_editor_no_access_and_wrong_member_fail_closed(self):
        self.invite()
        self.repository.set_cloud_project_group_grant("owner", "cp-1", "recipient", "editor")
        self.failure("UNSUPPORTED_ROLE", lambda: self.sharing.resolve("recipient", "cp-1", "cp-1"))
        self.failure("ACCESS_DENIED", lambda: self.sharing.resolve("other", "cp-1", "cp-1"))
        with self.assertRaises(DownloadError): self.sharing.resolve("owner", "cp-1", "other")

    def test_public_landing_never_authenticates_or_reads_database(self):
        handler = importlib.import_module("src.handlers.api_cloud_project_sharing")
        with mock.patch.object(handler.config, "CLOUD_PROJECT_SHARING_ENABLED", True), \
             mock.patch.object(handler.config, "CLOUD_PROJECT_INVITATION_LINKS_ENABLED", True), \
             mock.patch.object(handler, "verify_app_bearer", side_effect=AssertionError("No auth")), \
             mock.patch.object(handler, "CloudProjectSharing", side_effect=AssertionError("No lookup")):
            event = {"httpMethod": "GET", "path": "/v1/cloud-projects/open",
                "queryStringParameters": {"group_id": "g", "project_id": "p"}}
            self.assertEqual(handler.handler(event, None)["statusCode"], 200)
        with mock.patch.object(handler.config, "CLOUD_PROJECT_SHARING_ENABLED", True), \
             mock.patch.object(handler.config, "CLOUD_PROJECT_INVITATION_LINKS_ENABLED", False):
            self.assertEqual(handler.handler(event, None)["statusCode"], 503)

    def test_editor_resolution_is_opt_in_and_does_not_change_discovery(self):
        self.invite()
        self.repository.set_cloud_project_group_grant('owner', 'cp-1', 'recipient', 'editor')
        before = copy.deepcopy(self.project())
        row = self.sharing.resolve('recipient', 'cp-1', 'cp-1', include_editor=True)['cloud_project']
        self.assertEqual(row['role'], 'editor')
        self.assertFalse(row['can_write'])
        self.assertEqual(self.sharing.shared('recipient')['cloud_projects'], [])
        self.failure('UNSUPPORTED_ROLE', lambda: self.sharing.resolve('recipient', 'cp-1', 'cp-1'))
        self.failure('ACCESS_DENIED', lambda: self.sharing.resolve('other', 'cp-1', 'cp-1', include_editor=True))
        self.assertEqual(self.project(), before)

    def test_resolution_handler_rejects_invalid_or_duplicate_editor_query(self):
        handler = importlib.import_module('src.handlers.api_cloud_project_sharing')
        with mock.patch.object(handler.config, 'CLOUD_PROJECT_SHARING_ENABLED', True), \
             mock.patch.object(handler.config, 'CLOUD_PROJECT_INVITATION_LINKS_ENABLED', True), \
             mock.patch.object(handler, 'verify_app_bearer', return_value={'sub':'recipient','sid':'session'}), \
             mock.patch.object(handler, 'CloudProjectSharing') as factory:
            event = {'httpMethod':'GET','path':'/v1/cloud-projects/groups/cp-1/members/cp-1'}
            for query,multi in [({'include_editor':'yes'},{}), ({'unknown':'true'},{}),
                    ({'include_editor':'true'},{'include_editor':['true','true']}),
                    ({'include_editor':'true'},{'include_editor':['false']}),
                    ({'include_editor':[]},{}), ({'include_editor':True},{}),
                    ({'include_editor':'true'},{'include_editor':None})]:
                response=handler.handler({**event,'queryStringParameters':query,'multiValueQueryStringParameters':multi},None)
                self.assertEqual(response['statusCode'],400)
            for raw in ['include_editor=true&include_editor=false','include_editor=', 'include_editor=yes', 'unknown=true']:
                response=handler.handler({**event,'rawQueryString':raw},None)
                self.assertEqual(response['statusCode'],400)
            factory.return_value.resolve.assert_not_called()
            factory.return_value.resolve.return_value={'cloud_project':{}}
            response=handler.handler({**event,'queryStringParameters':{'include_editor':'true'}},None)
            self.assertEqual(response['statusCode'],200)
            factory.return_value.resolve.assert_called_once_with('recipient','cp-1','cp-1',include_editor=True,share_token=None)
            factory.return_value.resolve.reset_mock()
            response=handler.handler({**event,'headers':{'X-Mixroom-Share-Token':'test-link'}},None)
            self.assertEqual(response['statusCode'],200)
            factory.return_value.resolve.assert_called_once_with('recipient','cp-1','cp-1',include_editor=False,share_token='test-link')


    def test_localized_handoff_negotiates_browser_language_without_lookups(self):
        for header, expected in [('ja-JP,ko;q=0.8,en;q=0.5','ja'),
                ('fr,ko-KR;q=0.9,ja;q=0.2','ko'), ('ko;q=0,en;q=0.5','en'),
                ('ja;q=bad,en;q=0.5','en'), ('fr','en')]:
            self.assertEqual(destinations.accepted_language(header), expected)
            response = destinations.landing({'group_id':'g'}, expected)
            self.assertIn('lang="' + expected + '"', response['body'])
            self.assertEqual(response['headers']['Content-Language'], expected)
            self.assertEqual(response['headers']['Vary'], 'Accept-Language')
            if expected != 'en':
                self.assertNotIn('Sign in to the Mixroom account', response['body'])
        handler = importlib.import_module('src.handlers.api_cloud_project_sharing')
        with mock.patch.object(handler.config, 'CLOUD_PROJECT_SHARING_ENABLED', False):
            response = handler.handler({'httpMethod':'GET','path':'/v1/cloud-projects/open',
                'headers':{'Accept-Language':'ja-JP'}}, None)
            self.assertEqual(response['statusCode'], 503)
            self.assertIn('有効', json.loads(response['body'])['error'])
            self.assertEqual(json.loads(response['body'])['code'], 'SHARING_DISABLED')
