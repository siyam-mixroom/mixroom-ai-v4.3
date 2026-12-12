#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/mixroom-midi-write.XXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch/project"
ln -s "$scratch/project" "$scratch/alias"
printf '%s\n' '{"name":"Seed","projectId":"midi-race","midiPerformanceRevision":1,"tracks":[]}' \
  > "$scratch/project/project.json"

export MIXROOM_MIDI_PROJECT_RACE="$scratch"
flutter_bin="${FLUTTER:-flutter}"
MIXROOM_MIDI_PROJECT_RACE_WORKER=first "$flutter_bin" test --no-pub --reporter expanded \
  test/midi_project_process_test.dart > "$scratch/first.log" 2>&1 &
first=$!
MIXROOM_MIDI_PROJECT_RACE_WORKER=second "$flutter_bin" test --no-pub --reporter expanded \
  test/midi_project_process_test.dart > "$scratch/second.log" 2>&1 &
second=$!
for ((attempt=0; attempt<900; attempt++)); do
  if [[ -s "$scratch/first.ready" && -s "$scratch/second.ready" ]]; then
    touch "$scratch/go"
    break
  fi
  if ! kill -0 "$first" "$second" 2>/dev/null; then break; fi
  sleep 0.1
done
first_status=0
second_status=0
wait "$first" || first_status=$?
wait "$second" || second_status=$?
cat "$scratch/first.log" "$scratch/second.log"
if [[ "$first_status" != 0 || "$second_status" != 0 ]]; then exit 1; fi
[[ "$(cat "$scratch/first.ready")" != "$(cat "$scratch/second.ready")" ]]
outcomes="$(printf '%s\n' "$(cat "$scratch/first.outcome")" "$(cat "$scratch/second.outcome")" | sort)"
[[ "$outcomes" == $'committed\nstale' ]]
"${PYTHON:-python3}" - "$scratch/project/project.json" <<'PY'
import json
import sys
from pathlib import Path

project = json.loads(Path(sys.argv[1]).read_text())
assert project["midiPerformanceRevision"] == 2
assert project["name"] in {"first", "second"}
print("PASS: different app processes and aliased paths produced one commit and one stale-write rejection.")
PY
