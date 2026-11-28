#!/bin/sh
# The compose file mounts a named volume over /app/.venv so the Mac's .venv
# (a different OS and Python) is not what the container runs. Fill that volume
# once. uv sync writes a lock if one is missing; do not leave that file behind
# unless it was already in the project.
set -eu
if [ ! -x /app/.venv/bin/python ]; then
  echo "populating /app/.venv"
  lock_existed=0
  if [ -f /app/uv.lock ]; then
    lock_existed=1
  fi
  uv sync --extra dev
  if [ "$lock_existed" -eq 0 ]; then
    rm -f /app/uv.lock
  fi
fi
exec "$@"
