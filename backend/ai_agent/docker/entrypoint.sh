#!/bin/sh
# The named volume contains Linux dependencies regardless of the host's .venv.
set -eu
if [ ! -x /app/.venv/bin/python ]; then
  echo "populating /app/.venv"
  uv sync --locked --extra dev
fi
exec "$@"
