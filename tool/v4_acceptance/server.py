"""Disposable evaluation gateway. The worker has only a random, loopback-only provider token."""

from __future__ import annotations

import hmac
import json
import os
import time
from pathlib import Path

import httpx
import uvicorn
from ai_agent.api.app import app
from ai_agent.api.ws import WsSession
from fastapi import HTTPException, Request, Response
from fastapi.responses import StreamingResponse


def write(path, value):
    tmp = path.with_suffix(".pending")
    tmp.write_text(json.dumps(value, ensure_ascii=False))
    tmp.replace(path)


def main():
    root = Path(os.environ["EVAL_ROOT"])
    token = os.environ["EVAL_LOCAL_TOKEN"]
    cap = float(os.environ["EVAL_BUDGET"])
    previous = root / "budget.json"
    balance = json.loads(previous.read_text()) if previous.exists() else {}
    spent = balance.get("estimated_or_reserved_usd", 0.0) + balance.get(
        "outstanding_usd", 0.0
    )
    held = 0.0
    total = balance.get("attempts", 0)
    folders = {
        c["id"]: root / c["id"] for c in json.loads((root / "cases.json").read_text())
    }
    by_run = {}

    def folder():
        marker = root / "active-trial"
        return folders.get(marker.read_text().strip()) if marker.exists() else None

    def emit(path, name, data):
        if path and path.is_dir():
            with (path / name).open("a") as f:
                f.write(
                    json.dumps({"time": time.time(), **data}, ensure_ascii=False) + "\n"
                )

    send, receive = WsSession.send, WsSession._on_frame

    def capture(frame, direction):
        kind = frame.get("type")
        if kind not in {
            "ask.user",
            "user.choice",
            "run.status",
            "run.done",
            "error",
            "command.exec_batch",
            "command.result",
            "user.message",
            "query.exec",
            "user.steer",
            "run.cancel",
            "assistant.done",
        }:
            return
        run = frame.get("run_id")
        where = by_run.setdefault(run, folder()) if run else folder()
        if not where:
            return
        data = {
            k: v
            for k, v in frame.items()
            if k
            not in {"v", "capability_manifest", "access_token", "manifest", "cursor"}
        }
        emit(where, "events.jsonl", {"direction": direction, "frame": data})
        if kind == "ask.user":
            write(where / "question.json", data)

    async def sent(self, frame):
        capture(frame, "to_editor")
        return await send(self, frame)

    async def received(self, raw):
        try:
            frame = json.loads(raw)
            if isinstance(frame, dict):
                capture(frame, "from_editor")
        except ValueError:
            pass
        return await receive(self, raw)

    WsSession.send = sent
    WsSession._on_frame = received

    @app.post("/eval-provider/v1/responses")
    async def forward(request: Request):
        nonlocal spent, held, total
        if not hmac.compare_digest(
            request.headers.get("authorization", ""), "Bearer " + token
        ):
            raise HTTPException(403)
        body = await request.body()
        data = json.loads(body)
        where = folder()
        if (
            not where
            or data.get("model") != "gpt-6-luna"
            or data.get("service_tier") != "fast"
            or not 0 < (data.get("max_output_tokens") or 0) <= 16384
            or data.get("previous_response_id")
            or any(t.get("type") != "function" for t in data.get("tools", []))
        ):
            raise HTTPException(
                400, "Evaluation permits bounded text and function calls only"
            )
        # Bounds every HTTP attempt, including SDK retries. Input bytes upper-bound
        # these text-only token counts. Reserve the long-context Fast rates.
        reservation = ((len(body) + 4096) * 0.4 + data["max_output_tokens"] * 1.5) / 1e6
        if spent + held + reservation > cap:
            emit(
                where,
                "provider.jsonl",
                {"status": "budget_refused", "reserved_usd": reservation},
            )
            raise HTTPException(402, "Campaign budget reached")
        held += reservation
        total += 1
        ordinal = total

        def ledger():
            write(
                root / "budget.json",
                {
                    "attempts": total,
                    "estimated_or_reserved_usd": spent,
                    "outstanding_usd": max(0.0, round(held, 12)),
                    "cap_usd": cap,
                },
            )

        ledger()
        started = time.monotonic()
        charge = reservation
        detail = {
            "attempt": ordinal,
            "model": data["model"],
            "reserved_usd": reservation,
        }

        def account(doc):
            nonlocal charge
            usage = doc.get("usage") or {}
            if isinstance(usage.get("input_tokens"), int) and isinstance(
                usage.get("output_tokens"), int
            ):
                inp, out = usage["input_tokens"], usage["output_tokens"]
                cached = (usage.get("input_tokens_details") or {}).get(
                    "cached_tokens", 0
                )
                input_rate, output_rate = (0.4, 1.5) if inp > 272000 else (0.2, 1.0)
                charge = (
                    (inp - cached) * input_rate
                    + cached * input_rate / 10
                    + out * output_rate
                ) / 1e6
            detail.update(
                tokens=usage,
                tools=[
                    {"name": item.get("name"), "arguments": item.get("arguments")}
                    for item in doc.get("output", [])
                    if item.get("type") == "function_call"
                ],
            )

        def finish():
            nonlocal held, spent
            held -= reservation
            spent += charge
            emit(
                where,
                "provider.jsonl",
                {
                    **detail,
                    "estimated_usd": charge,
                    "seconds": round(time.monotonic() - started, 3),
                },
            )
            ledger()

        client = httpx.AsyncClient(timeout=220, follow_redirects=False)
        handed_off = False
        try:
            upstream = await client.send(
                client.build_request(
                    "POST",
                    "https://api.openai.com/v1/responses",
                    content=body,
                    headers={
                        "Authorization": "Bearer " + os.environ["EVAL_OPENAI_KEY"],
                        "Content-Type": "application/json",
                    },
                ),
                stream=True,
            )
            detail["status"] = upstream.status_code
            if data.get("stream") and upstream.is_success:

                async def relay():
                    try:
                        async for line in upstream.aiter_lines():
                            if line.startswith("data:") and '"response"' in line:
                                try:
                                    event = json.loads(line[5:])
                                except ValueError:
                                    event = {}
                                if event.get("type") in (
                                    "response.completed",
                                    "response.incomplete",
                                    "response.failed",
                                ):
                                    account(event["response"])
                            yield line + "\n"
                    finally:
                        finish()
                        await client.aclose()

                handed_off = True
                return StreamingResponse(relay(), media_type="text/event-stream")
            content = await upstream.aread()
            try:
                account(json.loads(content))
            except ValueError:
                pass
            return Response(
                content=content,
                status_code=upstream.status_code,
                media_type="application/json",
            )
        finally:
            if not handed_off:
                finish()
                await client.aclose()

    uvicorn.run(
        app, host="127.0.0.1", port=int(os.environ["EVAL_PORT"]), access_log=False
    )


if __name__ == "__main__":
    main()
