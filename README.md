# MyMac

**Your Mac's help, application checks, and device information — in one menu-bar utility.**

MyMac is an offline macOS app for local troubleshooting, read-only app checks, device status, and editable support summaries. It works without setup for personal users and can be deployed by IT with an organization-specific knowledge base, approved application version information, optional branding, and support routing.

<img width="546" height="462" alt="Screenshot 2026-12-31 at 21 50 55" src="https://github.com/user-attachments/assets/b9b89173-5817-4781-93ca-9b281041fb53" />
<img width="546" height="533" alt="Screenshot 2026-12-31 at 21 51 11" src="https://github.com/user-attachments/assets/3e4a7c55-ae87-4698-82ea-dd2588efc972" />



**Release:** v0.3.1 · Build 4 · Open-source preview (MIT)

> This is a source-first preview for evaluation, not a production-ready enterprise distribution. The native build and smoke tests were performed on macOS Tahoe 26.6.2 on Apple silicon. macOS 14.0 is the deployment target; macOS 14 and Intel runtime compatibility, live MDM and Outlook workflows, accessibility, and production signing/notarization remain to be validated.

## Table of contents

- [Features](#features)
- [Install and use MyMac personally](#install-and-use-mymac-personally)
- [Organization deployment through MDM](#organization-deployment-through-mdm)
- [Create a knowledge base from Excel](#create-a-knowledge-base-from-excel)
- [Build the deployment packages](#build-the-deployment-packages)
- [Deploy with Jamf Pro or Microsoft Intune](#deploy-with-jamf-pro-or-microsoft-intune)
- [Verify, update, and roll back](#verify-update-and-roll-back)
- [Troubleshooting](#troubleshooting)
- [Documentation and contribution](#documentation-and-contribution)
- [License](#license)

## Features

| Area | What MyMac does |
| --- | --- |
| **Ask** | Search bundled and organization-approved help, including questions, aliases, and KB numbers. |
| **Apps** | Discover third-party apps in `/Applications` and `~/Applications`, inspect versions, select exact installed copies, and compare explicitly configured targets with approved version evidence. |
| **Device** | Review eight local observations, including battery, storage, memory, macOS, model, FileVault, network path, and uptime. |
| **Support** | Create, edit, and copy a support summary. In managed mode, optionally open a reviewed Outlook draft after confirming trusted routing. The user sends it, not MyMac. |
| **Appearance** | Choose System, Light, or Dark; optionally show approved organization branding in managed mode. |

MyMac does not require a cloud service, user login, or direct Jamf API connection. It does not determine compliance, malware status, or the reason an installation failed.

## Install and use MyMac personally

### 1. Prepare the Mac

You need a Mac running macOS 14 or later, Xcode or the Xcode Command Line Tools, and Python 3 for the additional admin and source checks.

If Command Line Tools are not already installed:

```sh
xcode-select --install
```

Obtain the reviewed source ZIP or repository, extract it, and open Terminal in the folder containing `scripts/`, `Sources/`, and `Resources/`.

### 2. Build and launch

From the source folder:

```sh
zsh scripts/test.zsh
zsh scripts/build.zsh --no-open
open 'dist/My Mac.app'
```

The build is placed at `dist/My Mac.app`. Without a configured signing identity, it is locally ad-hoc signed for evaluation. The build script compiles for the architecture of the build Mac. A preview source build is not a signed, notarized production download.

To keep the personal app installed, use the approved local installation method on your Mac, such as copying the locally built app into Applications. Launch it from Applications. MyMac opens when started; it does not automatically add itself as a login item.

### 3. Use the menu-bar app

1. Click the question-mark bubble in the macOS menu bar.
2. Open **Ask** and type a question about your Mac or an application.
3. Open **Apps** to browse installed third-party apps. Expand an app to inspect each observed copy and its path. Refresh when you need new readings.
4. Open **Device** to see the local status cards. Select a card for its detailed reading. The view refreshes while its tab and the panel are visible.
5. When requesting support, review the editable summary and copy it for sharing. Personal mode does not send email.
6. Use the appearance button to switch between light and dark, or select System appearance from the options menu.

No managed configuration is required to use these features.

## Organization deployment through MDM

MyMac uses the same generic app for personal and managed installations. IT deploys the app once and delivers its separate configuration through MDM.

```text
IT prepares Excel workbook
          |
          v
Offline KB Builder -> managed-knowledge-base.json
          |
          v
IT builds two separate PKGs
  1. MyMac App PKG
  2. MyMac Configuration PKG
          |
          v
MDM pilot -> Install app -> Install configuration
          |
          v
Employee opens MyMac -> Managed mode
```

There is no need to rebuild or reinstall the app whenever the knowledge base changes. The app is installed in `/Applications/My Mac.app`; configuration is installed under `/Library/Application Support/MyMac/`.

### Configuration file overview

| File | Purpose | Required? |
| --- | --- | --- |
| `managed-targets.json` | Catalog, exact app targets, optional approvals and support mailbox | Required for managed mode; generated automatically during KB-only onboarding |
| `managed-knowledge-base.json` | Organization help generated from Excel/CSV | Required by the configuration package builder |
| `organization-logo.png` | Optional organization logo | Optional |
| `app-version-snapshot.json` | Optional current, population-scoped version approval evidence | Optional |

The configuration directory and files must be trusted and readable by standard users. The package installer establishes `root:wheel` ownership, mode `0755` for the directory and `0644` for deployed files. Do not put credentials, private employee details, ticket contents, or other confidential records in these files.

**Choose your deployment mode:**

- **Personal:** Install the generic app; no configuration needed.
- **Managed help only:** Install the generic app and use KB-only onboarding. IT authors questions in Excel and does not have to write JSON manually.
- **Full managed:** Install the generic app and deploy help together with an IT-approved catalog and, optionally, support routing, logo, and approval snapshot.

MyMac's local KB search needs no special PPPC profile. Login-item configuration, app assignment, and other organizational policies remain separate MDM responsibilities.

## Create a knowledge base from Excel

### Step 1 — Download or open the template

Use the supplied [Excel template](admin/MyMac-KB-Template.xlsx) or [CSV template](admin/MyMac-KB-Template.csv). In Excel, select the **Articles** worksheet and replace its fictional examples.

### Step 2 — Enter the approved help articles

Use these columns as a simple starting point:

| KB Number | Question | Solution |
| --- | --- | --- |
| KB-1001 | VPN is not connecting | Check your network connection and follow your organization's approved VPN troubleshooting steps. |
| KB-1002 | Where do I check an app version? | Open MyMac, select Apps, and expand the application to see the installed version. |

- Each row represents one question and solution. A KB number is recommended and may be shared by multiple questions.
- Format KB Number and optional Article ID as Text before entering values.
- Optional columns include Title, Article ID, Aliases, and Steps. Separate aliases with semicolons and use one line per step. A question longer than 200 Unicode scalars needs a Title.
- Save a plain `.xlsx` workbook or export it as UTF-8 CSV.
- Paste values rather than formulas. Macros, formulas, external workbook relationships, and unsupported workbook features are rejected.
- Use only approved, non-confidential information appropriate for every assigned user.

### Step 3 — Open the Excel-to-JSON builder

The builder is included in the source archive. Keep the complete `admin/` directory intact with its JavaScript, CSS, worker, and template files.

On the admin workstation, open [`admin/index.html`](admin/index.html) in a current desktop Chrome browser or a compatible browser with Web Crypto and native raw DEFLATE support. On a Mac, from the source folder:

```sh
open -a 'Google Chrome' admin/index.html
```

The builder runs offline: no backend, account, database, or API key is needed. The workbook is processed locally in browser memory. Do not deploy this admin tool or the original Excel workbook to employee Macs. IT can distribute the reviewed source containing the builder to authorized admin workstations; keep organization data in private IT storage.

<img width="2084" height="1230" alt="image" src="https://github.com/user-attachments/assets/dfd21ff4-9256-4e68-8c91-baa5ddc46843" />

### Step 4 — Convert Excel to JSON

1. Click **Choose or drop an XLSX or CSV file** and select the workbook.
2. Select the correct worksheet and header row.
3. Review the field mappings: KB Number, Question, and Solution, plus any optional fields. Existing lists with headings such as KB, Issue, and Answer can be mapped.
4. Choose **Confirm mapping and validate**.
5. Fix any reported errors in the workbook or mapping. Review warnings and the preview.
6. Click **Download managed-knowledge-base.json** after validation passes.
7. Store the generated JSON in private IT storage, not inside a public Git checkout.

If the browser adds a suffix to the downloaded filename, select the exact intended file when validating and packaging.

### Step 5 — Validate the generated output

For the following examples, put the reviewed JSON in a private staging folder. Replace the example path with your actual file location.

```sh
KB="$HOME/Downloads/managed-knowledge-base.json"
python3 scripts/check-kb.py "$KB"
```

No manual JSON editing is needed for the Excel authoring workflow. The app retains its built-in help alongside the validated organization articles.

This release supports up to 1,000 imported articles and a JSON size of 2,000,000 UTF-8 bytes. See the [KB admin guide](docs/KNOWLEDGE_BASE_ADMIN.md) for import formats, limits, IDs, and validation details.

## Build the deployment packages

Run the commands from the reviewed source folder on an authorized Mac with Xcode Command Line Tools.

### A. Lab evaluation (unsigned installer packages)

These examples are intended only for an IT-approved isolated test environment. They are not production distribution packages. The locally built app is ad-hoc signed when no signing identity is set.

**Package 1 — Generic application**

```sh
zsh scripts/build.zsh --no-open
zsh scripts/package-generic.zsh --app 'dist/My Mac.app' --lab
```

On an Apple silicon build Mac, this produces:

```text
dist/MyMac-App-0.3.1-4-arm64-LAB.pkg
```

**Package 2 — Configuration**

Choose exactly one of the following flows.

**Option 1: First installation with organization help only**

```sh
zsh scripts/package-config.zsh --version 1 --kb "$KB" --kb-only-onboarding --lab
```

Output: `dist/MyMac-Config-onboarding-1-LAB.pkg`. The installer creates the minimal trusted catalog automatically.

**Option 2: First installation with full organization configuration**

Start with the [fictional managed catalog example](Resources/managed-targets.example.json) and prepare an organization-approved catalog in private IT storage. The catalog can define up to 50 exact app paths and bundle IDs, optional approved versions and aliases, and a support mailbox. Unlike KB questions, the full IT catalog is a separate technical administration input.

```sh
CATALOG="/path/to/managed-targets.json"
zsh scripts/package-config.zsh --version 1 --kb "$KB" --catalog "$CATALOG" --lab
```

Output: `dist/MyMac-Config-full-1-LAB.pkg`.

If an approved logo or snapshot is required, include it in the full configuration command using `--logo "/path/to/organization-logo.png"` and/or `--snapshot "/path/to/app-version-snapshot.json"`. A horizontal transparent sRGB PNG of 440 × 96 px is recommended. The maximum is 512 KiB and 1,024 px per dimension; do not include an embedded ICC or HDR profile. For approval evidence, see the [version approvals guide](docs/VERSION_APPROVALS.md).

A full configuration package replaces the complete managed set. An omitted logo or snapshot is removed atomically; only include files intended for that deployment.

### B. Production distribution (requires separate approval)

Do not deploy unsigned lab packages broadly. Before a production rollout, the organization must approve the appropriate Apple signing identities, signing process, notarization, and clean-Mac validation.

On the authorized build Mac, set the actual installed and approved identities. These values are illustrative placeholders:

```sh
export MY_MAC_APP_IDENTITY='Developer ID Application: YOUR APPROVED IDENTITY'
export MY_MAC_INSTALLER_IDENTITY='Developer ID Installer: YOUR APPROVED IDENTITY'

zsh scripts/build.zsh --no-open
zsh scripts/package-generic.zsh --app 'dist/My Mac.app'
zsh scripts/package-config.zsh --version 1 --kb "$KB" --kb-only-onboarding
```

Use the full catalog command instead of onboarding when applicable. Production package commands omit `--lab`. The app build and the configuration installer executable use the approved application identity; PKGs use the approved installer identity.

After the approved signing and notarization process, verify each distribution artifact:

```sh
PKG="/path/to/reviewed.pkg"
shasum -a 256 "$PKG"
pkgutil --check-signature "$PKG"
xcrun stapler validate "$PKG"
spctl --assess --type install --verbose=2 "$PKG"
```

This release does not provide already notarized production PKGs. The packaging scripts do not complete notarization for you. Follow the [MDM deployment guide](docs/MDM_DEPLOYMENT.md) for the complete production gate.

## Deploy with Jamf Pro or Microsoft Intune

The following is the intended vendor-neutral deployment procedure. Live MDM validation remains outstanding; verify the package delivery and detection method in your own authorized pilot environment before a broad rollout.

### Jamf Pro

1. Build or obtain the reviewed app PKG and configuration PKG.
2. Upload both to the approved Jamf distribution point.
3. Create an app installation policy containing only the generic app package. Scope it to an authorized pilot Mac or pilot group.
4. Run the policy and verify the app installation and its receipt.
5. Create a separate configuration installation policy containing the onboarding or full configuration package.
6. Scope the configuration policy only to the pilot Macs where the generic app is already installed. Run and verify it.
7. Open MyMac on the pilot, reload the configuration, and test Ask, Apps, Device, and support.
8. After the pilot passes and the production gate is approved, expand the scope in controlled stages.

Keep app updates separate from configuration updates. Do not use the legacy managed application package for new onboarding; it remains a migration tool.

### Microsoft Intune

1. Add the reviewed generic app PKG using the supported macOS PKG app type.
2. Assign the package to a pilot device group and verify installation. The app bundle ID is `com.lizansh.mymac.personal`; verify version 0.3.1 and build 4.
3. Deliver the configuration PKG separately after the app is present. It is a script-only, no-payload package, so validate the tenant's supported unmanaged PKG delivery behavior in the pilot.
4. Verify the configuration receipt and trusted runtime files using authorized inventory or a system-context check; app bundle detection alone is not sufficient.
5. Test the user workflow before widening the assignment.

### Other MDM platforms

Use the supported macOS PKG installation mechanism that runs Installer scripts in system context. Install and verify the generic app first, then configuration. The same file and receipt checks apply. MDM enrollment and login launch policy are outside MyMac.

## Verify, update, and roll back

### 1. Verify the deployment

On the authorized pilot Mac:

```sh
pkgutil --pkg-info com.lizansh.mymac.personal.pkg
pkgutil --pkg-info com.lizansh.mymac.configuration.pkg
codesign --verify --strict '/Applications/My Mac.app'
plutil -extract CFBundleVersion raw '/Applications/My Mac.app/Contents/Info.plist'
ls -lde '/Library/Application Support/MyMac'
ls -le '/Library/Application Support/MyMac'
```

Open MyMac and choose **Reload configuration** from the options menu.

- Check **Configuration details** for Managed mode.
- Search for an imported question or KB number.
- Confirm the built-in KB remains available.
- For a full catalog, check an exact configured app and its approval evidence.
- Review the logo, if supplied, in Light and Dark.
- Edit a support summary. For configured Outlook routing, confirm the actual recipient and inspect the draft; do not send mail during pilot testing.
- Validate keyboard navigation, accessibility, update behavior, and the other checks in the [release checklist](docs/RELEASE_CHECKLIST.md).

### 2. Update only the knowledge base

To change the help articles without reinstalling the app:

1. Update the Excel workbook.
2. Repeat the offline conversion and validation steps.
3. Use the new JSON to build a KB-only update package with a **higher** configuration release number.

```sh
KB="$HOME/Downloads/managed-knowledge-base.json"
python3 scripts/check-kb.py "$KB"
zsh scripts/package-config.zsh --version 2 --kb "$KB" --kb-only-update --lab
```

Example lab output: `dist/MyMac-Config-update-2-LAB.pkg`.

The target Mac must already have a trusted, valid catalog. The KB-only update preserves the catalog, support routing, logo, and snapshot. An approved production build uses the same command without `--lab` and follows the production signing and notarization gate.

Deliver the new configuration PKG through its own MDM policy, verify its receipt, and reload MyMac. The app itself does not need a new package.

### 3. Update the full managed configuration or roll back

Use a new full configuration package when changing the catalog, support settings, logo, or snapshot. Include every optional asset that should remain; omitted optional assets are removed in the same transaction.

Maintain private, last-good copies of your approved configuration. To roll back, package the prior content using a **new, higher** configuration release number. Never reuse a configuration version for changed content. Same-version retries only succeed when the complete scoped file set matches.

To return the generic app to personal mode, authorized IT can move the entire runtime configuration directory into private, controlled storage and reload MyMac. Follow the [runtime configuration guide](docs/RUNTIME_CONFIGURATION.md). Removing a package receipt alone does not remove installed files.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| App does not appear | Confirm it was built/installed successfully and launch MyMac. Check the menu bar for its question-mark icon. |
| Managed mode is not shown | Confirm the configuration package receipt, fixed directory, valid catalog, and trusted ownership/permissions. Reload configuration. |
| Excel import fails | Check the worksheet, header row, field mapping, missing cells, workbook formulas, and format. Try the supplied template or UTF-8 CSV. |
| Imported questions are missing | Validate the exact JSON, verify configuration receipt and trusted files, and reload. |
| Logo is missing | Verify `organization-logo.png`, dimensions, supported PNG format, permissions, and whether the latest full package included it. |
| An approval does not appear | Check exact app path, bundle ID, direct approval or snapshot population, timestamp, and freshness. |
| Outlook cannot open a draft | Verify the authorized Outlook installation and current support routing. Copy the editable summary if handoff is unavailable. |

## Documentation and contribution

- [MDM deployment guide](docs/MDM_DEPLOYMENT.md)
- [Excel knowledge-base administration guide](docs/KNOWLEDGE_BASE_ADMIN.md)
- [Runtime configuration and rollback](docs/RUNTIME_CONFIGURATION.md)
- [Knowledge-base schema](docs/KNOWLEDGE_BASE.md)
- [Version approvals and optional Jamf runner](docs/VERSION_APPROVALS.md)
- [Privacy](PRIVACY.md), [Security](SECURITY.md), and [Support](SUPPORT.md)
- [Contributing](CONTRIBUTING.md) and [Release checklist](docs/RELEASE_CHECKLIST.md)
- [Changelog](CHANGELOG.md)
- [Screenshot review and interface previews](docs/RELEASE_CHECKLIST.md#release-media) — captures use fictional organization branding and sample readings.

To prepare a public source archive for review, use Python 3 and the reviewed source manifest:

```sh
python3 scripts/check-public-source.py
zsh scripts/package-source.zsh
python3 scripts/check-public-source.py 'My Mac-source.zip'
```

Never include organization workbooks, live catalogs, snapshots, private logs, or company branding in the public repository. Review the exact staged Git index and intended Git history before publishing. The project owner must approve the security reporting channel and the support policy before public release.

## License

MyMac is released under the [MIT License](LICENSE).

MyMac is an independent open-source project and is not affiliated with or endorsed by Apple Inc. Mac and macOS are trademarks of Apple Inc.

Copyright (c) 2026 Lizansh Mathur.
