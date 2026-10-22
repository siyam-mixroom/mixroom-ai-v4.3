#!/usr/bin/env python3
"""Render current production hosted-instrument/effect PCM.

The default uses deterministic hosted plugins and needs an existing Debug engine
build for JUCE/platform link dependencies. To include installed plugin evidence:
  --instrument 'AudioUnit:Synths/aumu,dls ,appl' --effect /path/to/effect.vst3
The test compiles JuceEngine.cpp from this checkout, not the cached renderer.
"""
import argparse
import hashlib
import json
import pathlib
import subprocess
import tempfile
import shutil

ROOT = pathlib.Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--instrument", default="synthetic")
parser.add_argument("--output-dir", type=pathlib.Path)
parser.add_argument("--report", type=pathlib.Path)
parser.add_argument("--effect", default="/Library/Audio/Plug-Ins/VST3/OTT.vst3")
parser.add_argument("--engine-build-root", type=pathlib.Path, default=ROOT)
args = parser.parse_args()
library = args.engine_build_root / "build/macos/Build/Products/Debug/juce_audio_engine/juce_audio_engine.framework/Versions/A/juce_audio_engine"
if not library.is_file():
    raise SystemExit("Build macOS Debug first to provide the production JUCE engine.")

with tempfile.TemporaryDirectory(prefix="pro203-export-pcm-") as temporary:
    binary = pathlib.Path(temporary) / "compatible_export_pcm_test"
    command = [
        "xcrun", "clang++", "-std=c++20", "-O1", "-fno-access-control",
        "-Wno-deprecated-declarations", "-mmacosx-version-min=14.0",
        "-DDEBUG=1", "-D_DEBUG=1", "-DJUCE_GLOBAL_MODULE_SETTINGS_INCLUDED=1",
        "-DJUCE_PLUGINHOST_AU=1", "-DJUCE_PLUGINHOST_VST3=1", "-DJUCE_PLUGINHOST_VST=0",
        "-DJUCE_WEB_BROWSER=0", "-DJUCE_USE_CURL=0", "-DJUCE_USE_CAMERA=0",
        "-DJUCE_DONT_DECLARE_PROJECTINFO=1", "-DJUCE_MODAL_LOOPS_PERMITTED=1",
        "-DJUCE_USE_HARFBUZZ=0", "-DJUCE_STRICT_REFCOUNTEDPOINTER=1",
        "-I", str(ROOT / "juce_audio_engine/android/src/main/cpp/juce/modules"),
        str(ROOT / "juce_audio_engine/native/tests/compatible_export_pcm_test.cpp"), str(library),
    ]
    for framework in ("Cocoa", "AVFoundation", "CoreServices", "IOKit", "Security",
                      "QuartzCore", "CoreImage", "CoreVideo", "CoreAudio", "CoreAudioKit",
                      "CoreMIDI", "AudioUnit", "AudioToolbox", "Accelerate"):
        command += ["-framework", framework]
    # Linking JuceEngine also pulls its production platform/logging bridges.
    for framework in (
        args.engine_build_root / "build/macos/Build/Products/Debug/Mixroom.app/Contents/Frameworks/FlutterMacOS.framework",
        args.engine_build_root / "build/macos/Build/Products/Debug/onnxruntime-objc/onnxruntime_objc.framework",
        args.engine_build_root / "macos/Pods/onnxruntime-c/onnxruntime.xcframework/macos-arm64_x86_64/onnxruntime.framework",
    ):
        if not framework.is_dir():
            raise SystemExit(f"Missing build dependency: {framework}")
        command += ["-F", str(framework.parent), "-framework", framework.stem,
                    f"-Wl,-rpath,{framework.parent}"]
    subprocess.run(command + ["-o", str(binary)], check=True)
    run = subprocess.run([str(binary), temporary, str(args.instrument), str(args.effect)], capture_output=True, text=True, timeout=180)
    print(run.stdout, end="")
    print(run.stderr, end="")
    run.check_returncode()
    if args.output_dir:
        args.output_dir.mkdir(parents=True, exist_ok=True)
        for wav in pathlib.Path(temporary).glob("*.wav"):
            shutil.copy2(wav, args.output_dir / wav.name)
    if args.report:
        report = {
            "scope": "Current production offline renderer; deterministic hosted synth/effects plus optional installed plugins; no physical mobile playback.",
            "instrument": args.instrument,
            "effect": args.effect if args.instrument != "synthetic" else None,
            "measured_output": run.stdout.splitlines(),
            "source_sha256": {str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
                              for path in [ROOT / "juce_audio_engine/ios/Classes/JuceEngine.cpp",
                                           ROOT / "juce_audio_engine/ios/Classes/JuceEngine.h",
                                           ROOT / "juce_audio_engine/native/tests/compatible_export_pcm_test.cpp"]},
            "native_dependency_sha256": hashlib.sha256(library.read_bytes()).hexdigest(),
        }
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, indent=2) + "\n")
