#!/usr/bin/env python3
"""Run a populated production JUCE engine against a simulated output device."""
import argparse
import hashlib
import json
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--output", type=pathlib.Path, help="Write measured outcomes and source hashes")
args = parser.parse_args()
library = ROOT / "build/macos/Build/Products/Debug/juce_audio_engine/juce_audio_engine.framework/Versions/A/juce_audio_engine"
if not library.is_file():
    raise SystemExit("Build macOS Debug first to provide the production JUCE engine.")

with tempfile.TemporaryDirectory(prefix="pro167-project-recovery-") as temporary:
    binary = pathlib.Path(temporary) / "audio_recovery_project_test"
    command = [
        "xcrun", "clang++", "-std=c++20", "-O1", "-fno-access-control",
        "-Wno-deprecated-declarations", "-mmacosx-version-min=14.0",
        "-DDEBUG=1", "-D_DEBUG=1", "-DJUCE_GLOBAL_MODULE_SETTINGS_INCLUDED=1",
        "-DJUCE_PLUGINHOST_AU=1", "-DJUCE_PLUGINHOST_VST3=1", "-DJUCE_PLUGINHOST_VST=0",
        "-DJUCE_WEB_BROWSER=0", "-DJUCE_USE_CURL=0", "-DJUCE_USE_CAMERA=0",
        "-DJUCE_DONT_DECLARE_PROJECTINFO=1", "-DJUCE_MODAL_LOOPS_PERMITTED=1",
        "-DJUCE_USE_HARFBUZZ=0", "-DJUCE_STRICT_REFCOUNTEDPOINTER=1",
        "-I", str(ROOT / "juce_audio_engine/android/src/main/cpp/juce/modules"),
        str(ROOT / "juce_audio_engine/native/tests/audio_recovery_project_test.cpp"), str(library),
    ]
    for framework in ("Cocoa", "AVFoundation", "CoreServices", "IOKit", "Security",
                      "QuartzCore", "CoreImage", "CoreVideo", "CoreAudio", "CoreAudioKit",
                      "CoreMIDI", "AudioUnit", "AudioToolbox", "Accelerate"):
        command += ["-framework", framework]
    # Linking JuceEngine also pulls its production platform/logging bridges.
    for framework in (
        ROOT / "build/macos/Build/Products/Debug/Mixroom.app/Contents/Frameworks/FlutterMacOS.framework",
        ROOT / "build/macos/Build/Products/Debug/onnxruntime-objc/onnxruntime_objc.framework",
        ROOT / "macos/Pods/onnxruntime-c/onnxruntime.xcframework/macos-arm64_x86_64/onnxruntime.framework",
    ):
        if not framework.is_dir():
            raise SystemExit(f"Missing build dependency: {framework}")
        command += ["-F", str(framework.parent), "-framework", framework.stem,
                    f"-Wl,-rpath,{framework.parent}"]
    subprocess.run(command + ["-o", str(binary)], check=True)
    run = subprocess.run([str(binary), temporary], capture_output=True, text=True, timeout=60)
    print(run.stdout, end="")
    print(run.stderr, end="")
    run.check_returncode()
    outcomes = [line.removeprefix("PRO167_RESULT ") for line in run.stdout.splitlines()
                if line.startswith("PRO167_RESULT ")]
    assert len(outcomes) == 1, "Native test must execute and emit measured results"
    report = {
        "scope": "Production macOS JuceEngine reopen/graph/callback/export code with a simulated output device; no physical iOS lock, calls, Siri, or speaker audibility.",
        "outcomes": json.loads(outcomes[0]),
        "source_sha256": {str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
                          for path in (
                              ROOT / "juce_audio_engine/ios/Classes/JuceEngine.cpp",
                              ROOT / "juce_audio_engine/ios/Classes/JuceEngine.h",
                              ROOT / "juce_audio_engine/native/tests/audio_recovery_project_test.cpp",
                              ROOT / "juce_audio_engine/android/src/main/cpp/juce/modules/juce_audio_processors/processors/juce_AudioProcessorGraph.cpp",
                              ROOT / "juce_audio_engine/android/src/main/cpp/juce/modules/juce_audio_processors/processors/juce_AudioProcessorGraph.h",
                          )},
        "native_library_sha256": hashlib.sha256(library.read_bytes()).hexdigest(),
    }
    assert report["outcomes"]["cycles"] == 20 and report["outcomes"]["injectedFailedOpens"] == 5
    assert report["outcomes"]["shutdownMemoryCycles"] == 20
    assert report["outcomes"]["idleDeleteUndoCycles"] == 20
    assert report["outcomes"]["cleanupYieldsWhileBusy"] is True
    assert report["outcomes"]["minimumAudioOnlyEnergy"] > 0 and report["outcomes"]["minimumMidiOnlyEnergy"] > 0
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n")
