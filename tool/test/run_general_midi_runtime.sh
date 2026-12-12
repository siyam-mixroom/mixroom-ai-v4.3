#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd)"
modules="$repo/juce_audio_engine/android/src/main/cpp/juce/modules"
native="$repo/juce_audio_engine/native"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/mixroom-midi-runtime.XXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
bank="${1:-$scratch/test-gm.sf2}"
if [[ $# -eq 0 ]]; then
  "${PYTHON:-python3}" "$repo/tool/fixtures/write_synthetic_gm_bank.py" "$bank"
fi

compiler=("${CXX:-c++}")
language=()
link=(-pthread -ldl)
if [[ "$(uname -s)" == Darwin ]]; then
  compiler=(xcrun clang++)
  language=(-x objective-c++)
  link=(-framework Foundation -framework AppKit -framework IOKit
        -framework Security -framework AudioToolbox -framework CoreAudio
        -framework Accelerate)
fi

"${compiler[@]}" "${language[@]}" -std=c++17 -O2 -DNDEBUG \
  -DJUCE_GLOBAL_MODULE_SETTINGS_INCLUDED=1 -DJUCE_USE_CURL=0 \
  -I"$modules" -I"$native" \
  "$native/tests/general_midi_runtime_test.cpp" "$native/GeneralMidiPreview.cpp" \
  "$modules/juce_core/juce_core.cpp" \
  "$modules/juce_core/juce_core_CompilationTime.cpp" \
  "$modules/juce_audio_basics/juce_audio_basics.cpp" \
  "$modules/juce_audio_formats/juce_audio_formats.cpp" \
  "${link[@]}" -o "$scratch/runtime-test"
"$scratch/runtime-test" "$bank" "${@:2}"
