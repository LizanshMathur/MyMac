import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

struct AppTarget: Identifiable, Equatable, Sendable {
    let appName: String
    let bundleID: String
    let expectedPath: String
    let approvedVersion: String?
    let isManaged: Bool
    var aliases: [String] = []

    var id: String { expectedPath }
}

struct AppTargetCatalog: Sendable {
    let targets: [AppTarget]
    let isManaged: Bool
    let support: SupportContact?
    let configurationError: String?
    let approvals: VersionApprovals?

    static func load(_ url: URL?, managed: Bool = false, snapshot: URL? = nil) -> Self {
        guard let url else {
            return managed ? invalidConfiguration : personal
        }
        return decode(RuntimeFile.catalog.bundled(url).data, snapshot: RuntimeFile.snapshot.bundled(snapshot).data)
    }

    static func decode(_ data: Data?, snapshot: Data?) -> Self {
        guard let data, data.count <= RuntimeFile.catalog.limit,
              let shape = VersionApprovals.JSONShape(data), shape.rootIntegers.contains("schema") else { return invalidConfiguration }
        do {
            let file = try JSONDecoder().decode(ManagedTargetsFile.self, from: data)
            guard file.schema == 1, file.targets.count <= 50,
                  file.targets.allSatisfy(isValid),
                  Set(file.targets.map(\.expectedPath)).count == file.targets.count else {
                return invalidConfiguration
            }

            let managedTargets = file.targets.map {
                AppTarget(appName: $0.appName, bundleID: $0.bundleID,
                          expectedPath: $0.expectedPath, approvedVersion: $0.approvedVersion, isManaged: true,
                          aliases: $0.aliases)
            }
            return AppTargetCatalog(
                targets: managedTargets,
                isManaged: true,
                support: file.support,
                configurationError: nil,
                approvals: file.hasSnapshotPolicy ? VersionApprovals.decode(snapshot, policy: shape.policyHasIntegerAge ? file.approvalSnapshot : nil) : nil
            )
        } catch {
            return invalidConfiguration
        }
    }

    private static let invalidConfiguration = AppTargetCatalog(
        targets: [], isManaged: true, support: nil,
        configurationError: "Managed app configuration is invalid. No app targets were checked.", approvals: nil
    )

    private static var personal: AppTargetCatalog {
        AppTargetCatalog(targets: discoveryTargets, isManaged: false,
                         support: nil, configurationError: nil, approvals: nil)
    }

    private static var discoveryTargets: [AppTarget] {
        [
            .init(appName: "Google Chrome", bundleID: "com.google.Chrome",
                  expectedPath: "/Applications/Google Chrome.app", approvedVersion: nil, isManaged: false),
            .init(appName: "Microsoft Edge", bundleID: "com.microsoft.edgemac",
                  expectedPath: "/Applications/Microsoft Edge.app", approvedVersion: nil, isManaged: false),
            .init(appName: "Microsoft Teams", bundleID: "com.microsoft.teams2",
                  expectedPath: "/Applications/Microsoft Teams.app", approvedVersion: nil, isManaged: false),
            .init(appName: "Microsoft Teams", bundleID: "com.microsoft.teams",
                  expectedPath: "/Applications/Microsoft Teams classic.app", approvedVersion: nil, isManaged: false),
            photoshopTarget("2025", "/Applications/Adobe Photoshop 2025/Adobe Photoshop 2025.app"),
            photoshopTarget("2025", "/Applications/Adobe Photoshop 2025.app"),
            photoshopTarget("2026", "/Applications/Adobe Photoshop 2026/Adobe Photoshop 2026.app"),
            photoshopTarget("2026", "/Applications/Adobe Photoshop 2026.app")
        ]
    }

    private static func photoshopTarget(_ year: String, _ path: String) -> AppTarget {
        AppTarget(appName: "Adobe Photoshop \(year)", bundleID: "com.adobe.Photoshop",
                  expectedPath: path, approvedVersion: nil, isManaged: false)
    }

    private static func isValid(_ target: ManagedTargetRecord) -> Bool {
        validText(target.appName, maximumLength: 120)
            && VersionApprovals.validBundleID(target.bundleID)
            && AppCheck.pathComponents(target.expectedPath) != nil
            && (target.approvedVersion.map(validVersion) ?? true)
            && target.aliases.count <= 20 && target.aliases.allSatisfy { validText($0, maximumLength: 120) }
    }

    private static func validVersion(_ value: String) -> Bool {
        validText(value, maximumLength: 60)
    }

    private static func validText(_ value: String, maximumLength: Int) -> Bool {
        value.unicodeScalars.count <= maximumLength
            && value.unicodeScalars.contains { !$0.properties.isWhitespace }
            && !value.unicodeScalars.contains(where: VersionApprovals.isControl)
    }
}

private struct ManagedTargetsFile: Decodable {
    let schema: Int
    let targets: [ManagedTargetRecord]
    let support: SupportContact?
    let approvalSnapshot: VersionApprovals.Policy?
    let hasSnapshotPolicy: Bool

    private enum CodingKeys: String, CodingKey { case schema, targets, support, approvalSnapshot }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        schema = try fields.decode(Int.self, forKey: .schema)
        targets = try fields.decode([ManagedTargetRecord].self, forKey: .targets)
        support = try? fields.decodeIfPresent(SupportContact.self, forKey: .support)
        hasSnapshotPolicy = fields.contains(.approvalSnapshot) && (try? fields.decodeNil(forKey: .approvalSnapshot)) != true
        approvalSnapshot = try? fields.decodeIfPresent(VersionApprovals.Policy.self, forKey: .approvalSnapshot)
    }
}

private struct ManagedTargetRecord: Decodable {
    let appName: String
    let bundleID: String
    let expectedPath: String
    let approvedVersion: String?
    let aliases: [String]

    private enum CodingKeys: String, CodingKey { case appName, bundleID, expectedPath, approvedVersion, aliases }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        appName = try fields.decode(String.self, forKey: .appName)
        bundleID = try fields.decode(String.self, forKey: .bundleID)
        expectedPath = try fields.decode(String.self, forKey: .expectedPath)
        approvedVersion = try fields.decodeIfPresent(String.self, forKey: .approvedVersion)
        aliases = fields.contains(.aliases) ? try fields.decode([String].self, forKey: .aliases) : []
    }
}

enum AppStatus: Sendable, Equatable {
    case verifiedMatch(String)
    case versionMismatch(installed: String, approved: String)
    case installedNoApprovedTarget(String)
    case installedNoApprovedVersion(String)
    case notFound
    case couldNotVerify
    case unexpectedBundleID
}

struct AppObservation: Identifiable, Sendable {
    enum Approval: Sendable {
        case explicit(String)
        case snapshot(VersionApprovals.Approval)
        case none(VersionApprovals.Reason)
    }

    let appName: String
    let expectedPath: String
    let status: AppStatus
    var installedBuild: String? = nil
    var bundleID: String? = nil
    var observedAt: Date = Date()
    var approval: Approval = .none(.unconfiguredTarget)
    var unexpectedCopy: DiscoveredApp? = nil
    var fileIdentity: AppCheck.FileIdentity? = nil

    var approvedVersion: String? {
        switch approval {
        case .explicit(let version): return version
        case .snapshot(let snapshot): return snapshot.version
        case .none: return nil
        }
    }

    var approvalDate: Date? {
        if case .snapshot(let snapshot) = approval { return snapshot.generatedAt }
        return nil
    }

    var approvalExpiresAt: Date? {
        if case .snapshot(let snapshot) = approval { return snapshot.expiresAt }
        return nil
    }

    func status(at now: Date) -> AppStatus {
        if let expiry = approvalExpiresAt, now > expiry, let installedVersion {
            return .installedNoApprovedVersion(installedVersion)
        }
        return status
    }

    var id: String { expectedPath }
    var installedVersion: String? {
        switch status {
        case .verifiedMatch(let version), .installedNoApprovedTarget(let version),
             .installedNoApprovedVersion(let version):
            return version
        case .versionMismatch(let version, _):
            return version
        case .notFound, .couldNotVerify, .unexpectedBundleID:
            return nil
        }
    }
    var isReadableCopy: Bool { bundleID != nil && status != .unexpectedBundleID }
    var detail: String { detail(at: Date()) }

    func detail(at now: Date) -> String {
        let checked = observedAt.ISO8601Format()
        switch status(at: now) {
        case .verifiedMatch(let version):
            return "Version \(version) matched the approval at \(checked)."
        case .versionMismatch(let installed, let approved):
            return "Version mismatch at \(checked): installed \(installed); approved \(approved). This alone does not mean installation failed."
        case .installedNoApprovedTarget(let version):
            return "Installed version \(version) at \(checked). No approval configured."
        case .installedNoApprovedVersion(let version):
            let reason: VersionApprovals.Reason
            if case .none(let unavailable) = approval { reason = unavailable } else { reason = .stale }
            return "Installed version \(version) at \(checked). \(reason.message)"
        case .notFound:
            return "Not found at configured path as of \(checked)."
        case .couldNotVerify:
            return isReadableCopy ? "Installed version unknown as of \(checked). No version comparison available."
                : "Could not verify this app at the configured path as of \(checked)."
        case .unexpectedBundleID:
            return "Unexpected bundle identifier at the configured path as of \(checked). No approval applied."
        }
    }

    func supportEvidence(at now: Date) -> String {
        let identity = bundleID.map { " Bundle ID \($0)." } ?? ""
        let build = isReadableCopy ? " Build \(installedBuild ?? "unknown")." : ""
        let source: String
        switch approval {
        case .explicit(let version): source = " Explicit approval \(version)."
        case .snapshot(let snapshot): source = " Snapshot approval \(snapshot.version) expires \(snapshot.expiresAt.ISO8601Format())."
        case .none: source = ""
        }
        return "\(appName) at \(expectedPath): \(detail(at: now))\(identity)\(build)\(source)"
    }
}

enum AppCheck {
    static func pathComponents(_ path: String) -> [String]? {
        let prefix = "/Applications/".utf8
        guard path.utf8.starts(with: prefix), path.utf8.suffix(4).elementsEqual(".app".utf8),
              !path.unicodeScalars.contains(where: VersionApprovals.isControl) else { return nil }
        let parts = path.utf8.dropFirst(prefix.count).split(separator: 47, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        guard parts.last != ".app",
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        return parts
    }

    static func run(_ targets: [AppTarget], root: URL = URL(fileURLWithPath: "/Applications"),
                    approvals: VersionApprovals? = nil, now: Date? = nil) -> [AppObservation] {
        targets.map { target in
            let approval: AppObservation.Approval
            if let explicit = target.approvedVersion {
                approval = .explicit(explicit)
            } else if !target.isManaged {
                approval = .none(.unconfiguredTarget)
            } else {
                switch approvals?.resolve(for: target, now: now ?? Date()) ?? .unavailable(.noPolicy) {
                case .valid(let snapshot): approval = .snapshot(snapshot)
                case .unavailable(let reason): approval = .none(reason)
                }
            }
            let result = inspect(target, root: root, approval: approval)
            let observedAt = now ?? Date()
            let unexpectedCopy = result.status == .unexpectedBundleID ? result.metadata.map {
                DiscoveredApp(path: target.expectedPath, name: $0.name ?? URL(fileURLWithPath: target.expectedPath)
                    .deletingPathExtension().lastPathComponent, bundleID: $0.bundleID, version: $0.version,
                    build: $0.build, observedAt: observedAt, fileIdentity: $0.fileIdentity)
            } : nil
            return AppObservation(appName: target.appName, expectedPath: target.expectedPath, status: result.status,
                                  installedBuild: result.metadata?.build, bundleID: result.metadata?.bundleID,
                                  observedAt: observedAt, approval: result.approval, unexpectedCopy: unexpectedCopy,
                                  fileIdentity: result.metadata?.fileIdentity)
        }
    }

    struct FileIdentity: Hashable, Sendable {
        let device: dev_t
        let inode: ino_t
    }

    struct Metadata: Sendable {
        let bundleID: String
        let name: String?
        let version: String?
        let build: String?
        let fileIdentity: FileIdentity
    }

    static func installedMetadata(root: URL, components: [String]) -> Metadata? {
        readBundle(root: root, parts: components).metadata
    }

    private static func inspect(_ target: AppTarget, root: URL, approval: AppObservation.Approval)
        -> (status: AppStatus, metadata: Metadata?, approval: AppObservation.Approval) {
        let unverified = AppObservation.Approval.none(.bundleUnverified)
        guard let parts = pathComponents(target.expectedPath) else { return (.couldNotVerify, nil, unverified) }
        let result = readBundle(root: root, parts: parts)
        guard let metadata = result.metadata else {
            return (result.missing ? .notFound : .couldNotVerify, nil, unverified)
        }
        guard metadata.bundleID == target.bundleID else { return (.unexpectedBundleID, metadata, unverified) }
        guard let version = metadata.version else { return (.couldNotVerify, metadata, unverified) }
        let approved: String
        switch approval {
        case .explicit(let value): approved = value
        case .snapshot(let snapshot): approved = snapshot.version
        case .none:
            return (target.isManaged ? .installedNoApprovedVersion(version) : .installedNoApprovedTarget(version), metadata, approval)
        }
        return (version.utf8.elementsEqual(approved.utf8) ? .verifiedMatch(version) :
                .versionMismatch(installed: version, approved: approved), metadata, approval)
    }

    private static func readBundle(root: URL, parts: [String]) -> (metadata: Metadata?, missing: Bool) {
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.utf8.contains(47) }) else {
            return (nil, false)
        }
        var fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return (nil, false) }
        defer { _ = close(fd) }
        var bundle = stat()
        for (index, part) in (parts + ["Contents"]).enumerated() {
            let next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if next < 0 { return (nil, errno == ENOENT && index < parts.count) }
            _ = close(fd)
            fd = next
            if index == parts.count - 1 && fstat(fd, &bundle) != 0 { return (nil, false) }
        }
        let info = openat(fd, "Info.plist", O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard info >= 0 else { return (nil, false) }
        let handle = FileHandle(fileDescriptor: info, closeOnDealloc: true)
        defer { try? handle.close() }
        var stats = stat()
        let limit = 256 * 1024
        guard fstat(info, &stats) == 0, stats.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              stats.st_size > 0, stats.st_size <= limit,
              let data = try? handle.read(upToCount: limit + 1), data.count <= limit,
              let payload = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let bundleID = metadataText(payload["CFBundleIdentifier"], max: 255) else { return (nil, false) }
        return (Metadata(bundleID: bundleID,
                         name: metadataText(payload["CFBundleDisplayName"], max: 120) ?? metadataText(payload["CFBundleName"], max: 120),
                         version: metadataText(payload["CFBundleShortVersionString"], max: 60),
                         build: metadataText(payload["CFBundleVersion"], max: 60),
                         fileIdentity: FileIdentity(device: bundle.st_dev, inode: bundle.st_ino)), false)
    }

    private static func metadataText(_ value: Any?, max: Int) -> String? {
        guard let text = value as? String, (1...max).contains(text.unicodeScalars.count),
              text.unicodeScalars.contains(where: { !$0.properties.isWhitespace }),
              !text.unicodeScalars.contains(where: VersionApprovals.isControl) else { return nil }
        return text
    }
}
