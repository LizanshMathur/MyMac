# Support

MyMac is an independent, MIT-licensed, source-first open-source preview. It is maintained on a best-effort basis. There is no guaranteed response time, enterprise support contract, or commitment to a fixed update schedule.

## Current release scope

The current preview targets version 0.3.1 (build 4). Native build and smoke testing were reported on macOS Tahoe 26.6.2 on Apple silicon. The macOS 14.0 deployment target does not establish runtime compatibility on macOS 14 or Intel Macs. Those platforms, accessibility workflows, and live managed deployment require further validation.

The preview is provided as source code for evaluation and development. Production-signed and notarized app or installer distribution is not part of this release. IT teams must validate their own managed configuration and deployment before relying on MyMac in production.

## Before reporting a problem

- Read the [README](README.md), [runtime configuration guide](docs/RUNTIME_CONFIGURATION.md), and [MDM deployment guide](docs/MDM_DEPLOYMENT.md), as appropriate.
- Confirm the MyMac version and build, macOS version, Mac architecture, and whether you are using personal or managed mode.
- For managed deployments, contact your organization's authorized IT support team first. MyMac cannot determine device compliance, malware status, or the cause of an installation failure.

## Questions and bug reports

Once the public repository is available, use its GitHub Issues for non-sensitive questions, reproducible defects, and feature suggestions.

Include the expected behavior, actual behavior, minimal reproduction steps, and relevant version information. Use fictional configuration and redact personal or organization-specific information before sharing screenshots or diagnostic output. Do not post credentials, private help articles, support addresses, device serial numbers, or internal logs.

## Security reports

Do not disclose suspected vulnerabilities in a public issue. Follow [SECURITY.md](SECURITY.md) and use the private reporting channel confirmed by the project owner.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for development and testing guidance. Contributions are welcome; proposed changes are reviewed at the maintainer's discretion.
