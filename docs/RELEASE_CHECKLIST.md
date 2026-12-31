# Release checklist

This is a preparation checklist. A verified source ZIP is a local review artifact. The owner confirmed publication rights and approved the MIT License. Publication awaits final review and approval.

## Owner and publication gates

- [x] Owner confirmed publication rights for the source candidate. Review any separately distributed artwork before release.
- [x] Owner approved the MIT License and copyright attribution, included in the source manifest.
- [ ] Confirm a private vulnerability reporting channel and document the supported release policy.
- [ ] Audit the exact Git index and history intended for publication. If the original history contains mixed work or its status is unknown, review a separate candidate prepared from the verified public ZIP.

## Lab and distribution gates

- [ ] On Tahoe, check the root-path ownership and ACL behavior read-only. Leave system parent directory permissions untouched. Deploy and switch two fictional configurations, remove the runtime configuration, and confirm that the panel stays responsive and old results do not reappear.
- [ ] Validate personal discovery, exact configured app checks, editable drafts, copying, and explicit Outlook composition without sending. Check keyboard navigation, VoiceOver, and the device dashboard.
- [ ] Check Example Writer, Chrome, Edge, and Adobe fixture or authorized copies in personal, valid managed, and invalid configuration modes. Verify exact-copy review, explicit refresh after an authorized app update, partial inventory, snapshot expiry, and draft retention across a configuration switch. Check the panel for clipping.
- [ ] Verify install, upgrade, and rollback with the final production package. Record the actual tested macOS versions and architectures. The macOS 14.0 deployment target and Tahoe 26.6.2 Apple silicon build evidence do not establish broader compatibility.
- [ ] Approve the production signing identity, notarize the generic distribution artifact, and verify its signature and installation in a clean environment.
- [ ] Verify the source ZIP against the manifest and rebuild from a clean extraction. Review the source ZIP and the generic app or installer as separate artifacts. Keep organization files separate from both.
- [ ] Confirm release version and build number, review release notes, and obtain the owner's approval before publication.

## Task 05 manual acceptance

| Journey | Outcome |
| --- | --- |
| Personal launch, local Ask search, Apps scan and Device refresh | Not run |
| System, Light and Dark live appearance, narrow and short screens, multiple displays, long copy names, paths and draft | Not run |
| Keyboard navigation, focus order, Return, Escape and Quit. VoiceOver, Increase Contrast, Reduce Motion and Reduce Transparency | Not run |
| Live loading and incomplete scan, duplicate selection, aliases, stale approval and draft retention | Not run |
| Live Device hide, reopen, wake, rapid refresh, partial readings and a Mac with no battery | Not run |
| Fictional managed A/B reload, invalid and removed configuration, confirmed Outlook recipient and copy-only fallback | Not run |
| Sanitized light and dark captures of Ask, Apps, Device and support | Not run |
| Runtime on the minimum supported macOS release | Not run |

The automated Tahoe build and fixture suite is separate from these lab checks. Keep captures local and use fictional data.

## Task 05B manual acceptance

| Journey | Outcome |
| --- | --- |
| Personal and fictional branded Ask panel, light and dark | Captured offscreen from the SwiftUI panel |
| Live menu-bar anchoring, short and narrow screens, larger text, focus and VoiceOver, Increase Contrast, Reduce Motion and Reduce Transparency | Not run |
| Live third-party search, Apple exclusion, explicitly configured Apple copy, partial coverage and duplicate review | Not run |
| Fictional external logo A to B, malformed or removed logo, removed runtime, and reload during a scan or edited draft | Fixture tests passed. Managed Mac lab not run. |
| Recipient review and Outlook compose without sending | Not run |

The offscreen captures verify the initial layout and presence of fictional artwork. Interactive and assistive-technology checks still require the lab.

## Task 05C manual acceptance

- [ ] Verify a root-owned fictional deployment on a lab Mac. Replace logo A with B, remove the logo and runtime directory, and confirm the header clears previous artwork during reload. Verify Details distinguishes absent and invalid artwork.
- [ ] Check the moon and sun control from System, Light, and Dark across tabs and panel reopen. Return to System and switch macOS appearance. Check keyboard focus, VoiceOver, Increase Contrast, and Reduce Motion.
- [ ] Verify normal-width equal-height Device rows, the narrow and larger-text layouts, and expanded details with fresh, unavailable, and previous readings in a live panel.

Native fixtures loaded and rendered artwork A and B from disk through the trusted reader and exercised removal. Offscreen captures cover personal and fictional-branded headers, light and dark Device grids, and narrow and expanded layouts. Production-path deployment and interactive keyboard and VoiceOver checks remain unrun.

## Task 06 release decision

Review a **source-first preview** and a **production installer** separately. The source preview has owner-confirmed rights and the MIT License. It still requires an approved private reporting channel and support policy, review of the exact staged files and any intended history, and explicit publication approval. The production track additionally needs the approved signing identities, notarization, Gatekeeper assessment on a clean Mac, and install, upgrade, removal, and rollback validation.

### Mac acceptance

Local host for this review is macOS Tahoe 26.6.2 on Apple silicon. The macOS 14 deployment target is a build setting. Runtime acceptance on macOS 14 and Intel remains open.

| Check | Status | Evidence or lab action |
| --- | --- | --- |
| Generic process launch and production-path personal mode | PASS | Fresh local generic process stayed running. With the runtime directory absent, the reader resolved personal mode, built-in help, and copy-only support. |
| Real local discovery and Device collection | PASS | Read-only discovery returned partial coverage with no Apple namespace copies. Third-party copies with App Store receipt markers were retained. The Device collector returned all eight slots. |
| Ask search and typed actions, Apps refresh and duplicate selection, editable personal support copy, Device view while visible, hidden, or waking | NOT RUN | On a personal lab Mac, exercise all three tabs from the menu bar. Check an actual duplicate and its exact path, copy an edited draft, then verify Device stops refreshing while hidden and recovers after wake. |
| Menu-bar anchoring, short and narrow viewports, keyboard, VoiceOver, appearance and motion/transparency/contrast settings | NOT RUN | Use the signed lab build on a real display. Open, close, and reopen the panel. Check action reachability, focus order, the sun/moon switch on each tab, System appearance, and accessibility settings. |
| Root-owned managed A/B, logo replacement and removal, invalid configuration, reload during scan and draft editing | NOT RUN | On an isolated lab Mac, provision fictional A and B through the [managed deployment guide](RUNTIME_CONFIGURATION.md). Test stale results and fallback, confirm the configured exact Apple check, and restore the original configuration. |
| Outlook recipient review | NOT RUN | On the isolated managed Mac with Outlook available, confirm the current recipient after an A/B switch, inspect the composed draft, and close it without sending. |
| macOS 14 and Intel runtime, production Gatekeeper, install, upgrade, removal, rollback | NOT RUN | Use authorized clean devices and the final signed, notarized distribution. Record the tested OS versions and architectures separately. |

### Release media

The review gallery uses offscreen SwiftUI captures with fictional logos and readings. Review the exact images before adding them to any public release. Keep screenshots and artwork outside the public source ZIP. Captures show layout and do not establish interactive or assistive-technology acceptance.


## Tasks 06B and 06C

- [x] Convert the fictional XLSX and CSV in the offline builder. Verify exact download naming, built-in ID collision rules, parser bounds, and conversion parity with Python and the native Ask matcher.
- [x] Exercise current, changed, removed, invalid, and superseded routing with a prepared draft and mock Outlook verification. Exercise bounded logo metadata and Jamf rejections with fictional fixtures.
- [x] Build and inspect the unsigned lab generic and configuration PKGs. Exercise onboarding, A/B updates, failed staging, and rollback against isolated configuration directories.
- [ ] Confirm the Microsoft certificate identity from a genuine IT-approved Outlook installation. Verify the actual compose action, copy fallback, and changed-recipient review on that Mac without sending mail.
- [ ] Validate root Installer permissions and receipts, pilot assignment, native Ask and accessibility, A/B update and rollback on a managed test Mac. Verify Intel and minimum-version runtime separately.
- [ ] Sign the production app and each distribution PKG with the approved identities. Notarize, staple and assess on a clean Mac.
- [ ] Review the final audit candidate, including the exact intended Git index and history and any owner-specific disclosure indicators. Obtain explicit publication approval.
