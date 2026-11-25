"""WebSocket runner: connects a FakeDaw to the gateway like the Flutter app would.

    python -m fake_daw --url ws://127.0.0.1:8000/v1/ai/ws --token <jwt> --say "set tempo to 100"

Requires the `websockets` package (in the backend's dev dependencies).
"""
from __future__ import annotations

import argparse
import asyncio
import json
import sys
import uuid
from typing import Any

from .engine import FakeDaw


async def run(url: str, token: str, project_id: str, say: list[str], mode: str, locale: str, verbose: bool) -> int:
    import websockets  # imported lazily so the core stays stdlib-only

    daw = FakeDaw.demo_project()
    async with websockets.connect(url, max_size=16 * 1024 * 1024) as ws:
        await ws.send(json.dumps({
            "type": "hello", "v": 1, "access_token": token, "project_id": project_id, "locale": locale,
            "capability_manifest": daw.manifest(), "resume": None,
        }))
        ready = json.loads(await ws.recv())
        if ready.get("type") != "session.ready":
            print("handshake failed:", ready, file=sys.stderr)
            return 1
        print(f"session {ready['session_id']} user {ready['user_id']} limits {ready['limits']}")

        pending = list(say)
        if pending:
            await _send_user_message(ws, pending.pop(0), mode)

        async for raw in ws:
            frame = json.loads(raw)
            t = frame.get("type")
            if verbose and t not in ("assistant.delta",):
                print("<<", json.dumps(frame)[:400])
            if t == "assistant.delta":
                print(frame["text"], end="", flush=True)
            elif t == "assistant.done":
                print("\n[done]", frame.get("receipts") and f"{len(frame['receipts'])} receipts", flame_usage(frame))
                if pending:
                    await _send_user_message(ws, pending.pop(0), mode)
                elif say:
                    return 0
            elif t in ("command.exec_batch", "query.exec", "ping"):
                reply = daw.handle_frame(frame)
                if reply is not None:
                    if verbose:
                        print(">>", json.dumps(reply)[:400])
                    await ws.send(json.dumps(reply))
            elif t == "ask.user":
                # auto-answer: approve plans, pick the first option, confirm destructive
                answer: dict[str, Any]
                if frame["kind"] == "approve_plan":
                    answer = {"kind": "approval", "approved": True}
                elif frame["options"]:
                    answer = {"kind": "option", "option_id": frame["options"][0]["option_id"]}
                else:
                    answer = {"kind": "text", "text": "whatever you think is best"}
                labels = [option.get("label") for option in frame.get("options") or []]
                print(f"[ask.user {frame['kind']}] {frame['prompt']} {labels} -> {answer}")
                await ws.send(json.dumps({"type": "user.choice", "v": 1, "run_id": frame["run_id"], "question_id": frame["question_id"], "answer": answer}))
            elif t == "run.status":
                print(f"[run {frame['state']} {frame.get('phase') or ''} {int(frame['progress'] * 100)}%] {frame.get('message', '')}")
            elif t == "error":
                print("[error]", frame["error"], file=sys.stderr)
                if frame["error"]["code"] in ("unauthorized", "token_expired", "reauth_required"):
                    return 2
    return 0


def flame_usage(frame: dict[str, Any]) -> str:
    u = frame.get("usage") or {}
    return f"tokens in/out {u.get('input_tokens', 0)}/{u.get('output_tokens', 0)} cost ${u.get('cost_usd', 0):.4f}" if u else ""


_CONVERSATION_ID = str(uuid.uuid4())


async def _send_user_message(ws, text: str, mode: str) -> None:
    # One chat per run, so later --say messages are follow-ups.
    await ws.send(json.dumps({
        "type": "user.message", "v": 1, "message_id": str(uuid.uuid4()), "mode": mode,
        "conversation_id": _CONVERSATION_ID, "text": text,
    }))
    print(f">> [{mode}] {text}")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="fake_daw")
    ap.add_argument("--url", default="ws://127.0.0.1:8000/v1/ai/ws")
    ap.add_argument("--token", required=True, help="App API access token (or a dev token minted by `make dev-token`)")
    ap.add_argument("--project-id", default="proj_demo")
    ap.add_argument("--mode", default="auto", choices=["auto"])
    ap.add_argument("--locale", default="en", choices=["en", "ko", "ja"])
    ap.add_argument("--say", action="append", default=[], help="user message(s) to send in order")
    ap.add_argument("-v", "--verbose", action="store_true")
    args = ap.parse_args(argv)
    return asyncio.run(run(args.url, args.token, args.project_id, args.say, args.mode, args.locale, args.verbose))
