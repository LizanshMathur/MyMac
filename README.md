# MyMac

MyMac is an offline macOS menu-bar utility for local help, read-only app checks, device readings, and editable support summaries. The same generic app supports personal use and optional IT-managed configuration.

- **Ask** searches bundled help and any managed articles. A question can also surface local app results.
- **Apps** discovers third-party copies in `/Applications` and `~/Applications`. Expand an app to see exact copies, paths, and versions. Configured checks can display a current approved version. Scan coverage is shown with the results.
- **Device** shows eight local observations and refreshes while the panel and tab are visible. It labels partial and previous readings.
- **Support** keeps an editable draft in the session. Copy it, or confirm the configured recipient before opening an Outlook draft in managed mode.

## Build and run

Use a Mac with Xcode or the Command Line Tools. The deployment target is **macOS 14.0**. Build, test, and launch evidence for this candidate is from **macOS Tahoe 26.6.2 on Apple silicon**. Runtime testing on macOS 14 and Intel Macs is still pending.

```sh
zsh scripts/test.zsh
zsh scripts/build.zsh --no-open
open 'dist/My Mac.app'
```

Open the question-mark bubble in the menu bar. Use the moon or sun button to change appearance, or choose **System**, **Light**, or **Dark** from the options menu. The build produces a local ad-hoc-signed app. Python 3 is used for source packaging and admin tests. The mocked Jamf tests also need `jq`. [Development checks](CONTRIBUTING.md)

## Personal and managed use

**Personal** works with built-in help, local checks, and copy-only support. No setup is required.

**Managed** uses the same generic app and a separate trusted IT directory at `/Library/Application Support/MyMac/`. A valid `managed-targets.json` is required. Help articles, version approvals, and an organization logo are optional. Apple apps excluded from automatic discovery can still be checked as explicit managed targets. Use **Reload configuration** from the options menu. [Setup, examples, and rollback](docs/RUNTIME_CONFIGURATION.md)

A check reports local observations and scoped approval evidence. It cannot establish why an installation failed or whether a device is compliant. Outlook opens a draft for review. Sending remains the user’s decision. [Privacy](PRIVACY.md)

## Excel help and MDM deployment

Use the [offline KB Builder](admin/index.html) with the [Excel template](admin/MyMac-KB-Template.xlsx) to turn an approved workbook into managed help. [Knowledge Base Admin Guide](docs/KNOWLEDGE_BASE_ADMIN.md)

The generic app and configuration use separate verified package builders. Use the deployment guide to onboard a pilot group, apply KB-only updates, and roll back a configuration. [MDM Deployment Guide](docs/MDM_DEPLOYMENT.md)

## Interface previews

The review gallery uses a fictional managed logo and sample readings. It shows a personal header, a managed header, and the light, dark, narrow, and expanded Device layouts. Captures are separate review assets. [Screenshot review and release checklist](docs/RELEASE_CHECKLIST.md#release-media)

## Source candidate

This is a **0.3.1 build 4 source candidate**. Run `zsh scripts/package-source.zsh` with Python 3 to export `My Mac-source.zip` from the reviewed manifest. The packager checks the new archive before replacing the last one. The legacy managed variant remains available with `--managed` for migration. Production installers require separate validation and approval. [Changelog](CHANGELOG.md)

## License

MyMac is released under the MIT License. Copyright (c) 2026 Lizansh Mathur. [LICENSE](LICENSE)
