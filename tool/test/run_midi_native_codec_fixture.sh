#!/usr/bin/env bash
# A disposable application with the repository's Flutter MIDI codec and JUCE plugin.
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 || ! "$1" =~ ^(android|ios|macos|windows)$ ||
      ! "${3:-codec}" =~ ^(codec|graph)$ ]]; then
  echo "Usage: $0 android|ios|macos|windows <Flutter device ID> [codec|graph]" >&2
  exit 64
fi
platform="$1"
device="$2"
variant="${3:-codec}"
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
for path in ai/ai_gain_units.dart helpers/standard_midi_file.dart helpers/general_midi_bank.dart \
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
  crypto: ^3.0.6
  collection: ^1.19.1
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

if [[ "$platform" == ios && -n "${MIXROOM_IOS_ONNXRUNTIME_PODS:-}" ]]; then
  # The production app's FFmpeg dependency needs a Rosetta simulator. This
  # minimal fixture does not link FFmpeg, so use the simulator's native slice.
  sed "/EXCLUDED_ARCHS\[sdk=iphonesimulator\*\].*'arm64'/d" \
    "$repo/ios/Podfile" > "$app/ios/Podfile"
fi

cd "$app"
"$flutter_bin" pub get
if [[ "$variant" == graph ]]; then
  python3 "$repo/tool/fixtures/write_synthetic_gm_bank.py" "$scratch/graph.sf2"
  cp "$repo/integration_test/general_midi_graph_native_test.dart" integration_test/
  if [[ "$platform" == windows ]]; then
    "$flutter_bin" build windows --debug --no-pub \
      --target=integration_test/general_midi_graph_native_test.dart
    powershell.exe -NoProfile -NonInteractive -File \
      "$(cygpath -w "$repo/tool/test/run_midi_codec_windows_process.ps1")" \
      -Application "$(cygpath -w "$app/build/windows/x64/runner/Debug/midi_bridge_fixture.exe")" \
      -Mode graph -BankFile "$(cygpath -w "$scratch/graph.sf2")"
    exit
  fi
  bank="$(base64 < "$scratch/graph.sf2" | tr -d '\r\n')"
  if [[ "$platform" == ios && "${MIXROOM_TEST_GM_IOS_DEVICE_PROOF:-false}" == true ]]; then
    proof_name="midi-graph-$(uuidgen).txt"
    # An AOT development build can launch independently of the Dart debugger.
    "$flutter_bin" build ios --profile --no-pub \
      --dart-define=MIXROOM_TEST_GM_GRAPH_BANK="$bank" \
      --dart-define=MIXROOM_TEST_GM_IOS_PROOF_NAME="$proof_name" \
      --target=integration_test/general_midi_graph_native_test.dart
    ios_app="$app/build/ios/iphoneos/Runner.app"
    bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$ios_app/Info.plist")"
    xcrun devicectl device install app --timeout 75 --device "$device" "$ios_app"
    xcrun devicectl device process launch --timeout 30 --device "$device" \
      --terminate-existing "$bundle_id"
    for (( attempt=0; attempt<20; ++attempt )); do
      if xcrun devicectl device copy from --timeout 5 --device "$device" \
          --domain-type appDataContainer --domain-identifier "$bundle_id" \
          --source "tmp/$proof_name" --destination "$scratch/$proof_name" \
          > "$scratch/device-proof-copy.log" 2>&1; then
        cat "$scratch/$proof_name"
        [[ "$(cat "$scratch/$proof_name")" == native-midi-graph:ios ]]
        exit
      fi
      sleep 2
    done
    cat "$scratch/device-proof-copy.log" >&2
    echo "The paired iOS app did not return a fresh native MIDI proof." >&2
    exit 1
  fi
  "$flutter_bin" test --no-pub --reporter expanded -d "$device" \
    --dart-define=MIXROOM_TEST_GM_GRAPH_BANK="$bank" \
    --dart-define=MIXROOM_TEST_GM_IOS_LEGACY="${MIXROOM_TEST_GM_IOS_LEGACY:-false}" \
    integration_test/general_midi_graph_native_test.dart
  exit
fi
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
