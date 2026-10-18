"""Isolated native acceptance bridge to real handlers/DynamoDB Local fixtures.

Never a deployed service. Bind loopback only, use synthetic accounts/dummy AWS
credentials, and run in a fresh real-SDK interpreter with the integration path.
"""
import json
import importlib
import re
import io
import zipfile
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlsplit
from unittest import mock

from test_project_comments_dynamodb import ProjectCommentsDynamoDBTests


def main():
    wallclock = int(time.time())
    case = ProjectCommentsDynamoDBTests()
    case.setUp()
    # The inherited upload fixture freezes global time in 2023. Native download
    # readers validate expiry against the real device clock. Keep both aligned.
    case.sharing_fixture.fixture.clock = wallclock
    case.sharing_fixture.invite(role="viewer")
    baseline = case.source_rows()
    state = {"mode": "normal", "gets": 0, "posts": 0, "operation_ids": [], "operation_types": [],
             "publications": 0, "uploads": 0, "publication_status_reads": 0, "publication_bundles": []}
    owner_handler = importlib.import_module("src.handlers.api_cloud_project_uploads")
    signed_uploads = {}
    downloads_module = importlib.import_module("common.cloud_project_downloads")
    downloads = downloads_module.CloudProjectDownloads(case.repo)

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def respond(self, code, body):
            encoded = json.dumps(body).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)

        def do_GET(self):
            self.route()

        def do_POST(self):
            self.route()

        def do_PUT(self):
            key = urlsplit(self.path).path
            if key not in signed_uploads:
                return self.respond(404, {"code": "UNKNOWN_TEST_UPLOAD"})
            body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
            case.sharing_fixture.fixture.objects.upload(signed_uploads[key], body)
            with zipfile.ZipFile(io.BytesIO(body)) as archive:
                metadata = json.loads(archive.read("meta.json"))
                state["publication_bundles"].append({
                    "bundle_version": metadata.get("bundleVersion"),
                    "project_comments": metadata.get("projectComments"),
                    "has_root_sidecar": "comments.json" in archive.namelist(),
                })
            state["uploads"] += 1
            return self.respond(200, {})

        def route(self):
            nonlocal baseline
            path = urlsplit(self.path)
            payload = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))) or b"null")
            if path.path == "/control":
                if self.command == "POST":
                    if payload.get("mode") not in {"normal", "offline", "lost_ack", "lost_publication_ack"}:
                        return self.respond(400, {"code": "INVALID_TEST_MODE"})
                    state["mode"] = payload["mode"]
                return self.respond(200, {**state, "sources_unchanged": case.source_rows() == baseline,
                    "threads": sum(row.get("kind") == "thread" for row in case.rows()),
                    "messages": sum(row.get("kind") == "message" for row in case.rows()),
                    "receipts": sum(row.get("kind") == "operation" for row in case.rows())})
            actors = {"Bearer isolated-comment-create": "recipient", "Bearer isolated-comment-create-owner": "owner"}
            actor = actors.get(self.headers.get("Authorization"))
            if actor is None:
                return self.respond(401, {"code": "UNAUTHORIZED_TEST_CLIENT"})
            query = {key: values[0] for key, values in parse_qs(path.query).items()}
            download_route = re.fullmatch(r"/v1/cloud-projects/groups/([A-Za-z0-9_-]+)/members/([A-Za-z0-9_-]+)/downloads", path.path)
            try:
                if download_route:
                    return self.respond(200, downloads.initialize(actor, *download_route.groups()))
                if path.path == "/v1/cloud-projects/downloads/content":
                    result = downloads.authorize(actor, {"transfer_token": self.headers.get("X-Mixroom-Download-Token"),
                        "method": self.command, "if_match": self.headers.get("If-Match")})
                    objects = case.sharing_fixture.fixture.objects
                    params = objects.urls[result["upstream_url"]]
                    body = objects.objects[(params["Bucket"], params["Key"])]
                    self.send_response(result["status"])
                    for name, value in result["response_headers"].items():
                        self.send_header(name, value)
                    self.end_headers()
                    self.wfile.write(body)
                    return
            except downloads_module.DownloadError as error:
                return self.respond(error.status, {"code": error.code, "message": str(error)})
            if path.path.startswith("/v1/cloud-projects/groups/"):
                code, body = case.sharing_fixture.request(self.command, path.path, payload, actor=actor, query=query)
                return self.respond(code, body)
            if re.fullmatch(r"/v1/cloud-projects/[A-Za-z0-9_-]+/upload-sessions(?:/[A-Za-z0-9_-]+(?:/(?:complete|abort))?)?", path.path):
                event = {"path": path.path, "httpMethod": self.command,
                    "headers": {"Authorization": case.sharing_fixture.bearer_for(actor)},
                    "body": json.dumps(payload) if payload is not None else None}
                with mock.patch.object(owner_handler, "repo", case.repo), mock.patch.object(owner_handler, "accounts", case.accounts), \
                     mock.patch.object(owner_handler.config, "CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED", True):
                    response = owner_handler.handler(event, None)
                body = json.loads(response["body"])
                if self.command == "GET":
                    state["publication_status_reads"] += 1
                if response["statusCode"] == 200 and body.get("upload_url"):
                    original = body["upload_url"]
                    key = "/publication-objects/" + str(len(signed_uploads))
                    signed_uploads[key] = original
                    body["upload_url"] = "https://publication-objects.test" + key
                if response["statusCode"] == 200 and path.path.endswith("/complete") and body.get("status") == "completed":
                    state["publications"] += 1
                    baseline = case.source_rows()
                    if state["mode"] == "lost_publication_ack":
                        state["mode"] = "normal"
                        return self.respond(503, {"code": "UNCERTAIN_TEST_PUBLICATION"})
                return self.respond(response["statusCode"], body)
            matched = re.fullmatch(r"/v1/cloud-projects/([A-Za-z0-9_-]+)/comments(?:/operations)?", path.path)
            if not matched:
                return self.respond(404, {"code": "UNKNOWN_TEST_ROUTE"})
            posting = self.command == "POST"
            state["posts" if posting else "gets"] += 1
            if posting:
                state["operation_ids"].append(payload["operation_id"])
                state["operation_types"].append(payload["type"])
            if state["mode"] == "offline":
                return self.respond(503, {"code": "COMMENTS_UNAVAILABLE"})
            query = {key: values[0] for key, values in parse_qs(path.query).items()}
            code, body = case.request(self.command, project=matched.group(1), actor=actor, payload=payload, query=query)
            if posting and state["mode"] == "lost_ack" and code == 200:
                state["mode"] = "normal"
                return self.respond(503, {"code": "UNCERTAIN_TEST_RESPONSE"})
            self.respond(code, body)

    server = HTTPServer(("127.0.0.1", 49364), Handler)
    print("Native comments bridge listening on http://127.0.0.1:49364", flush=True)
    try:
        server.serve_forever(poll_interval=0.1)
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        case.doCleanups()


if __name__ == "__main__":
    main()
