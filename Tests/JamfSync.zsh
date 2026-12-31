#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}/.."
root="$PWD"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
cat > "$work/curl" <<'MOCK'
#!/bin/bash
set -euo pipefail
cat >/dev/null
for last; do :; done
printf '%s\n' request >> "$MYMAC_MOCK_CALLS"
case "$last" in
  */oauth/token)
    if [[ ${MOCK_PACKAGE:-ok} == large-token ]]; then
      /usr/bin/head -c 16385 /dev/zero
    elif [[ ${MOCK_PACKAGE:-ok} == bad-token ]]; then
      printf '%s\n' '{"access_token":"mock-token\nfixture-line"}'
    else
      printf '%s\n' '{"access_token":"mock-token"}'
    fi ;;
  */packages/101)
    case "${MOCK_PACKAGE:-ok}" in
      ok|drift|timed-regex) printf '%s\n' '{"id":101,"fileName":"ExampleBrowser-10.2.pkg"}' ;;
      bad) printf '%s\n' '{"id":101,"fileName":"WrongSuite.pkg"}' ;;
      long) printf '{"id":101,"fileName":"ExampleBrowser-%061d.2.pkg"}\n' 0 ;;
      space) printf '%s\n' '{"id":101,"fileName":"ExampleBrowser-10.2 beta.pkg"}' ;;
      newline) printf '%s\n' '{"id":101,"fileName":"ExampleBrowser-10.2\n.pkg"}' ;;
      ambiguous) printf '%s\n' '{"id":101,"fileName":"Example.pkg","notes":"10.2 or 11.3"}' ;;
      large-package) /usr/bin/head -c 131073 /dev/zero ;;
      long-notes) jq -nc '{id:101,fileName:"Example.pkg",notes:("a" * 2049)}' ;;
      error) exit 22 ;;
    esac ;;
  */packages/102)
    if [[ ${MOCK_PACKAGE:-ok} == drift ]]; then
      printf '%s\n' '{"id":102,"fileName":"ExampleSuite-2026.5.pkg"}'
    else
      printf '%s\n' '{"id":102,"fileName":"ExampleSuite-2026.4.pkg"}'
    fi ;;
  *) exit 22 ;;
esac
MOCK
chmod +x "$work/curl"
export PATH="$work:$PATH"
export JAMF_PRO_URL=https://mock.invalid JAMF_PRO_CLIENT_ID=fixture JAMF_PRO_SECRET=fixture
export MYMAC_MOCK_CALLS="$work/network-calls"
mapping="$root/Resources/jamf-app-mapping.example.json"
output="$work/snapshot.json"
runner=scripts/mymac-app-versions.sh
bash "$runner" sync "$mapping" "$output"
jq -e 'keys == ["generatedAt", "population", "schemaVersion", "targets"]
    and .population == "example-tahoe-pilot" and .schemaVersion == 1
    and (.generatedAt | fromdateiso8601 | type == "number")
    and all(.targets[]; keys == ["approvedVersion", "bundleId", "path"])
    and ([.targets[].approvedVersion] == ["10.2", "4.9.2"])' "$output" >/dev/null
cp "$output" "$work/expected.json"

reject_sync() {
    local condition=$1 candidate=$2 destination=${3:-$output}
    if MOCK_PACKAGE="$condition" bash "$runner" sync "$candidate" "$destination"; then
        print -u2 "Expected mock sync rejection for $condition"
        exit 1
    fi
    cmp -s "$work/expected.json" "$output"
}

for condition in bad error drift long large-package; do
    reject_sync "$condition" "$mapping"
done
: > "$MYMAC_MOCK_CALLS"
reject_sync bad-token "$mapping"
[[ $(wc -l < "$MYMAC_MOCK_CALLS") -eq 1 ]]
: > "$MYMAC_MOCK_CALLS"
reject_sync large-token "$mapping"
[[ $(wc -l < "$MYMAC_MOCK_CALLS") -eq 1 ]]
jq '.targets[0].versionPattern = "^ExampleBrowser-([\\s\\S]+)\\.pkg$"' "$mapping" > "$work/broad-pattern.json"
reject_sync space "$work/broad-pattern.json"
reject_sync newline "$work/broad-pattern.json"
jq '.targets[0] |= (.versionField = "notes" | .versionPattern = "([0-9]+\\.[0-9]+)")' "$mapping" > "$work/ambiguous.json"
reject_sync ambiguous "$work/ambiguous.json"
reject_sync long-notes "$work/ambiguous.json"
real_jq=$(command -v jq)
export MYMAC_FIXTURE_JQ="$real_jq"
cat > "$work/jq" <<'MOCK_JQ'
#!/bin/bash
if [[ ${MOCK_PACKAGE:-} == timed-regex && $1 == -ec ]]; then exec /bin/sleep 8; fi
exec "$MYMAC_FIXTURE_JQ" "$@"
MOCK_JQ
chmod +x "$work/jq"
reject_sync timed-regex "$mapping"

for change in 'del(.population)' '.targets[0].path = "/System/Applications/Example.app"' \
    '.targets[0].path = "/Applications//Example.app"' '.targets[0].bundleId = ("org." + ("a" * 252))' \
    '.targets[0].versionPattern = ("a" * 257)' '.targets[0].versionPattern = "["' '.targets[0].versionPattern = "ExampleBrowser"' \
    '.targets[0].versionPattern = "(Example)(Browser)"' '.targets[0].jamfPackageId = true' \
    '.targets[1].approvedVersion = ("a" * 61)' \
    '.targets = ([range(0;51) as $i | .targets[0] | .path = "/Applications/Fixture \($i).app"])'; do
    jq "$change" "$mapping" > "$work/bad-mapping.json"
    : > "$MYMAC_MOCK_CALLS"
    reject_sync ok "$work/bad-mapping.json"
    [[ ! -s "$MYMAC_MOCK_CALLS" ]]
done
jq '.targets = ([range(0;45) as $i | .targets[0] | .path = "/Applications/" + ("Publisher/" * 300) + "Fixture \($i).app"])' \
    "$mapping" > "$work/oversize.json"
reject_sync ok "$work/oversize.json"

ln -s "$output" "$work/link.json"
mkdir "$work/directory"
mkfifo "$work/pipe"
for target in "$work/link.json" "$work/directory" "$work/pipe"; do
    : > "$MYMAC_MOCK_CALLS"
    reject_sync ok "$mapping" "$target"
    [[ ! -s "$MYMAC_MOCK_CALLS" ]]
done
[[ -L "$work/link.json" && -d "$work/directory" && -p "$work/pipe" ]]
print 'PASS: mock Jamf mapping rules, minimal snapshots, pre-network checks, and last-good retention.'
