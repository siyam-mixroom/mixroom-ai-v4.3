#!/usr/bin/env python3
"""Exercise the production independent-input policy without opening hardware."""
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="pro39-input-policy-") as temporary:
    binary = pathlib.Path(temporary) / "prepared_input_policy_test"
    subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-framework", "Foundation",
        str(root / "juce_audio_engine/native/tests/prepared_input_policy_test.m"),
        "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True)
