#!/usr/bin/env python3
"""Execute production iOS startup/clock decisions with controlled hardware facts.

Uses Foundation on macOS, not an iOS simulator or physical audio device. The
startup method, preference guard, and clock/open helpers are extracted verbatim
from the plugin. AVAudioSession/JuceBridge are the test doubles.
"""
import argparse
import hashlib
import json
import pathlib
import re
import subprocess
import tempfile


ROOT = pathlib.Path(__file__).resolve().parents[1]
PLUGIN = pathlib.Path("juce_audio_engine/ios/Classes/JuceAudioEnginePlugin.m")
PROBE = ROOT / "tool/probes/pro167_ios_playback_probe.m"


def extract(source, pattern):
    match = re.search(pattern, source, re.MULTILINE | re.DOTALL)
    if not match:
        raise ValueError(f"Production code not found: {pattern}")
    return match.group(0)


def run_probe(source, directory):
    startup = extract(source, r"^- \(NSDictionary<NSString \*, id> \*\)initialisePlaybackV2 \{.*?^\}")
    properties = []
    for name in sorted(set(re.findall(r"self\.(\w+)", startup))):
        properties.append(extract(source, rf"^@property[^\n]*\b{re.escape(name)};"))
    helpers = []
    for name in (
        "MixroomIOSOutputIdentityIsObservable", "MixroomIOSOutputIdentitiesMatch",
        "MixroomIOSOutputIsBluetoothDuplex", "MixroomIOSOutputIsBluetooth",
        "MixroomHardwareSampleRatePreferenceIsSupported",
        "MixroomHardwareBufferPreferenceIsSupported",
        "MixroomIOSPlaybackOpenRate", "MixroomIOSPlaybackOpenBuffer",
        "MixroomIOSPlaybackSnapshotMatchesClock",
    ):
        helpers.append(extract(source, rf"^static (?:BOOL|double|NSInteger) {name}\(.*?^\}}"))
    guard = extract(source, r"        const BOOL recoveryPlaybackPreferencesValid =.*?;")
    probe = PROBE.read_text()
    for token, replacement in {
        "PRODUCTION_PROPERTIES": "\n".join(properties),
        "PRODUCTION_HELPERS": "\n\n".join(helpers),
        "PRODUCTION_STARTUP": startup,
        "PRODUCTION_RECOVERY_GUARD": guard,
    }.items():
        assert probe.count(token) == 1, token
        probe = probe.replace(token, replacement)
    path = directory / "ios_playback_probe.m"
    path.write_text(probe)
    binary = directory / "ios_playback_probe"
    subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-framework", "Foundation",
        "-Werror", str(path), "-o", str(binary),
    ], check=True, capture_output=True, text=True, timeout=60)
    run = subprocess.run([str(binary)], capture_output=True, text=True, timeout=30)
    observations = json.loads(run.stdout)
    if run.returncode not in (0, 1) or not isinstance(observations, list):
        raise RuntimeError(f"Native probe crashed: {run.stderr}")
    assert len(observations) == len({item["scenario"] for item in observations}) == 9, "All nine scenarios must execute"
    assert run.returncode == (0 if all(item["passed"] for item in observations) else 1)
    return {"exit_code": run.returncode,
            "source_sha256": hashlib.sha256(source.encode()).hexdigest(),
            "probe_sha256": hashlib.sha256(PROBE.read_bytes()).hexdigest(),
            "observations": observations}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compare-base", help="Compare the same native probe against this git revision")
    parser.add_argument("--output", type=pathlib.Path)
    args = parser.parse_args()
    report = {"scope": "Production native startup/clock decisions; simulated AVAudioSession and JUCE facts, no physical audio.",
              "runs": {}}
    with tempfile.TemporaryDirectory(prefix="pro167-ios-playback-") as temporary:
        sources = {"fixed": ROOT.joinpath(PLUGIN).read_text()}
        if args.compare_base:
            report["base_commit"] = subprocess.check_output(
                ["git", "rev-parse", args.compare_base], cwd=ROOT, text=True,
            ).strip()
            sources = {"base": subprocess.check_output(
                ["git", "show", f"{report['base_commit']}:{PLUGIN.as_posix()}"], cwd=ROOT, text=True,
            ), **sources}
        for label, source in sources.items():
            directory = pathlib.Path(temporary) / label
            directory.mkdir()
            try:
                report["runs"][label] = run_probe(source, directory)
            except subprocess.CalledProcessError as error:
                raise RuntimeError(f"{label} native probe failed to build:\n{error.stderr}") from error
    for label, run in report["runs"].items():
        for observation in run["observations"]:
            print(f"{label}: {'PASS' if observation['passed'] else 'FAIL'} {observation['scenario']} ({observation['checks']} checks)")
    assert all(item["passed"] for item in report["runs"]["fixed"]["observations"]), "Fixed regressions failed"
    if args.compare_base:
        base = report["runs"]["base"]["observations"]
        fixed = report["runs"]["fixed"]["observations"]
        assert [item["scenario"] for item in base] == [item["scenario"] for item in fixed]
        assert all(item["passed"] == item["scenario"].startswith("control:") for item in base), "Unexpected base behavior"
        report["summary"] = {
            "base_failures_reproduced": sum(not item["passed"] for item in base),
            "fixed_scenarios_passed": len(fixed),
            "controls_passed_on_both": sum(item["passed"] for item in base),
        }
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
