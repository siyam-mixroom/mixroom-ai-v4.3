"""Run the actual isolated Mac editor and verify its device and process evidence."""

import argparse
import csv
import json
import os
from pathlib import Path
import plistlib
from statistics import median
import subprocess
import time


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("midi", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--seconds", type=int, default=1800)
    parser.add_argument("--buffer", type=int, choices=(128, 256, 512), default=512)
    parser.add_argument("--expect-gm", type=int)
    parser.add_argument("--ordinary", action="store_true")
    parser.add_argument("--reopen", action="store_true")
    parser.add_argument("--offline", action="store_true", help="Deny network access to the test app.")
    return parser.parse_args()


def evidence(path):
    if not path.exists():
        return [], []
    lines = path.read_text().splitlines()
    events = []
    for line in lines:
        if line.startswith("{"):
            try:
                events.append(json.loads(line))
            except json.JSONDecodeError:
                continue
    return events, [line for line in lines if line.startswith("FAILED:")]


def run(args):
    contents = args.app.resolve() / "Contents"
    with (contents / "Info.plist").open("rb") as info:
        executable = contents / "MacOS" / plistlib.load(info)["CFBundleExecutable"]
    output = args.output.resolve()
    output.mkdir()
    (output / ".mixroom-midi-test").touch()
    log = output / "midi-soak.jsonl"
    env = dict(
        os.environ,
        MIXROOM_MANUAL_MIDI_LIBRARY=str(output),
        MIXROOM_MIDI_SOAK_INPUT=str(args.midi.resolve(strict=True)),
        MIXROOM_MIDI_SOAK_SECONDS=str(args.seconds),
        MIXROOM_MIDI_SOAK_BUFFER=str(args.buffer),
        MIXROOM_MIDI_SOAK_ORDINARY="1" if args.ordinary else "0",
        MIXROOM_MIDI_SOAK_REOPEN="1" if args.reopen else "0",
        MIXROOM_MIDI_CALLBACK_PROFILE="1",
    )
    env.pop("MIXROOM_MIDI_SOAK_EXPECT_GM", None)
    if args.expect_gm is not None:
        env["MIXROOM_MIDI_SOAK_EXPECT_GM"] = str(args.expect_gm)

    samples = []
    with (output / "app.log").open("wb") as app_log:
        command = [str(executable)]
        if args.offline:
            command[:0] = [
                "/usr/bin/sandbox-exec", "-p", "(version 1) (allow default) (deny network*)",
            ]
        app = subprocess.Popen(command, env=env, stdout=app_log, stderr=app_log)
        # Keep the foreground display and system awake for this test process.
        power = subprocess.Popen(["caffeinate", "-di", "-w", str(app.pid)])
        started = time.monotonic()
        next_sample = 0
        try:
            with (output / "process.csv").open("w", newline="") as file:
                writer = csv.writer(file)
                writer.writerow(["seconds", "cpu_percent", "rss_mib"])
                while True:
                    events, failures = evidence(log)
                    elapsed = time.monotonic() - started
                    if failures or any(event["event"] == "passed" for event in events):
                        break
                    if app.poll() is not None or elapsed > args.seconds + 360:
                        failures.append("The test app stopped or timed out before finishing.")
                        break
                    if elapsed >= next_sample:
                        value = subprocess.run(
                            ["ps", "-p", str(app.pid), "-o", "pcpu=,rss="],
                            capture_output=True, text=True,
                        ).stdout.split()
                        if len(value) == 2:
                            sample = (elapsed, float(value[0]), int(value[1]) / 1024)
                            samples.append(sample)
                            writer.writerow(sample)
                            file.flush()
                        next_sample = elapsed + 10
                    time.sleep(2)
        finally:
            if app.poll() is None:
                app.terminate()
                try:
                    app.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    app.kill()
                    app.wait()
            if power.poll() is None:
                power.terminate()
                power.wait()

    last = len(samples) // 6
    if last > 0:
        settled_rss = median(sample[2] for sample in samples[2 * last : 3 * last])
        final_rss = median(sample[2] for sample in samples[-last:])
        growth = final_rss - settled_rss
        if args.seconds >= 1800 and growth > 128:
            failures.append("Final window RSS grew more than 128 MiB above the settled window.")
    else:
        growth = None
    result = {
        "startup": next((event for event in events if event["event"] == "started"), None),
        "finish": next((event for event in events if event["event"] == "finished"), None),
        "unsupported_buffer": next((event for event in events if event["event"] == "unsupportedBuffer"), None),
        "project_lifecycle": [event for event in events if event["event"] in ("closed", "reopened")],
        "failures": failures,
        "median_cpu_percent": median(sample[1] for sample in samples) if samples else None,
        "peak_cpu_percent": max((sample[1] for sample in samples), default=None),
        "median_rss_mib": median(sample[2] for sample in samples) if samples else None,
        "peak_rss_mib": max((sample[2] for sample in samples), default=None),
        "settled_to_final_rss_change_mib": growth,
        "system_samples": len(samples),
    }
    (output / "summary.json").write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result, indent=2))
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(run(arguments()))
