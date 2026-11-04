#!/bin/bash
# PostToolUse hook: run `dart format` on any .dart file Claude edits or writes.
f=$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("tool_input",{}).get("file_path",""))')
case "$f" in
  *.dart) ;;
  *) exit 0 ;;
esac
case "$f" in
  */third_party/*|*/build/*|*/.dart_tool/*|*.g.dart|*.freezed.dart) exit 0 ;;
esac
[ -f "$f" ] || exit 0
dart_bin=$(command -v dart || echo "$HOME/MOSS/flutter/bin/dart")
"$dart_bin" format "$f" >/dev/null 2>&1 || true
exit 0
