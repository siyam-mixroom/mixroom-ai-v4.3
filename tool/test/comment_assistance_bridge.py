"""Loopback-only acceptance: real handler/accounting, synthetic auth/provider.

Run in a fresh real-boto3 interpreter, separately from app-api/unit SDK stubs.
All tables are temporary DynamoDB Local tables and are deleted at shutdown.
"""
import argparse
from decimal import Decimal
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import sys
from urllib.parse import urlsplit
from uuid import uuid4


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=49366)
    parser.add_argument("--dynamodb", default="http://127.0.0.1:49363")
    args = parser.parse_args()
    if urlsplit(args.dynamodb).hostname != "127.0.0.1":
        raise ValueError("Only loopback DynamoDB fixtures are permitted.")
    os.environ.update(AWS_DEFAULT_REGION="us-east-1", AWS_ACCESS_KEY_ID="synthetic",
                      AWS_SECRET_ACCESS_KEY="synthetic", AWS_EC2_METADATA_DISABLED="true",
                      LLM_API_KEY="synthetic-provider-key", SENTRY_DSN="", POSTHOG_API_KEY="",
                      AI_V3_ENABLED="true", AI_V3_SERVER_CONTRACT_ENABLED="true",
                      AI_V3_SERVER_CONTRACT_V2_ENABLED="true")
    os.environ["LLM_UPSTREAM_NETWORK_RETRY_ATTEMPTS"] = "1"  # Match the dedicated SAM function.
    for key in ["AI_USAGE_STATE_TABLE", "AI_USAGE_METRICS_TABLE", "AI_USAGE_EVENTS_TABLE",
                "ENTITLEMENTS_TABLE", "COLLABORATION_TABLE", "AUTH_ACCOUNTS_TABLE",
                "AUTH_SESSIONS_TABLE", "AI_PROMPT_LIMIT_SETTINGS_TABLE"]:
        os.environ.pop(key, None)
    import boto3
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "backend/llm_proxy/src"))
    from common import config
    from common.usage_repository import AiUsageRepository
    from handlers import api_comment_assistance as api
    from handlers import api_responses as v3
    from handlers import api_responses_v3_rest as v3_rest

    ddb = boto3.resource("dynamodb", endpoint_url=args.dynamodb)
    tables = []
    def table(key, *, index=False):
        attributes = [{"AttributeName": key, "AttributeType": "S"}]
        extra = {}
        if index:
            attributes += [{"AttributeName": name, "AttributeType": "S"} for name in ["user_id", "updated_at"]]
            extra["GlobalSecondaryIndexes"] = [{"IndexName": "user_updated_idx", "KeySchema": [
                {"AttributeName": "user_id", "KeyType": "HASH"}, {"AttributeName": "updated_at", "KeyType": "RANGE"}],
                "Projection": {"ProjectionType": "ALL"}}]
        result = ddb.create_table(TableName="pro11-assistance-" + uuid4().hex,
            KeySchema=[{"AttributeName": key, "KeyType": "HASH"}], AttributeDefinitions=attributes,
            BillingMode="PAY_PER_REQUEST", **extra)
        tables.append(result)
        result.wait_until_exists()
        return result

    try:
        repo = AiUsageRepository()
        repo._state_table, repo._events_table = table("user_id"), table("id")
        repo._collaboration_table = table("entity_id", index=True)
        repo._collaboration_table.put_item(Item={"entity_id": "organization#school", "entity_type": "organization",
            "status": "active", "plan_code": "education"})
        repo._collaboration_table.put_item(Item={"entity_id": "membership#school:student", "entity_type": "membership",
            "organization_id": "school", "user_id": "student", "status": "active", "role": "student", "updated_at": "2026-10-17"})
        repo.reset_counters_if_needed("limited", subscription_tier="free")
        repo._state_table.update_item(Key={"user_id": "limited"}, UpdateExpression="SET ai_prompts_used_today = :limit",
            ExpressionAttributeValues={":limit": 100})
        api._usage_repo = repo
        v3._usage_repo = repo
        state = {"mode": "normal", "provider_calls": [], "requests": 0, "v3_requests": 0, "v3_provider_calls": [], "v3_mode": "normal"}

        class Provider:
            name = "openai"
            def forward_request(self, *, request_body, timeout_seconds, **_):
                body = json.loads(request_body["messages"][0]["content"])
                state["provider_calls"].append({"request_id": body["request_id"],
                    "task": body['task'], "language": body['output_language'],
                    "has_tools": "tools" in request_body, "store": request_body.get("store"),
                    "has_conversation": "conversation" in request_body, "timeout_seconds": timeout_seconds})
                if state["mode"] == "timeout":
                    raise TimeoutError("synthetic timeout")
                translated = {'ko': '번역된 댓글: 드럼을 조절해 주세요. 🎵', 'ja': '翻訳されたコメント：ドラムを調整してください。🎵', 'en': 'Translated comment: please adjust the drums. 🎵'}
                output = [{"type": "function_call", "name": "submit_plan_v3", "arguments": "{}"}] if state["mode"] == "invalid" else [
                    {"type": "message", "role": "assistant", "content": [{"type": "output_text",
                     "text": translated[body['output_language']] if body['task'] == 'translate' else {"ko": "드럼 볼륨을 조금 낮춰 비교해 보세요.", "ja": "ドラムの音量を少し下げて比較してください。"}.get(body["output_language"], "Compare with a slightly lower drum level.")}]}]
                return {"statusCode": 200, "body": json.dumps({"status": "completed", "output": output,
                    "usage": {"input_tokens": 20, "output_tokens": 10, "total_tokens": 30}}, ensure_ascii=False)}

        class V3Provider:
            name = "openai"
            def forward_request(self, *, request_body, timeout_seconds, **_):
                # Production contract/provider adaptation remains in the handler.
                core_part = next(part["text"] for part in request_body["messages"][0]["content"]
                                 if part.get("text", "").startswith("CORE_CONTEXT_V3_JSON:\n"))
                core = json.loads(core_part.split("\n", 1)[1])
                target = core["comment_assistance"]["execution_target"]
                state["v3_provider_calls"].append({"row_id": target.get("row_id"),
                    "clip_id": target.get("clip_id"), "selected_clip_ids": core["selection"].get("selected_clip_ids"),
                    "playhead_ms": core["project"]["playhead_ms"], "target_time_ms": target["time_ms"],
                    "conversation_turns": len(core.get("conversation", [])), "timeout_seconds": timeout_seconds})
                plan = {"schema_version": "plan_v3_prototype_2", "outcome": "plan",
                    "user_message": "Lower the commented track by 2 dB.", "question_options": [],
                    "commands": [{"command_id": "comment-gain", "type": "row.adjust_gain_db",
                        "arguments": {"row_id": target["row_id"], "delta_db": -2}}]}
                if state["v3_mode"] == "clarify_once" and len(state["v3_provider_calls"]) == 1:
                    plan.update(outcome="clarify", user_message="Should I lower the commented track?",
                        question_options=["Lower by 2 dB", "Leave it unchanged"], commands=[])
                if state["v3_mode"] == "fail_execution":
                    plan["commands"].append({"command_id": "comment-stems", "type": "clip.separate_stems",
                        "arguments": {"clip_id": target["clip_id"]}})
                return {"statusCode": 200, "body": json.dumps({"id": "isolated-comment-v3", "status": "completed",
                    "output": [{"type": "function_call", "name": "submit_plan_v3", "arguments": json.dumps(plan)}],
                    "usage": {"input_tokens": 20, "output_tokens": 10, "total_tokens": 30}})}

        v3.get_provider = lambda _: V3Provider()
        v3._load_api_key = lambda *_: "synthetic-provider-key"
        v3.get_ai_feature_runtime = lambda _feature, fallback_model: {"model": fallback_model, "source": "fixture"}
        api.get_provider = lambda _: Provider()
        actors = {name: name for name in ["owner", "shared-viewer", "shared-editor", "team-member", "student", "limited"]}

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *_): pass
            def respond(self, status, payload):
                data = json.dumps(payload, default=lambda v: int(v) if isinstance(v, Decimal) else str(v), ensure_ascii=False).encode()
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers(); self.wfile.write(data)

            def do_GET(self):
                if self.path != "/control": return self.respond(404, {})
                return self.respond(200, {**state, "usage": {name: repo.get_usage_state(name) for name in actors},
                    "events": repo._events_table.scan(ConsistentRead=True)["Items"]})

            def do_POST(self):
                raw = self.rfile.read(int(self.headers.get("Content-Length", "0"))).decode()
                if self.path == "/control":
                    control = json.loads(raw)
                    if "v3_mode" in control:
                        if control["v3_mode"] not in {"normal", "fail_execution", "clarify_once"}: return self.respond(400, {})
                        state["v3_mode"] = control["v3_mode"]
                        if state["v3_mode"] == "clarify_once":
                            state["v3_provider_calls"].clear()
                        return self.respond(200, {"v3_mode": state["v3_mode"]})
                    mode = control.get("mode")
                    if mode not in {"normal", "timeout", "invalid"}: return self.respond(400, {})
                    state["mode"] = mode
                    return self.respond(200, {"mode": mode})
                actor = actors.get(self.headers.get("Authorization", "").removeprefix("Bearer "))
                if self.path not in {"/v1/llm/comment-assistance", "/v1/llm/v3/responses"}: return self.respond(404, {})
                if actor is None: return self.respond(401, {})
                if self.path == "/v1/llm/v3/responses":
                    state["v3_requests"] += 1
                    event = {"httpMethod": "POST", "path": self.path, "requestContext": {"authorizer": {"claims": {
                        "iss": config.APP_AUTH_ISSUER, "aud": config.APP_AUTH_AUDIENCE, "sub": actor,
                        "sid": "isolated-session", "token_use": "access"}}}, "body": raw}
                    result = v3_rest.handler(event, None)
                    return self.respond(result["statusCode"], json.loads(result["body"]))
                state["requests"] += 1
                result = api.handler({"requestContext": {"http": {"method": "POST"}, "authorizer": {"jwt": {"claims": {
                    "iss": config.APP_AUTH_ISSUER, "aud": config.APP_AUTH_AUDIENCE, "sub": actor,
                    "sid": "isolated-session", "token_use": "access"}}}}, "body": raw}, None)
                self.respond(result["statusCode"], json.loads(result["body"]))

        server = HTTPServer(("127.0.0.1", args.port), Handler)
        print(f"Comment assistance bridge ready: http://127.0.0.1:{server.server_port}", flush=True)
        try: server.serve_forever(poll_interval=.1)
        except KeyboardInterrupt: pass
        finally: server.server_close()
    finally:
        for t in reversed(tables): t.delete()


if __name__ == "__main__": main()
