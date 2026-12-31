# Shared staging and Installer signature checks for the generic and configuration packages.
pkg_fail() { print -u2 -- "$*"; exit 1; }

pkg_stage() {
    umask 077
    [[ ! -L dist ]] || pkg_fail 'dist must be a local directory.'
    /bin/mkdir -p dist
    signing=()
    if ! $lab; then
        local identity=${MY_MAC_INSTALLER_IDENTITY:-}
        [[ "$identity" == 'Developer ID Installer: '?* && "$identity" != *$'\n'* && "$identity" != *$'\r'* ]] ||
            pkg_fail 'Production packaging requires an approved Developer ID Installer identity.'
        signing=(--sign "$identity")
        application_identity=${MY_MAC_APP_IDENTITY:-}
        [[ "$application_identity" == 'Developer ID Application: '?* && "$application_identity" != *[\"\\]* &&
            "$application_identity" != *$'\n'* && "$application_identity" != *$'\r'* ]] ||
            pkg_fail 'Production packaging requires the approved Developer ID Application identity.'
    fi
    stage=$(/usr/bin/mktemp -d "$PWD/dist/.mymac-pkg.XXXXXXXX")
}

pkg_verify_code() {
    local binary=$1 code_id=$2 requirement signature
    /usr/bin/codesign --verify --deep --strict --all-architectures "$binary"
    if ! $lab; then
        requirement="anchor apple generic and identifier \"$code_id\""
        requirement+=' and certificate 1[field.1.2.840.113635.100.6.2.6] exists'
        requirement+=' and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
        requirement+=" and certificate leaf[subject.CN] = \"$application_identity\""
        /usr/bin/codesign --verify --strict --all-architectures -R "$requirement" "$binary"
        signature=$(/usr/bin/codesign -d --verbose=4 "$binary" 2>&1)
        [[ "$signature" == *'(runtime)'* && "$signature" == *'Timestamp='* ]] ||
            pkg_fail 'Production executables need hardened runtime and a signing timestamp.'
    fi
}

pkg_verify_signature() {
    local package=$1 validation
    if $lab; then
        validation=$(/usr/sbin/pkgutil --check-signature "$package" 2>&1) || true
        [[ "$validation" == *'Status: no signature'* ]] || pkg_fail 'Expected an unsigned lab package.'
    else
        validation=$(/usr/sbin/pkgutil --check-signature "$package") ||
            pkg_fail 'Installer signature verification failed.'
        [[ "$validation" == *$'\n'*"1. $MY_MAC_INSTALLER_IDENTITY"$'\n'* ]] ||
            pkg_fail 'Installer certificate did not match the approved identity.'
    fi
}

pkg_publish() {
    [[ ! -L "$2" && ( ! -e "$2" || -f "$2" ) ]] || pkg_fail 'Package output must be a regular file.'
    /bin/mv -f -- "$1" "$2"
    print -r -- "$2"
}
