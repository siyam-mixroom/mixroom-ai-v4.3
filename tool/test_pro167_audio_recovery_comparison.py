#!/usr/bin/env python3
"""Run identical behavioral audio probes against the PRO-167 base and fix.

Only the native hardware adapter is fake. Both runs execute the production
coordinator, compiled with the same Dart SDK and unchanged probe source.
"""
import argparse
import hashlib
import json
import pathlib
import shutil
import subprocess
import tempfile


ROOT = pathlib.Path(__file__).resolve().parents[1]
BASE = "04d19c36f521c3cc9bd17ae18b361fb9694074a7"
PROBE = pathlib.Path("tool/probes/pro167_audio_recovery_probe.dart")
SOURCES = [
    pathlib.Path("juce_audio_engine/lib/audio_route_coordinator_v2.dart"),
    pathlib.Path("juce_audio_engine/lib/audio_route_v2.dart"),
]
READINESS_TEST = pathlib.Path("juce_audio_engine/test/pro167_readiness_reproduction_test.dart")


def compare_readiness(flutter, base, temporary):
    """Test the real method-channel API with controlled native proof replies."""
    names = (
        "control: healthy output is ready",
        "lost callbacks reject an unchanged healthy-looking snapshot and can recover",
        "control: closed output is not ready",
    )
    test_source = (ROOT / READINESS_TEST).read_bytes()
    runs = {}
    for label in ("base", "fixed"):
        directory = pathlib.Path(temporary) / f"readiness-{label}"
        directory.mkdir()
        directory.joinpath("pubspec.yaml").write_text(
            "name: juce_audio_engine\nenvironment:\n  sdk: '>=3.6.0 <4.0.0'\n"
            "dependencies:\n  flutter:\n    sdk: flutter\n"
            "dev_dependencies:\n  flutter_test:\n    sdk: flutter\n"
        )
        paths = subprocess.check_output(
            ["git", "ls-tree", "-r", "--name-only", base, "juce_audio_engine/lib"],
            cwd=ROOT, text=True,
        ).splitlines() if label == "base" else [
            path.relative_to(ROOT).as_posix()
            for path in ROOT.joinpath("juce_audio_engine/lib").rglob("*.dart")
        ]
        hashes = {}
        for path in paths:
            content = subprocess.check_output(["git", "show", f"{base}:{path}"], cwd=ROOT) \
                if label == "base" else ROOT.joinpath(path).read_bytes()
            target = directory / pathlib.Path(path).relative_to("juce_audio_engine")
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(content)
            hashes[path] = hashlib.sha256(content).hexdigest()
        test = directory / "test/pro167_readiness_reproduction_test.dart"
        test.parent.mkdir()
        test.write_bytes(test_source)
        subprocess.run(
            [flutter, "pub", "get", "--offline"], cwd=directory,
            check=True, capture_output=True, text=True, timeout=60,
        )
        run = subprocess.run(
            [flutter, "test", "--no-pub", "--machine", str(test)], cwd=directory,
            capture_output=True, text=True, timeout=60,
        )
        started, done, errors = {}, {}, {}
        for line in run.stdout.splitlines():
            try:
                event = json.loads(line)
            except json.JSONDecodeError:
                # Flutter can emit SDK notices outside its test JSON stream.
                # All named tests must still execute below; compile failures
                # or missing events cannot count as a reproduced defect.
                continue
            if not isinstance(event, dict) or "type" not in event:
                continue
            if event["type"] == "testStart":
                started[event["test"]["id"]] = event["test"]["name"]
            elif event["type"] == "testDone":
                done[event["testID"]] = event["result"]
            elif event["type"] == "error":
                errors[event["testID"]] = event["error"]
        observed = {
            name: {"passed": done.get(test_id) == "success",
                   **({"error": errors[test_id]} if test_id in errors else {})}
            for test_id, name in started.items() if name in names
        }
        if len(observed) != len(names) or run.returncode not in (0, 1):
            raise RuntimeError(f"{label} readiness tests did not execute:\n{run.stderr}\n{run.stdout}")
        runs[label] = {"exit_code": run.returncode, "source_sha256": hashes,
                       "test_sha256": hashlib.sha256(test_source).hexdigest(),
                       "observations": observed}
    for name in names:
        before, after = runs["base"]["observations"][name], runs["fixed"]["observations"][name]
        assert before["passed"] == name.startswith("control:"), name
        assert after["passed"], name
        if not name.startswith("control:"):
            assert "Expected: false" in before.get("error", ""), before
            assert "Actual: <true>" in before["error"], before
        print(f"iOS {name}: base={'PASS' if before['passed'] else 'FAIL'} fixed=PASS")
    return runs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dart", default=shutil.which("dart"))
    parser.add_argument("--base-ref", default=BASE)
    parser.add_argument("--flutter", help="Also compare iOS API readiness using this Flutter SDK (offline)")
    parser.add_argument("--output", type=pathlib.Path)
    args = parser.parse_args()
    if not args.dart:
        parser.error("Dart SDK not found; pass --dart /path/to/dart")
    dart = str(pathlib.Path(args.dart).resolve())
    base = subprocess.check_output(
        ["git", "rev-parse", args.base_ref], cwd=ROOT, text=True
    ).strip()
    probe = (ROOT / PROBE).read_bytes()
    report = {
        "base_commit": base,
        "fixed_source": "working_tree",
        "dart_version": subprocess.check_output([dart, "--version"], text=True).strip(),
        "probe_sha256": hashlib.sha256(probe).hexdigest(),
        "scope": "Production Dart coordinator and optional iOS Dart API with simulated hardware/native replies; not physical iOS acceptance.",
        "runs": {},
    }
    with tempfile.TemporaryDirectory(prefix="pro167-comparison-") as temporary:
        for label in ("base", "fixed"):
            directory = pathlib.Path(temporary) / label
            hashes = {}
            for path in [*SOURCES, PROBE]:
                content = probe if path == PROBE else (
                    subprocess.check_output(["git", "show", f"{base}:{path.as_posix()}"], cwd=ROOT)
                    if label == "base" else (ROOT / path).read_bytes()
                )
                target = directory / path
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(content)
                hashes[path.as_posix()] = hashlib.sha256(content).hexdigest()
            run = subprocess.run(
                [dart, str(directory / PROBE)], cwd=directory,
                capture_output=True, text=True, timeout=30,
            )
            # Compilation/crashes cannot count as reproducing a behavior bug.
            try:
                observations = json.loads(run.stdout)
            except json.JSONDecodeError as error:
                raise RuntimeError(f"{label} probe did not execute:\n{run.stderr}") from error
            if run.returncode not in (0, 1) or not isinstance(observations, list):
                raise RuntimeError(f"{label} probe crashed: {run.stderr}")
            report["runs"][label] = {
                "exit_code": run.returncode,
                "source_sha256": hashes,
                "observations": observations,
            }
        if args.flutter:
            report["ios_readiness"] = compare_readiness(
                str(pathlib.Path(args.flutter).resolve()), base, temporary,
            )
    before = {r["scenario"]: r for r in report["runs"]["base"]["observations"]}
    after = {r["scenario"]: r for r in report["runs"]["fixed"]["observations"]}
    if before.keys() != after.keys() or len(before) != 7:
        raise AssertionError("Both runs must execute the same seven scenarios")
    for name in before:
        print(f"{name}: base={'PASS' if before[name]['passed'] else 'FAIL'} "
              f"fixed={'PASS' if after[name]['passed'] else 'FAIL'}")
        assert before[name]["passed"] == name.startswith("control_"), name
        assert after[name]["passed"], name
    report["comparison_passed"] = True
    report["summary"] = {
        "base_failures_reproduced": 6 if args.flutter else 5,
        "fixed_scenarios_passed": 10 if args.flutter else 7,
        "controls_passed_on_both": 4 if args.flutter else 2,
    }
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n")
    print(f"PASS: {report['summary']}")


if __name__ == "__main__":
    main()
