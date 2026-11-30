"""One warm loopback worker for a locally installed MIDI-LLM checkout."""
from __future__ import annotations

import argparse
import contextlib
import hmac
import io
import json
import os
import resource
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory


class InferenceServer(ThreadingHTTPServer):
    request_queue_size = 4
    daemon_threads = True


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkout", type=Path, required=True)
    parser.add_argument("--checkpoint", type=Path, required=True)
    parser.add_argument("--port", type=int, default=8788)
    args = parser.parse_args()
    token = os.environ.get("MIXROOM_MIDI_LLM_TOKEN", "")
    if len(token) < 32:
        parser.error("MIXROOM_MIDI_LLM_TOKEN must have at least 32 characters")
    checkout, checkpoint = args.checkout.resolve(), args.checkpoint.resolve()
    if not (checkpoint / "config.json").is_file() or not (checkout / "generate_transformers.py").is_file():
        parser.error("a local MIDI-LLM checkout and complete cached checkpoint are required")
    os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", TOKENIZERS_PARALLELISM="false")
    os.environ.setdefault("PYTORCH_ENABLE_MPS_FALLBACK", "1")
    sys.path.insert(0, str(checkout))
    import torch
    from generate_transformers import generate_from_prompts_hf, prepare_hf_model
    from transformers import AutoTokenizer

    started = time.monotonic()
    tokenizer = AutoTokenizer.from_pretrained(checkpoint, pad_token="<|eot_id|>", local_files_only=True)
    model = prepare_hf_model(str(checkpoint))
    revision = subprocess.run(["git", "-C", str(checkout), "rev-parse", "HEAD"], capture_output=True, text=True, check=True).stdout.strip()
    dirty = bool(subprocess.run(["git", "-C", str(checkout), "diff", "--quiet"], check=False).returncode)
    device = next(model.parameters()).device.type
    ready = {"status": "ready", "device": device, "dtype": str(model.dtype), "load_seconds": round(time.monotonic() - started, 3),
             "revision": f"{revision}{'+local' if dirty else ''}/{checkpoint.name}"}
    lock = threading.Lock()

    class Handler(BaseHTTPRequestHandler):
        timeout = 5

        def log_message(self, *_args: object) -> None:
            pass

        def authorized(self) -> bool:
            return hmac.compare_digest(self.headers.get("Authorization", "").encode(), f"Bearer {token}".encode())

        def send(self, status: int, data: bytes, media: str, **headers: str) -> None:
            self.send_response(status)
            self.send_header("Content-Type", media)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            for name, value in headers.items():
                self.send_header(name.replace("_", "-"), value)
            self.end_headers()
            with contextlib.suppress(BrokenPipeError, ConnectionResetError):
                self.wfile.write(data)

        def json(self, status: int, payload: dict) -> None:
            self.send(status, json.dumps(payload).encode(), "application/json")

        def do_GET(self) -> None:
            if not self.authorized():
                self.json(401, {"error": "unauthorized"})
            elif self.path == "/healthz":
                self.json(200, {**ready, "status": "busy" if lock.locked() else "ready", "peak_rss": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss})
            else:
                self.json(404, {"error": "not_found"})

        def do_POST(self) -> None:
            if not self.authorized():
                self.json(401, {"error": "unauthorized"})
                return
            if self.path != "/generate":
                self.json(404, {"error": "not_found"})
                return
            try:
                size = int(self.headers.get("Content-Length", "0"))
                if not 0 < size <= 8192:
                    raise ValueError
                body = json.loads(self.rfile.read(size))
                prompt, seed, tokens = body["prompt"], body["seed"], body["max_tokens"]
                if not isinstance(prompt, str) or not 0 < len(prompt) <= 1400:
                    raise ValueError
                if type(seed) is not int or not 0 <= seed <= 2**32 - 1 or type(tokens) is not int or not 64 <= tokens <= 768:
                    raise ValueError
            except (ValueError, TypeError, KeyError, TimeoutError):
                self.json(400, {"error": "invalid_generation_request"})
                return
            if not lock.acquire(blocking=False):
                self.json(409, {"error": "busy"})
                return
            try:
                torch.manual_seed(seed)
                if device == "mps":
                    torch.mps.manual_seed(seed)
                start = time.monotonic()
                with TemporaryDirectory(prefix="mixroom-midi-") as directory, contextlib.redirect_stdout(io.StringIO()):
                    result = generate_from_prompts_hf(model=model, tokenizer=tokenizer, prompts=[prompt], output_dir=Path(directory),
                                                      model_path=str(checkpoint), synthesize=False, max_tokens=tokens, n_outputs=1)
                    output = next((Path(path) for path in result["output_files"] if path.endswith(".mid")), None)
                    if output is None or output.stat().st_size > 1024 * 1024:
                        self.json(422, {"error": "no_usable_midi"})
                        return
                    data = output.read_bytes()
                self.send(200, data, "audio/midi", X_Model_Revision=ready["revision"], X_Model_Device=device,
                          X_Generation_Seconds=f"{time.monotonic() - start:.3f}")
            except Exception:
                self.json(500, {"error": "inference_failed"})
            finally:
                lock.release()

    with InferenceServer(("127.0.0.1", args.port), Handler) as server:
        print(json.dumps(ready), flush=True)
        server.serve_forever()


if __name__ == "__main__":
    main()
