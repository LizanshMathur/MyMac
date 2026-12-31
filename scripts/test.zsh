#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}/.."
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
typeset -a swift presentation_sources
if [[ -n "${SWIFTC:-}" ]]; then swift=("$SWIFTC")
elif [[ "$(uname -s)" == Darwin ]]; then swift=(/usr/bin/xcrun --sdk macosx swiftc)
else swift=(swiftc)
fi
presentation_sources=()
if [[ "$(uname -s)" == Darwin ]]; then
    presentation_sources=(Sources/Design.swift Sources/DeviceView.swift)
fi
"${swift[@]}" -swift-version 5 -module-cache-path "$work/cache" \
    Sources/KnowledgeBase.swift Sources/Support.swift Sources/AppCheck.swift Sources/AppDiscovery.swift \
    Sources/OutlookHandoff.swift Sources/VersionApprovals.swift Sources/RuntimeConfiguration.swift Sources/DeviceStatus.swift Sources/PanelSession.swift \
    "${presentation_sources[@]}" \
    Tests/Smoke.swift Tests/Branding.swift Tests/Handoff.swift Tests/Discovery.swift Tests/DeviceAndNavigation.swift -o "$work/test"
"$work/test" "$PWD/Resources/knowledge-base.json" "$PWD/Tests/ApprovalCases.json"
"${swift[@]}" -frontend -parse Sources/Design.swift Sources/Panel.swift Sources/MyMacApp.swift Sources/DeviceView.swift Sources/DeviceStatus.swift
