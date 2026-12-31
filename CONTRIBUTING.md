# Contributing

Keep patches small and scoped. Follow the existing Swift and SwiftUI structure and preserve personal mode, configured local app checks, draft editing, and explicit support handoff. Run the native tests on a Mac and use fictional configuration and mock services for development.

```sh
zsh scripts/test.zsh
python3 Tests/VersionApprovals.py
python3 Tests/KnowledgeBase.py
zsh Tests/JamfSync.zsh
python3 Tests/PublicSource.py
zsh scripts/build.zsh --no-open
node Tests/KBBuilder.mjs
zsh Tests/Packaging.zsh
```

The mocked Jamf test needs `jq`. Browser tests use Node.js 22+ and locally installed Chrome. Set `MYMAC_CHROME` for a nonstandard browser path. Package tests use macOS Installer tools and fixture directories. Run `python3 scripts/build-kb-template.py` to reproduce the fictional XLSX, CSV, and built-in ID list. Keep production environments, IT staging files, confidential screenshots, and secrets out of contributions. Use `example.invalid` for fictional recipients and services. Run Graphify locally against a sanitized copy of public sources and keep raw graph output out of the candidate. [Project map](docs/PROJECT_MAP.md)

## Prepare a source candidate

Update `release/public-files.txt` when adding or removing approved public files. Use one literal relative path per line. The Python 3 preflight checks the workspace and archive and emits rejection categories without printing matched disclosures. Only listed official URLs, standard XML namespace identifiers, and the fictional domain suffix pass the link check. The generated XLSX has a single exact-path and byte-hash exception. Inspect its generated contents and run the negative fixtures before approving a change to that hash.

```sh
python3 scripts/check-public-source.py
zsh scripts/package-source.zsh
python3 scripts/check-public-source.py 'My Mac-source.zip'
```

For owner-specific indicators, pass `--denylist /path/to/private-indicators` to the preflight or the package command. Store the denylist in `Private/` or outside the checkout and put one literal per line. If a separate Git candidate has been prepared, run `python3 scripts/check-public-source.py --index` there to compare its index with the reviewed public entries and bytes. Audit any publication history separately. [Release checklist](docs/RELEASE_CHECKLIST.md)

Verify both the generic and legacy builds from a clean extraction with live configuration and signing variables unset. Compare its regenerated ZIP byte-for-byte with the reviewed one. Review fictional screenshot assets separately from the source archive.
