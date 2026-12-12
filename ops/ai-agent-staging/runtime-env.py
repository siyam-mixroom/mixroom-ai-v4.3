"""Render the staging runtime files without exposing secret strings in logs."""

import json
import os
import re
import sys
import tempfile
from pathlib import Path
from urllib.parse import quote

try:
    data = json.loads(Path(sys.argv[1]).read_text())
except (ValueError, TypeError):
    raise SystemExit("Runtime secret must be a JSON object") from None


def required(key: str, minimum: int) -> str:
    value = data.get(key) if isinstance(data, dict) else None
    if (not isinstance(value, str) or len(value) < minimum or value != value.strip()
            or not value.isprintable()):
        raise SystemExit(f"Missing or invalid secret field {key}")
    return value


signing_raw = Path(sys.argv[2]).read_text().strip()
try:
    signing = json.loads(signing_raw)
except json.JSONDecodeError:
    signing = signing_raw
if isinstance(signing, dict):
    signing = next((str(signing[key]).strip() for key in ("secret", "jwt_secret", "app_auth_secret", "key")
                    if signing.get(key)), "")
signing_key = str(signing).strip()
if len(signing_key) < 32 or not signing_key.isprintable():
    raise SystemExit("Invalid dev App API signing secret")
admin_password = required("POSTGRES_PASSWORD", 32)
app_password = required("APP_POSTGRES_PASSWORD", 32)
if len({signing_key, admin_password, app_password}) != 3 or signing_key.startswith("dev-app-auth-secret-"):
    raise SystemExit("Runtime secrets must be separate staging credentials")
if any(re.fullmatch(r"[A-Za-z0-9_-]+", value) is None for value in (admin_password, app_password)):
    raise SystemExit("Use URL-safe random PostgreSQL passwords")
database = f"ai_agent:{quote(app_password, safe='')}@postgres:5432/ai_agent"
app = {
    "ENV": "staging",
    "AWS_DEFAULT_REGION": os.environ["AWS_REGION"],
    "AWS_USE_DUALSTACK_ENDPOINT": "true",
    "APIGW_MANAGEMENT_URL": os.environ["STAGING_SOCKET_URL"].replace("wss://", "https://", 1),
    "APIGW_BRIDGE_SECRET": Path(sys.argv[3]).read_text().strip(),
    "SESSION_STORE": "dynamo",
    "AWS_REGION": os.environ["AWS_REGION"],
    "APP_AUTH_SECRET": signing_key,
    "APP_AUTH_ISSUER": os.environ["APP_AUTH_ISSUER"],
    "APP_AUTH_AUDIENCE": os.environ["APP_AUTH_AUDIENCE"],
    "WS_TOKEN_RECHECK_SECONDS": "30",
    "AUTH_ACCOUNTS_TABLE": os.environ["AUTH_ACCOUNTS_TABLE"],
    "AUTH_SESSIONS_TABLE": os.environ["AUTH_SESSIONS_TABLE"],
    "ENTITLEMENTS_BASE_URL": os.environ["APP_API_BASE_URL"],
    "DATABASE_URL": f"postgresql+asyncpg://{database}",
    "DATABASE_URL_SYNC": f"postgresql://{database}",
    "REDIS_URL": "redis://redis:6379/0",
    "COMPOSER_PROVIDER": "llm",
    "COMPOSER_MIDI_LLM_ENABLED": "false",
    "COMPOSER_WHOLE_SONG_PEAK_ENABLED": "false",
    "DOC_EMBEDDING_MODEL": "lexical-v1",
    "AGENT_BUDGET_USD": os.environ["AGENT_BUDGET_USD"],
    "AGENT_TOKEN_BUDGET": os.environ["AGENT_TOKEN_BUDGET"],
    "OPENAI_API_KEY": required("OPENAI_API_KEY", 16),
    "LANGFUSE_TRACING_ENABLED": "false",
}
db = {"POSTGRES_PASSWORD": admin_password, "APP_POSTGRES_PASSWORD": app_password}
os.umask(0o077)
directory = Path(os.environ["STAGING_CONFIG"])
for name, entries in (("app.env", app), ("db.env", db)):
    with tempfile.NamedTemporaryFile("w", dir=directory, delete=False) as env_file:
        for key, value in entries.items():
            env_file.write(f"{key}={value}\n")
    os.replace(env_file.name, directory / name)
