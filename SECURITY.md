# Security

My Mac is in pre-release review. Native build and smoke evidence is available for macOS Tahoe 26.6.2 on Apple silicon. A supported release and security maintenance policy are pending the release review. [Release checklist](docs/RELEASE_CHECKLIST.md)

## Report a vulnerability

Please report security vulnerabilities privately through GitHub's Security and quality tab using the Report a vulnerability option.

Do not disclose security vulnerabilities, credentials, or confidential organization information in public GitHub issues.

MyMac is maintained on a best-effort basis. Security reports will be reviewed as maintainer availability permits.

## Trust boundaries

Managed resources are read from a fixed, root-owned configuration path. The reader rejects symlinks, nonregular files, and untrusted permissions. Standard users can read the configured help, app approvals, and support routing. Keep credentials and confidential material out of those files. Managed app checks compare the local bundle at the configured path and can show scoped approval information. Local app metadata and version comparisons cannot establish publisher identity, malware status, CVEs, compliance, device assignment, or why an installation failed. Outlook composition is an explicit user action. Immediately before handing off the draft, MyMac re-reads the trusted runtime files and confirms that the reviewed routing, session, and draft still apply. It separately validates the registered `/Applications/Microsoft Outlook.app` using Apple static code validation, the exact Outlook identifier, Microsoft's Team ID `UBF8T346G9`, and a protected installation path. Copy remains available if either check fails. An authorized update can still land between validation and the operating system's handoff. Serialize configuration and Outlook changes on managed Macs. [Apple static code validation](https://developer.apple.com/documentation/security/secstaticcodecheckvalidity%28_%3A_%3A_%3A%29) · [Microsoft Team ID reference](https://learn.microsoft.com/en-gb/defender-endpoint/mac-support-sys-ext)

The optional logo uses the same trusted reader and the fixed `organization-logo.png` filename. Decoding is off the main actor and is limited to a single still PNG at most 512 KiB, 1024 pixels per dimension, and 1,048,576 pixels total. Branding is used for display. Decoding keeps the bounded pixel stream and supported transparency and sRGB color information. It discards ancillary text and metadata and rejects animation and unsupported color profiles.

Admin-side workbook parsing uses bounded ZIP and XML processing, validates schema 1 output, and renders workbook text inertly. The configuration installer validates the fixed inputs and commits an atomic file or directory replacement from trusted same-volume staging. Packaging artifacts, device configuration, and the workbook containing organization data stay in private IT storage. The optional Jamf runner uses private staging, bounded responses, and a short timeout for regex evaluation.

The public source preflight checks an allowlist, archive contents, and targeted disclosure indicators. Owners should review the exact staged index, any publication history, and organization-specific indicators separately. The local ad-hoc build is for verification. The production installer has a separate signing, notarization, and clean-device gate. [Contributor guidance](CONTRIBUTING.md)
