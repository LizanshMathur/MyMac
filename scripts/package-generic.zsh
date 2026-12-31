#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}/.."
source scripts/pkg-common.zsh
lab=false
app="$PWD/dist/My Mac.app"
while (( $# )); do
    case "$1" in
        --lab) lab=true; shift ;;
        --app) (( $# >= 2 )) || pkg_fail 'Missing app bundle path.'; app="${2:a}"; shift 2 ;;
        *) pkg_fail 'Usage: zsh scripts/package-generic.zsh [--app "/path/My Mac.app"] [--lab]' ;;
    esac
done
[[ -d "$app" && ! -L "$app" && "${app:t}" == 'My Mac.app' ]] || pkg_fail 'Supply the generic My Mac.app bundle.'
pkg_stage
trap '/bin/rm -rf -- "$stage"' EXIT
/bin/mkdir "$stage/root"
/usr/bin/ditto "$app" "$stage/root/My Mac.app"
staged="$stage/root/My Mac.app"
plist="$staged/Contents/Info.plist"
field() { /usr/libexec/PlistBuddy -c "Print :$2" "$1"; }
identifier=com.lizansh.mymac.personal
version=$(field "$plist" CFBundleShortVersionString)
build=$(field "$plist" CFBundleVersion)
[[ "$(field "$plist" CFBundleIdentifier)" == "$identifier" &&
    "$(field "$plist" CFBundleExecutable)" == MyMac &&
    "$version" == "$(field Resources/Info.plist CFBundleShortVersionString)" &&
    "$build" == "$(field Resources/Info.plist CFBundleVersion)" &&
    "$(field "$plist" LSMinimumSystemVersion)" == "$(field Resources/Info.plist LSMinimumSystemVersion)" ]] ||
    pkg_fail 'App identity, version, build, or minimum system version does not match the generic release.'
if field "$plist" MyMacManaged >/dev/null 2>&1; then pkg_fail 'Managed app flag is present.'; fi
resources=("$staged/Contents/Resources/"*(DN))
[[ "${#resources}" == 1 && "$resources[1]" == "$staged/Contents/Resources/knowledge-base.json" &&
    ! -L "$resources[1]" ]] && /usr/bin/cmp -s "$resources[1]" Resources/knowledge-base.json ||
    pkg_fail 'Generic bundle resources differ from the approved built-in help.'
pkg_verify_code "$staged" "$identifier"
arch=$(/usr/bin/lipo -archs "$staged/Contents/MacOS/MyMac")
case "$arch" in
    arm64|x86_64) ;;
    'x86_64 arm64'|'arm64 x86_64') arch=universal ;;
    *) pkg_fail 'Unsupported executable architecture.' ;;
esac
/usr/bin/pkgbuild --analyze --root "$stage/root" "$stage/components.plist"
/usr/libexec/PlistBuddy -c 'Set :0:BundleIsRelocatable false' "$stage/components.plist"
/usr/libexec/PlistBuddy -c 'Set :0:BundleOverwriteAction upgrade' "$stage/components.plist"
/usr/bin/pkgbuild --root "$stage/root" --component-plist "$stage/components.plist" \
    --identifier "$identifier.pkg" --version "$version" --install-location /Applications "$stage/App.pkg"
/usr/bin/productbuild --package "$stage/App.pkg" "${signing[@]}" "$stage/distribution.pkg"
pkg_verify_signature "$stage/distribution.pkg"
/usr/sbin/pkgutil --expand-full "$stage/distribution.pkg" "$stage/inspect"
component="$stage/inspect/App.pkg"
payload=("$component/Payload/"*(DN))
[[ "${#payload}" == 1 && "$payload[1]" == "$component/Payload/My Mac.app" ]] ||
    pkg_fail 'Unexpected app package payload.'
metadata="/pkg-info[@identifier='$identifier.pkg' and @version='$version' and @install-location='/Applications'"
metadata+=" and @auth='root' and @relocatable='false']/bundle"
metadata+="[@id='$identifier' and @path='./My Mac.app' and @CFBundleShortVersionString='$version' and @CFBundleVersion='$build']"
/usr/bin/xmllint --xpath "boolean($metadata and not(/pkg-info/scripts))" "$component/PackageInfo" |
    /usr/bin/grep -qx true
pkg_verify_code "$payload[1]" "$identifier"
/usr/bin/diff -qr -- "$staged" "$payload[1]"
suffix=''
if $lab; then suffix=-LAB; fi
pkg_publish "$stage/distribution.pkg" "$PWD/dist/MyMac-App-$version-$build-$arch$suffix.pkg"
