"""Run from the worktree with backend/ai_agent/.venv/bin/python tool/v4_acceptance/run.py."""

from __future__ import annotations

import argparse
import contextlib
import json
import os
import secrets
import socket
import subprocess as sp
import sys
import time
import urllib.request
from pathlib import Path

from dotenv import dotenv_values

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BACK = ROOT / "backend/ai_agent"
PY = str(BACK / ".venv/bin/python")
CORE = {
    "piano": (
        "empty_one_row",
        [
            "Create a beautiful emotional eight-bar piano melody. Give it an answer phrase and a gentle ending."
        ],
    ),
    "vlog": (
        "empty_one_row",
        [
            "Create 120 seconds of relaxed lo-fi background music for my vlog, with warm piano, soft bass and a gentle ending."
        ],
    ),
    "drums": (
        "empty_one_row",
        [
            "Keep the kick and snare groove. Vary the hi-hats every eight bars and add a short fill before the ending. Edit the selected drum clip in place."
        ],
    ),
}
EXTRA = {
    "context": (
        "mixed_small_selected_row",
        [
            "Add a soft bass accompaniment beneath the selected piano part on a new row. Keep the existing piano and audio exactly as they are.",
            "How do I export this project as a WAV? Just explain.",
        ],
    ),
    "gain": ("midi_bass_v21", ["Lower only the Bass row by 3 dB."]),
    "missing": ("mixed_small_selected_row", ["Pan the saxophone track hard left."]),
}
OFFLINE = [
    "tests/test_agent_graph.py",
    "tests/test_ws_delivery.py",
    "tests/test_direct_midi_composer.py",
    "tests/test_composer_v2.py",
    "tests/test_goal_graph.py",
    "tests/test_whole_song_peak_refinement.py",
    "tests/test_ws_storage_integration.py::test_redis_postgres_socket_recovers_a_lost_verified_receipt",
]


def call(args, env, log, *, cwd=BACK, timeout=600):
    with log.open("w") as f:
        try:
            result = sp.run(
                args,
                cwd=cwd,
                env=env,
                stdout=f,
                stderr=sp.STDOUT,
                timeout=timeout,
                check=False,
            )
        except sp.TimeoutExpired:
            f.write(f"\nEvaluation deadline exceeded after {timeout} seconds.\n")
            return 124
        return result.returncode


@contextlib.contextmanager
def container(image, args, port, env):
    cid = sp.check_output(
        [
            "docker",
            "run",
            "--rm",
            "--pull=never",
            "-d",
            "-p",
            f"127.0.0.1::{port}",
            *args,
            image,
        ],
        env=env,
        text=True,
    ).strip()
    try:
        yield (
            sp.check_output(["docker", "port", cid, f"{port}/tcp"], text=True)
            .splitlines()[0]
            .split(":")[-1]
        )
    finally:
        sp.run(["docker", "stop", cid], stdout=sp.DEVNULL, check=True)


@contextlib.contextmanager
def process(args, env, log):
    with log.open("w") as f:
        p = sp.Popen(args, cwd=BACK, env=env, stdout=f, stderr=sp.STDOUT)
        try:
            yield p
        finally:
            p.terminate()
            try:
                p.wait(timeout=12)
            except sp.TimeoutExpired:
                p.kill()
                p.wait()


def wait_db(env):
    import psycopg

    for _ in range(60):
        try:
            with psycopg.connect(env["DATABASE_URL_SYNC"], connect_timeout=2):
                return
        except psycopg.OperationalError:
            time.sleep(0.4)
    raise RuntimeError("Disposable PostgreSQL did not start")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--output", type=Path)
    p.add_argument("--live", action="store_true")
    p.add_argument("--budget-usd", type=float, default=10)
    p.add_argument("--takes", type=int, choices=(1, 2, 3), default=3)
    p.add_argument("--only", choices=[*CORE, *EXTRA])
    p.add_argument("--env-file", type=Path, default=BACK / ".env")
    p.add_argument(
        "--bank",
        type=Path,
        default=Path.home()
        / "Library/Application Support/com.mixroom.mixroomapp/local-instruments/5b85b6c2c61d10b2b91cddd41efcce7b25cd31c8271d511c73afafbef20b6fa3.sf3",
    )
    p.add_argument(
        "--recovery-only",
        action="store_true",
        help="Run just the no-cost native refusal, steering, cancellation and process-restart scenarios.",
    )
    p.add_argument(
        "--live-only",
        action="store_true",
        help="Reproduce individual model trials after a scripted suite.",
    )
    p.add_argument(
        "--help-index",
        choices=("lexical", "empty"),
        default="lexical",
        help="Seed approved help into disposable storage before live requests.",
    )
    p.add_argument(
        "--recovery-case",
        choices=("standard", "restart", "uncertain"),
        help="Reproduce one native recovery scenario with --recovery-only.",
    )
    args = p.parse_args()
    if args.recovery_case and not args.recovery_only:
        p.error("--recovery-case requires --recovery-only.")
    if args.live_only and not args.live:
        p.error("--live-only requires --live.")
    if args.recovery_only and args.live:
        p.error("Recovery fixtures use scripted models.")
    if not 0 < args.budget_usd <= 10:
        p.error("Budget must be positive and at most $10.")
    output = (
        args.output or ROOT / "build/v4-acceptance" / time.strftime("%Y%m%d-%H%M%S")
    ).resolve()
    oldmask = os.umask(0o077)
    try:
        output.mkdir(parents=True, exist_ok=False)
    finally:
        os.umask(oldmask)
    print("Evidence:", output, flush=True)
    cases = [
        {"id": f"{k}-{i}", "kind": k, "fixture": fixture, "prompts": prompts}
        for i in range(1, args.takes + 1)
        for k, (fixture, prompts) in {**CORE, **EXTRA}.items()
        if (k in CORE or i == 1) and (not args.only or k == args.only)
    ]
    (output / "cases.json").write_text(json.dumps(cases if args.live else [], indent=2))
    statuses = {}

    def status(name, code):
        statuses[name] = code
        (output / "checks.json").write_text(json.dumps(statuses, indent=2))
        print(name, code, flush=True)

    meta = {
        "revision": sp.check_output(
            ["git", "rev-parse", "HEAD"], cwd=ROOT, text=True
        ).strip(),
        "changes": sp.check_output(
            ["git", "status", "--short"], cwd=ROOT, text=True
        ).splitlines(),
        "live": args.live,
        "help_index": args.help_index,
        "budget_usd": args.budget_usd if args.live else 0,
        "native": "macOS JUCE, 48 kHz",
        "provider": "direct_midi",
        "model": "gpt-6-luna",
        "token_limit": 300000,
    }
    (output / "manifest.json").write_text(json.dumps(meta, indent=2))
    key = (
        (
            os.getenv("OPENAI_API_KEY")
            or dotenv_values(args.env_file).get("OPENAI_API_KEY")
        )
        if args.live
        else None
    )
    if args.live and not key:
        raise SystemExit("Supply a local --env-file containing OPENAI_API_KEY.")
    env = {
        k: v
        for k, v in os.environ.items()
        if k
        in {
            "HOME",
            "USER",
            "PATH",
            "TMPDIR",
            "LANG",
            "LC_ALL",
            "FLUTTER_ROOT",
            "DEVELOPER_DIR",
            "MIXROOM_DYLIB_FALLBACK_DIR",
        }
    }
    env.update(
        PYTHONPATH=str(BACK),
        ENV="local",
        SESSION_STORE="static",
        DOC_EMBEDDING_MODEL="lexical-v1",
        APP_AUTH_SECRET=secrets.token_hex(32),
        COMPOSER_PROVIDER="direct_midi",
        COMPOSER_JOINT_CORE_ENABLED="true",
        COMPOSER_WHOLE_SONG_PEAK_ENABLED="true",
        AGENT_TOKEN_BUDGET="300000",
        LANGSMITH_TRACING="false",
        PYTHONUNBUFFERED="1",
        PYTHONDONTWRITEBYTECODE="1",
    )

    def native(file, defines, name, extra=(), timeout=720):
        cli = [
            "flutter",
            "test",
            "--no-pub",
            "-d",
            "macos",
            "--reporter",
            "expanded",
            *extra,
            *[f"--dart-define={k}={v}" for k, v in defines.items()],
            file,
        ]
        return call(cli, env, output / (name + ".log"), cwd=ROOT, timeout=timeout)

    password = secrets.token_hex(20)
    with contextlib.ExitStack() as stack:
        # Compile once so the helper's direct parent is the campaign process.
        helper = output / "foreground"
        if call(
            ["swiftc", str(HERE / "foreground.swift"), "-o", str(helper)],
            env,
            output / "foreground-build.log",
        ):
            raise RuntimeError(
                "Failed to build macOS test-window helper; see foreground-build.log"
            )
        executable = (
            ROOT / "build/macos/Build/Products/Debug/Mixroom.app/Contents/MacOS/Mixroom"
        )
        stack.enter_context(
            process(
                [str(helper), str(os.getpid()), str(executable)],
                env,
                output / "foreground.log",
            )
        )
        pg = stack.enter_context(
            container(
                "pgvector/pgvector:pg16",
                ["-e", "POSTGRES_PASSWORD", "-e", "POSTGRES_DB=acceptance_test"],
                5432,
                {**env, "POSTGRES_PASSWORD": password},
            )
        )
        rd = stack.enter_context(container("redis:7-alpine", [], 6379, env))
        env["DATABASE_URL_SYNC"] = (
            f"postgresql://postgres:{password}@127.0.0.1:{pg}/acceptance_test"
        )
        env["DATABASE_URL"] = env["DATABASE_URL_SYNC"].replace(
            "postgresql:", "postgresql+asyncpg:"
        )
        env["REDIS_URL"] = f"redis://127.0.0.1:{rd}/0"
        wait_db(env)
        if call(
            [PY, "-m", "alembic", "upgrade", "head"], env, output / "migration.log"
        ):
            raise RuntimeError("Migration failed")
        if not args.live_only:
            status(
                "grader_controls",
                call(
                    [PY, "-m", "unittest", "-q", "test_evidence.py"],
                    env,
                    output / "grader-controls.log",
                    cwd=HERE,
                ),
            )
            status(
                "scripted_backend",
                call(
                    [
                        PY,
                        "-m",
                        "pytest",
                        "-q",
                        "--junitxml=" + str(output / "backend.xml"),
                        *OFFLINE,
                    ],
                    {**env, "AI_AGENT_WS_STORAGE_TESTS": "1"},
                    output / "backend.log",
                ),
            )
            for scenario in (
                (args.recovery_case,)
                if args.recovery_case
                else ("standard", "restart", "uncertain")
            ):
                status(
                    "native_" + scenario,
                    call(
                        [
                            PY,
                            "-m",
                            "pytest",
                            "-q",
                            "--junitxml=" + str(output / (scenario + ".xml")),
                            "tests/test_ws_storage_integration.py::test_real_native_editor_gateway_worker_and_storage["
                            + scenario
                            + "]",
                        ],
                        {
                            **env,
                            "AI_AGENT_WS_STORAGE_TESTS": "1",
                            "AI_AGENT_NATIVE_E2E": "1",
                            "AI_AGENT_NATIVE_DEVICE": "macos",
                            "AI_AGENT_NATIVE_LOG": str(
                                output / (scenario + "-editor.log")
                            ),
                        },
                        output / (scenario + ".log"),
                        timeout=1150,
                    ),
                )
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        base = {
            "AI_AGENT_BASE_URL": f"ws://127.0.0.1:{port}/v1/ai/ws",
            "MIXROOM_LOCAL_GM": "true",
            "MIXROOM_DEV_GM_BANK": str(args.bank),
            "MIXROOM_TEST_GM_REALTIME": "true",
            "MIXROOM_TEST_GM_TIMELINE": "true",
        }
        if not args.bank.is_file():
            raise RuntimeError("Local GM SoundFont unavailable, pass --bank.")
        if not args.recovery_only and not args.live_only:
            status(
                "native_scripted",
                native(
                    "integration_test/ai_agent_native_delivery_test.dart",
                    base,
                    "native-scripted",
                ),
            )
        if args.live:
            if args.help_index == "lexical" and call(
                [PY, "-m", "ai_agent.docs.ingest", "--embed", "lexical"],
                env,
                output / "help-index.log",
            ):
                raise RuntimeError(
                    "Could not populate the local help corpus; see help-index.log"
                )
            token = secrets.token_hex(32)
            endpoint = f"http://127.0.0.1:{port}"
            server = stack.enter_context(
                process(
                    [PY, str(HERE / "server.py")],
                    {
                        **env,
                        "EVAL_OPENAI_KEY": key,
                        "EVAL_LOCAL_TOKEN": token,
                        "EVAL_BUDGET": str(args.budget_usd),
                        "EVAL_ROOT": str(output),
                        "EVAL_PORT": str(port),
                    },
                    output / "gateway.log",
                )
            )
            for _ in range(120):
                if server.poll() is not None:
                    raise RuntimeError("Gateway exited; see gateway.log")
                try:
                    with urllib.request.urlopen(endpoint + "/readyz", timeout=1) as r:
                        if r.status == 200:
                            break
                except OSError:
                    time.sleep(0.25)
            else:
                raise RuntimeError("Gateway never became ready")
            stack.enter_context(
                process(
                    [PY, "-m", "ai_agent.workers.worker"],
                    {
                        **env,
                        "OPENAI_API_KEY": token,
                        "OPENAI_BASE_URL": endpoint + "/eval-provider/v1",
                    },
                    output / "worker.log",
                )
            )
            status(
                "native_live",
                native(
                    "integration_test/ai_agent_acceptance_test.dart",
                    {**base, "V4_ACCEPTANCE_OUTPUT": str(output)},
                    "native-live",
                    timeout=650 * len(cases),
                ),
            )
    sys.path.insert(0, str(BACK))
    from evidence import report

    return report(output)


if __name__ == "__main__":
    raise SystemExit(main())
