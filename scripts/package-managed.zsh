#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}/.."
app="$PWD/dist/My Mac Managed.app"
plist="$app/Contents/Info.plist"
/usr/bin/codesign --verify --strict "$app"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" == com.lizansh.mymac.managed ]]
[[ "$(/usr/bin/lipo -archs "$app/Contents/MacOS/MyMac")" == arm64 ]]
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
stage="$(/usr/bin/mktemp -d "$PWD/dist/.pkg.XXXXXXXX")"
trap '/bin/rm -rf -- "$stage"' EXIT
mkdir -p "$stage/payload"
/usr/bin/ditto "$app" "$stage/payload/My Mac Managed.app"
/usr/bin/pkgbuild --analyze --root "$stage/payload" "$stage/components.plist"
/usr/libexec/PlistBuddy -c 'Set :0:BundleIsRelocatable false' "$stage/components.plist"
/usr/bin/pkgbuild --root "$stage/payload" --component-plist "$stage/components.plist" \
    --identifier com.lizansh.mymac.managed.pkg --version "$version" \
    --install-location /Applications "$stage/component.pkg"

signing=()
if [[ -n "${MY_MAC_INSTALLER_IDENTITY:-}" ]]; then
    signing=(--sign "$MY_MAC_INSTALLER_IDENTITY")
fi
output="$PWD/dist/MyMac-Managed-$version-arm64.pkg"
/usr/bin/productbuild --package "$stage/component.pkg" "${signing[@]}" "$stage/distribution.pkg"
/bin/mv -f -- "$stage/distribution.pkg" "$output"
print "Built $output"
