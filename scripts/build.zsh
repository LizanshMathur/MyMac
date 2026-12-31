#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}/.."
managed=false
launch=true
for option in "$@"; do
    case "$option" in
        --managed) managed=true ;;
        --no-open) launch=false ;;
        *) print -u2 'Usage: zsh scripts/build.zsh [--managed] [--no-open]'; exit 2 ;;
    esac
done
if [[ "$(/usr/bin/uname -s)" != Darwin ]]; then
    print -u2 'Build My Mac on a Mac. This build requires macOS 14 or later.'
    exit 2
fi
version="$(/usr/bin/sw_vers -productVersion)"
if (( ${version%%.*} < 14 )); then print -u2 'macOS 14 or later is required.'; exit 2; fi
if ! /usr/bin/xcrun --sdk macosx --find swiftc >/dev/null 2>&1; then
    print -u2 'Swift compiler not found. Run xcode-select --install, finish setup, then retry.'
    exit 2
fi
mkdir -p dist
stage="$(/usr/bin/mktemp -d "$PWD/dist/.build.XXXXXXXX")"
trap '/bin/rm -rf -- "$stage"' EXIT
app_name='My Mac.app'
if $managed; then app_name='My Mac Managed.app'; fi
app="$stage/$app_name"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
/bin/cp Resources/Info.plist "$app/Contents/Info.plist"
/bin/cp Resources/knowledge-base.json "$app/Contents/Resources/knowledge-base.json"
if $managed; then
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.lizansh.mymac.managed' "$app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c 'Add :MyMacManaged bool true' "$app/Contents/Info.plist"
    if [[ -n "${MY_MAC_MANAGED_CONFIG:-}" ]]; then
        /bin/cp -- "$MY_MAC_MANAGED_CONFIG" "$app/Contents/Resources/managed-targets.json"
    fi
    if [[ -n "${MY_MAC_MANAGED_KB:-}" ]]; then
        /bin/cp -- "$MY_MAC_MANAGED_KB" "$app/Contents/Resources/managed-knowledge-base.json"
    fi
    if [[ -n "${MY_MAC_VERSION_SNAPSHOT:-}" ]]; then
        /bin/cp -- "$MY_MAC_VERSION_SNAPSHOT" "$app/Contents/Resources/app-version-snapshot.json"
    fi
fi
/usr/bin/plutil -lint "$app/Contents/Info.plist"
minimum_version="$(/usr/bin/plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")"
arch="$(/usr/bin/uname -m)"
/usr/bin/xcrun --sdk macosx swiftc -target "${arch}-apple-macosx${minimum_version}" \
    -swift-version 5 -O -module-cache-path "$stage/cache" \
    Sources/*.swift \
    -o "$app/Contents/MacOS/MyMac"
binary_minimum="$(/usr/bin/xcrun vtool -show-build "$app/Contents/MacOS/MyMac" | /usr/bin/awk '$1 == "minos" {print $2}')"
if [[ "$binary_minimum" != "$minimum_version" ]]; then
    print -u2 "Expected macOS $minimum_version in the executable, found ${binary_minimum:-no deployment target}."
    exit 1
fi
if [[ -n "${MY_MAC_APP_IDENTITY:-}" ]]; then
    /usr/bin/codesign --force --options runtime --timestamp --sign "$MY_MAC_APP_IDENTITY" "$app"
else
    /usr/bin/codesign --force --sign - "$app"
fi
/usr/bin/codesign --verify --strict "$app"
destination="$PWD/dist/$app_name"
# Keep the old build if the new bundle can't be moved into place.
if [[ -e "$destination" || -L "$destination" ]]; then
    /bin/mv -- "$destination" "$stage/previous"
fi
if ! /bin/mv -- "$app" "$destination"; then
    [[ ! -e "$stage/previous" ]] || /bin/mv -- "$stage/previous" "$destination"
    exit 1
fi
if $launch; then /usr/bin/open "$destination"; fi
print "Built $destination"
