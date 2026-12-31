# Version approvals

My Mac compares an installed version with an IT-approved string. An explicit `approvedVersion` in the managed catalog takes priority and has no snapshot expiration. Otherwise, the app uses a valid snapshot entry only for the exact configured path and bundle ID. A separately discovered copy cannot inherit that approval. `10.2` and `10.2.0` are different strings. A comparison supplies local version evidence and cannot establish deployment assignment, install success, security, or compliance.

## Snapshot v1

Use the canonical shape below. The example timestamp is illustrative. [JSON schema](../Resources/app-version-snapshot.schema.json) · [Fictional example](../Resources/app-version-snapshot.example.json)

```json
{
  "schemaVersion": 1,
  "population": "example-lab",
  "generatedAt": "2026-12-28T09:00:00Z",
  "targets": [
    {"path": "/Applications/Example Browser.app", "bundleId": "org.example.browser", "approvedVersion": "10.2"}
  ]
}
```

- Use UTF-8 without a byte-order mark, integer `schemaVersion` equal to `1`, and 1–50 targets. The maximum file size is 128,000 bytes, including whitespace. Repeated JSON keys and repeated target paths are rejected.
- Use a case-sensitive population slug of 1–120 ASCII characters. Start with a letter or digit and use letters, digits, dots, underscores, or hyphens after it. The catalog's `approvalSnapshot` specifies the exact `population` and integer `maxAgeHours` from 1 to 8,760. An absent or invalid policy leaves explicit catalog approvals available.
- Use a real Gregorian date in `YYYY-MM-DDTHH:MM:SSZ` format. Use UTC with whole seconds. Future timestamps are invalid, and the exact age limit is inclusive. Offsets and fractional seconds are outside the contract. To migrate an older handwritten file, convert the recorded generation time to UTC whole seconds without making it newer and correct invalid calendar dates using the actual generation record.
- Use exact `.app` paths under `/Applications/`, including publisher folders as needed. Empty segments, `.` and `..`, and Unicode control and format characters are rejected. Spaces and Unicode are allowed. Path matching uses the exact UTF-8 spelling, including case. Canonically equivalent aliases are rejected within the same target list. Bundle IDs are ASCII dotted tokens with letters, digits, and hyphens, limited to 255 bytes.
- Snapshot versions contain 1–60 Unicode scalars without whitespace or control and format characters. Explicit catalog versions can contain spaces and must still fit the catalog limit of 60 Unicode scalars. Installed versions are compared by exact UTF-8 spelling.

Previously generated snapshots can include legacy `name`, `jamfPackageId`, `packageFileName`, or `versionSource` fields. The readers ignore those fields. Keep package provenance, identifiers, and credentials on the IT runner in new exports. A malformed, unavailable, stale, future-dated, or wrong-population snapshot leaves local checks and valid explicit approvals available. A retained snapshot comparison is historical after expiry. The app labels the old evidence and preserves the user's draft edits.

## Create, verify, and deploy

Authorized IT can build the JSON from any MDM export or from reviewed pinned versions. Populate only the paths and bundle IDs approved for the population in the separately maintained catalog. Set `generatedAt` to the actual approval export time in UTC. On a lab Mac, run the offline check with both files. Python 3 is required on the admin machine. It is not required by the My Mac app.

```sh
bash scripts/mymac-app-versions.sh check /path/to/snapshot.json /path/to/managed-targets.json
bash scripts/mymac-app-versions.sh inspect '/Applications/Example Browser.app'
```

`check` uses the approved catalog for the paths, bundle IDs, names, and policy. An invalid snapshot can still produce local results, so review `snapshotStatus` and each result's `approvalSource` and `approvalReason` before deploying. The output records the UTC check time and, when used, the snapshot's generation and expiry. `inspect` is a separate local metadata check with no approval input. Both checks refuse linked app or plist components. The offline CLI checks content and local bundle metadata. The app separately enforces production ownership, permissions, and trusted runtime paths.

Deploy the validated JSON as `app-version-snapshot.json` alongside the approved catalog. Stage it in the trusted directory with root ownership and standard-user read access, then rename it over the previous file on the same volume. Select **Reload configuration** in Ask My Mac. [Runtime deployment and removal](RUNTIME_CONFIGURATION.md)

### Optional Jamf adapter

Sync allows up to 16 KiB for a token response and 128 KiB per package response. Regex mapping patterns are limited to 256 scalars, evaluated against fields of at most 2,048 scalars, with a two-second subprocess timeout. Use approved versions paired with exact expected package filenames when available. Oversize responses, invalid mappings and timed-out regex checks retain the previous snapshot.

The existing `sync` command uses Python 3, `jq`, and `curl` on the IT runner. Provide the HTTPS origin and a **Read Packages** API client through the runner's secret store. The adapter supports mapping a single unambiguous captured product version or pinning an approved version to an expected package filename. It validates the minimal candidate before atomic replacement. Keep package credentials and metadata on the runner. [Fictional Jamf mapping](../Resources/jamf-app-mapping.example.json)
