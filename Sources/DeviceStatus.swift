import Foundation
import Observation
#if os(macOS)
import Darwin
import Network
#endif

struct DeviceCard: Identifiable, Sendable {
    let title: String
    let value: String
    let detail: String
    var quality: Quality = .known
    var fraction: Double? = nil

    enum Quality: Sendable { case known, unavailable, notApplicable }

    var id: String { title }
}

enum DeviceStatus {
    private static let dischargingSuffix = " · Discharging"

    static func batteryPercent(_ value: String) -> Int? {
        guard let range = value.range(of: #"\b[0-9]{1,3}%"#, options: .regularExpression),
              let percent = Int(value[range].dropLast()), (0...100).contains(percent) else { return nil }
        return percent
    }

    static func battery(_ raw: String?) -> String {
        guard let raw else { return "Unavailable" }
        guard let range = raw.range(of: #"\b[0-9]{1,3}%"#, options: .regularExpression),
              let percent = Int(raw[range].dropLast()), (0...100).contains(percent) else {
            let report = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.contains("No batteries") || report == "Now drawing from 'AC Power'" ? "No battery reported" : "Unavailable"
        }
        let source = raw.contains("AC Power") ? " · AC power" : raw.contains("Battery Power") ? " · Battery power" : ""
        let batteryLine = raw[range.upperBound...].prefix { !$0.isNewline }
        let powerState = batteryLine.split(separator: ";").first?.trimmingCharacters(in: .whitespaces)
        let discharging = powerState == "discharging" && source != " · Battery power"
        return "\(percent)%" + source + (discharging ? dischargingSuffix : "")
    }
    static func isLowBattery(_ value: String) -> Bool {
        guard value.localizedCaseInsensitiveContains("battery power") || value.hasSuffix(dischargingSuffix),
              let range = value.range(of: #"\b[0-9]{1,3}%"#, options: .regularExpression),
              let percent = Int(value[range].dropLast()), (0...100).contains(percent) else {
            return false
        }
        return percent <= 20
    }
    static func batteryPowerState(_ value: String?) -> String {
        guard let value else { return "Power status unavailable" }
        let normalized = value.lowercased()
        if value.hasSuffix(dischargingSuffix) {
            let state = normalized.contains("ac power") ? "Discharging on AC power" : "Discharging"
            return isLowBattery(value) ? "Low battery · \(state)" : state
        }
        if isLowBattery(value) { return "Low battery · On battery" }
        if normalized.contains("battery power") { return "On battery" }
        if normalized.contains("ac power") { return "Connected to power" }
        guard let range = value.range(of: #"\b[0-9]{1,3}%"#, options: .regularExpression),
              let percent = Int(value[range].dropLast()), (0...100).contains(percent) else {
            return value.capitalized
        }
        return "Power status"
    }
    static func vault(_ raw: String?) -> String {
        guard let raw else { return "Not verified" }
        let text = raw.lowercased()
        if text.contains("encryption in progress") { return "Encrypting" }
        if text.contains("decryption in progress") { return "Decrypting" }
        if text.contains("deferred enablement") { return "Enablement deferred" }
        if text.contains("filevault is on.") { return "On" }
        if text.contains("filevault is off.") { return "Off" }
        return "Not verified"
    }

    static func storageCard(free: Int64, available: Int64?, total: Int64) -> DeviceCard {
        guard total > 0, free >= 0, free <= total else {
            return DeviceCard(title: "Storage", value: "Unavailable", detail: "Could not read the home volume.",
                              quality: .unavailable)
        }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let freeText = formatter.string(fromByteCount: free)
        let totalText = "\(formatter.string(fromByteCount: total)) total on your home volume."
        guard let available, available >= free, available <= total else {
            return DeviceCard(title: "Storage", value: "\(freeText) free", detail: totalText, fraction: Double(free) / Double(total))
        }
        return DeviceCard(title: "Storage",
                          value: "\(formatter.string(fromByteCount: available)) available",
                          detail: "\(freeText) free now. \(totalText) The estimate can include storage macOS can reclaim.",
                          fraction: Double(available) / Double(total))
    }

    #if os(macOS)
    static func collect() -> [DeviceCard] {
        let process = ProcessInfo.processInfo
        let os = process.operatingSystemVersion
        let build = sysctlString("kern.osversion")
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let sizes = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        let storage: DeviceCard
        if let free = sizes?.volumeAvailableCapacity, let total = sizes?.volumeTotalCapacity {
            let available = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage
            storage = storageCard(free: Int64(free), available: available, total: Int64(total))
        } else {
            storage = DeviceCard(title: "Storage", value: "Unavailable", detail: "Could not read the home volume.", quality: .unavailable)
        }
        return assemble(process, os: os, build: build, storage: storage)
    }
    private static func assemble(_ p: ProcessInfo, os: OperatingSystemVersion, build: String?, storage: DeviceCard) -> [DeviceCard] {
        let hours = Int(max(0, p.systemUptime) / 3600)
        let days = hours / 24
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let charge = battery(command("/usr/bin/pmset", ["-g", "batt"]))
        let fileVault = vault(command("/usr/bin/fdesetup", ["status"]))
        let path = networkPath()
        let model = sysctlString("hw.model")
        return [
            .init(title: "macOS", value: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", detail: build.map { "Build \($0)" } ?? "Build unavailable."),
            storage,
            .init(title: "Battery", value: charge,
                  detail: charge == "No battery reported" ? "Not applicable on a Mac without a battery." : "Charge at the time of the check.",
                  quality: charge == "No battery reported" ? .notApplicable : charge == "Unavailable" ? .unavailable : .known,
                  fraction: batteryPercent(charge).map { Double($0) / 100 }),
            .init(title: "FileVault", value: fileVault, detail: "Encryption state reported by this Mac.",
                  quality: fileVault == "Not verified" ? .unavailable : .known),
            .init(title: "Network path", value: path, detail: "Shows whether macOS has a network path. Internet, VPN and service reachability were not tested.",
                  quality: path == "Unavailable" ? .unavailable : .known),
            .init(title: "Uptime", value: hours == 0 ? "Under 1 hour" : days == 0 ? "\(hours) hr" : "\(days) d \(hours % 24) hr", detail: "Time since startup reported by macOS."),
            .init(title: "Memory", value: "\(p.physicalMemory / 1_073_741_824) GiB", detail: "Installed memory capacity."),
            .init(title: "Hardware", value: model ?? "Model unavailable", detail: "App architecture: \(architecture).",
                  quality: model == nil ? .unavailable : .known)
        ]
    }
    private static func sysctlString(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, (2...1024).contains(size) else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        let result = bytes.withUnsafeMutableBytes { sysctlbyname(key, $0.baseAddress, &size, nil, 0) }
        guard result == 0, let end = bytes.firstIndex(of: 0), end > 0 else { return nil }
        return String(decoding: bytes[..<end].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
    private static func command(_ url: String, _ args: [String]) -> String? {
        // Only trusted OS binaries and fixed arguments from the call sites; no user input.
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: url)
        p.arguments = args
        p.environment = ["LANG": "C", "LC_ALL": "C", "PATH": "/usr/bin:/usr/sbin"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return nil }
        guard done.wait(timeout: .now() + 2) == .success else {
            if p.isRunning { p.terminate() }
            return nil
        }
        guard p.terminationStatus == 0,
              let data = try? pipe.fileHandleForReading.read(upToCount: 4096) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    private static func networkPath() -> String {
        let monitor = NWPathMonitor()
        let q = DispatchQueue(label: "mymac.local-network-status")
        let ready = DispatchSemaphore(value: 0)
        monitor.pathUpdateHandler = { _ in ready.signal() }
        monitor.start(queue: q)
        let gotPath = ready.wait(timeout: .now() + 0.8) == .success
        let status = monitor.currentPath.status
        monitor.cancel()
        guard gotPath else { return "Unavailable" }
        switch status {
        case .satisfied: return "Path available"
        case .requiresConnection: return "Connection required"
        case .unsatisfied: return "No path available"
        @unknown default: return "Unavailable"
        }
    }
    #else
    static func collect() -> [DeviceCard] { [] }
    #endif
}

struct DeviceReading: Identifiable, Sendable {
    let card: DeviceCard
    let checkedAt: Date
    let stale: Bool

    var id: String { card.id }
}

struct DeviceRefreshState: Sendable {
    enum Outcome: Sendable { case complete, partial, unavailable, failed }

    static let titles = ["macOS", "Storage", "Battery", "FileVault", "Network path", "Uptime", "Memory", "Hardware"]
    static let interval: Duration = .seconds(60)

    private(set) var visible = false
    private(set) var active: UUID?
    private(set) var lastAttempt: Date?
    private(set) var lastCompleted: Date?
    private(set) var lastComplete: Date?
    private(set) var deadline: Duration?
    private(set) var outcome: Outcome?
    private(set) var readings: [DeviceReading] = []

    var running: Bool { active != nil }

    mutating func setVisible(_ value: Bool) {
        guard value != visible else { return }
        visible = value
        active = nil
        deadline = nil
        if value { markPrevious() }
    }

    mutating func start(at now: Date, uptime: Duration) -> UUID? {
        guard visible, !running else { return nil }
        if isDue(at: uptime) { markPrevious() }
        let request = UUID()
        active = request
        lastAttempt = now
        deadline = nil
        return request
    }

    @discardableResult
    mutating func finish(_ request: UUID, cards: [DeviceCard], at now: Date, uptime: Duration) -> Bool {
        guard visible, active == request else { return false }
        active = nil
        deadline = uptime + Self.interval
        guard Self.isSnapshot(cards) else {
            outcome = .failed
            if readings.isEmpty {
                readings = Self.titles.map {
                    DeviceReading(card: DeviceCard(title: $0, value: "Unavailable", detail: "The collection failed.",
                                                   quality: .unavailable), checkedAt: now, stale: false)
                }
            } else { markPrevious() }
            return true
        }
        lastCompleted = now
        let usable = cards.filter { $0.quality != .unavailable }.count
        outcome = usable == cards.count ? .complete : usable == 0 ? .unavailable : .partial
        if outcome == .complete { lastComplete = now }

        let previous = Dictionary(uniqueKeysWithValues: readings.map { ($0.id, $0) })
        readings = cards.map { card in
            if card.quality == .unavailable, let old = previous[card.id], old.card.quality != .unavailable {
                return DeviceReading(card: old.card, checkedAt: old.checkedAt, stale: true)
            }
            return DeviceReading(card: card, checkedAt: now, stale: false)
        }
        return true
    }

    func isDue(at uptime: Duration) -> Bool {
        guard visible, let deadline, !running else { return false }
        return uptime >= deadline
    }

    static func isSnapshot(_ cards: [DeviceCard]) -> Bool {
        cards.map(\.title) == titles && cards.allSatisfy {
            !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && ($0.quality != .notApplicable || $0.title == "Battery")
        }
    }

    private mutating func markPrevious() {
        readings = readings.map {
            DeviceReading(card: $0.card, checkedAt: $0.checkedAt, stale: $0.card.quality != .unavailable)
        }
    }
}

@MainActor @Observable
final class DeviceRefresh {
    private(set) var state = DeviceRefreshState()
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var collectorsRunning = 0
    @ObservationIgnored private var waitingForCollector = false
    private let date: () -> Date
    private let uptime: () -> Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private let collect: @Sendable () async -> [DeviceCard]

    init(date: @escaping () -> Date = { Date() }, uptime: (() -> Duration)? = nil,
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         collect: @escaping @Sendable () async -> [DeviceCard] = { DeviceStatus.collect() }) {
        let clock = ContinuousClock()
        let origin = clock.now
        self.date = date
        self.uptime = uptime ?? { origin.duration(to: clock.now) }
        self.sleep = sleep
        self.collect = collect
    }

    func setVisible(_ visible: Bool) {
        guard state.visible != visible else { return }
        state.setVisible(visible)
        if visible {
            refresh()
        } else {
            waitingForCollector = false
            pending?.cancel()
            pending = nil
            scheduled?.cancel()
            scheduled = nil
        }
    }

    func refresh() {
        guard state.visible, !state.running else { return }
        // One retired collector may overlap the next visible request while its fixed probes finish.
        guard collectorsRunning < 2 else { waitingForCollector = true; return }
        guard let request = state.start(at: date(), uptime: uptime()) else { return }
        collectorsRunning += 1
        waitingForCollector = false
        scheduled?.cancel()
        scheduled = nil
        let collect = collect
        let worker = Task.detached(priority: .utility) { await collect() }
        pending = Task { [weak self] in
            let cards = await worker.value
            guard let self else { return }
            collectorsRunning -= 1
            if !Task.isCancelled, state.finish(request, cards: cards, at: date(), uptime: uptime()) {
                pending = nil
                schedule()
            }
            if waitingForCollector { refresh() }
        }
    }

    func refreshIfDue() {
        if state.isDue(at: uptime()) { refresh() }
    }

    var secondsRemaining: Int? {
        guard let deadline = state.deadline else { return nil }
        let remaining = min(DeviceRefreshState.interval, max(.zero, deadline - uptime())).components
        return Int(remaining.seconds) + (remaining.attoseconds > 0 ? 1 : 0)
    }

    private func schedule() {
        guard state.visible, let deadline = state.deadline else { return }
        let delay = max(.zero, deadline - uptime())
        let sleep = sleep
        scheduled = Task { [weak self] in
            do { try await sleep(delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            if state.isDue(at: uptime()) { refresh() }
            else { schedule() }
        }
    }
}
