#!/bin/bash
# Optional IT-side Jamf adapter and offline Mac version checks.
set +x
set -euo pipefail
umask 077

die() { printf '%s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
Usage:
  bash mymac-app-versions.sh sync MAPPING.json SNAPSHOT.json
  bash mymac-app-versions.sh check SNAPSHOT.json MANAGED-TARGETS.json
  bash mymac-app-versions.sh inspect "/Applications/Example.app"

All commands use Python 3 on the admin machine. The check and inspect commands work offline.
Sync also requires jq, curl, and these environment variables from IT's secret store:
  JAMF_PRO_URL          HTTPS origin without /api
  JAMF_PRO_CLIENT_ID    API Client with Read Packages
  JAMF_PRO_SECRET       API Client secret
USAGE
}

helper=$(dirname -- "${BASH_SOURCE[0]}")/mymac-version-approvals.py

bounded_jq() { python3 "$helper" bounded-jq "$@"; }
limit_response() { python3 "$helper" limit-response "$1"; }

sync_catalog() (
  local mapping=$1 output=$2 origin token form stage entry package_id package expected rule source population
  command -v curl >/dev/null || die "curl is required for sync"
  command -v jq >/dev/null || die "jq is required for sync"
  stage=$(mktemp -d "$(dirname -- "$output")/.mymac-catalog.XXXXXXXX" 2>/dev/null) || die "Cannot stage snapshot output"
  trap 'rm -rf -- "$stage"' EXIT
  python3 "$helper" prepare-sync "$mapping" "$output" > "$stage/mapping.json"
  population=$(jq -er '.population' "$stage/mapping.json")
  jq -c '.targets[]' "$stage/mapping.json" > "$stage/mapping"
  while IFS= read -r entry; do
    if jq -e 'has("versionPattern")' <<< "$entry" >/dev/null; then
      rule=$(jq -r '.versionPattern' <<< "$entry")
      # The empty alternative always matches and adds one capture to the configured rule's capture count.
      bounded_jq -ne --arg pattern "$rule" '"" | match("(?:" + $pattern + ")|()") | (.captures | length) == 2' \
        >/dev/null 2>&1 || die "Jamf mapping expression must have exactly one capture"
    fi
  done < "$stage/mapping"

  origin=${JAMF_PRO_URL:-}
  origin=${origin%/}
  [[ $origin =~ ^https://[[:alnum:]][[:alnum:].-]*(:[0-9]+)?$ ]] ||
    die "Set JAMF_PRO_URL to your HTTPS Jamf origin without /api"
  [[ -n ${JAMF_PRO_CLIENT_ID:-} && -n ${JAMF_PRO_SECRET:-} ]] ||
    die "Supply the API client credentials from the approved IT secret store"

  form=$(jq -nr '"grant_type=client_credentials&client_id=" + (env.JAMF_PRO_CLIENT_ID | @uri)
    + "&client_secret=" + (env.JAMF_PRO_SECRET | @uri)')
  token=$(printf '%s' "$form" |
    curl -q -fs --proto '=https' --connect-timeout 10 --max-time 30 \
      --max-filesize 16384 --header 'Content-Type: application/x-www-form-urlencoded' --data-binary @- "$origin/api/v1/oauth/token" |
    limit_response 16384 2>/dev/null |
    jq -er '.access_token | select(type == "string" and test("\\A[A-Za-z0-9._~+/=-]+\\z"))' 2>/dev/null) ||
    die "Jamf token request failed"
  unset form JAMF_PRO_CLIENT_ID JAMF_PRO_SECRET

  while IFS= read -r entry; do
    package_id=$(jq -r '.jamfPackageId' <<< "$entry")
    package="$stage/package.$package_id"
    if [[ ! -f $package ]]; then
      printf 'Authorization: Bearer %s\n' "$token" |
        curl -q -fs --proto '=https' --connect-timeout 10 --max-time 30 --max-filesize 131072 \
          --header @- --header 'Accept: application/json' "$origin/api/v1/packages/$package_id" \
          | limit_response 131072 > "$package" 2>/dev/null || die "Jamf package lookup failed"
    fi
    jq -e --arg id "$package_id" '(.id | tostring) == $id and (.fileName | type == "string" and length > 0)' \
      "$package" >/dev/null 2>&1 || die "Unexpected Jamf package response"
    if jq -e 'has("approvedVersion")' <<< "$entry" >/dev/null; then
      jq -e --arg file "$(jq -r '.expectedPackageFileName' <<< "$entry")" '.fileName == $file' \
        "$package" >/dev/null 2>&1 || die "Mapped package changed. Review the approved version."
      expected=$(jq -c '.approvedVersion' <<< "$entry")
    else
      rule=$(jq -r '.versionPattern' <<< "$entry")
      source=$(jq -r '.versionField' <<< "$entry")
      expected=$(bounded_jq -ec --arg field "$source" --arg pattern "$rule" '
        .[$field] | select(type == "string" and length <= 2048) |
        [match($pattern; "g")] | select(length == 1) | .[0].captures |
        select(length == 1) | .[0].string | select(type == "string")
      ' "$package" 2>/dev/null) || die "No unambiguous product version in mapped package"
    fi
    jq -c --argjson version "$expected" '{path, bundleId, approvedVersion: $version}' <<< "$entry" >> "$stage/targets"
  done < "$stage/mapping"
  jq -cs --arg population "$population" --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{schemaVersion: 1, population: $population, generatedAt: $timestamp, targets: .}' "$stage/targets" > "$stage/snapshot"
  python3 "$helper" publish "$stage/snapshot" "$output" "$population"
  printf '%s\n' 'Wrote validated app-version snapshot.' >&2
)

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  sync|check|inspect) ;;
  *) usage >&2; exit 2 ;;
esac
command -v python3 >/dev/null || die "Python 3 is required for the admin tool"
case "$1" in
  sync) [[ $# == 3 ]] || die "sync requires MAPPING.json and SNAPSHOT.json"; sync_catalog "$2" "$3" ;;
  check) [[ $# == 3 ]] || die "check requires SNAPSHOT.json and a separately approved MANAGED-TARGETS.json"; exec python3 "$helper" "$@" ;;
  inspect) [[ $# == 2 ]] || die "inspect requires one absolute .app path"; exec python3 "$helper" "$@" ;;
esac
