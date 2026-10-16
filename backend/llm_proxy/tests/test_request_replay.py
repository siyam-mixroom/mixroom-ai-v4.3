import copy
import json
from pathlib import Path
import sys
import threading
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
from common.request_replay import RequestReplay


class ConditionalFailure(Exception):
    response = {'Error': {'Code': 'ConditionalCheckFailedException'}}


class Table:
    def __init__(self):
        self.items = {}
        self.lock = threading.Lock()

    def put_item(self, Item, **kwargs):
        with self.lock:
            if Item['mapping_key'] in self.items:
                raise ConditionalFailure()
            self.items[Item['mapping_key']] = copy.deepcopy(Item)

    def get_item(self, Key, **kwargs):
        return {'Item': copy.deepcopy(self.items.get(Key['mapping_key']))}

    def update_item(self, Key, ExpressionAttributeValues, **kwargs):
        with self.lock:
            item = self.items[Key['mapping_key']]
            values = ExpressionAttributeValues
            if item['owner'] != values[':owner'] or item['state'] != 'pending':
                raise ConditionalFailure()
            item.update(state='complete', response_json=values[':response'])


class ReplayTests(unittest.TestCase):
    def setUp(self):
        self.table = Table()

    def claim(self, **overrides):
        return RequestReplay.claim(self.table, **{
            'user_id': 'alice', 'project_id': 'project', 'request_id': 'logical-request',
            'body': {'original_request': 'create a clip'}, 'now': 100, **overrides})

    def test_concurrent_duplicates_admit_exactly_one_provider_and_reservation(self):
        admitted = []
        threads = [threading.Thread(target=lambda: admitted.append(self.claim())) for _ in range(12)]
        for thread in threads: thread.start()
        for thread in threads: thread.join()
        self.assertEqual(sum(claim is not None for claim, _ in admitted), 1)
        self.assertEqual(sum(response is not None and response['statusCode'] == 202 for _, response in admitted), 11)

    def test_lost_response_returns_identical_response_without_readmission(self):
        claim, _ = self.claim()
        response = {'statusCode': 200, 'headers': {}, 'body': json.dumps({'plan': {'commands': []}, 'prompt_rate_limit': {'used': 1}})}
        claim.complete(response)
        duplicate, replayed = self.claim(now=700)
        self.assertIsNone(duplicate)
        self.assertEqual(replayed, response)

    def test_payload_mismatch_and_user_project_scope(self):
        self.claim()
        _, response = self.claim(body={'original_request': 'delete everything'})
        self.assertEqual(response['statusCode'], 409)
        self.assertIsNotNone(self.claim(user_id='bob')[0])
        self.assertIsNotNone(self.claim(project_id='other')[0])

    def test_ambiguous_expired_execution_never_runs_again(self):
        self.claim()
        duplicate, response = self.claim(now=231)
        self.assertIsNone(duplicate)
        self.assertIn('v3_replay_outcome_unknown', response['body'])
        self.assertEqual(len(self.table.items), 1)

    def test_expired_records_and_missing_storage_fail_closed(self):
        self.claim()
        self.assertIn('v3_replay_expired', self.claim(now=86500)[1]['body'])
        claim, response = RequestReplay.claim(None, user_id='a', project_id='b', request_id='c', body={})
        self.assertIsNone(claim)
        self.assertEqual(response['statusCode'], 503)

    def test_owner_prevents_stale_completion_and_large_responses(self):
        claim, _ = self.claim()
        with self.assertRaises(ValueError): claim.complete({'body': 'x' * 350_001})
        claim.complete({'statusCode': 500, 'body': 'failed'})
        with self.assertRaises(ConditionalFailure): claim.complete({'statusCode': 200})


if __name__ == '__main__':
    unittest.main()
