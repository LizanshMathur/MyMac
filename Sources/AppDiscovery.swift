import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

struct DiscoveredApp: Sendable {
    let path: String
    let name: String
    let bundleID: String
    let version: String?
    let build: String?
    var observedAt = Date()
    var fileIdentity: AppCheck.FileIdentity? = nil

    var observation: AppObservation {
        AppObservation(appName: name, expectedPath: path,
                       status: version.map(AppStatus.installedNoApprovedTarget) ?? .couldNotVerify,
                       installedBuild: build, bundleID: bundleID, observedAt: observedAt, fileIdentity: fileIdentity)
    }
}

struct AppInventory: Sendable {
    enum Status: Sendable { case complete, partial, unavailable }
    enum Diagnostic: String, Sendable, CaseIterable {
        case root = "Folder unavailable", directory = "Folder could not be fully read"
        case metadata = "App metadata could not be read", entries = "Entry limit reached"
        case bundles = "App limit reached", depth = "Folder depth limit reached"
        case time = "Scan time limit reached", cancelled = "Scan interrupted"
    }

    let copies: [DiscoveredApp]
    let status: Status
    let diagnostics: Set<Diagnostic>
}

struct InventorySnapshot: Sendable {
    let generation: UInt64
    let startedAt: Date
    let completedAt: Date
    let inventory: AppInventory
}

actor AppDiscovery {
    struct Root: Sendable {
        let url: URL
        var optional = false
        var displayPath: String? = nil
    }

    struct Limits: Sendable {
        var entries = 10_000
        var bundles = 2_000
        var depth = 8
        var time: Duration = .seconds(5)
    }

    static let localRoots = [
        Root(url: URL(fileURLWithPath: "/Applications")),
        Root(url: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications"), optional: true)
    ]

    private final class Request: @unchecked Sendable {
        let id = UUID()
        private let lock = NSLock()
        private var cancelled = false

        var isCancelled: Bool { lock.withLock { cancelled } }
        func cancel() { lock.withLock { cancelled = true } }
    }

    private typealias Waiters = [UUID: (request: Request, continuation: CheckedContinuation<InventorySnapshot?, Never>)]
    private let uptime: @Sendable () -> Duration
    private let readInventory: @Sendable () async -> AppInventory
    private var cached: (snapshot: InventorySnapshot, completed: Duration)?
    private var generation: UInt64 = 0
    private var scanning = false
    private var active: Waiters = [:]
    private var queued: Waiters = [:]

    var waitingRequests: Int { active.count + queued.count }
    var queuedRefreshRequests: Int { queued.count }

    init(uptime: (@Sendable () -> Duration)? = nil,
         scan: @escaping @Sendable () async -> AppInventory = { read(roots: localRoots) }) {
        let clock = ContinuousClock()
        let origin = clock.now
        self.uptime = uptime ?? { origin.duration(to: clock.now) }
        readInventory = scan
    }

    func snapshot(refresh: Bool = false) async -> InventorySnapshot? {
        let request = Request()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { waiter in
                if request.isCancelled {
                    waiter.resume(returning: nil)
                } else if scanning {
                    if refresh || !queued.isEmpty { queued[request.id] = (request, waiter) }
                    else { active[request.id] = (request, waiter) }
                } else if !refresh, let cached, uptime() - cached.completed < .seconds(60) {
                    waiter.resume(returning: cached.snapshot)
                } else {
                    active[request.id] = (request, waiter)
                    start()
                }
            }
        } onCancel: {
            request.cancel()
            Task { await self.cancelWaiter(request.id) }
        }
    }

    private func cancelWaiter(_ id: UUID) {
        (active.removeValue(forKey: id) ?? queued.removeValue(forKey: id))?.continuation.resume(returning: nil)
    }

    private func start() {
        generation += 1
        scanning = true
        let scanGeneration = generation
        let scan = readInventory
        let uptime = uptime
        Task.detached(priority: .utility) {
            let startedAt = Date()
            let inventory = await scan()
            await self.finish(InventorySnapshot(generation: scanGeneration, startedAt: startedAt,
                                                completedAt: Date(), inventory: inventory), elapsed: uptime())
        }
    }

    private func finish(_ snapshot: InventorySnapshot, elapsed: Duration) {
        cached = (snapshot, elapsed)
        for (request, waiter) in active.values { waiter.resume(returning: request.isCancelled ? nil : snapshot) }
        active.removeAll()
        for (id, waiter) in queued {
            if waiter.request.isCancelled { waiter.continuation.resume(returning: nil) }
            else { active[id] = waiter }
        }
        queued.removeAll()
        scanning = false
        if !active.isEmpty { start() }
    }

    static func read(roots: [Root], limits: Limits = .init(),
                     now: () -> ContinuousClock.Instant = { ContinuousClock().now },
                     isCancelled: () -> Bool = { Task.isCancelled }) -> AppInventory {
        var copies: [String: DiscoveredApp] = [:]
        var diagnostics: Set<AppInventory.Diagnostic> = []
        var entries = 0
        var bundles = 0
        var readDirectory = false
        let deadline = now().advanced(by: limits.time)

        func stopReason() -> AppInventory.Diagnostic? {
            if isCancelled() { return .cancelled }
            if now() >= deadline { return .time }
            return nil
        }

        func scan(_ fd: Int32, at root: Root, parts: [String], device: dev_t) -> Bool {
            guard let directory = fdopendir(fd) else {
                _ = close(fd)
                diagnostics.insert(parts.isEmpty ? .root : .directory)
                return true
            }
            defer { closedir(directory) }
            while true {
                if let reason = stopReason() { diagnostics.insert(reason); return false }
                errno = 0
                guard let entry = readdir(directory) else {
                    if errno == 0 { readDirectory = true }
                    else { diagnostics.insert(parts.isEmpty ? .root : .directory) }
                    return true
                }
                let name = withUnsafeBytes(of: &entry.pointee.d_name) { bytes in
                    String(validatingUTF8: bytes.baseAddress!.assumingMemoryBound(to: CChar.self))
                }
                guard name != ".", name != ".." else { continue }
                readDirectory = true
                guard entries < limits.entries else { diagnostics.insert(.entries); return false }
                entries += 1
                guard let name else { diagnostics.insert(.directory); continue }
                guard !name.hasPrefix(".") else { continue }
                var info = stat()
                guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    diagnostics.insert(.directory)
                    continue
                }
                guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR), info.st_dev == device else { continue }
                #if canImport(Darwin)
                guard info.st_flags & UInt32(UF_HIDDEN) == 0 else { continue }
                #endif
                let relative = parts + [name]
                if name.lowercased().hasSuffix(".app") {
                    guard bundles < limits.bundles else { diagnostics.insert(.bundles); return false }
                    bundles += 1
                    guard let metadata = AppCheck.installedMetadata(root: root.url, components: relative) else {
                        diagnostics.insert(.metadata)
                        continue
                    }
                    let namespace = metadata.bundleID.lowercased()
                    guard namespace != "com.apple", !namespace.hasPrefix("com.apple.") else { continue }
                    let path = (root.displayPath ?? root.url.standardizedFileURL.path) + "/" + relative.joined(separator: "/")
                    copies[path] = DiscoveredApp(path: path, name: metadata.name ?? String(name.dropLast(4)),
                                                 bundleID: metadata.bundleID, version: metadata.version, build: metadata.build,
                                                 fileIdentity: metadata.fileIdentity)
                } else if relative.count > limits.depth {
                    diagnostics.insert(.depth)
                } else {
                    let child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                    if child < 0 { diagnostics.insert(.directory) }
                    else if !scan(child, at: root, parts: relative, device: device) { return false }
                }
            }
        }

        for root in roots {
            if let reason = stopReason() { diagnostics.insert(reason); break }
            let fd = open(root.url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if fd < 0 {
                if !root.optional || errno != ENOENT { diagnostics.insert(.root) }
            } else {
                var info = stat()
                guard fstat(fd, &info) == 0 else {
                    _ = close(fd)
                    diagnostics.insert(.root)
                    continue
                }
                if !scan(fd, at: root, parts: [], device: info.st_dev) { break }
            }
        }
        return AppInventory(copies: copies.values.sorted { $0.path < $1.path },
                            status: diagnostics.isEmpty ? .complete : readDirectory ? .partial : .unavailable,
                            diagnostics: diagnostics)
    }

    private static let products = [
        ["Webex", "Cisco Webex", "Webex Meetings", "Cisco Webex Meetings"],
        ["Citrix Workspace", "Citrix"], ["Company Portal", "Microsoft Company Portal"],
        ["Google Chrome", "Chrome"], ["Microsoft Edge", "Edge"], ["Microsoft Teams", "Teams"],
        ["Microsoft Word", "Word"], ["Microsoft Excel", "Excel"], ["Microsoft PowerPoint", "PowerPoint"],
        ["Microsoft Outlook", "Outlook"], ["Microsoft OneNote", "OneNote"],
        ["Adobe Acrobat", "Adobe Acrobat DC", "Acrobat DC"], ["Adobe Bridge", "Bridge"],
        ["Adobe Illustrator", "Illustrator"], ["Adobe InDesign", "InDesign"], ["Adobe Photoshop", "Photoshop"]
    ].map { (name: $0[0], terms: $0.map(KnowledgeBase.normalize)) }

    static func product(in question: String) -> String? {
        let query = KnowledgeBase.normalize(question)
        let matching = products.filter { $0.terms.contains { mentions($0, in: query) } }
        return matching.count == 1 ? matching[0].name : nil
    }

    static func matches(name: String, bundleID: String, question: String, aliases: [String] = []) -> Bool {
        search(question)(name, bundleID, aliases)
    }

    fileprivate static func search(_ question: String) -> (String, String, [String]) -> Bool {
        if question.isEmpty { return { _, _, _ in true } }
        if VersionApprovals.validBundleID(question) { return { _, id, _ in id == question } }
        let normalized = KnowledgeBase.normalize(question)
        let matchingProducts = products.filter { $0.terms.contains { mentions($0, in: normalized) } }
        return { name, id, aliases in
            if id == question { return true }
            let name = KnowledgeBase.normalize(name)
            if mentions(name, in: normalized) || aliases.contains(where: { mentions(KnowledgeBase.normalize($0), in: normalized) }) {
                return true
            }
            return matchingProducts.contains { product in
                product.terms.contains { term in
                    if name == term { return true }
                    guard name.hasPrefix(term + " ") else { return false }
                    let suffix = name.dropFirst(term.count + 1)
                    return !suffix.isEmpty && suffix.allSatisfy { $0.isASCII && $0.isNumber }
                }
            }
        }
    }

    private static func mentions(_ term: String, in normalizedQuery: String) -> Bool {
        !term.isEmpty && (" " + normalizedQuery + " ").contains(" " + term + " ")
    }
}

struct AppChoice: Identifiable, Sendable {
    let id: String
    let name: String
}

extension AppInventory {
    func choices(targets: [AppTarget], matching question: String) -> [AppChoice] {
        let matches = AppDiscovery.search(question)
        var names: [String: String] = [:]
        for copy in copies {
            if matches(copy.name, copy.bundleID, []) {
                names[copy.bundleID] = names[copy.bundleID] ?? copy.name
            }
        }
        for target in targets {
            if names[target.bundleID] != nil || matches(target.appName, target.bundleID, target.aliases) {
                names[target.bundleID] = target.appName
            }
        }
        return names.map { AppChoice(id: $0.key, name: $0.value) }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    func checks(ids: Set<String>, catalog: AppTargetCatalog, root: URL = URL(fileURLWithPath: "/Applications"),
                now: Date? = nil) -> [AppCheckGroup] {
        let matchingCopies = copies.filter { ids.contains($0.bundleID) }
        let overlappingPaths = Set(matchingCopies.map(\.path))
        let targets = catalog.targets.filter { ids.contains($0.bundleID) || overlappingPaths.contains($0.expectedPath) }
        let configured = AppCheck.run(targets, root: root, approvals: catalog.approvals, now: now)
        let checkedPaths = Set(configured.map(\.expectedPath))
        let checkedFiles = Set(configured.compactMap(\.fileIdentity))
        var rows: [String: [AppObservation]] = [:]
        for copy in matchingCopies where !checkedPaths.contains(copy.path)
            && !(copy.fileIdentity.map(checkedFiles.contains) ?? false) {
            rows[copy.bundleID, default: []].append(copy.observation)
        }
        for (target, observation) in zip(targets, configured) {
            if ids.contains(target.bundleID) { rows[target.bundleID, default: []].append(observation) }
            if let actual = observation.unexpectedCopy, ids.contains(actual.bundleID) {
                rows[actual.bundleID, default: []].append(actual.observation)
            }
        }
        return rows.keys.sorted().map { id in
            AppCheckGroup(id: id, rows: (rows[id] ?? []).sorted { $0.expectedPath < $1.expectedPath })
        }
    }
}

struct AppCheckGroup: Identifiable, Sendable {
    let id: String
    let rows: [AppObservation]
    var copies: [AppObservation] {
        var seen: Set<AppCheck.FileIdentity> = []
        return rows.filter { $0.isReadableCopy && ($0.fileIdentity.map { seen.insert($0).inserted } ?? true) }
    }
}
