#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}/.."
umask 077
work=$(/usr/bin/mktemp -d)
trap '/bin/rm -rf -- "$work"' EXIT
unset MY_MAC_INSTALLER_IDENTITY MY_MAC_APP_IDENTITY
kb="${MYMAC_KB_SAMPLE:-$PWD/Resources/knowledge-base.import.example.json}"
app="$PWD/dist/My Mac.app"
deny() {
    if "$@" >"$work/rejection" 2>&1; then
        print -u2 'Expected package operation to fail.'
        exit 1
    fi
}

deny zsh scripts/package-generic.zsh --app "$app"
deny zsh scripts/package-config.zsh --version 1 --kb "$kb" --kb-only-onboarding
MY_MAC_INSTALLER_IDENTITY='Developer ID Installer: Fictional' \
    deny zsh scripts/package-config.zsh --version 1 --kb "$kb" --kb-only-onboarding
/usr/bin/grep -q 'approved Developer ID Application identity' "$work/rejection"
zsh scripts/package-generic.zsh --app "$app" --lab
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
build=$(/usr/bin/plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")
arch=$(/usr/bin/lipo -archs "$app/Contents/MacOS/MyMac")
if [[ "$arch" == *' '* ]]; then arch=universal; fi
app_pkg="$PWD/dist/MyMac-App-$version-$build-$arch-LAB.pkg"
/usr/sbin/pkgutil --expand-full "$app_pkg" "$work/app-package"
/usr/bin/diff -qr -- "$app" "$work/app-package/App.pkg/Payload/My Mac.app"
/usr/bin/codesign --verify --strict "$work/app-package/App.pkg/Payload/My Mac.app"
/bin/cp "$app_pkg" "$work/last-app"
deny zsh scripts/package-generic.zsh --app "$PWD/dist/My Mac Managed.app" --lab
/usr/bin/cmp "$work/last-app" "$app_pkg"

zsh scripts/package-config.zsh --version 1 --kb "$kb" --kb-only-onboarding --lab
pkg="$PWD/dist/MyMac-Config-onboarding-1-LAB.pkg"
/usr/sbin/pkgutil --expand-full "$pkg" "$work/onboarding-package"
component="$work/onboarding-package/Configuration.pkg"
contents=("$component/Scripts/"*(DN))
[[ "${#contents}" == 5 && ! -e "$component/Payload" ]]
for file in configure postinstall release managed-targets.json managed-knowledge-base.json; do
    [[ -f "$component/Scripts/$file" && ! -L "$component/Scripts/$file" ]]
done
[[ "$(cat "$component/Scripts/release")" == 'onboarding 1' ]]
/usr/bin/cmp "$kb" "$component/Scripts/managed-knowledge-base.json"
[[ "$(/usr/bin/lipo -archs "$component/Scripts/configure")" == *arm64* &&
   "$(/usr/bin/lipo -archs "$component/Scripts/configure")" == *x86_64* ]]
/bin/cp "$pkg" "$work/last-config"
print -r -- '{}' > "$work/invalid-kb.json"
deny zsh scripts/package-config.zsh --version 1 --kb "$work/invalid-kb.json" --kb-only-onboarding --lab
/usr/bin/grep -q 'Managed help is invalid' "$work/rejection"
/usr/bin/cmp "$work/last-config" "$pkg"
/bin/ln -s "$kb" "$work/linked.json"
deny "$component/Scripts/configure" prepare "$work" "$PWD/Resources/knowledge-base.json" update 2 "$work/linked.json" - - -

/usr/bin/xcrun --sdk macosx swiftc -swift-version 5 -DMYMAC_PACKAGE_TEST -module-cache-path "$work/cache"     Sources/KnowledgeBase.swift Sources/Support.swift Sources/AppCheck.swift Sources/AppDiscovery.swift     Sources/VersionApprovals.swift Sources/RuntimeConfiguration.swift scripts/ConfigPackage.swift -o "$work/fixture"
fixture="$work/fixture"
prepare() {
    local stage="$work/$1"
    shift
    /bin/mkdir -m 0700 "$stage"
    "$fixture" prepare "$stage" "$PWD/Resources/knowledge-base.json" "$@"
}
root="$work/root"
parent="$root/Library/Application Support"
dest="$parent/MyMac"
/bin/mkdir -p "$parent"
/bin/chmod 0755 "$root" "$root/Library" "$parent"
run_fixture() { "$fixture" test-install "$1" "$root"; }

prepare update update 2 "$kb" - - -
deny run_fixture "$work/update"
/usr/bin/grep -q 'requires a trusted managed catalog' "$work/rejection"
[[ ! -e "$dest" ]]
run_fixture "$component/Scripts"
/usr/bin/cmp "$kb" "$dest/managed-knowledge-base.json"
[[ "$(cat "$dest/managed-targets.json")" == '{"schema":1,"targets":[]}' ]]
run_fixture "$component/Scripts"
[[ "$(stat -f '%Lp:%u:%g' "$dest")" == "755:$(id -u):$(id -g)" ]]
[[ "$(stat -f '%Lp:%u:%g' "$dest/managed-knowledge-base.json")" == "644:$(id -u):$(id -g)" ]]
catalog_id=$(stat -f %i "$dest/managed-targets.json")
run_fixture "$work/update"
[[ "$(stat -f %i "$dest/managed-targets.json")" == "$catalog_id" ]]
deny run_fixture "$component/Scripts"

python3 - "$work" "$kb" <<'PY'
import datetime
import json
import pathlib
import struct
import sys
import zlib
work = pathlib.Path(sys.argv[1])
def write(name, data):
    (work / name).write_text(json.dumps(data), encoding="utf-8")
kb = json.loads(pathlib.Path(sys.argv[2]).read_bytes())
kb["articles"][0]["answer"] = "Fictional content revision B."
write("kb-b.json", kb)
catalog = json.loads(pathlib.Path("Resources/managed-targets.example.json").read_bytes())
catalog["approvalSnapshot"] = {"population": "fictional-pilot", "maxAgeHours": 24}
write("catalog.json", catalog)
snapshot = {"schemaVersion": 1, "population": "fictional-pilot",
            "generatedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "targets": [{"path": "/Applications/Fictional App.app", "bundleId": "org.example.app", "approvedVersion": "1"}]}
write("snapshot.json", snapshot)
catalog["support"] = {"mailbox": "pilot-b@example.invalid"}
catalog["approvalSnapshot"]["population"] = "fictional-pilot-b"
snapshot["population"] = "fictional-pilot-b"
write("catalog-b.json", catalog)
write("snapshot-b.json", snapshot)
def chunk(kind, data):
    body = kind + data
    return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))
for name, pixel in [("logo.png", b"\0\x20\x40\x60\x80"), ("logo-b.png", b"\0\x60\x40\x20\x80")]:
    (work / name).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 6, 0, 0, 0))
                              + chunk(b"IDAT", zlib.compress(pixel)) + chunk(b"IEND", b""))
PY
prepare managed full 3 "$work/kb-b.json" "$work/catalog.json" "$work/logo.png" "$work/snapshot.json"
run_fixture "$work/managed"
run_fixture "$work/managed"
prepare omit-assets full 3 "$work/kb-b.json" "$work/catalog.json" - -
deny run_fixture "$work/omit-assets"
/usr/bin/grep -q 'Use a higher configuration version' "$work/rejection"
prepare replace full 4 "$kb" "$work/catalog-b.json" - -
print -r -- 'unrelated fixture' > "$dest/unrelated"
deny run_fixture "$work/replace"
[[ "$(cat "$dest/unrelated")" == 'unrelated fixture' ]]
/bin/rm -- "$dest/unrelated"
MYMAC_FIXTURE_FAIL_STAGE=1 deny run_fixture "$work/replace"
for file in managed-targets.json organization-logo.png app-version-snapshot.json managed-knowledge-base.json; do
    /usr/bin/cmp "$dest/$file" "$work/managed/$file"
done
run_fixture "$work/replace"
run_fixture "$work/replace"
/usr/bin/cmp "$dest/managed-targets.json" "$work/catalog-b.json"
/usr/bin/cmp "$dest/managed-knowledge-base.json" "$kb"
[[ ! -e "$dest/organization-logo.png" && ! -e "$dest/app-version-snapshot.json" ]]

prepare add-assets-same-version full 4 "$kb" "$work/catalog-b.json" "$work/logo-b.png" "$work/snapshot-b.json"
deny run_fixture "$work/add-assets-same-version"
prepare with-assets full 5 "$kb" "$work/catalog-b.json" "$work/logo-b.png" "$work/snapshot-b.json"
/bin/cp -R "$work/with-assets" "$work/invalid-snapshot"
/bin/cp "$work/snapshot.json" "$work/invalid-snapshot/app-version-snapshot.json"
deny run_fixture "$work/invalid-snapshot"
/usr/bin/grep -q 'Snapshot is invalid' "$work/rejection"
/usr/bin/cmp "$dest/managed-targets.json" "$work/catalog-b.json"
/usr/bin/cmp "$dest/managed-knowledge-base.json" "$kb"
[[ ! -e "$dest/organization-logo.png" && ! -e "$dest/app-version-snapshot.json" ]]
run_fixture "$work/with-assets"
/usr/bin/cmp "$dest/organization-logo.png" "$work/logo-b.png"
/usr/bin/cmp "$dest/app-version-snapshot.json" "$work/snapshot-b.json"

typeset -A inodes
for file in managed-targets.json organization-logo.png app-version-snapshot.json; do
    inodes[$file]=$(stat -f %i "$dest/$file")
done
prepare kb-b update 6 "$work/kb-b.json" - - -
MYMAC_FIXTURE_FAIL_STAGE=1 deny run_fixture "$work/kb-b"
/usr/bin/cmp "$dest/managed-knowledge-base.json" "$kb"
/bin/chmod +a 'everyone allow write' "$dest/managed-targets.json"
deny run_fixture "$work/kb-b"
/bin/chmod -a 'everyone allow write' "$dest/managed-targets.json"
run_fixture "$work/kb-b"
run_fixture "$work/kb-b"
/usr/bin/cmp "$dest/managed-knowledge-base.json" "$work/kb-b.json"
for file in managed-targets.json organization-logo.png app-version-snapshot.json; do
    [[ "$(stat -f %i "$dest/$file")" == "${inodes[$file]}" ]]
    /usr/bin/cmp "$dest/$file" "$work/with-assets/$file"
done

deny run_fixture "$work/managed"
prepare restore full 7 "$work/kb-b.json" "$work/catalog.json" "$work/logo.png" "$work/snapshot.json"
run_fixture "$work/restore"
for file in managed-targets.json organization-logo.png app-version-snapshot.json managed-knowledge-base.json; do
    /usr/bin/cmp "$dest/$file" "$work/managed/$file"
done
deny run_fixture "$work/kb-b"
local_staging=("$parent"/.mymac-config-*(DN))
[[ "${#local_staging}" == 0 ]]
print 'PASS: PKG inspection, atomic A/B replacement, versioned retries, KB-only preservation, rollback, ACLs and failed-stage retention.'
