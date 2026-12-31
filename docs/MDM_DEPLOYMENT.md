# MyMac organization deployment

Deploy the generic app once, then distribute the organization configuration separately. MyMac reads local configuration on demand and needs no special PPPC profile for KB search. MyMac starts when opened. Enrollment, sign-in launch policy, and assignment are administered separately by the organization. The configuration installer runs once in the Installer system context and leaves no resident privileged process.

## Build or obtain the two packages

Use the reviewed public source and the owner-approved, Developer ID Application-signed `My Mac.app`. Verify the publisher-provided hashes and signatures before pilot deployment. Keep the signed application bundle intact and keep organization workbooks, JSON, snapshots, and configuration packages in private IT storage. The [KB admin guide](KNOWLEDGE_BASE_ADMIN.md) covers generating the JSON from Excel.

Run from the source directory on macOS 14 or later with Xcode Command Line Tools. Use the approved installer signing identity available to the build account. Values below come from the organization's approved signing configuration.

```sh
export MY_MAC_APP_IDENTITY
export MY_MAC_INSTALLER_IDENTITY
zsh scripts/package-generic.zsh --app "dist/My Mac.app"
zsh scripts/package-config.zsh --version 1 --kb "/path/to/managed-knowledge-base.json" \
  --catalog "/path/to/managed-targets.json"
```

The generic package is `dist/MyMac-App-0.3.1-4-ARCH.pkg`. The builder checks the bundle identifier, release version and build, built-in resources, signature and actual executable slices. It installs the nonrelocatable `/Applications/My Mac.app` with receipt `com.lizansh.mymac.personal.pkg`. The legacy `package-managed.zsh` remains a migration tool.

The configuration package is `dist/MyMac-Config-full-1.pkg`. All configuration modes share `com.lizansh.mymac.configuration.pkg`, with a positive independently managed release number up to nine digits. For an authorized lab build, add `--lab` to either command. It creates a separate unsigned `-LAB.pkg` for inspection and testing on an IT-approved lab Mac. Production mode requires the approved Developer ID Application identity for the app or the configuration package's Installer executable, and the approved Developer ID Installer identity for each PKG. The configuration executable is signed with hardened runtime and a secure timestamp. [Apple signing and notarization checks](https://developer.apple.com/documentation/security/resolving-common-notarization-issues) Production release includes owner-authorized notarization, stapling, signature and Gatekeeper assessment, and a clean-Mac install. [Apple notarization guidance](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/)

```sh
shasum -a 256 "/path/to/reviewed.pkg"
pkgutil --check-signature "/path/to/reviewed.pkg"
xcrun stapler validate "/path/to/reviewed.pkg"
spctl --assess --type install --verbose=2 "/path/to/reviewed.pkg"
```

Use two ordered assignments for initial deployment. Stage and verify the app on the pilot before delivering configuration. This gives each installer independent detection and rollback on Macs that already have the app.

## Configuration and trust

The configuration transaction writes fixed paths under `/Library/Application Support/MyMac/`. It checks the system parent directories and rejects links, untrusted ownership, and write access for groups, other users, or via ACL. The configuration directory is `root:wheel 0755` and deployed files are `root:wheel 0644`. Leave the permissions of operating-system directories alone. Standard users can read this content. Deploy no credentials, private employee or ticket data, or confidential records inappropriate for the assigned users.

| File | Contents |
| --- | --- |
| `managed-targets.json` | Required catalog with `schema: 1` and `targets` (0–50 entries). Entries require `appName`, `bundleID` and unique exact `expectedPath` under `/Applications/`. Optional entries include approved versions and aliases. At the root, optional `support` supplies a single mailbox, and `approvalSnapshot` specifies the snapshot population and maximum age. |
| `managed-knowledge-base.json` | Optional schema 1 add-on help for the app, required by the configuration package builder. Built-in help remains available alongside it. |
| `app-version-snapshot.json` | Optional separately approved version snapshot. Supply with `--snapshot FILE` in full mode. The input must be current and match the catalog policy. |
| `organization-logo.png` | Optional transparent horizontal still PNG, ideally **440 × 96 px**. The maximum is **512 KiB**, up to **1,024 px** per dimension. Export with sRGB colors and without an embedded ICC or HDR profile. The panel fits the artwork within about **110 × 24 pt**. Check Light and Dark contrast. Supply with `--logo PNG` in full mode. |

For KB-only onboarding, the installer generates the catalog `{"schema":1,"targets":[]}` for a new runtime directory. This provides managed help and copy-only support. For an already configured Mac, select `--kb-only-update`. The current catalog must be trusted and valid. Only the KB file is replaced. Full mode atomically replaces the complete managed set. Supply the intended logo and snapshot explicitly. Omit either file to remove it in the same transaction. If the existing configuration directory contains unrelated files, the installer stops and leaves them in place. See the [runtime guide](RUNTIME_CONFIGURATION.md) for schema examples and removal.

Serialize configuration and Outlook updates per Mac. If packaging, validation, or staging fails before a commit, the previous files remain in place. Keep a private last-good copy of each approved set. To roll back, rebuild it as a new, higher configuration release. Use KB-only update for KB rollback, and full mode for a complete rollback. For a full rollback, include every optional asset that belongs in the restored set and omit assets that should be absent. An identical retry at the same version succeeds only when every file in scope matches, including the absence of an omitted logo or snapshot in a full package. Always use a higher version for a changed set. To restore personal mode, IT can move the entire runtime directory aside. To remove the app, use the approved MDM removal mechanism and handle the config separately. Removing a receipt alone leaves the files present.

## Pilot delivery and detection

- **Jamf Pro.** Upload the signed app PKG and configuration PKG to the approved distribution point. Assign the app install first with a pilot-scoped policy, verify it, then assign the configuration package. Deliver later configuration updates through their own policy. Review policy results and check the receipts and files on a pilot device. [Jamf Pro Package Deployment](https://learn.jamf.com/r/en-US/jamf-pro-documentation-current/Package_Deployment)
- **Microsoft Intune.** For the app, select the supported **macOS app (PKG)** type and scope it to the pilot group. Detect the app by `com.lizansh.mymac.personal` and verify build `4`. Microsoft's unmanaged PKG type supports packages that run scripts or have no payload. For the configuration package, validate the tenant's delivery and reporting with a pilot. Use the configuration receipt and a trusted-file check through inventory or IT's system-context verification. A generic app bundle detection rule alone cannot establish the configuration version. [Microsoft Intune macOS PKG procedure](https://learn.microsoft.com/en-us/intune/app-management/deployment/add-unmanaged-pkg-macos)
- **Other MDM.** Use the vendor's supported macOS package mechanism with system-context Installer scripts and pilot assignment. Verify the app, then scope the configuration package and check receipt and file state. [Apple Platform Deployment package guidance](https://support.apple.com/guide/deployment/distribute-packages-dep873c25ac4/web)

Reference commands for the pilot Mac:

```sh
pkgutil --pkg-info com.lizansh.mymac.personal.pkg
pkgutil --pkg-info com.lizansh.mymac.configuration.pkg
codesign --verify --strict "/Applications/My Mac.app"
plutil -extract CFBundleVersion raw "/Applications/My Mac.app/Contents/Info.plist"
ls -lde "/Library/Application Support/MyMac"
ls -le "/Library/Application Support/MyMac"
```

Open MyMac and choose **Reload configuration** from the options menu. Check **Configuration details** for Managed mode, query an exact approved app and search an imported KB article. Check a KB-only update and rollback while retaining the generic app signature and support settings. Verify Outlook on an approved lab installation without sending mail. Expand the rollout only after the pilot succeeds. Vendor delivery is a manual compatibility gate for these candidates.
