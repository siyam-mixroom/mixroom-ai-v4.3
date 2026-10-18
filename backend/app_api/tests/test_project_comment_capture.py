import copy
import gzip
import importlib
import json
import unittest
from types import SimpleNamespace
from unittest import mock
from uuid import uuid4

from support import decode_json_response

capture = importlib.import_module('src.common.project_comment_capture')
privacy = importlib.import_module('src.common.comment_capture_privacy')
storage = importlib.import_module('src.common.project_telemetry_repository')
api = importlib.import_module('src.handlers.api_project_telemetry')


def event(**changes):
    return {'schema_version': 1, 'event_id': str(uuid4()), 'event_type': 'created',
            'occurred_at': '2026-10-17T10:00:00Z', 'document_id': 'discussion', 'thread_id': 'thread',
            'thread_version': 0, 'message_id': 'message', 'message_version': 0,
            'own_source': True, 'source_provenance': 'local', 'original_text': '한국어 English 日本語 🎵',
            'anchor': {'type': 'timeline', 'timeUs': 1000},
            'creation_context': {'timeUs': 1000, 'tempo': 120, 'meterNumerator': 4,
                                 'meterDenominator': 4, 'musicDigest': 'original', 'facts': {}}, **changes}


def body(value=None):
    return {'schema_version': 1, 'capture_consent': True, 'event': value or event()}


class CaptureContractTests(unittest.TestCase):
    def test_local_cloud_queued_and_ai_joins_are_bounded_and_distinct(self):
        for kind in capture.EVENT_TYPES:
            value = event(event_type=kind, operation_id=str(uuid4()), suggestion_request_id=str(uuid4()),
                          planning_request_id=str(uuid4()), application_id=str(uuid4()), transaction_id='undo_123')
            if kind not in {'created', 'edited', 'replied'}:
                value.pop('original_text')
            self.assertEqual(capture.validate_capture(body(value)), value)

    def test_foreign_and_imported_text_never_enter_capture(self):
        for value in [event(own_source=False), event(source_provenance='imported')]:
            with self.assertRaises(ValueError): capture.validate_capture(body(value))
        value = event(own_source=False, source_provenance='imported')
        value.pop('original_text')
        self.assertEqual(capture.validate_capture(body(value)), value)

    def test_rejects_unknown_private_overrides_and_sensitive_nested_values(self):
        for field in ['root_text', 'suggestion_text', 'avatarUrl', 'credentials', 'draft', 'actor_id']:
            value = event(**{field: 'secret'})
            with self.assertRaises(ValueError): capture.validate_capture(body(value))
        for text in ['Bearer secret', '/Users/alice/project.wav', 'person@example.com', 'a' * 4001]:
            with self.assertRaises(ValueError): capture.validate_capture(body(event(original_text=text)))
        for change in [{'schema_version': 2}, {'capture_consent': False}, {'event': []}]:
            with self.assertRaises(ValueError): capture.validate_capture({**body(), **change})
        value = event()
        value['creation_context']['facts'] = {'original_text': 'foreign'}
        with self.assertRaises(ValueError): capture.validate_capture(body(value))

    def test_recursive_broad_telemetry_redaction_preserves_music(self):
        value = {'tracks': [{'gain': .5, 'nested': {'projectComments': {'threads': ['foreign']},
                  'translations': ['private'], 'comment_assistance': {'text': 'private'}}}],
                 'project_comments': {'originalText': 'foreign'}, 'assistantChat': ['ordinary chat']}
        safe = privacy.redact_comment_capture_data(value)
        self.assertEqual(safe, {'tracks': [{'gain': .5, 'nested': {}}], 'assistantChat': ['ordinary chat']})
        self.assertEqual(value['tracks'][0]['nested']['translations'], ['private'])


class CaptureHandlerTests(unittest.TestCase):
    def setUp(self):
        self.repo = mock.Mock(is_configured=True)
        self.repo.store_comment_event.return_value = True
        self.users = mock.Mock()
        self.users.get_user_profile.return_value = {'user_id': 'owner', 'telemetry_enabled': True, 'comment_training_enabled': True}
        for patch in [mock.patch.object(api, 'repo', self.repo), mock.patch.object(api, 'user_repo', self.users),
                      mock.patch.object(api, 'extract_claims_from_event', return_value={'sub': 'owner'}),
                      mock.patch.object(api.rate_limiter, 'enforce', return_value=SimpleNamespace(allowed=True))]:
            patch.start(); self.addCleanup(patch.stop)

    def call(self, value=None):
        response = api.handler({'rawPath': '/v1/telemetry/comment-events', 'httpMethod': 'POST',
                                'body': json.dumps(body(value))}, None)
        return response['statusCode'], decode_json_response(response)

    def test_authoritative_caller_and_current_server_preference(self):
        value = event()
        status, result = self.call(value)
        self.assertEqual(status, 202); self.assertTrue(result['accepted'])
        self.repo.store_comment_event.assert_called_once_with(user_id='owner', event=value)
        self.users.get_user_profile.assert_called_with('owner', consistent_read=True)
        self.repo.reset_mock()
        self.users.get_user_profile.return_value['telemetry_enabled'] = False
        self.assertTrue(self.call(value)[1]['discarded'])
        self.repo.store_comment_event.assert_not_called()

    def test_authentication_validation_storage_failure_and_identity_collision(self):
        with mock.patch.object(api, 'extract_claims_from_event', return_value={}):
            self.assertEqual(self.call()[0], 401)
        self.assertEqual(self.call(event(own_source=False))[0], 400)
        self.repo.store_comment_event.side_effect = RuntimeError('storage offline')
        self.assertEqual(self.call()[0], 503)
        self.repo.store_comment_event.side_effect = ValueError('collision')
        self.assertEqual(self.call()[0], 409)


class _S3Error(Exception):
    def __init__(self, code): self.response = {'Error': {'Code': code}}


class _S3:
    def __init__(self): self.objects = {}; self.after_put = None
    def head_object(self, Bucket, Key):
        if Key not in self.objects: raise _S3Error('404')
        return self.objects[Key]
    def put_object(self, Bucket, Key, **value):
        if value.get('IfNoneMatch') == '*' and Key in self.objects: raise _S3Error('PreconditionFailed')
        self.objects[Key] = value
        if self.after_put: self.after_put(Key)
    def delete_object(self, Bucket, Key): self.objects.pop(Key, None)
    def get_paginator(self, name):
        source = self
        class P:
            def paginate(self, Bucket, Prefix):
                yield {'Contents': [{'Key': k} for k in list(source.objects) if k.startswith(Prefix)]}
        return P()
    def delete_objects(self, Bucket, Delete):
        for obj in Delete['Objects']: self.objects.pop(obj['Key'], None)
        return {}


class CaptureRepositoryTests(unittest.TestCase):
    def setUp(self):
        self.repo = storage.ProjectTelemetryRepository()
        self.repo._bucket = 'fixture'; self.repo._s3 = _S3()

    def test_lost_ack_is_idempotent_and_never_overwrites_other_authors(self):
        value = event()
        self.assertTrue(self.repo.store_comment_event(user_id='one', event=value))
        original = copy.deepcopy(self.repo._s3.objects)
        self.assertTrue(self.repo.store_comment_event(user_id='one', event=value))
        self.assertEqual(self.repo._s3.objects, original)
        self.assertTrue(self.repo.store_comment_event(user_id='two', event=value))
        self.assertEqual(len(self.repo._s3.objects), 2)
        changed = {**value, 'original_text': 'Changed'}
        with self.assertRaises(ValueError): self.repo.store_comment_event(user_id='one', event=changed)
        saved = json.loads(gzip.decompress(next(iter(original.values()))['Body']))
        self.assertIn('ingested_at', saved); self.assertEqual(saved['event']['occurred_at'], value['occurred_at'])
        self.assertEqual(saved['provenance_authority'], 'client_reported')

    def test_account_deletion_fences_in_flight_and_later_delivery(self):
        value = event()
        self.repo.store_comment_event(user_id='one', event=value)
        self.repo.store_comment_event(user_id='two', event=value)
        self.repo.delete_comment_events('one')
        self.assertFalse(self.repo.store_comment_event(user_id='one', event=event()))
        self.assertEqual(len(self.repo._s3.objects), 2)  # one empty fence + other author's event
        self.repo._s3.after_put = lambda key: self.repo._s3.objects.update({self.repo._comment_prefix('three') + 'deleted': {'Body': b''}})
        self.assertFalse(self.repo.store_comment_event(user_id='three', event=event()))
        self.assertFalse(any(k.endswith('.json.gz') for k in self.repo._s3.objects if k.startswith(self.repo._comment_prefix('three'))))

class CommentTrainingConsentTests(unittest.TestCase):
    def test_profile_consent_defaults_off_is_boolean_and_survives_legacy_updates(self):
        users = importlib.import_module('src.common.users')
        initial = users.build_user_profile_from_claims({'sub': 'owner', 'email': 'owner@example.com'})
        self.assertFalse(initial['comment_training_enabled'])
        enabled = users.apply_user_profile_patch(initial, {'comment_training_enabled': True})
        self.assertTrue(enabled['comment_training_enabled'])
        self.assertEqual(enabled['comment_training_consent_version'], 1)
        self.assertTrue(enabled['comment_training_consent_at'])
        legacy = users.build_user_profile_from_claims({'sub': 'owner'}, existing=enabled)
        self.assertTrue(legacy['comment_training_enabled'])
        self.assertEqual(legacy['comment_training_consent_at'], enabled['comment_training_consent_at'])
        for invalid in ('true', 1, None):
            with self.assertRaises(ValueError): users.apply_user_profile_patch(enabled, {'comment_training_enabled': invalid})

    def test_current_server_opt_in_is_required_even_with_client_consent(self):
        value = event()
        for profile in [{'user_id': 'owner'}, {'user_id': 'owner', 'comment_training_enabled': False},
                        {'user_id': 'wrong', 'comment_training_enabled': True}]:
            with mock.patch.object(api, 'repo', mock.Mock(is_configured=True)) as repository, \
                 mock.patch.object(api, 'user_repo') as accounts, \
                 mock.patch.object(api, 'extract_claims_from_event', return_value={'sub': 'owner'}), \
                 mock.patch.object(api.rate_limiter, 'enforce', return_value=SimpleNamespace(allowed=True)):
                accounts.get_user_profile.return_value = profile
                response = api.handler({'rawPath': '/v1/telemetry/comment-events', 'httpMethod': 'POST', 'body': json.dumps(body(value))}, None)
                self.assertTrue(decode_json_response(response)['discarded'])
                repository.store_comment_event.assert_not_called()
