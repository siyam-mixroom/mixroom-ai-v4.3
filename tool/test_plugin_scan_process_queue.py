#!/usr/bin/env python3
"""Compile/run the isolated plugin scanner queue against real child processes, without audio."""
import pathlib
import subprocess
import sys
import tempfile

if sys.platform != "darwin":
    raise SystemExit("This test runner requires macOS and Xcode command-line tools.")
root = pathlib.Path(__file__).resolve().parents[1]
modules = root / "juce_audio_engine/android/src/main/cpp/juce/modules"
with tempfile.TemporaryDirectory(prefix="plugin-scan-queue-") as temporary:
    binary = pathlib.Path(temporary) / "plugin_scan_process_queue_test"
    command = ["xcrun", "clang++", "-std=c++17", "-O1", "-DNDEBUG=1",
               "-DJUCE_GLOBAL_MODULE_SETTINGS_INCLUDED=1", "-DJUCE_USE_CURL=0",
               "-I", str(modules),
               str(root / "juce_audio_engine/native/tests/plugin_scan_process_queue_test.cpp"),
               str(modules / "juce_core/juce_core.mm"),
               str(modules / "juce_core/juce_core_CompilationTime.cpp")]
    for framework in ("Cocoa", "CoreServices", "IOKit", "Security"):
        command += ["-framework", framework]
    subprocess.run(command + ["-o", str(binary)], check=True)
    subprocess.run([str(binary), *sys.argv[1:]], check=True)
