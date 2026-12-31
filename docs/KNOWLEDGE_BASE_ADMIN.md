# Build and deploy a knowledge base from Excel

## Prepare the workbook

Start from a reviewed local release candidate or approved release assets. Verify the provided checksums and package signatures. Keep the workbook in private IT storage.

1. Open the [Excel template](../admin/MyMac-KB-Template.xlsx), select **Articles**, and replace the fictional rows. The [UTF-8 CSV template](../admin/MyMac-KB-Template.csv) works with Excel's **CSV UTF-8** export.
2. Use one approved question and solution per row. Use **KB Number**, **Question**, and **Solution**. The KB number is recommended and may be shared by several questions. For example, keep VPN connectivity, authentication, and repeated disconnects as separate questions.
3. Format the **KB Number** and optional **Article ID** columns as **Text** before entering values. Enter `00123` as text to preserve the zeros. If Excel converted it to a number or date, correct the source and verify the displayed text. In-cell line breaks in **Solution** are preserved. Separate **Aliases** with semicolons and use one line per **Step**. Use aliases for common phrasings and error messages. A question over 200 Unicode scalars requires a **Title**.
4. Use approved content suitable for every assigned user. Remove passwords, tokens, employee and incident details, and confidential troubleshooting information. Deploy only the generated JSON. Store workbook originals, generated organization data, PKGs, and snapshots outside the public source and Git.

## Validate and download

In the extracted source folder, open [`admin/index.html`](../admin/index.html) in a current desktop Chrome or another browser that supports Web Crypto and native raw DEFLATE. The workbook is processed locally, with no server, analytics, browser persistence, or remote dependencies.

1. Choose or drop the workbook. Select the correct worksheet and header row. This also works for existing three-column lists, with headings such as **KB**, **Issue**, and **Answer**. Choose the field mappings when the headings are unfamiliar or ambiguous.
2. Choose **Confirm mapping and validate**. Correct errors in the stated worksheet, row, and column or remap the header and try again. The preview renders questions and solutions as plain text. Review duplicate-question and alias warnings. A shared KB number may bring up a choice of articles in Ask.
3. Save **managed-knowledge-base.json**. Download becomes available after every row passes validation. Save a private versioned copy. If the browser adds a suffix because a file already exists, explicitly select the intended output when packaging. Optional automation checks can use the built-in KB from the same MyMac release.

```sh
python3 scripts/check-kb.py "/path/to/managed-knowledge-base.json"
```

The original index-based command still works with a second positional file containing independently expected references. See [schema and limits](KNOWLEDGE_BASE.md). Generated IDs use `managed-` and the first 40 lowercase SHA-256 hex characters of a UTF-8 JSON pair containing the normalized KB reference and question. The reference keeps ASCII letters and digits and is uppercased. The question uses NFKC, lowercase, and collapsed whitespace. Changing solution text or row order keeps the same ID. Changing a question or KB reference can change it. Supply a stable Article ID if it needs to survive those edits. Built-in articles cannot be overridden.

Supported imports are plain XLSX workbooks with internal worksheets or UTF-8 comma-separated files. The tool enforces 10 MiB input, 8 MiB per ZIP entry, 24 MiB total expanded, 1,024 ZIP entries, 16 worksheets, 1,001 rows per sheet, 32 columns, 40,000 workbook cells, 40,000 shared strings, and 32,767 UTF-16 units per cell. ZIP extraction is in a cancellable worker with a 12-second limit. Worksheet validation and conversion each have a separate 12-second cooperative limit. The tool rejects workbook formulas, cached formula values, macros, external relationships, named formulas, embedded objects, encrypted files, and sheet features outside the plain import format. For a workbook with tables or external features, paste values into the template or export the Articles sheet to UTF-8 CSV. JSON uses 1–1,000 schema 1 articles, with a 2,000,000 UTF-8 byte limit.

The local review bundle has a fictional workbook preview and browser screenshots showing import mapping and the validated export. These are working review assets kept under `dist/task-06bc/admin-previews/` in the local candidate.

## First install and later updates

Deploy the generic app PKG first using the [MDM deployment guide](MDM_DEPLOYMENT.md). Choose one first configuration command. These examples create unsigned lab artifacts for inspection. On the approved production build Mac, omit `--lab` and follow the signing and notarization process in the deployment guide.

```sh
# Onboard a new managed-help-only Mac with a minimal trusted catalog.
zsh scripts/package-config.zsh --version 1 --kb "/path/to/managed-knowledge-base.json" --kb-only-onboarding --lab

# Deploy organization help and an approved catalog together.
zsh scripts/package-config.zsh --version 1 --kb "/path/to/managed-knowledge-base.json" \
  --catalog "/path/to/managed-targets.json" --lab

# Update just the KB after the pilot has a trusted catalog.
zsh scripts/package-config.zsh --version 2 --kb "/path/to/managed-knowledge-base.json" --kb-only-update --lab
```

These commands create `dist/MyMac-Config-onboarding-1-LAB.pkg`, `dist/MyMac-Config-full-1-LAB.pkg`, or `dist/MyMac-Config-update-2-LAB.pkg`. Treat each changed configuration as a new monotonically increasing release. A KB-only update preserves the catalog, support routing, logo, and snapshot. A full package replaces the entire managed set. Supply the logo and snapshot explicitly if they should be present after a full deployment or rollback. Store prior approved configurations privately and use a higher release number when packaging a rollback.

## Verify the pilot

Open MyMac, choose **Reload configuration**, and see **Configuration details**. Search **VPN not connecting**, **VPN not working**, and **KB-1001** with the unedited fictional example. Search a reference shared by two articles to verify choices. An unknown question should leave the user with built-in help or the manual support path. Exercise keyboard and VoiceOver focus, update the KB from A to B, and restore A using a higher release. Confirm the approved generic app did not need reinstalling. Do not send email during these checks.

| What you see | What to do |
| --- | --- |
| Personal mode | Confirm receipt, catalog presence, fixed directory, mode and ownership, then reload. Use onboarding if no catalog has been deployed. |
| Configuration warning | Restore a valid catalog and approved files with trusted ownership, readability and ACLs. Verify the installer and reload. |
| Missing articles | Check byte and article limits, duplicates against built-in IDs, and the worksheet and mapping. Built-in help remains available. |
| Several results | Review the question and reference, then select the intended article. Shared references and similar questions can be legitimate. |
| Wrong or stale content | Reload and verify both receipt and file state. Restore the last reviewed content using a new configuration release if required. |
