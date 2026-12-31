# MyMac project map

Source and resource relationships for the panel, app discovery, scoped help, device refresh, runtime configuration, and public source export.

```mermaid
flowchart TD
  Entry["MyMacApp.swift"] --> Panel["Panel.swift"]
  Entry --> Session["PanelSession / navigation and draft lifetime"]
  Panel --> Session
  Session --> Support
  Entry --> Config["RuntimeConfigurationState / RuntimeConfiguration"]
  Panel --> Config
  Config --> External["RuntimeConfigurationReader / managed runtime files"]
  External --> Logo["OrganizationLogo.decode"]
  Logo --> Panel
  Config -. when external directory is absent .-> Legacy["Legacy managed bundle resources"]
  Config --> KB
  Config --> Catalog
  Panel --> Design["Design.swift"]
  Panel --> KB["KnowledgeBase.swift"]
  KB --> Base["Resources/knowledge-base.json"]
  External --> KExtra["managed-knowledge-base.json"]
  Panel --> Catalog["AppCheck.swift / AppTargetCatalog"]
  External --> Targets["managed-targets.json"]
  Catalog --> Approval["VersionApprovals.swift"]
  External --> Snapshot["app-version-snapshot.json"]
  Approval --> Snapshot
  Panel --> Discovery["AppDiscovery.swift"]
  Discovery --> Catalog
  Discovery --> Inventory["InventorySnapshot / AppInventory.checks"]
  Inventory --> Approval
  Panel --> Support["Support.swift"]
  Support --> Draft["Editable support draft"]
  Panel -. explicit user action .-> OutlookGuard["OutlookHandoff / static signing requirement"]
  OutlookGuard --> Outlook["Microsoft Outlook"]
  Panel --> View["DeviceView.swift"]
  Panel --> Refresh["DeviceRefresh / DeviceRefreshState"]
  View --> Design
  View --> Refresh
  Refresh --> Device["DeviceStatus.swift"]
  Device --> OS["macOS APIs and fixed system commands"]
  Runner["scripts/mymac-app-versions.sh (IT runner)"] --> Admin["mymac-version-approvals.py"]
  Admin --> Snapshot
  Runner --> Jamf["Jamf Pro package API"]
  Build["scripts/build.zsh"] --> Entry
  Build --> Bundle["Signed app + bundled resources"]
  Package["scripts/package-managed.zsh (legacy)"] --> Bundle
  Generic["scripts/package-generic.zsh"] --> Bundle
  ConfigPackage["scripts/package-config.zsh / ConfigPackage.swift"] --> External
  ConfigPackage --> KB
  Builder["admin/index.html / offline XLSX and CSV builder"] --> KExtra
  ConfigPackage --> Catalog
  Export["scripts/package-source.zsh"] --> Preflight["scripts/check-public-source.py"]
  Preflight --> Manifest["release/public-files.txt"]
  Smoke["Tests/Smoke.swift"] --> KB
  Smoke --> Config
  Smoke --> Catalog
  Smoke --> Device
  Smoke --> Support
  Smoke --> Discovery
  DiscoveryTest["Tests/Discovery.swift"] --> Inventory
  DiscoveryTest --> KB
  UITest["Tests/DeviceAndNavigation.swift"] --> Refresh
  UITest --> Session
  Smoke --> Approval
  SyncTest["Tests/JamfSync.zsh"] --> Runner
```

## File routing — read only relevant rows
| File | Role / symbols | Direct neighbors / tests |
|---|---|---|
| Sources/MyMacApp.swift | MenuBarExtra entry, startup configuration load, app-scoped PanelSession | Panel, RuntimeConfigurationState, PanelSession |
| Sources/Panel.swift | logoSlot, appearanceButton, PanelHeight/scrollHeight, readApps/acceptsApps, appsContent/copyRow, prepareRequest/openOutlook, PanelWindowReader | PanelSession, RuntimeConfigurationState, AppDiscovery, DeviceRefresh |
| Sources/OutlookHandoff.swift | protected Outlook path, Apple-anchored signature and Microsoft identity verification | Panel, RuntimeConfigurationReader, Handoff tests |
| Sources/PanelSession.swift | PanelSection, showDraft/backFromDraft, confirmRecipient, newQuestion discard guard | MyMacApp, Panel, SupportDrafts, DeviceAndNavigation |
| Sources/RuntimeConfiguration.swift | RuntimeFile limits, descriptor validation, OrganizationLogo.decode, organizationLogoInvalid, visibleOrganizationLogo, generations and policy revision | Panel, KnowledgeBase, AppTargetCatalog, Branding tests |
| Sources/Design.swift | PanelAppearance, PanelTheme, PanelButtonStyle, PanelField, PanelCard, PanelActionBar | Panel, DeviceView, DESIGN.md |
| Sources/KnowledgeBase.swift | Article, typed ArticleAction, KnowledgeBase.decode/adding/match/referenceKey | Panel, KB resources, Smoke |
| Sources/AppCheck.swift | AppTargetCatalog.load, AppTarget aliases, AppObservation/AppStatus, AppCheck.run/readBundle/pathComponents | Panel, AppDiscovery, VersionApprovals, SupportContact, Smoke |
| Sources/AppDiscovery.swift | AppDiscovery.snapshot/read, InventorySnapshot, AppInventory.choices/checks, AppCheckGroup.copies | AppCheck.installedMetadata, Panel, Discovery tests |
| Sources/VersionApprovals.swift | v1 schema and policy validation, exact lookup, UTC freshness, typed resolution reasons | AppCheck, RuntimeConfiguration, shared approval cases |
| Sources/Support.swift | SupportContact.composeURL, scoped review evidence, SupportDrafts.open/resume/back and handoff annotations | PanelSession, Panel, AppTargetCatalog, Smoke |
| Sources/DeviceView.swift | readingRows/readingsGrid, aligned reading tiles, row-spanning details and check timestamps | DeviceRefresh, Design, Panel |
| Sources/DeviceStatus.swift | DeviceStatus.collect/battery/vault/storageCard, DeviceRefresh.setVisible/refresh, DeviceRefreshState.start/finish, DeviceReading | Panel, DeviceView, DeviceAndNavigation |
| Resources/Info.plist | bundle identity, version/build, minimum OS, LSUIElement | build/package, legacy configuration flag |
| Resources/knowledge-base.json | six default articles (sample text) | KnowledgeBase, tests |
| Resources/knowledge-base.import.example.json | additional KB, fictional Example Writer app actions | KnowledgeBase, check-kb.py |
| Resources/managed-targets.schema.json / .example.json | schema v1, exact paths and optional support/snapshot policy | AppTargetCatalog, build |
| Resources/app-version-snapshot.schema.json / .example.json | canonical vendor-neutral v1 approvals | VersionApprovals, admin tool |
| Resources/jamf-app-mapping.example.json | fictional package rules and population | runner, JamfSync test |
| scripts/build.zsh | native swiftc build, generic and legacy bundles, ad-hoc or configured signing | all Swift |
| admin/index.html, admin/kb-format.js, admin/workbook-worker.js | local worksheet selection, bounded ZIP and OOXML, schema 1 conversion | built-in IDs, templates, KBBuilder tests |
| scripts/package-generic.zsh | generic app packaging, exact identity and signature verification | signed bundle, packaging tests |
| scripts/package-config.zsh, scripts/ConfigPackage.swift | complete full-set swap, KB-only preservation, versioned atomic replacement | RuntimeConfigurationReader, KnowledgeBase, AppTargetCatalog, packaging tests |
| scripts/package-managed.zsh | legacy arm64 managed PKG, optional installer signing | build, dist |
| release/public-files.txt | literal allowlist for the public source candidate | public source preflight and export |
| scripts/package-source.zsh | generate and verify the public ZIP | check-public-source.py |
| scripts/check-public-source.py | validate manifest, source bytes, ZIP, and optional Git index with redacted diagnostics | manifest, preflight fixtures |
| scripts/test.zsh | compiles smoke core and parses UI | Smoke, Swift modules |
| scripts/check-kb.py | admin-side KB/action/reference validation and index coverage | KB docs, KnowledgeBase.py |
| scripts/mymac-app-versions.sh | optional Jamf sync and offline entrypoint | admin validator, mapping, JamfSync |
| scripts/mymac-version-approvals.py | mapping and snapshot validation, catalog-scoped offline checks, descriptor-based bundle reading | shared approval cases, CLI fixtures |
| Tests/Smoke.swift | core fixtures and assertions | runtime trust and reload, KB, app checks, discovery, approvals, drafts, status |
| Tests/Discovery.swift and Tests/KnowledgeBase.py | scan clock and ordering, fixture bundles, KB and alias validation, review drafts | AppDiscovery, AppCheck, KnowledgeBase, check-kb |
| Tests/Branding.swift | generated raster fixtures, trusted logo rejection, external-only branding, accepted and stale reload generations | RuntimeConfigurationReader, OrganizationLogo, RuntimeConfigurationState |
| Tests/DeviceAndNavigation.swift | appearance transitions, reading order, visibility and scheduler, per-reading freshness, draft navigation and recipient review | Design, DeviceView, DeviceRefreshState, PanelSession |
| Tests/Handoff.swift | fresh async routing and Outlook gate fixtures, imported KB search | PanelSession, RuntimeConfigurationState, OutlookHandoff, KnowledgeBase |
| Tests/KBBuilder.mjs and Tests/Packaging.zsh | browser conversion and launch failures, package structure, fixture deployment and rollback | template, native and Python validators, package builders |
| Tests/JamfSync.zsh | mocked token and package success, byte limits, regex timeout, drift and retention | runner |
| Tests/ApprovalCases.json and Tests/VersionApprovals.py | shared v1 parity cases and temporary offline catalog/bundle fixtures | Swift Smoke, admin validator |
| Tests/PublicSource.py | isolated allowlist, malformed source and ZIP, and Git index fixtures | check-public-source.py |
| docs/MDM_DEPLOYMENT.md and docs/KNOWLEDGE_BASE_ADMIN.md | package and pilot workflow, workbook conversion, deployment and rollback | README, runtime guide, package builders |
| docs/RUNTIME_CONFIGURATION.md | fictional inputs, validation, deployment, and rollback | runtime configuration, README |
| docs/KNOWLEDGE_BASE.md | schema 1 article fields, actions, references, and aliases | KB resources, admin checker |
| docs/VERSION_APPROVALS.md | canonical format, offline checks, and optional Jamf adapter | runtime guide, public schema |
| docs/RELEASE_CHECKLIST.md | owner review, lab validation, and distribution gates | manifest, README |
| DESIGN.md | native appearance, layout, accessibility and feature journeys | Panel, Design, DeviceView |

## Feature hotspots and change impact
- Runtime configuration starts from `MyMacApp` and reloads in `Panel`. The resolver selects one source for the catalog and its optional resources. Artwork uses the same fixed-file descriptor checks, then `OrganizationLogo.decode` validates PNG framing and the bounded pixel stream before resolving one bitmap off the main actor. `visibleOrganizationLogo` hides branding during a reload. Artwork changes leave the policy revision intact.
- App discovery starts on demand in `Panel.readApps`. `AppDiscovery.snapshot` coalesces ordinary requests and queues one follow-up for forced requests that arrive during a scan. The panel checks task cancellation and configuration generation before showing results.
- The scanner visits `/Applications` and optional `~/Applications` with a 10,000-entry, 2,000-bundle, eight-directory-level, and five-second cooperative budget. It skips linked and hidden folders, app interiors and nested mounts. `AppDiscovery.read` excludes the Apple bundle-ID namespace after metadata is read. `AppInventory.checks` can still run an explicitly configured Apple exact-path check.
- `AppInventory.checks` merges exact configured observations with discovered copies. `AppCheckGroup.copies` counts readable copies with the same bundle ID once per physical path. A mismatched configured ID is visible separately from the actual unapproved copy.
- Snapshot results carry check and expiry times. The panel updates at visible expiry boundaries, and outgoing drafts label expired evidence while preserving the editor text.
- `Panel.updateDeviceVisibility` passes window and tab visibility to `DeviceRefresh`. The controller uses a monotonic deadline and allows one retired collector to finish alongside a visible request. `DeviceRefreshState.finish` accepts only the visible request and preserves previous values with their original timestamps when a probe is unavailable.
- `Panel.appearanceButton` and the More picker use the same saved appearance. `DeviceView.readingRows` reorders the presentation while the collector keeps its existing snapshot order.
- `PanelSession` keeps draft edits in memory across tabs and panel presentations. The handoff checks the signed Outlook app, then publishes a fresh trusted configuration through the reviewed generation. The panel hands off only while the same confirmed draft and policy are current. New question confirms before clearing edited drafts.
- `ArticleAction` normalizes legacy strings and schema 1 action objects. `KnowledgeBase.match` checks normalized article IDs before shared KB numbers. `AppInventory.choices` applies managed aliases and the bundled compatibility table, keeping bundle IDs separate.
- Release: scripts/build, package-managed, package-source + Info.plist + README; keep output separate from source.

## Local Graphify use

Tasks 06B and 06C Graphify static analysis covered the 13 application Swift files under `Sources/` listed in `release/public-files.txt`, with 589 nodes and 1,390 links. The ignored local graph is `graphify-out/graph.json`. Use `graphify def publishHandoffRefresh`, `graphify def trustedApplication` or `graphify def validatedPNG` for targeted navigation.
