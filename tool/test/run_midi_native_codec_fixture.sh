#!/usr/bin/env bash
# A disposable application with the repository's Flutter MIDI codec and JUCE plugin.
set -euo pipefail

if [[ $# -ne 2 || ! "$1" =~ ^(android|ios|macos|windows)$ ]]; then
  echo "Usage: $0 android|ios|macos|windows <Flutter device ID>" >&2
  exit 64
fi
platform="$1"
device="$2"
repo="$(cd "$(dirname "$0")/../.." && pwd)"
if [[ "$platform" == windows ]]; then
  # A short path keeps the vendored JUCE include paths within MSVC limits.
  temp_root="$(cygpath -u "${RUNNER_TEMP:-${TEMP:?Set a Windows temp directory}}")"
  scratch="$(mktemp -d "$temp_root/m.XXXXXX")"
else
  scratch="$(mktemp -d "${TMPDIR:-/tmp}/mixroom-midi-codec.XXXXXX")"
fi
trap 'rm -rf -- "$scratch"' EXIT
app="$scratch/a"
flutter_bin="${FLUTTER:-flutter}"
"$flutter_bin" create --platforms="$platform" --org com.mixroom.fixture \
  --project-name midi_bridge_fixture --no-pub "$app"

mkdir -p "$app"/lib/{ai,helpers,models} "$app/integration_test"
for path in ai/ai_gain_units.dart helpers/standard_midi_file.dart \
  helpers/midi_performance.dart models/models.dart models/project_comment_clip_source.dart; do
  sed 's/package:mixroom\//package:midi_bridge_fixture\//g' "$repo/lib/$path" > "$app/lib/$path"
done
for file in midi_codec_native_test.dart midi_codec_native_checks.dart midi_codec_native_entrypoint.dart; do
  sed 's/package:mixroom\//package:midi_bridge_fixture\//g' \
    "$repo/integration_test/$file" > "$app/integration_test/$file"
done

plugin_path=juce_audio_engine
if [[ "$platform" == windows ]]; then
  plugin_path="$(cygpath -m "$repo/juce_audio_engine")"
  plugin_path="${plugin_path//\'/\'\'}"
else
  ln -s "$repo/juce_audio_engine" "$app/juce_audio_engine"
fi

cat > "$app/pubspec.yaml" <<EOF
name: midi_bridge_fixture
publish_to: none
environment:
  sdk: '>=3.6.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  juce_audio_engine:
    path: '$plugin_path'
dev_dependencies:
  flutter_test:
    sdk: flutter
  integration_test:
    sdk: flutter
EOF

if [[ "$platform" == android ]]; then
  gradle="$app/android/app/build.gradle.kts"
  sed 's/minSdk = flutter.minSdkVersion/minSdk = 29/' "$gradle" > "$gradle.fixture"
  mv "$gradle.fixture" "$gradle"
fi

cd "$app"
"$flutter_bin" pub get
if [[ "$platform" == windows ]]; then
  "$flutter_bin" build windows --debug --no-pub \
    --target=integration_test/midi_codec_native_entrypoint.dart
  powershell.exe -NoProfile -NonInteractive -File \
    "$(cygpath -w "$repo/tool/test/run_midi_codec_windows_process.ps1")" \
    -Application "$(cygpath -w "$app/build/windows/x64/runner/Debug/midi_bridge_fixture.exe")"
  exit
fi
"$flutter_bin" test --no-pub --reporter expanded -d "$device" \
  integration_test/midi_codec_native_test.dart
