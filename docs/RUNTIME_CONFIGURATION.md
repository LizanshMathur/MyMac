# My Mac runtime configuration

Build `My Mac.app` with `zsh scripts/build.zsh --no-open`. The same signed generic app supports personal use and managed deployment. Distribute the app and the runtime files separately. Use the [MDM deployment guide](MDM_DEPLOYMENT.md) for package, detection, and rollback commands, and the [KB admin guide](KNOWLEDGE_BASE_ADMIN.md) to convert Excel content. The app reads configuration at startup, when the panel opens, and when the user selects **Reload configuration** in the options menu.

## Files and precedence

My Mac reads `/Library/Application Support/MyMac/`. The configuration path and files must be root-owned and accessible to standard users. The app rejects symlinks, special files, group- or world-writable entries, and ACL entries that grant write access. Use `root:wheel`, mode `0755` on the configuration directory, and mode `0644` on the files. Keep credentials and sensitive content out of these files because standard users can read them.

| File | Validation and behavior |
| --- | --- |
| `managed-targets.json` | Required for managed mode. Uses `schema: 1`, up to 50 unique, exact `.app` paths under `/Applications/`, and a bundle ID for each target. The byte limit is 65,536. `approvedVersion`, `support`, and search `aliases` are optional. A valid mailbox enables explicit draft composition when Outlook passes the installation and signature checks. An invalid mailbox leaves copy-only support available. Legacy Self Service and web support redirect fields are ignored. |
| `managed-knowledge-base.json` | Optional additional help. Uses `schema: 1` and up to 1,000 articles with unique normalized IDs across built-in and managed help. Articles can share a `kbNumber`. The byte limit is 2,000,000. A malformed, inaccessible, or conflicting addition leaves the built-in help available and displays a warning. |
| `app-version-snapshot.json` | Optional version approvals. Uses `schemaVersion: 1`, a UTC whole-second `generatedAt`, an exact catalog population slug, and 1–50 unique app paths. The byte limit is 128,000. Set the catalog age limit to 1–8,760 hours. Invalid, expired, future-dated, or wrong-population snapshots supply no approvals. [Version approval contract](VERSION_APPROVALS.md) |
| `organization-logo.png` | Optional organization-approved artwork for a valid external catalog. Supply one still PNG of at most 512 KiB, 1024 pixels per dimension, and 1,048,576 pixels total. An absent file leaves the header unbranded. Invalid or unreadable artwork shows a warning in Details while the catalog remains usable. |

A valid external catalog takes precedence over any legacy bundle configuration. It uses external help, snapshots, and artwork from the same runtime directory. An existing directory with a missing, malformed, or untrusted catalog shows **Configuration error** and leaves built-in help, local checks, and copy-only support available. Removing the entire configuration directory returns the generic build to **Personal mode**. A legacy `--managed` build can use its validated bundled configuration when that directory is absent. Legacy builds keep their original bundle identifier and can still use `MY_MAC_MANAGED_CONFIG`, `MY_MAC_MANAGED_KB`, and `MY_MAC_VERSION_SNAPSHOT` at build time during migration.

An explicit `approvedVersion` takes priority over the snapshot. An approval applies to the exact configured path and bundle ID. Jamf is optional. Package metadata identifies package content and does not establish a device's deployment assignment or installation status. IT is responsible for defining the approved population, versions, and acceptable snapshot age. Keep any Jamf API credentials on the IT runner.

A target may supply 0–20 aliases of 1–120 Unicode scalars each. Values must be nonblank and free of control and format characters. Aliases affect local search. Approval decisions use the configured path and bundle ID. [Managed target schema](../Resources/managed-targets.schema.json)

Automatic discovery checks third-party apps in `/Applications` and `~/Applications`. It excludes `com.apple` and the `com.apple.` namespace without regard to case. IT can still configure an Apple app for a direct check at its exact catalog path. These checks use the same approval rules. The automatic filter uses paths and bundle IDs to define scope. It does not establish publisher identity or installation source.

## Fictional examples

The source includes fictional examples for the [managed catalog](../Resources/managed-targets.example.json), [help import](../Resources/knowledge-base.import.example.json), and [version snapshot](../Resources/app-version-snapshot.example.json). Stage the applicable file under its runtime name. Use an owner-approved still PNG for optional branding.

`managed-targets.json`

```json
{
  "schema": 1,
  "targets": [{
    "appName": "Example Writer",
    "bundleID": "org.example.writer",
    "expectedPath": "/Applications/Example Writer.app",
    "aliases": ["Atelier Écriture", "Writing Desk"]
  }],
  "support": {"mailbox": "mac-support@example.invalid"},
  "approvalSnapshot": {"population": "example-lab", "maxAgeHours": 24}
}
```

`managed-knowledge-base.json`

```json
{
  "schema": 1,
  "articles": [{
    "id": "example-writer-copies",
    "question": "Why are there two copies of Example Writer?",
    "answer": "Check the copies by bundle identifier, then compare their paths and versions.",
    "action": {"type": "checkCopies", "bundleID": "org.example.writer"}
  }]
}
```

`app-version-snapshot.json`

```json
{
  "schemaVersion": 1,
  "population": "example-lab",
  "generatedAt": "2026-12-28T09:00:00Z",
  "targets": [{
    "path": "/Applications/Example Writer.app",
    "bundleId": "org.example.writer",
    "approvedVersion": "2.4"
  }]
}
```

The snapshot timestamp is illustrative. Use the actual generation time for lab validation. Check the snapshot against a separately approved catalog with the offline admin command before staging it. [Offline validation and non-Jamf deployment](VERSION_APPROVALS.md)

The admin-side checker validates article shape, bounds and action parameters. Run `python3 scripts/check-kb.py /path/to/managed-knowledge-base.json` to also check built-in ID collisions. For index coverage, supply the index as the second positional argument and `--base Resources/knowledge-base.json` to check collisions. [Knowledge base contract](KNOWLEDGE_BASE.md)

## Deploy, update, and remove

The following commands are for authorized IT on a lab or managed Mac. Run them from a root shell or a vendor-neutral MDM package or script that IT has approved to run as root. Use a root-controlled staging directory containing reviewed inputs. Ensure `/Library` and `/Library/Application Support` are trusted directories with the ownership, access, and permissions described above. Serialize deployment operations on each Mac.

The tested package workflows are documented in the [MDM deployment guide](MDM_DEPLOYMENT.md). The configuration PKG stages a validated full directory or KB file and replaces it atomically. Full mode removes omitted optional files as part of the same swap and stops if the directory holds unrelated files. A KB-only update replaces only the help file. The following procedure is for deployments using IT's own trusted staging.

For a first deployment, stage the complete set beside `MyMac` and rename it into place. The catalog is required. Omit optional files from the staging directory when they do not apply.

```sh
set -eu
parent='/Library/Application Support'
dest="$parent/MyMac"
input='/path/to/IT-controlled-staging'
if [ -e "$dest" ] || [ -L "$dest" ]; then
  printf '%s\n' 'A runtime configuration already exists. Use the update procedure.' >&2
  exit 1
fi
stage=$(/usr/bin/mktemp -d "$parent/.MyMac.XXXXXXXX")
trap '/bin/rm -rf -- "$stage"' EXIT
/usr/sbin/chown root:wheel "$stage"
/bin/chmod 0755 "$stage"
/usr/bin/install -o root -g wheel -m 0644 "$input/managed-targets.json" "$stage/managed-targets.json"
for file in managed-knowledge-base.json app-version-snapshot.json organization-logo.png; do
  if [ -f "$input/$file" ]; then
    /usr/bin/install -o root -g wheel -m 0644 "$input/$file" "$stage/$file"
  fi
done
/bin/mv -h "$stage" "$dest"
trap - EXIT
```

For a single-file update within the same organization, stage the new file in the trusted `MyMac` directory with the ownership and mode above, then rename it over the old file on the same volume. For a change of organization, stage the full set in a new directory and use an atomic directory swap where the deployment tooling supports it. Include the logo and snapshot only if they belong in the new set. If your tooling cannot swap directories, rename the old directory aside before publishing the new complete directory. During that gap, the app follows the absent-directory behavior. Use the same sequence to restore a previous complete configuration. To return to personal mode, move the entire `MyMac` directory out of `/Library/Application Support/MyMac/` and select **Reload configuration**. Retain any rollback copy in IT-controlled storage.

Authorized IT can deploy or replace `organization-logo.png` separately through its MDM using the same root-controlled staging and atomic rename. A transparent horizontal **440 × 96 px** PNG is recommended. Export with sRGB colors and no embedded ICC or HDR profile. MyMac discards text and other nonvisual ancillary metadata. The panel fits artwork within about **110 × 24 pt** and preserves aspect ratio. Test contrast in Light and Dark. To remove only branding, move that file out of the runtime directory and reload. The logo is presentation only. Its use does not establish deployment approval, an Apple entitlement, a population, or a support recipient. Artwork stays out of the app bundle and public source ZIP.

After deployment, verify the mode in **Configuration details** and run a check on the exact intended app copy. Reload validates the files before displaying the logo and clears visible check results. An open edited draft retains its text, and the panel flags check evidence from before the reload. Review the displayed recipient and confirm it before opening an Outlook draft. MyMac validates the protected Outlook installation, and rechecks trusted routing immediately before handing off the draft. A routing or policy change requires another explicit review. Serialize changes to narrow the interval between validation and handoff. Copy remains available for manual use. MyMac does not send the message.

## Troubleshooting

| What you see | What to check |
| --- | --- |
| Personal mode after an intended deployment | Confirm the runtime directory is at the fixed path and reload from the options menu. |
| Configuration error | Confirm the catalog is present, valid schema 1, and trusted. Check root ownership, standard-user readability, directory traversal permissions, and writable ACLs. Restore the last reviewed set if needed. |
| Managed mode with no logo | In Details, check whether artwork was absent or rejected. Correct the filename, PNG format and size, ownership, mode, or ACL in the trusted staging directory. Reload after replacing the file. |
| App present with no current approval | Check the exact path and bundle ID first, then the explicit target version or snapshot population, generation time, and expiry. |
| Partial inventory | Check the reported coverage and try a manual refresh. An explicit configured path can be checked separately from automatic discovery. |
| Outlook unavailable or confirmation required | Confirm the current configured recipient. Verify IT-approved Microsoft Outlook is installed at `/Applications/Microsoft Outlook.app` with protected ownership and a valid signature, or copy the draft for manual use. |
