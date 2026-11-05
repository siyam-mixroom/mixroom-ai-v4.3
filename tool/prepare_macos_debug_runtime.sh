#!/usr/bin/env bash

set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 /path/to/Mixroom.app" >&2
  exit 64
fi

if [[ "${CONFIGURATION:-Debug}" != "Debug" ]]; then
  exit 0
fi

app_path="$1"
project_path="$(cd "$(dirname "$0")/.." && pwd)"
fallback_path="${MIXROOM_DYLIB_FALLBACK_DIR:-/Applications/Mixroom.app/Contents/Frameworks}"
frameworks_path="$app_path/Contents/Frameworks"
signing_identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"

if [[ ! -d "$fallback_path" ]]; then
  echo "FFmpeg runtime fallback was not found: $fallback_path" >&2
  echo "Set MIXROOM_DYLIB_FALLBACK_DIR to a directory containing the bundled macOS dylibs." >&2
  exit 1
fi

MIXROOM_DYLIB_FALLBACK_DIR="$fallback_path" \
  /bin/bash "$project_path/tool/bundle_macos_homebrew_dylibs.sh" "$app_path"

for framework_name in \
  ffmpegkit libavcodec libavdevice libavfilter libavformat libavutil libswresample libswscale; do
  framework_path="$frameworks_path/$framework_name.framework"
  [[ -d "$framework_path" ]] || continue
  /usr/bin/codesign --force --sign "$signing_identity" "$framework_path"
done

for dylib_path in "$frameworks_path"/*.dylib; do
  [[ -f "$dylib_path" ]] || continue
  /usr/bin/codesign --force --sign "$signing_identity" "$dylib_path"
done

/usr/bin/codesign --force --sign "$signing_identity" \
  --preserve-metadata=identifier,entitlements,requirements,flags,runtime \
  "$app_path"

echo "Prepared FFmpeg runtime libraries for local macOS debugging."
