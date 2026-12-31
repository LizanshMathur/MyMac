# Changelog

## Unreleased

- Made full configuration packages replace the complete managed set. Omitted optional files are removed atomically, while KB-only updates preserve the other files.
- Made the browser integration test report missing or early-exiting browsers and clean up its temporary files.
- Added the MIT License and copyright attribution.

- Recheck trusted routing and verify Outlook's Apple-signed Microsoft identity before handing off a reviewed draft.
- Limit logo decoding to supported still PNG chunks and bound optional Jamf responses and regex evaluation.
- Added a fictional Excel template, an offline XLSX and CSV KB Builder, and standalone JSON validation.
- Added separate generic app and organization configuration PKGs with staged validation, rollback, and KB-only update modes.

- Prepared the 0.3.1 build 4 source preview for owner review, with managed onboarding, troubleshooting, and separate source and installer release gates.

- Gave organization artwork a flexible header slot and added a persistent moon or sun appearance button.
- Paired Battery and Storage at the top of the Device grid, aligned card heights by row, and kept expanded details accessible at narrow widths.

- Updated the panel with jade and amethyst accents, a compact content-fit layout, and contextual configuration status.
- Added optional organization-approved PNG branding through trusted external runtime configuration. Invalid artwork leaves the catalog, help, approvals, and support usable.
- Scoped automatic discovery to third-party apps in the shared and user Applications folders. Apple apps remain available as explicit managed targets.
- Added separate Ask, Apps, and Device tabs, system typography, and a saved System, Light, or Dark appearance preference.
- Expanded app rows show exact copies, coverage, and approval evidence. Support retains in-session edits across tabs and reloads, confirms destructive reset, and requires current-recipient review before Outlook.
- Device refresh runs only while its tab is visible. The dashboard distinguishes complete and partial collections, unavailable readings, and timestamped previous values.

- The generic build can load organization-managed targets, help articles, support routing, and optional scoped approval snapshots at runtime. Personal mode uses built-in help, local app discovery, and copy-only support.
- The Ask My Mac panel shows the configuration mode and offers manual reload. Reload clears current approval results, preserves draft edits, and requires the user to confirm changed routing before opening Outlook with an older draft.
- Added a public runtime deployment guide and fixture coverage for configuration trust, organization switching, fallback, and reload.
- Added one public source manifest and a preflight that validates workspace inputs, ZIP contents, and an optional staged Git candidate.
- Removed unused artwork from app bundles and source export. Added privacy, vulnerability reporting, contributor guidance, and a release checklist.
- Standardized the vendor-neutral v1 approval contract across the app and IT tools. Offline checks use a separately approved catalog. Jamf exports contain only the population, time, and version approvals.
- Snapshot comparisons expire in displayed results and draft evidence. Direct target approvals and local checks remain available when a snapshot is unusable.
- Local app scans now expire after 60 seconds, support an explicit fresh scan, and show when folder coverage is incomplete.
- Grouped multiple installations by observed bundle ID. Users can choose an exact copy for review and retain draft edits when evidence becomes historical.
- Added typed KB actions and managed search aliases in schema 1, normalized article ID validation, and admin-side KB checks. Existing help actions remain supported.

## 0.3.1

- Added a visible one-minute Device Status countdown and kept the last successful update time separate from manual refresh and retry.
- Reduced the dashboard to eight cards with detailed readings on demand. Kept the Ask My Mac home actions and footer in view.
- Added searchable local application discovery, including independent app and help results from the same query. Managed approvals stay tied to the exact configured copy.
- Added support for timestamped, population-scoped version snapshots from an IT runner. The app continues to check local versions when a snapshot is unavailable or outdated.

## 0.3.0

- Kept search results and troubleshooting steps in the menu-bar panel. App checks inspect exact local paths and display separate results for each copy.
- Added a **Check apps** entry and Microsoft Edge discovery. Managed builds use the supplied managed catalog.
- Made the avatar immediately available and removed the directory lookup from menu opening.
- Added shared KB numbers, alternate wording, and optional managed help content while preserving existing articles.
- Kept support summaries editable and copyable. Users choose the specific app check to include. An Outlook compose action is available in managed builds.
- Kept storage estimates and immediately free space distinct. Preserved the low-battery warning on AC during discharge.
- Added a managed build and package workflow and separated the public source archive from managed resources.

## 0.2.0

- Added Device Status, offline help search, local app checks, and editable support summaries.
- Corrected the macOS 14 build target, Chrome troubleshooting search, and draft edit retention.
