# MyMac design system

MyMac is a compact native menu-bar utility for local help, app checks, device readings, and editable support summaries.

## Warm porcelain, jade, and amethyst

Follow system appearance by default. Keep the saved System, Light, and Dark choices. Use system typography and SF Symbols. Use opaque surfaces under Reduce Transparency and strengthen focus and control boundaries under Increase Contrast. Under Reduce Motion, keep state changes immediate. Describe status in text.

| Token | Light | Dark |
| --- | --- | --- |
| Canvas | #F7F8F4 | #1B201F |
| Surface | #FFFFFF | #262D2B |
| Primary text | #212B27 | #EDF3EF |
| Secondary text | #58675F | #A8B8AE |
| Subtle divider | #E0E6DE | #38443D |
| Control boundary | #65776B | #82988B |
| Segmented track | #E8EEE7 | #303B35 |
| Selected segment | #FFFFFF | #3C4A42 |
| Jade text and icon | #24694F | #A1E0BD |
| Jade soft surface | #DFEEE2 | #304A3E |
| Jade filled action | #206247 | #A4DFBA |
| Jade action text | #FFFFFF | #172E23 |
| Amethyst text and icon | #654575 | #DEC0EC |
| Amethyst soft surface | #F0E8F5 | #403447 |
| Amethyst filled action | #70517F | #D8BFE7 |
| Amethyst action text | #FFFFFF | #2D2035 |
| Hero start | #E0EFDF | #294437 |
| Hero end | #EEE6F2 | #3B303E |
| Warning text | #875615 | #F1C584 |
| Warning surface | #FBF1DF | #3D3426 |
| Error text | #B42318 | #FDA4AF |

Use jade for navigation focus, search, and confirmed observations. Use amethyst for support and the storage accent. Use warning and error colors for the relevant states. Normal text should reach 4.5:1 and focus and functional control boundaries should reach 3:1. Subtle dividers separate grouped rows. Check actual rendered combinations with the macOS appearance and accessibility settings.

## Panel

- Use the MyMac wordmark, a flexible organization logo slot, then the appearance button and More menu. Fit supplied artwork within 110 × 24 pt without cropping, stretching, or recoloring. Give it the accessibility label “Organization logo”. Show a separator only with rendered artwork. The slot stays visually empty in personal mode and can shrink on narrow screens.
- Use a soft segmented track with a raised selected Ask, Apps, or Device segment. Expose the selected state to assistive technology.
- Fit the panel to its content and cap it to the anchor display’s available area. Use one bounded main scroll region for longer content. On short displays, keep controls and actions reachable within that region. Allow long names, paths, and editable summaries to wrap.
- Place a moon or sun button immediately before More. It switches to the opposite of the effective appearance and saves that choice. More retains the System, Light, and Dark options, configuration details and reload, New question, Close panel, and Quit. Details distinguishes absent managed artwork from artwork that needs replacement. Show an invalid configuration warning near the top with Details and Reload.

## Ask

Use “How can we help?” and a single native search field in a soft jade-to-amethyst hero. Support Return and the Search button. Group popular questions in full-width rows with internal dividers and meaningful icons. Provide one amethyst support row. Present loading, a matched answer, clarification, no match, or unavailable help plainly. Article actions can lead to a scoped Apps check.

## Apps

Use one filter by name, bundle ID, or alias, plus Refresh. Automatic discovery covers third-party apps under /Applications and ~/Applications. Apple bundle IDs can still appear as explicit managed targets. Show scan coverage and local scan time with safe details. State when coverage is incomplete and when a third-party match could not be verified.

Show grouped full-width rows. Expand an app for per-copy paths, actual bundle ID, version and build, approval source, and time of check. Group duplicates by exact observed bundle ID. Keep the support action tied to the selected copy. Distinguish matches, differences, missing approvals, historical approvals, and unavailable evidence.

## Device

Keep the last collection time and Refresh now visible in context. Use equal-width cards with matching collapsed heights within each row. Put Battery beside Storage, macOS beside FileVault, Network path beside Uptime, and Installed memory beside Hardware. Use the same reading order in the single-column layout at constrained widths or larger text sizes. Expanded details span the row and retain each exact check timestamp. Emphasize Battery and Storage with jade and amethyst. Show bars for valid charge or comparable storage measurements. Keep previous, unavailable, and non-applicable readings explicit.

## Support summary

Provide Back, an editable text area, a brief reminder to remove private details, and an amethyst Copy summary action. Keep selected-copy and historical evidence visible. For managed routing, display the current recipient and require confirmation before opening an Outlook draft. Preserve the session’s edits during navigation and reloads. Confirm before a destructive reset of edited drafts.

## Accessibility and review

Label icon-only controls and preserve keyboard focus, native field editing, Return, Escape, and Quit. Check VoiceOver reading order, light and dark appearance, narrow and short panels, larger text, Increase Contrast, Reduce Motion, and Reduce Transparency. Use fictional artwork and keep captures local. See the [release checklist](docs/RELEASE_CHECKLIST.md) for the native lab cases.
