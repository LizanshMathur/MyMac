import SwiftUI

@MainActor
struct DeviceView: View {
    let refresh: DeviceRefresh
    let theme: PanelTheme
    let width: CGFloat
    @Binding var expanded: String?
    @ScaledMetric(relativeTo: .body) private var twoColumnWidth = 430.0
    @ScaledMetric(relativeTo: .footnote) private var tileIconSize = 18.0

    var body: some View {
        let state = refresh.state
        VStack(alignment: .leading, spacing: 12) {
            Text("Device status").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    summary.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    refreshButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    summary
                    refreshButton
                }
            }

            if state.readings.isEmpty {
                if state.running { ProgressView("Checking this Mac…") }
                else if state.outcome == .failed { Text("Try Refresh now to read device information again.") }
            } else {
                readingsGrid(state.readings)
            }
        }
    }

    private func readingsGrid(_ readings: [DeviceReading]) -> some View {
        let columns = width >= twoColumnWidth ? 2 : 1
        let rows = Self.readingRows(readings, twoColumns: columns == 2)
        return Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                GridRow { ForEach(row, content: tile) }
                if let reading = row.first(where: { $0.id == expanded }) {
                    readingDetails(reading).gridCellColumns(columns)
                }
            }
        }
    }

    static func readingRows(_ readings: [DeviceReading], twoColumns: Bool) -> [[DeviceReading]] {
        let order = ["Battery", "Storage", "macOS", "FileVault", "Network path", "Uptime", "Memory", "Hardware"]
        let ordered = order.compactMap { id in readings.first { $0.id == id } }
        let columns = twoColumns ? 2 : 1
        return stride(from: 0, to: ordered.count, by: columns).map {
            Array(ordered[$0..<min($0 + columns, ordered.count)])
        }
    }

    private var refreshButton: some View {
        Button { refresh.refresh() } label: {
            Label("Refresh now", systemImage: "arrow.clockwise")
        }
        .buttonStyle(PanelButtonStyle(theme: theme))
        .disabled(refresh.state.running)
    }

    private var summary: some View {
        let state = refresh.state
        return VStack(alignment: .leading, spacing: 4) {
            if state.running {
                Label("Refreshing", systemImage: "arrow.clockwise")
            } else {
                switch state.outcome {
                case .complete: Label("All readings checked", systemImage: "checkmark.circle")
                case .partial: Label("Some readings unavailable", systemImage: "info.circle").foregroundStyle(theme.attention)
                case .unavailable: Label("Readings unavailable", systemImage: "info.circle").foregroundStyle(theme.attention)
                case .failed: Label("Refresh failed", systemImage: "exclamationmark.circle").foregroundStyle(theme.error)
                case nil: Text("Waiting to check this Mac")
                }
            }
            if let date = state.lastCompleted {
                Text("Last collection \(date.formatted(date: .abbreviated, time: .shortened))")
            }
            if let date = state.lastComplete, state.outcome != .complete {
                Text("Last complete \(date.formatted(date: .abbreviated, time: .shortened))")
            }
            if let attempt = state.lastAttempt, state.running || state.outcome == .failed {
                Text("Last attempt \(attempt.formatted(date: .abbreviated, time: .shortened))")
            }
            if state.deadline != nil {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    if let seconds = refresh.secondsRemaining {
                        Text("Next refresh in \(seconds) s")
                            .monospacedDigit()
                            .accessibilityLabel("Refreshes every minute while visible")
                    }
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(theme.muted)
        .accessibilityElement(children: .contain)
    }

    private func tile(_ reading: DeviceReading) -> some View {
        let card = reading.card
        let open = expanded == card.id
        let battery = card.title == "Battery"
        let storage = card.title == "Storage"
        let highlight = battery || storage
        let color = battery ? theme.accent : storage ? theme.amethyst : theme.muted
        let background = battery ? theme.accentSurface : storage ? theme.amethystSurface : theme.surface
        return Button {
            expanded = open ? nil : card.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: Self.symbol(for: card.title))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(color)
                        .frame(width: tileIconSize, height: tileIconSize)
                        .accessibilityHidden(true)
                    Text(card.title == "Memory" ? "Installed memory" : card.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(theme.muted)
                    Spacer(minLength: 0)
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.footnote).foregroundStyle(theme.muted).accessibilityHidden(true)
                }
                Text(card.value)
                    .font(highlight ? .title3.weight(.semibold) : .headline)
                    .fixedSize(horizontal: false, vertical: true)
                if !reading.stale, card.quality == .known, let fraction = card.fraction, (0...1).contains(fraction) {
                    readingProgress(fraction, color: color, battery: battery)
                }
                if reading.stale {
                    let time = reading.checkedAt.formatted(date: .omitted, time: .shortened)
                    Text("Previous reading · \(time)").foregroundStyle(theme.attention).font(.footnote)
                } else if battery && DeviceStatus.isLowBattery(card.value) {
                    Text(DeviceStatus.batteryPowerState(card.value)).foregroundStyle(theme.attention).font(.footnote)
                } else if card.quality == .notApplicable {
                    Text("Not applicable").foregroundStyle(theme.muted).font(.footnote)
                }
            }
        }
        .buttonStyle(PanelButtonStyle(theme: theme, kind: .reading(background)))
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .accessibilityHint(open ? "Hide details" : "Show reading details")
    }

    private func readingProgress(_ fraction: Double, color: Color, battery: Bool) -> some View {
        GeometryReader { geometry in
            Capsule().fill(color.opacity(0.22)).overlay(alignment: .leading) {
                Capsule().fill(color).frame(width: geometry.size.width * fraction)
            }
        }
        .frame(height: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(battery ? "Battery charge" : "Share of total storage")
        .accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
    }

    private func readingDetails(_ reading: DeviceReading) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(reading.card.title == "Memory" ? "Installed memory" : reading.card.title).font(.headline)
            Text(reading.card.detail).fixedSize(horizontal: false, vertical: true)
            Text("Checked \(reading.checkedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.footnote).foregroundStyle(theme.muted)
        }
        .modifier(PanelCard(theme: theme))
        .accessibilityElement(children: .contain)
    }

    private static func symbol(for title: String) -> String {
        switch title {
        case "macOS": return "laptopcomputer"
        case "Storage": return "internaldrive"
        case "Battery": return "battery.100percent"
        case "FileVault": return "lock"
        case "Network path": return "wifi"
        case "Uptime": return "clock"
        case "Memory": return "memorychip"
        case "Hardware": return "cpu"
        default: return "info.circle"
        }
    }
}
