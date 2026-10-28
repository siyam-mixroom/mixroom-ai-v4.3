#!/usr/bin/env bash
set -euo pipefail

# Publish a previously tested installer to the same dedicated R2 bucket as macOS.
# Usage: AWS_PROFILE=andrew-admin bash tool/publish_windows_installer.sh path/to/Mixroom-Setup.exe [--version 1.4.2]
[[ ( $# == 1 || ( $# == 3 && "$2" == --version ) ) && -f "$1" ]] || { echo 'Usage: publish_windows_installer.sh path/to/Mixroom-Setup.exe [--version 1.4.2]' >&2; exit 2; }
installer="$1"
version="${3:-}"
if [[ -n "$version" && ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo 'Version must have the form 1.2.3.' >&2; exit 2
fi
[[ "$(LC_ALL=C head -c 2 "$installer")" == MZ ]] || { echo 'Installer is not a Windows executable.' >&2; exit 2; }
hash="$(shasum -a 256 "$installer" | awk '{print $1}')"
bucket="${MIXROOM_R2_DOWNLOADS_BUCKET:-mixroom-downloads-prod}"
endpoint="${MIXROOM_R2_ENDPOINT_URL:-https://4b907b155366fa8b00120bffa3a6f8b2.r2.cloudflarestorage.com}"
region="${MIXROOM_AWS_REGION:-ap-northeast-2}"
access_key="${MIXROOM_R2_ACCESS_KEY_ID:-}"
secret_key="${MIXROOM_R2_SECRET_ACCESS_KEY:-}"
if [[ -z "$access_key" ]]; then
  access_key="$(aws ssm get-parameter --name /mixroom/prod/r2/downloads/access-key-id --query Parameter.Value --output text --region "$region")"
fi
if [[ -z "$secret_key" ]]; then
  secret_key="$(aws ssm get-parameter --name /mixroom/prod/r2/downloads/secret-access-key --with-decryption --query Parameter.Value --output text --region "$region")"
fi
[[ -n "$access_key" && -n "$secret_key" && "$access_key" != None && "$secret_key" != None ]] || { echo 'R2 credentials unavailable.' >&2; exit 1; }
policy_file=""
if [[ -n "$version" ]]; then
  policy_file="$(mktemp "${TMPDIR:-/tmp}/mixroom-windows-policy.XXXXXX")"
  trap 'rm -f "$policy_file"' EXIT
  aws s3 cp 's3://mixroom-magnitude-models-prod/app-update/version-policy.json' "$policy_file" --region "$region" --only-show-errors
  python3 - "$policy_file" "$version" <<'PY'
import json, pathlib, re, sys
path = pathlib.Path(sys.argv[1])
policy = json.loads(path.read_text(encoding="utf-8"))
if not isinstance(policy, dict):
    raise SystemExit("Invalid update policy")
current = policy.get("windows", {})
if not isinstance(current, dict):
    raise SystemExit("Invalid Windows update policy")
old = str(current.get("latestVersion", ""))
if old and (not re.fullmatch(r"\d+\.\d+\.\d+", old) or tuple(map(int, sys.argv[2].split('.'))) < tuple(map(int, old.split('.')))):
    raise SystemExit("Refusing to replace a newer or unrecognized Windows version")
policy["windows"] = {"latestVersion": sys.argv[2], "minSupportedVersion": "", "promptCadenceHours": 24}
path.write_text(json.dumps(policy, indent=2) + "\n", encoding="utf-8")
PY
fi
r2() {
  AWS_ACCESS_KEY_ID="$access_key" AWS_SECRET_ACCESS_KEY="$secret_key" AWS_DEFAULT_REGION=auto aws --endpoint-url "$endpoint" "$@"
}
immutable="windows/releases/$hash/Mixroom-Setup.exe"
r2 s3 cp "$installer" "s3://$bucket/$immutable" --content-type application/vnd.microsoft.portable-executable --cache-control 'public, max-age=31536000, immutable' --only-show-errors
r2 s3 cp "$installer" "s3://$bucket/windows/Mixroom-Setup.exe" --content-type application/vnd.microsoft.portable-executable --content-disposition 'attachment; filename="Mixroom-Setup.exe"' --cache-control 'public, max-age=300, must-revalidate' --only-show-errors
if [[ -n "$policy_file" ]]; then
  aws s3 cp "$policy_file" 's3://mixroom-magnitude-models-prod/app-update/version-policy.json' --region "$region" --content-type application/json --cache-control 'public, max-age=300' --only-show-errors
  aws cloudfront create-invalidation --distribution-id E9GVRRNS9G2HJ --paths '/app-update/version-policy.json' >/dev/null
fi
printf 'Published SHA-256 %s\nStable URL: https://www.mixroom.ai/downloads/windows/Mixroom-Setup.exe\n' "$hash"
