#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 || "$(uname -s)" != Darwin ]]; then
  echo 'Usage: tool/package_macos_midi_test_app.sh built-debug-app.app new-test-app.app' >&2
  exit 64
fi

source_app="$1"
destination="$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2")"
source_assets="$source_app/Contents/Frameworks/App.framework/Resources/flutter_assets"
if [[ ! -f "$source_assets/kernel_blob.bin" || -e "$destination" || -L "$destination" ]]; then
  echo 'Use a debug build and a fresh test application destination.' >&2
  exit 65
fi

repo="$(cd "$(dirname "$0")/.." && pwd)"
cache="${MIXROOM_DEV_GM_DOWNLOAD_CACHE:-$HOME/Library/Caches/Mixroom/GeneralMIDI/0.2.0}"
mkdir -p "$cache"
scratch="$(mktemp -d "$(dirname "$destination")/.mixroom-midi-package.XXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
app="$scratch/Mixroom MIDI Test.app"
resources="$app/Contents/Resources/MixroomLocalGeneralMidi"
bank_directory="$resources/assets/general_midi"
notices="$resources/notices"
upstream=https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General

fetch() {
  local name="$1" hash="$2" limit="$3" target="$4"
  local file="$cache/$name"
  if ! [[ -f "$file" && "$(shasum -a 256 "$file" | cut -d ' ' -f 1)" == "$hash" ]]; then
    /usr/bin/curl --proto '=https' --proto-redir '=https' --fail --location --silent --show-error --max-time 120 --max-filesize "$limit" "$upstream/$name" -o "$scratch/$name"
    if [[ "$(shasum -a 256 "$scratch/$name" | cut -d ' ' -f 1)" != "$hash" ]]; then
      echo "Upstream ${name} did not match the pinned artifact." >&2
      exit 65
    fi
    /usr/bin/ditto "$scratch/$name" "$file"
  fi
  /usr/bin/ditto "$file" "$target/$name"
}

/usr/bin/ditto "$source_app" "$app"
mkdir -p "$bank_directory" "$notices"
fetch MuseScore_General.sf3 5b85b6c2c61d10b2b91cddd41efcce7b25cd31c8271d511c73afafbef20b6fa3 39900972 "$bank_directory"
fetch MuseScore_General_License.md 5ad8d737e13c7f01f5b9674872a82a92b4ba253603e8ed14b9db12293550b4b9 65536 "$bank_directory"
fetch VERSION 1f930dd1f133c1f97a94fe3acb8db34372cf4c01ffdb2b3ff4ca72f9494121e9 1024 "$notices"
fetch MuseScore_General_Readme.md e4ee85d097cda49a7926ea73e59ea8b7bb90d6ad715f82d20c6bfddf5dcfeb4c 65536 "$notices"
fetch MuseScore_General_Sample_Sources.csv cbec757614fa47d2ba71a2f1276bf010918261d94987cfb678352e9755e9bdd4 65536 "$notices"

awk '/^[[:space:]]+LICENSE [(]MIT[)]/ {capture=1; next} capture && /^\*\// {exit} capture { sub(/^   /, ""); print }' "$repo/juce_audio_engine/native/third_party/tinysoundfont/tsf.h" > "$notices/TinySoundFont-MIT.txt"
awk '/^ALTERNATIVE A - MIT License/ {capture=1; next} capture && /^---/ {exit} capture { print }' "$repo/juce_audio_engine/native/third_party/stb/stb_vorbis.c" > "$notices/stb_vorbis-MIT.txt"

/usr/bin/codesign --force --sign - --preserve-metadata=identifier,entitlements,flags,runtime "$app"
/usr/bin/codesign --verify --deep --strict "$app"
(
  cd "$repo"
  dart run tool/check_midi_release_assets.dart "$app/Contents/Frameworks/App.framework/Resources/flutter_assets"
  dart run tool/check_midi_release_assets.dart --local-macos-app "$app"
)
# Both paths are on the destination volume. Use the exclusive rename so a
# concurrent publisher cannot replace the bundle or move a bundle inside it.
python3 - "$app" "$destination" <<'PYTHON'
import ctypes
import errno
import os
import sys

source, destination = map(os.fsencode, sys.argv[1:])
rename = ctypes.CDLL(None, use_errno=True).renamex_np
rename.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
rename.restype = ctypes.c_int
rename_exclusive = 0x00000004  # Darwin RENAME_EXCL in sys/stdio.h.

if rename(source, destination, rename_exclusive) != 0:
    error = ctypes.get_errno()
    if error == errno.EEXIST:
        print('The test application destination was created by another process.', file=sys.stderr)
        sys.exit(73)
    raise OSError(error, os.strerror(error), os.fsdecode(destination))
PYTHON
printf 'Prepared local macOS General MIDI test app at %s\n' "$destination"
