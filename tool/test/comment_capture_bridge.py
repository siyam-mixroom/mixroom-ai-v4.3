"""Loopback acceptance of the real capture handler and object repository.

Synthetic auth/account preference and an in-memory conditional S3 fixture. No AWS
requests, deployed account data, or durable object storage are used.
"""
import gzip
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import sys
from types import SimpleNamespace


def main():
    os.environ.update(AWS_DEFAULT_REGION='us-east-1', AWS_ACCESS_KEY_ID='synthetic',
        AWS_SECRET_ACCESS_KEY='synthetic', AWS_EC2_METADATA_DISABLED='true',
        TELEMETRY_PROJECT_SNAPSHOTS_BUCKET='', AUTH_ACCOUNTS_TABLE='', AUTH_SESSIONS_TABLE='', AUTH_RATE_LIMITS_TABLE='',
        SENTRY_DSN='', POSTHOG_API_KEY='')
    for key in ['BILLING_EVENTS_TABLE', 'SUBSCRIPTIONS_TABLE', 'ENTITLEMENTS_TABLE', 'USERS_TABLE',
                'CATALOG_MAPPINGS_TABLE', 'CUSTOMER_LINKS_TABLE', 'PURCHASE_TOKENS_TABLE', 'RECONCILIATION_JOBS_TABLE']:
        os.environ[key] = 'unused-fixture'
    os.environ['PROJECTION_QUEUE_URL'] = 'http://127.0.0.1:1/unused'
    repo_root = Path(__file__).resolve().parents[2]
    sys.path.insert(0, str(repo_root / 'backend/app_api/src'))
    from handlers import api_project_telemetry as api
    from common.project_telemetry_repository import ProjectTelemetryRepository
    from botocore.exceptions import ClientError

    class Objects:
        def __init__(self): self.objects = {}
        def head_object(self, Bucket, Key):
            if Key not in self.objects: raise ClientError({'Error': {'Code': '404'}}, 'HeadObject')
            return self.objects[Key]
        def put_object(self, Bucket, Key, **value):
            if value.get('IfNoneMatch') == '*' and Key in self.objects:
                raise ClientError({'Error': {'Code': 'PreconditionFailed'}}, 'PutObject')
            self.objects[Key] = value
        def delete_object(self, Bucket, Key): self.objects.pop(Key, None)

    objects = Objects()
    api.repo = ProjectTelemetryRepository()
    api.repo._bucket, api.repo._s3 = 'isolated-capture-fixture', objects
    state = {'enabled': True, 'requests': 0, 'photo_requests': 0, 'failures': 0, 'failure_codes': []}
    api.user_repo = SimpleNamespace(get_user_profile=lambda *_args, **_kwargs:
        {'user_id': 'owner', 'profile_status': 'active', 'telemetry_enabled': state['enabled'], 'comment_training_enabled': state['enabled']})
    api.rate_limiter = SimpleNamespace(enforce=lambda **_: SimpleNamespace(allowed=True))
    api.extract_claims_from_event = lambda event: {'sub': 'owner'} if (
        event.get('headers', {}).get('Authorization') or event.get('headers', {}).get('authorization')) == 'Bearer owner' else {}

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def respond(self, status, payload):
            data = json.dumps(payload, ensure_ascii=False).encode()
            self.send_response(status); self.send_header('Content-Type', 'application/json; charset=utf-8')
            self.send_header('Content-Length', str(len(data))); self.end_headers(); self.wfile.write(data)
        def do_GET(self):
            if self.path == '/photo.png':
                state['photo_requests'] += 1
                data = (repo_root / 'assets/mixroom_app_icon_square.png').read_bytes()
                self.send_response(200); self.send_header('Content-Type', 'image/png'); self.send_header('Content-Length', str(len(data)))
                self.end_headers(); self.wfile.write(data); return
            if self.path != '/control': return self.respond(404, {})
            events = [json.loads(gzip.decompress(v['Body'])) for k, v in objects.objects.items() if k.endswith('.json.gz')]
            self.respond(200, {**state, 'events': events})
        def do_POST(self):
            raw = self.rfile.read(int(self.headers.get('Content-Length', '0'))).decode()
            if self.path == '/control':
                state.update({k: v for k, v in json.loads(raw).items() if k in {'enabled'}})
                return self.respond(200, {'enabled': state['enabled']})
            if self.path != '/v1/telemetry/comment-events': return self.respond(404, {})
            state['requests'] += 1
            response = api.handler({'rawPath': self.path, 'httpMethod': 'POST', 'headers': dict(self.headers), 'body': raw}, None)
            if response['statusCode'] != 202:
                state['failures'] += 1
                state['failure_codes'].append({'status': response['statusCode'], 'code': json.loads(response['body']).get('code')})
            self.respond(response['statusCode'], json.loads(response['body']))
    server = HTTPServer(('127.0.0.1', 49367), Handler)
    print('Comment capture bridge ready: http://127.0.0.1:49367', flush=True)
    try: server.serve_forever(poll_interval=.1)
    except KeyboardInterrupt: pass
    finally: server.server_close()

if __name__ == '__main__': main()
