import Darwin
import Foundation

private struct ConfigFailure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

private enum ConfigMode: String {
    case full, onboarding, update
}

@main
enum ConfigPackage {
    private static let files: [RuntimeFile] = [.catalog, .knowledgeBase, .snapshot, .organizationLogo]
    private static let revisionKey = "com.lizansh.mymac.configuration-version"
    private static let directoryFlags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_DIRECTORY
    private static let fileFlags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK
    private static let catalogName = RuntimeFile.catalog.rawValue
    private static let kbName = RuntimeFile.knowledgeBase.rawValue
    private static let directoryName = "MyMac"
    private static let minimal = Data("{\"schema\":1,\"targets\":[]}\n".utf8)

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw ConfigFailure(message) }
    }

    private static func clearACL(_ fd: Int32) -> Bool {
        guard let acl = acl_init(0) else { return false }
        defer { _ = acl_free(UnsafeMutableRawPointer(acl)) }
        return acl_set_fd_np(fd, acl, ACL_TYPE_EXTENDED) == 0
    }

    private static func version(_ value: String) throws -> Int {
        guard let number = Int(value), (1...999_999_999).contains(number), String(number) == value
        else { throw ConfigFailure("Use a positive configuration version of up to nine digits.") }
        return number
    }

    private static func checkedRead(_ fd: Int32, limit: Int) throws -> Data {
        guard fd >= 0 else { throw ConfigFailure("Configuration input is missing or linked.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var prior = stat(), later = stat()
        guard fstat(fd, &prior) == 0, prior.st_mode & mode_t(S_IFMT) == S_IFREG,
              prior.st_size > 0, prior.st_size <= limit,
              let bytes = try handle.read(upToCount: limit + 1), bytes.count == prior.st_size,
              fstat(fd, &later) == 0, prior.st_size == later.st_size,
              prior.st_mtimespec.tv_sec == later.st_mtimespec.tv_sec,
              prior.st_mtimespec.tv_nsec == later.st_mtimespec.tv_nsec,
              prior.st_ctimespec.tv_sec == later.st_ctimespec.tv_sec,
              prior.st_ctimespec.tv_nsec == later.st_ctimespec.tv_nsec
        else { throw ConfigFailure("Configuration input is nonregular, excessive, or changed while reading.") }
        return bytes
    }

    private static func input(_ raw: String, limit: Int) throws -> Data {
        var path = URL(fileURLWithPath: raw).standardizedFileURL.path
        if path.hasPrefix("/var/") { path = "/private" + path }
        if path.hasPrefix("/tmp/") { path = "/private" + path }
        let parts = path.split(separator: "/").map(String.init)
        guard let basename = parts.last else { throw ConfigFailure("Expected a configuration input file.") }
        func trusted(_ fd: Int32, type: mode_t) -> Bool {
            RuntimeConfigurationReader().trusted(fd, type: type, publiclyReadable: false) != nil
                || RuntimeConfigurationReader(owner: geteuid()).trusted(fd, type: type, publiclyReadable: false) != nil
        }
        var parent = open("/", directoryFlags)
        defer { if parent >= 0 { _ = close(parent) } }
        var previous = ""
        for part in parts.dropLast() {
            let next = openat(parent, part, directoryFlags)
            _ = close(parent)
            parent = next
            previous += "/" + part
            // The protected sticky system temp directory can host a private, checked fixture directory.
            var temp = stat()
            let stickyTemp = previous == "/private/tmp" && parent >= 0 && fstat(parent, &temp) == 0
                && temp.st_uid == 0 && temp.st_mode & mode_t(S_ISVTX) != 0
            try require(parent >= 0 && (trusted(parent, type: S_IFDIR) || stickyTemp),
                        "Place inputs in a private, nonlinked directory.")
        }
        try require(previous != "/private/tmp", "Place inputs in a private directory.")
        let fd = openat(parent, basename, fileFlags)
        guard fd >= 0, trusted(fd, type: S_IFREG) else {
            if fd >= 0 { _ = close(fd) }
            throw ConfigFailure("Configuration input must be a protected, regular file without a symlink.")
        }
        return try checkedRead(fd, limit: limit)
    }

    private static func validate(_ payload: [RuntimeFile: Data], base: KnowledgeBase? = nil) throws {
        guard let kb = KnowledgeBase.decode(payload[.knowledgeBase]) else { throw ConfigFailure("Managed help is invalid.") }
        if let base { try require(base.adding(kb) != nil, "Managed and built-in help share a normalized article ID.") }
        if let catalog = payload[.catalog] {
            let decoded = AppTargetCatalog.decode(catalog, snapshot: payload[.snapshot])
            try require(decoded.configurationError == nil, "Managed catalog is invalid.")
            if payload[.snapshot] != nil {
                try require(decoded.approvals != nil && decoded.approvals?.unavailableReason(at: Date()) == nil,
                            "Snapshot is invalid, out of date, or mismatched to the catalog policy.")
            }
        }
        if let logo = payload[.organizationLogo] {
            try require(OrganizationLogo.decode(logo) != nil, "Organization logo is invalid or unsupported.")
        }
    }

    private static func prepare(_ args: [String]) throws {
        guard args.count == 8, let mode = ConfigMode(rawValue: args[2]) else { throw ConfigFailure("Invalid build inputs.") }
        let stage = URL(fileURLWithPath: args[0], isDirectory: true)
        let revision = try version(args[3])
        guard let base = KnowledgeBase.decode(try input(args[1], limit: RuntimeFile.knowledgeBase.limit))
        else { throw ConfigFailure("Built-in help could not be validated.") }
        var payload: [RuntimeFile: Data] = [.knowledgeBase: try input(args[4], limit: RuntimeFile.knowledgeBase.limit)]
        if mode == .onboarding { payload[.catalog] = minimal }
        for (file, path) in zip([RuntimeFile.catalog, .organizationLogo, .snapshot], args.dropFirst(5)) where path != "-" {
            try require(mode == .full, "The selected mode accepts only a knowledge base.")
            payload[file] = try input(path, limit: file.limit)
        }
        try require((mode == .update) == (payload[.catalog] == nil), "Supply a managed catalog in full mode.")
        try validate(payload, base: base)
        for (file, bytes) in payload { try bytes.write(to: stage.appendingPathComponent(file.rawValue), options: .withoutOverwriting) }
        try Data("\(mode.rawValue) \(revision)".utf8).write(to: stage.appendingPathComponent("release"), options: .withoutOverwriting)
    }

    private static func receiptVersion(_ fd: Int32) throws -> Int {
        var bytes = [UInt8](repeating: 0, count: 10)
        let count = fgetxattr(fd, revisionKey, &bytes, bytes.count, 0, 0)
        if count < 0 && errno == ENOATTR { return 0 }
        guard (1...9).contains(count), let raw = String(bytes: bytes.prefix(count), encoding: .utf8)
        else { throw ConfigFailure("Current configuration version marker is invalid.") }
        return try version(raw)
    }

    private static func install(from source: URL, root: URL, owner: uid_t, group: gid_t) throws {
        let fm = FileManager.default
        let reader = RuntimeConfigurationReader(owner: owner)
        let metadata = try checkedRead(open(source.appendingPathComponent("release").path, fileFlags), limit: 24)
        let fields = String(decoding: metadata, as: UTF8.self).split(separator: " ")
        guard fields.count == 2, let mode = ConfigMode(rawValue: String(fields[0])) else { throw ConfigFailure("Invalid package release metadata.") }
        let revision = try version(String(fields[1]))
        var incoming: [RuntimeFile: Data] = [:]
        for file in files {
            let fd = open(source.appendingPathComponent(file.rawValue).path, fileFlags)
            if fd < 0 && errno == ENOENT { continue }
            incoming[file] = try checkedRead(fd, limit: file.limit)
        }
        try require(mode == .update ? incoming.count == 1 && incoming[.knowledgeBase] != nil
                    : incoming[.catalog] != nil && (mode != .onboarding || (incoming.count == 2 && incoming[.catalog] == minimal)),
                    "Package contents do not match the selected mode.")
        try validate(incoming)

        let rootFD = open(root.path, directoryFlags)
        guard rootFD >= 0 else { throw ConfigFailure("Configuration volume is unavailable.") }
        defer { _ = close(rootFD) }
        try require(reader.trusted(rootFD, type: S_IFDIR) != nil, "Configuration volume is untrusted.")
        let library = openat(rootFD, "Library", directoryFlags)
        guard library >= 0 else { throw ConfigFailure("Configuration parent is unavailable.") }
        defer { _ = close(library) }
        try require(reader.trusted(library, type: S_IFDIR) != nil, "Configuration parent is untrusted.")
        let parent = openat(library, "Application Support", directoryFlags)
        guard parent >= 0 else { throw ConfigFailure("Configuration parent is unavailable.") }
        defer { _ = close(parent) }
        try require(reader.trusted(parent, type: S_IFDIR) != nil, "Configuration parent is untrusted.")
        try require(flock(parent, LOCK_EX | LOCK_NB) == 0, "Another configuration installation is in progress. Retry after it finishes.")

        let current = openat(parent, directoryName, directoryFlags)
        if current < 0 {
            try require(errno == ENOENT, "Current configuration directory is untrusted.")
        } else {
            guard let info = reader.trusted(current, type: S_IFDIR), info.st_gid == group else {
                _ = close(current)
                throw ConfigFailure("Current configuration directory is untrusted.")
            }
        }
        defer { if current >= 0 { _ = close(current) } }

        func existing(_ file: RuntimeFile) throws -> (data: Data, revision: Int)? {
            guard current >= 0 else { return nil }
            let fd = openat(current, file.rawValue, fileFlags)
            if fd < 0 && errno == ENOENT { return nil }
            guard fd >= 0, let info = reader.trusted(fd, type: S_IFREG), info.st_gid == group else {
                if fd >= 0 { _ = close(fd) }
                throw ConfigFailure("Current configuration contains an untrusted file.")
            }
            let stamp: Int
            do { stamp = file == .knowledgeBase ? try receiptVersion(fd) : 0 }
            catch { _ = close(fd); throw error }
            return (try checkedRead(fd, limit: file.limit), stamp)
        }
        if mode == .update {
            guard let catalog = try existing(.catalog)?.data,
                  AppTargetCatalog.decode(catalog, snapshot: nil).configurationError == nil else {
                throw ConfigFailure("KB-only update requires a trusted managed catalog. Deploy KB-only onboarding or a full configuration first.")
            }
        }

        let prior = try existing(.knowledgeBase)
        let previousVersion = prior?.revision ?? 0
        try require(revision >= previousVersion, "Use a higher configuration version, including for rollback.")
        if mode == .onboarding && revision > previousVersion {
            try require(current < 0, "Onboarding requires a new configuration directory. Use a KB-only update for existing installations.")
        }

        let parentURL = root.appendingPathComponent("Library/Application Support")
        let destination = parentURL.appendingPathComponent(directoryName)
        if mode != .update && current >= 0 {
            let names = try fm.contentsOfDirectory(atPath: destination.path)
            try require(Set(names).isSubset(of: Set(files.map(\.rawValue))), "Move unrelated files out of the configuration directory before a full update.")
        }
        for file in mode == .update ? [.knowledgeBase] : files {
            let currentData = try file == .knowledgeBase ? prior?.data : existing(file)?.data
            if revision == previousVersion {
                try require(currentData == incoming[file], "Use a higher configuration version for changes.")
            }
        }
        if revision == previousVersion { return }

        let stageName = ".mymac-config-" + UUID().uuidString
        let stage = parentURL.appendingPathComponent(stageName)
        try require(mkdirat(parent, stageName, 0o700) == 0, "Could not stage configuration.")
        defer { try? fm.removeItem(at: stage) }
        let stageFD = openat(parent, stageName, directoryFlags)
        guard stageFD >= 0 else { throw ConfigFailure("Could not open staged configuration.") }
        defer { _ = close(stageFD) }

        for (file, bytes) in incoming {
            let url = stage.appendingPathComponent(file.rawValue)
            try bytes.write(to: url, options: .withoutOverwriting)
            let fd = openat(stageFD, file.rawValue, fileFlags)
            guard fd >= 0 else { throw ConfigFailure("Could not prepare staged configuration file.") }
            defer { _ = close(fd) }
            if file == .knowledgeBase {
                let versionBytes = Array(String(revision).utf8)
                try require(fsetxattr(fd, revisionKey, versionBytes, versionBytes.count, 0, 0) == 0,
                            "Could not record the configuration version.")
            }
            try require(clearACL(fd) && fchown(fd, owner, group) == 0
                        && fchmod(fd, 0o644) == 0 && fsync(fd) == 0 && reader.trusted(fd, type: S_IFREG) != nil,
                        "Could not secure staged configuration file.")
        }

        #if MYMAC_PACKAGE_TEST
        if ProcessInfo.processInfo.environment["MYMAC_FIXTURE_FAIL_STAGE"] != nil { throw ConfigFailure("Fixture staging failure.") }
        #endif
        if mode == .update {
            try require(renameat(stageFD, kbName, current, kbName) == 0, "Could not replace the managed knowledge base.")
        } else {
            try require(clearACL(stageFD) && fchown(stageFD, owner, group) == 0
                        && fchmod(stageFD, 0o755) == 0 && reader.trusted(stageFD, type: S_IFDIR) != nil,
                        "Could not secure the staged directory.")
            let flag = current < 0 ? UInt32(RENAME_EXCL) : UInt32(RENAME_SWAP)
            try require(renameatx_np(parent, stageName, parent, directoryName, flag) == 0,
                        "Could not atomically deploy the configuration directory.")
        }
    }

    static func main() {
        umask(0o077)
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            #if MYMAC_PACKAGE_TEST
            if args.count == 3, args[0] == "test-install" {
                try install(from: URL(fileURLWithPath: args[1]), root: URL(fileURLWithPath: args[2]), owner: geteuid(), group: getegid())
                return
            }
            #endif
            if args.first == "prepare" {
                try prepare(Array(args.dropFirst()))
            } else if args.count == 2, args[0] == "install", geteuid() == 0 {
                try install(from: URL(fileURLWithPath: args[1]), root: URL(fileURLWithPath: "/"), owner: 0, group: 0)
            } else {
                throw ConfigFailure("Configuration installation requires the system Installer.")
            }
        } catch {
            let message = (error as? ConfigFailure)?.message ?? "Configuration could not be staged or installed."
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }
    }
}
