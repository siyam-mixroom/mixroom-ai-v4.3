#!/usr/bin/env python3
"""Test production built-in automation UI reads against a built macOS JUCE library."""
import argparse
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--build-root", type=pathlib.Path, default=root)
args = parser.parse_args()
products = args.build_root / "build/macos/Build/Products/Debug"
library = products / "juce_audio_engine/juce_audio_engine.framework/Versions/A/juce_audio_engine"
if not library.is_file():
    raise SystemExit("Build macOS Debug first to provide the JUCE library.")

with tempfile.TemporaryDirectory(prefix="pro182-automation-ui-") as temporary:
    binary = pathlib.Path(temporary) / "automation_parameter_ui_test"
    command = [
        "xcrun", "clang++", "-std=c++20", "-O1", "-Wno-deprecated-declarations",
        "-mmacosx-version-min=14.0", "-DDEBUG=1", "-D_DEBUG=1",
        "-DJUCE_GLOBAL_MODULE_SETTINGS_INCLUDED=1", "-DJUCE_PLUGINHOST_AU=1",
        "-DJUCE_PLUGINHOST_VST3=1", "-DJUCE_PLUGINHOST_VST=0", "-DJUCE_WEB_BROWSER=0",
        "-DJUCE_USE_CURL=0", "-DJUCE_USE_CAMERA=0", "-DJUCE_USE_HARFBUZZ=0",
        "-DJUCE_MODAL_LOOPS_PERMITTED=1", "-DJUCE_STRICT_REFCOUNTEDPOINTER=1",
        "-I", str(root / "juce_audio_engine/android/src/main/cpp/juce/modules"),
        str(root / "juce_audio_engine/native/tests/automation_parameter_ui_test.cpp"), str(library),
    ]
    for framework in ("Cocoa", "AVFoundation", "CoreServices", "IOKit", "Security",
                      "QuartzCore", "CoreImage", "CoreVideo", "CoreAudio", "CoreAudioKit",
                      "CoreMIDI", "AudioUnit", "AudioToolbox", "Accelerate"):
        command += ["-framework", framework]
    subprocess.run(command + ["-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
