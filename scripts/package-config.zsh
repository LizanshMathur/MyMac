#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}/.."
source scripts/pkg-common.zsh
lab=false
mode=''
revision=''
kb='-'
catalog='-'
logo='-'
snapshot='-'
choose_mode() {
    [[ -z "$mode" ]] || pkg_fail 'Select exactly one configuration mode.'
    mode="$1"
}
while (( $# )); do
    case "$1" in
        --lab) lab=true; shift ;;
        --kb-only-onboarding) choose_mode onboarding; shift ;;
        --kb-only-update) choose_mode update; shift ;;
        --version|--kb|--catalog|--logo|--snapshot)
            (( $# >= 2 )) && [[ -n "$2" && "$2" != -* ]] || pkg_fail 'A package option is missing its value.'
            case "$1" in
                --version) [[ -z "$revision" ]] || pkg_fail 'Supply one version.'; revision="$2" ;;
                --kb) [[ "$kb" == '-' ]] || pkg_fail 'Supply one knowledge base.'; kb="${2:a}" ;;
                --catalog) choose_mode full; catalog="${2:a}" ;;
                --logo) [[ "$logo" == '-' ]] || pkg_fail 'Supply one logo.'; logo="${2:a}" ;;
                --snapshot) [[ "$snapshot" == '-' ]] || pkg_fail 'Supply one snapshot.'; snapshot="${2:a}" ;;
            esac
            shift 2 ;;
        *) pkg_fail 'Usage: zsh scripts/package-config.zsh --version N --kb FILE (--catalog FILE [--logo PNG] [--snapshot FILE] | --kb-only-onboarding | --kb-only-update) [--lab]' ;;
    esac
done
[[ "$kb" != '-' && -n "$mode" && "$revision" =~ '^[1-9][0-9]{0,8}$' ]] ||
    pkg_fail 'Supply --kb, a positive --version, and exactly one configuration mode.'
[[ "$mode" == full || ( "$logo" == '-' && "$snapshot" == '-' ) ]] ||
    pkg_fail 'Optional logo and snapshot require full mode with --catalog.'
pkg_stage
trap '/bin/rm -rf -- "$stage"' EXIT
/bin/mkdir "$stage/scripts"
sources=(
    Sources/KnowledgeBase.swift Sources/Support.swift Sources/AppCheck.swift Sources/AppDiscovery.swift
    Sources/VersionApprovals.swift Sources/RuntimeConfiguration.swift scripts/ConfigPackage.swift
)
for cpu in arm64 x86_64; do
    /usr/bin/xcrun --sdk macosx swiftc -target "$cpu-apple-macosx14.0" -O -swift-version 5         -module-cache-path "$stage/cache-$cpu" "${sources[@]}" -o "$stage/configure-$cpu" &
    if [[ "$cpu" == arm64 ]]; then arm_pid=$!; else intel_pid=$!; fi
done
if ! wait "$arm_pid"; then wait "$intel_pid" || true; pkg_fail 'Unable to compile the installer transaction.'; fi
wait "$intel_pid"
/usr/bin/lipo -create "$stage/configure-arm64" "$stage/configure-x86_64" -output "$stage/scripts/configure"
installer_code=com.lizansh.mymac.configuration.installer
if $lab; then
    /usr/bin/codesign --force --sign - --identifier "$installer_code" "$stage/scripts/configure"
else
    /usr/bin/codesign --force --options runtime --timestamp --sign "$application_identity" \
        --identifier "$installer_code" "$stage/scripts/configure"
fi
pkg_verify_code "$stage/scripts/configure" "$installer_code"
"$stage/scripts/configure" prepare "$stage/scripts" "$PWD/Resources/knowledge-base.json" "$mode" "$revision" \
    "$kb" "$catalog" "$logo" "$snapshot"
cat > "$stage/scripts/postinstall" <<'INSTALLER'
#!/bin/sh
set -eu
[ "$(/usr/bin/id -u)" = 0 ] && [ "${3:-}" = / ] || exit 1
exec "${0%/*}/configure" install "${0%/*}"
INSTALLER
/bin/chmod 0755 "$stage/scripts/configure" "$stage/scripts/postinstall"
identifier=com.lizansh.mymac.configuration.pkg
/usr/bin/pkgbuild --nopayload --scripts "$stage/scripts" --identifier "$identifier" \
    --version "$revision" "$stage/Configuration.pkg"
/usr/bin/productbuild --package "$stage/Configuration.pkg" "${signing[@]}" "$stage/distribution.pkg"
pkg_verify_signature "$stage/distribution.pkg"
/usr/sbin/pkgutil --expand-full "$stage/distribution.pkg" "$stage/inspect"
component="$stage/inspect/Configuration.pkg"
metadata="/pkg-info[@identifier='$identifier' and @version='$revision' and @auth='root']"
metadata+="/scripts/postinstall[@file='./postinstall']"
/usr/bin/xmllint --xpath "boolean($metadata and not(/pkg-info/payload[@numberOfFiles!='0']))" "$component/PackageInfo" |
    /usr/bin/grep -qx true
[[ ! -e "$component/Payload" && ! -L "$component/Payload" ]] || pkg_fail 'Unexpected configuration Installer payload.'
/usr/bin/diff -qr -- "$stage/scripts" "$component/Scripts"
pkg_verify_code "$component/Scripts/configure" "$installer_code"
suffix=''
if $lab; then suffix=-LAB; fi
pkg_publish "$stage/distribution.pkg" "$PWD/dist/MyMac-Config-$mode-$revision$suffix.pkg"
