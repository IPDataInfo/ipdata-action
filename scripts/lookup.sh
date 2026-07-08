#!/usr/bin/env bash
# Composite-action entrypoint for ipdata-action.
# Reads INPUT_IP / INPUT_API_KEY / INPUT_HOST (mirrors `${{ inputs.* }}` wired
# as env vars in action.yml), queries the ipdata.info /json/{ip} endpoint,
# and writes outputs to $GITHUB_OUTPUT.
set -euo pipefail

ip="${INPUT_IP:-}"
api_key="${INPUT_API_KEY:-}"
host="${INPUT_HOST:-https://ipdata.info}"

if [[ -z "$ip" ]]; then
  echo "::error::ipdata-action: input 'ip' is required" >&2
  exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
  echo "::error::ipdata-action: 'jq' is required but not found on this runner. GitHub-hosted ubuntu/macOS/windows runners include it by default; self-hosted runners must install it." >&2
  exit 1
fi

# Trim any trailing slash on host so "$host/json/$ip" never doubles up.
host="${host%/}"

curl_args=(
  -sS
  --fail-with-body
  -H "Accept: application/json"
  -w '\n%{http_code}'
)

if [[ -n "$api_key" ]]; then
  # Mask the key before it can ever hit the logs.
  echo "::add-mask::$api_key"
  curl_args+=(-H "X-Api-Key: $api_key")
fi

url="$host/json/$ip"

set +e
response="$(curl "${curl_args[@]}" "$url")"
curl_exit=$?
set -e

http_code="${response##*$'\n'}"
body="${response%$'\n'*}"

if [[ $curl_exit -ne 0 || ! "$http_code" =~ ^2 ]]; then
  err_msg="$(printf '%s' "$body" | jq -r '.error // empty' 2>/dev/null || true)"
  if [[ -z "$err_msg" ]]; then
    err_msg="request to $url failed (curl exit $curl_exit, http $http_code)"
  fi
  echo "::error::ipdata-action: $err_msg" >&2
  exit 1
fi

if ! printf '%s' "$body" | jq -e . >/dev/null 2>&1; then
  echo "::error::ipdata-action: response was not valid JSON" >&2
  exit 1
fi

country="$(printf '%s' "$body" | jq -r '.country // ""')"
country_code="$(printf '%s' "$body" | jq -r '.country_code // ""')"
asn="$(printf '%s' "$body" | jq -r '.asn // ""')"
asn_org="$(printf '%s' "$body" | jq -r '.asn_org // ""')"
is_proxy="$(printf '%s' "$body" | jq -r '.is_proxy // (.security.proxy // false)')"
threat_listed="$(printf '%s' "$body" | jq -r '
  (.security.tor // false) or
  (.security.proxy // false) or
  (.security.vpn // false) or
  (.security.hosting // false)
')"

{
  echo "country=$country"
  echo "country_code=$country_code"
  echo "asn=$asn"
  echo "asn_org=$asn_org"
  echo "is_proxy=$is_proxy"
  echo "threat_listed=$threat_listed"
  echo "json<<IPDATA_ACTION_JSON_EOF"
  printf '%s\n' "$body"
  echo "IPDATA_ACTION_JSON_EOF"
} >> "$GITHUB_OUTPUT"
