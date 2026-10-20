#!/usr/bin/env python3
"""Local-only page for watching Mixroom AI requests.

Binds to 127.0.0.1. Nothing here is meant to leave this computer.
"""

from __future__ import annotations

import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from queue import Empty, Queue
from urllib.parse import parse_qs, urlparse

HOST = "127.0.0.1"
PORT = 8799
ROOT = Path(__file__).resolve().parent
RUNS_DIR = ROOT / "runs"
MAX_BODY_BYTES = 32 * 1024 * 1024

_lock = threading.Lock()
_runs: dict[str, dict] = {}
_order: list[str] = []
_seq = 0
_subscribers: list[Queue] = []
_run_by_trace: dict[str, str] = {}
_run_aliases: dict[str, str] = {}


def _safe_run_id(value: object) -> str:
    text = str(value or "").strip()
    cleaned = "".join(ch if ch.isalnum() or ch in "-_" else "-" for ch in text)
    return cleaned[:80] or "unknown"


def _load_saved_runs() -> None:
    global _seq
    if not RUNS_DIR.exists():
        return
    for path in sorted(RUNS_DIR.glob("*.json")):
        try:
            saved = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            continue
        run_id = _safe_run_id(saved.get("run_id") or path.stem)
        events = saved.get("events")
        if not isinstance(events, list):
            continue
        _runs[run_id] = {"run_id": run_id, "events": events}
        _order.append(run_id)
        for event in events:
            if isinstance(event, dict):
                _seq = max(_seq, int(event.get("seq") or 0))


def _write_run(run_id: str) -> None:
    RUNS_DIR.mkdir(parents=True, exist_ok=True)
    path = RUNS_DIR / f"{run_id}.json"
    path.write_text(
        json.dumps(_runs[run_id], ensure_ascii=False),
        encoding="utf-8",
    )


_SECRET_KEYS = {
    "authorization",
    "api_key",
    "apikey",
    "password",
    "secret",
    "token",
    "access_token",
    "refresh_token",
    "id_token",
    "auth_token",
    "bearer",
    "openai_api_key",
}


def _redact(value, depth=0):
    if depth > 14:
        return "<too deep>"
    if isinstance(value, str):
        trimmed = value.strip()
        if trimmed.startswith("sk-") or trimmed.lower().startswith("bearer "):
            return "<redacted>"
        return value
    if isinstance(value, dict):
        cleaned = {}
        for key, item in value.items():
            name = str(key).strip().lower().replace("-", "_")
            if (
                name in _SECRET_KEYS
                or "authorization" in name
                or "api_key" in name
                or "password" in name
                or "secret" in name
            ):
                cleaned[str(key)] = "<redacted>"
            else:
                cleaned[str(key)] = _redact(item, depth + 1)
        return cleaned
    if isinstance(value, list):
        return [_redact(item, depth + 1) for item in value]
    if isinstance(value, (int, float, bool)) or value is None:
        return value
    return str(value)


def _trace_from_fields(fields: object) -> str:
    if not isinstance(fields, dict):
        return ""
    direct = str(fields.get("prompt_trace_id") or "").strip()
    if direct:
        return direct
    package = fields.get("package")
    if isinstance(package, dict):
        packaged = str(package.get("prompt_trace_id") or "").strip()
        if packaged:
            return packaged
    raw = fields.get("raw")
    trace = raw.get("trace") if isinstance(raw, dict) else None
    if isinstance(trace, dict):
        return str(trace.get("prompt_trace_id") or "").strip()
    return ""


def _resolve_run_id(event_run_id: str, fields: object) -> str:
    """Keep the app events and the local planner observation on one card."""
    resolved = _run_aliases.get(event_run_id, event_run_id)
    trace = _trace_from_fields(fields)
    if not trace:
        return resolved
    existing = _run_by_trace.get(trace)
    if existing:
        if resolved != existing:
            _run_aliases[resolved] = existing
            _run_aliases[event_run_id] = existing
        return existing
    _run_by_trace[trace] = resolved
    return resolved


def _store_event(event: dict) -> dict:
    global _seq
    fields = event.get("fields")
    with _lock:
        run_id = _resolve_run_id(_safe_run_id(event.get("run_id")), fields)
        _seq += 1
        stored = {
            "seq": _seq,
            "run_id": run_id,
            "kind": str(event.get("kind") or "event"),
            "at": event.get("at") or "",
            "mono_ms": event.get("mono_ms") or 0,
            "fields": _redact(fields) if isinstance(fields, dict) else {},
        }
        run = _runs.get(run_id)
        if run is None:
            run = {"run_id": run_id, "events": []}
            _runs[run_id] = run
            _order.append(run_id)
        run["events"].append(stored)
        _write_run(run_id)
        subscribers = list(_subscribers)
    for subscriber in subscribers:
        subscriber.put(stored)
    return stored


def _snapshot(after: int) -> list[dict]:
    with _lock:
        events = []
        for run_id in _order:
            for event in _runs[run_id]["events"]:
                if int(event.get("seq") or 0) > after:
                    events.append(event)
        return events


def _runs_payload() -> dict:
    with _lock:
        runs = [_runs[run_id] for run_id in reversed(_order)]
        return {"seq": _seq, "runs": runs}


class MonitorHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt: str, *args) -> None:
        return

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        if parsed.path in ("/", "/index.html"):
            self._send_file(ROOT / "index.html", "text/html; charset=utf-8")
            return
        if parsed.path == "/api/runs":
            self._send_json(_runs_payload())
            return
        if parsed.path == "/events":
            after = 0
            query = parse_qs(parsed.query)
            raw_after = query.get("after", ["0"])[0]
            try:
                after = int(raw_after)
            except ValueError:
                after = 0
            self._stream_events(after)
            return
        self.send_error(404)

    def do_POST(self) -> None:
        if urlparse(self.path).path != "/events":
            self.send_error(404)
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            self.send_error(400)
            return
        if length < 0 or length > MAX_BODY_BYTES:
            self.send_error(413)
            return
        raw = self.rfile.read(length)
        try:
            event = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            self.send_error(400)
            return
        if not isinstance(event, dict):
            self.send_error(400)
            return
        _store_event(event)
        body = b""
        self.send_response(204)
        self.send_header("Content-Length", "0")
        self.end_headers()
        self.wfile.write(body)

    def _send_file(self, path: Path, content_type: str) -> None:
        try:
            data = path.read_bytes()
        except OSError:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def _send_json(self, payload: dict) -> None:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def _stream_events(self, after: int) -> None:
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "keep-alive")
        self.end_headers()
        queue: Queue = Queue()
        with _lock:
            _subscribers.append(queue)
        try:
            for event in _snapshot(after):
                self._write_sse(event)
            while True:
                try:
                    event = queue.get(timeout=15)
                except Empty:
                    self.wfile.write(b": keep-alive\n\n")
                    self.wfile.flush()
                    continue
                self._write_sse(event)
        except (BrokenPipeError, ConnectionResetError, OSError):
            return
        finally:
            with _lock:
                if queue in _subscribers:
                    _subscribers.remove(queue)

    def _write_sse(self, event: dict) -> None:
        payload = json.dumps(event, ensure_ascii=False)
        self.wfile.write(f"data: {payload}\n\n".encode("utf-8"))
        self.wfile.flush()


def main() -> None:
    _load_saved_runs()
    server = ThreadingHTTPServer((HOST, PORT), MonitorHandler)
    print(f"Mixroom AI monitor is running at http://{HOST}:{PORT}")
    print("Leave this window open while you test. It only listens on this computer.")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
