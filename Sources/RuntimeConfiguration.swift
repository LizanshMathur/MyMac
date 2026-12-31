import Foundation
import Observation
#if canImport(ImageIO)
import ImageIO
import UniformTypeIdentifiers
import zlib
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

enum RuntimeFile: String {
    case catalog = "managed-targets.json"
    case knowledgeBase = "managed-knowledge-base.json"
    case snapshot = "app-version-snapshot.json"
    case organizationLogo = "organization-logo.png"

    enum Input: Equatable, Sendable {
        case absent, invalid, bytes(Data)

        var data: Data? {
            if case .bytes(let data) = self { return data }
            return nil
        }
    }

    var limit: Int {
        switch self {
        case .catalog: 65_536
        case .knowledgeBase: 2_000_000
        case .snapshot: 128_000
        case .organizationLogo: 512 * 1024
        }
    }

    func bundled(_ url: URL?) -> Input {
        guard let url else { return .absent }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .invalid }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return .invalid }
        return .bytes(data)
    }
}

struct RuntimeInputs: Equatable, Sendable {
    let catalog: RuntimeFile.Input
    let knowledgeBase: RuntimeFile.Input
    let snapshot: RuntimeFile.Input
    var organizationLogo: RuntimeFile.Input = .absent
}

struct RuntimeConfigurationReader: Sendable {
    var owner: uid_t = 0

    private enum ReadError: Error { case untrusted }

    func read(root: URL) throws -> RuntimeInputs? {
        let parts = ["Library", "Application Support", "MyMac"]
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var descriptors: [Int32] = []
        defer { for descriptor in descriptors.reversed() { _ = close(descriptor) } }

        var directory = open(root.path, flags)
        guard directory >= 0 else { throw ReadError.untrusted }
        descriptors.append(directory)
        guard trusted(directory, type: S_IFDIR) != nil else { throw ReadError.untrusted }

        for part in parts {
            let child = openat(directory, part, flags)
            if child < 0 {
                guard errno == ENOENT else { throw ReadError.untrusted }
                try verifyDirectories(descriptors, parts: parts)
                var entry = stat()
                guard fstatat(directory, part, &entry, AT_SYMLINK_NOFOLLOW) < 0,
                      errno == ENOENT else { throw ReadError.untrusted }
                return nil
            }
            descriptors.append(child)
            guard trusted(child, type: S_IFDIR) != nil else { throw ReadError.untrusted }
            directory = child
        }

        guard let before = trusted(directory, type: S_IFDIR) else { throw ReadError.untrusted }
        let catalog = read(.catalog, in: directory)
        guard catalog.data != nil else { throw ReadError.untrusted }
        let inputs = RuntimeInputs(catalog: catalog, knowledgeBase: read(.knowledgeBase, in: directory),
                                  snapshot: read(.snapshot, in: directory),
                                  organizationLogo: read(.organizationLogo, in: directory))

        try verifyDirectories(descriptors, parts: parts)
        guard let after = trusted(directory, type: S_IFDIR), sameVersion(before, after) else { throw ReadError.untrusted }
        return inputs
    }

    private func verifyDirectories(_ descriptors: [Int32], parts: [String]) throws {
        for (index, part) in parts.prefix(descriptors.count - 1).enumerated() {
            var named = stat()
            guard let current = trusted(descriptors[index + 1], type: S_IFDIR),
                  fstatat(descriptors[index], part, &named, AT_SYMLINK_NOFOLLOW) == 0,
                  sameEntry(named, current) else { throw ReadError.untrusted }
        }
    }

    private func read(_ file: RuntimeFile, in directory: Int32) -> RuntimeFile.Input {
        var named = stat()
        guard fstatat(directory, file.rawValue, &named, AT_SYMLINK_NOFOLLOW) == 0 else {
            return errno == ENOENT ? .absent : .invalid
        }
        guard named.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return .invalid }
        let fd = openat(directory, file.rawValue, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return .invalid }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }

        guard let before = trusted(fd, type: S_IFREG), sameVersion(named, before),
              before.st_size > 0, before.st_size <= file.limit,
              let data = try? handle.read(upToCount: file.limit + 1), data.count == before.st_size,
              let after = trusted(fd, type: S_IFREG), sameVersion(before, after),
              fstatat(directory, file.rawValue, &named, AT_SYMLINK_NOFOLLOW) == 0,
              sameVersion(after, named) else { return .invalid }
        return .bytes(data)
    }

    func trusted(_ fd: Int32, type: mode_t, allowAdminGroupWrite: Bool = false, publiclyReadable: Bool = true) -> stat? {
        var entry = stat()
        let publicAccess = mode_t(type == S_IFDIR ? S_IROTH | S_IXOTH : S_IROTH)
        guard fstat(fd, &entry) == 0, entry.st_uid == owner,
              entry.st_mode & mode_t(S_IFMT) == type,
              !publiclyReadable || entry.st_mode & publicAccess == publicAccess,
              entry.st_mode & mode_t(S_IWOTH) == 0,
              entry.st_mode & mode_t(S_IWGRP) == 0 || (allowAdminGroupWrite && entry.st_gid == 80)
        else { return nil }
        #if canImport(Darwin)
        guard hasNoWriteACL(fd) else { return nil }
        #endif
        return entry
    }

    #if canImport(Darwin)
    private func hasNoWriteACL(_ fd: Int32) -> Bool {
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return errno == ENOENT || errno == ENOTSUP }
        defer { _ = acl_free(UnsafeMutableRawPointer(acl)) }
        let writes = [ACL_WRITE_DATA, ACL_APPEND_DATA, ACL_DELETE, ACL_DELETE_CHILD, ACL_WRITE_ATTRIBUTES,
                      ACL_WRITE_EXTATTRIBUTES, ACL_WRITE_SECURITY, ACL_CHANGE_OWNER]
        var next = ACL_FIRST_ENTRY.rawValue
        var entry: acl_entry_t?
        while acl_get_entry(acl, next, &entry) == 0, let entry {
            next = ACL_NEXT_ENTRY.rawValue
            var tag = ACL_UNDEFINED_TAG
            guard acl_get_tag_type(entry, &tag) == 0 else { return false }
            if tag == ACL_EXTENDED_ALLOW {
                var permissions: acl_permset_t?
                guard acl_get_permset(entry, &permissions) == 0, let permissions,
                      writes.allSatisfy({ acl_get_perm_np(permissions, $0) == 0 }) else { return false }
            }
        }
        return errno == EINVAL
    }
    #endif

    private func sameEntry(_ lhs: stat, _ rhs: stat) -> Bool {
        lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino && lhs.st_uid == rhs.st_uid && lhs.st_mode == rhs.st_mode
    }

    private func sameVersion(_ lhs: stat, _ rhs: stat) -> Bool {
        #if canImport(Darwin)
        let left = (lhs.st_mtimespec, lhs.st_ctimespec)
        let right = (rhs.st_mtimespec, rhs.st_ctimespec)
        #else
        let left = (lhs.st_mtim, lhs.st_ctim)
        let right = (rhs.st_mtim, rhs.st_ctim)
        #endif
        return sameEntry(lhs, rhs) && lhs.st_size == rhs.st_size
            && left.0.tv_sec == right.0.tv_sec && left.0.tv_nsec == right.0.tv_nsec
            && left.1.tv_sec == right.1.tv_sec && left.1.tv_nsec == right.1.tv_nsec
    }
}

struct OrganizationLogo: Sendable {
    #if canImport(ImageIO)
    let image: CGImage

    static func decode(_ data: Data?) -> Self? {
        guard let data, data.count <= RuntimeFile.organizationLogo.limit,
              let size = validatedPNG(data),
              let source = CGImageSourceCreateWithData(size.sanitized as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              decoded.width == size.width, decoded.height == size.height,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        bitmap.draw(decoded, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        return bitmap.makeImage().map { Self(image: $0) }
    }

    // ImageIO can accept damaged pixels or an APNG fallback. Validate the still image before decoding.
    private static func validatedPNG(_ data: Data) -> (width: Int, height: Int, sanitized: Data)? {
        data.withUnsafeBytes { bytes in
            guard bytes.count >= 33, bytes.prefix(8).elementsEqual([137, 80, 78, 71, 13, 10, 26, 10]) else { return nil }
            func word(_ offset: Int) -> UInt32 {
                UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
            }
            let header: UInt32 = 0x49484452
            guard word(8) == 13, word(12) == header else { return nil }
            let width = Int(word(16)), height = Int(word(20))
            guard (1...1024).contains(width), (1...1024).contains(height),
                  bytes[26] == 0, bytes[27] == 0, bytes[28] <= 1 else { return nil }
            let base = bytes.bindMemory(to: UInt8.self).baseAddress!
            var offset = 8
            var pixels = Data()
            var sanitized = Data(data.prefix(8))
            let visualLengths: [UInt32: ClosedRange<Int>] = [
                0x504C5445: 3...768, 0x74524E53: 1...256, // PLTE, tRNS
                0x67414D41: 4...4, 0x6348524D: 32...32, // gAMA, cHRM
                0x73524742: 1...1, 0x73424954: 1...4 // sRGB, sBIT
            ]
            var seenVisual = Set<UInt32>()
            var sawIDAT = false
            var idatEnded = false

            while bytes.count - offset >= 12 {
                let count = Int(word(offset))
                guard count <= bytes.count - offset - 12 else { return nil }
                let kind = word(offset + 4)
                let checksum = crc32(0, base + offset + 4, uInt(count + 4))
                guard checksum == word(offset + 8 + count) else { return nil }
                let end = offset + count + 12
                if sawIDAT && kind != 0x49444154 { idatEnded = true }
                switch kind {
                case header:
                    guard offset == 8 else { return nil }
                case 0x6163544C, 0x6663544C, 0x66644154, 0x69434350, 0x63494350, 0x6D444376, 0x634C4C69:
                    return nil // Animation or color profiles outside the supported sRGB still-image policy.
                case 0x49444154: // IDAT
                    guard !idatEnded else { return nil }
                    sawIDAT = true
                    pixels.append(base + offset + 8, count: count)
                case 0x49454E44: // IEND
                    guard count == 0, offset + 12 == bytes.count,
                          validatesPixels(pixels, width: width, height: height,
                                          depth: Int(bytes[24]), mode: bytes[25], interlaced: bytes[28] == 1)
                    else { return nil }
                    sanitized.append(contentsOf: bytes[offset..<end])
                    return (width, height, sanitized)
                default:
                    if let lengths = visualLengths[kind] {
                        guard lengths.contains(count), !idatEnded, seenVisual.insert(kind).inserted else { return nil }
                    } else {
                        // Unknown critical chunks are required to decode the image. Ancillary metadata is disposable.
                        guard kind & 0x20000000 != 0 else { return nil }
                        offset = end
                        continue
                    }
                }
                sanitized.append(contentsOf: bytes[offset..<end])
                offset = end
            }
            return nil
        }
    }

    private static func validatesPixels(_ compressed: Data, width: Int, height: Int,
                                        depth: Int, mode: UInt8, interlaced: Bool) -> Bool {
        guard !compressed.isEmpty else { return false }
        let channels: Int
        switch (mode, depth) {
        case (0, 1), (0, 2), (0, 4), (0, 8), (0, 16), (3, 1), (3, 2), (3, 4), (3, 8): channels = 1
        case (2, 8), (2, 16): channels = 3
        case (4, 8), (4, 16): channels = 2
        case (6, 8), (6, 16): channels = 4
        default: return false
        }
        // PNG's Adam7 pass starts and strides; each row starts with one filter byte.
        let passes = interlaced ? [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4),
                                   (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)] : [(0, 0, 1, 1)]
        var rows: [Int] = []
        for (x, y, dx, dy) in passes where x < width && y < height {
            let columns = (width - x + dx - 1) / dx
            let stride = (columns * depth * channels + 7) / 8 + 1
            rows.append(contentsOf: repeatElement(stride, count: (height - y + dy - 1) / dy))
        }

        let expected = rows.reduce(0, +)
        var bytes = [UInt8](repeating: 0, count: expected)
        var decodedLength = uLong(expected)
        var inputLength = uLong(compressed.count)
        let status = compressed.withUnsafeBytes { raw in
            uncompress2(&bytes, &decodedLength, raw.bindMemory(to: UInt8.self).baseAddress, &inputLength)
        }
        guard status == Z_OK, decodedLength == expected, inputLength == compressed.count else { return false }
        var offset = 0
        for stride in rows {
            guard bytes[offset] <= 4 else { return false }
            offset += stride
        }
        return true
    }
    #else
    static func decode(_ data: Data?) -> Self? { nil }
    #endif
}

struct RuntimeConfiguration: Sendable {
    enum Mode: String {
        case personal = "Personal mode"
        case managed = "Managed mode"
        case legacy = "Legacy managed mode"
        case error = "Configuration error"
    }

    let mode: Mode
    let catalog: AppTargetCatalog
    let knowledgeBase: KnowledgeBase?
    let organizationLogo: OrganizationLogo?
    private let warnings: [String]
    private let inputs: RuntimeInputs?

    var organizationLogoInvalid: Bool {
        mode == .managed && organizationLogo == nil && inputs.map { $0.organizationLogo != .absent } == true
    }

    func notices(now: Date = Date()) -> [String] {
        warnings + [catalog.approvals?.notice(now: now)].compactMap { $0 }
    }

    func matches(_ previous: Self?) -> Bool {
        // The accepted configuration publishes its logo independently of the revision used for policy and routing.
        mode == previous?.mode && inputs?.catalog == previous?.inputs?.catalog
            && inputs?.knowledgeBase == previous?.inputs?.knowledgeBase && inputs?.snapshot == previous?.inputs?.snapshot
    }

    static func production() -> Self {
        let bundle = Bundle.main
        let base = bundle.url(forResource: "knowledge-base", withExtension: "json")
        return load(base: base) {
            guard bundle.object(forInfoDictionaryKey: "MyMacManaged") as? Bool == true else { return nil }
            func input(_ file: RuntimeFile) -> RuntimeFile.Input {
                file.bundled(bundle.url(forResource: file.rawValue, withExtension: nil))
            }
            return RuntimeInputs(catalog: input(.catalog), knowledgeBase: input(.knowledgeBase), snapshot: input(.snapshot))
        }
    }

    static func load(root: URL = URL(fileURLWithPath: "/"), reader: RuntimeConfigurationReader = .init(),
                     base: URL?, legacy: () -> RuntimeInputs? = { nil }) -> Self {
        let primary = base.flatMap(KnowledgeBase.load)
        let personal = AppTargetCatalog.load(nil)
        let unavailable = Self(mode: .error, catalog: personal, knowledgeBase: primary, organizationLogo: nil,
                               warnings: ["Managed configuration is unavailable. Local checks and copy-only support are available."],
                               inputs: nil)
        do {
            let external = try reader.read(root: root)
            guard let inputs = external ?? legacy() else {
                return Self(mode: .personal, catalog: personal, knowledgeBase: primary, organizationLogo: nil, warnings: [], inputs: nil)
            }
            let catalog = AppTargetCatalog.decode(inputs.catalog.data, snapshot: inputs.snapshot.data)
            guard catalog.configurationError == nil else { return unavailable }
            let combined = primary?.adding(KnowledgeBase.decode(inputs.knowledgeBase.data))
            var warnings: [String] = []
            if inputs.knowledgeBase != .absent && combined == nil {
                warnings.append("Managed help could not be loaded. Showing built-in help.")
            }
            if catalog.support?.recipient == nil {
                warnings.append("Support mailbox unavailable. Copy-only support is available.")
            }
            if inputs.snapshot != .absent && catalog.approvals == nil {
                warnings.append("Version snapshot ignored. A population policy is required.")
            }
            let logo = OrganizationLogo.decode(external?.organizationLogo.data)
            if let external, external.organizationLogo != .absent, logo == nil {
                warnings.append("The organization logo could not be loaded.")
            }
            return Self(mode: external == nil ? .legacy : .managed, catalog: catalog, knowledgeBase: combined ?? primary,
                        organizationLogo: logo, warnings: warnings, inputs: inputs)
        } catch {
            return unavailable
        }
    }
}

@MainActor @Observable
final class RuntimeConfigurationState {
    private(set) var configuration: RuntimeConfiguration?
    private(set) var revision = UUID()
    private(set) var generation = UUID()
    private(set) var loading = false
    var visibleOrganizationLogo: OrganizationLogo? { loading ? nil : configuration?.organizationLogo }

    func beginReload() -> UUID {
        generation = UUID()
        loading = true
        return generation
    }

    func finishReload(_ value: RuntimeConfiguration, generation completed: UUID) {
        guard completed == generation, loading else { return }
        if !value.matches(configuration) { revision = UUID() }
        configuration = value
        loading = false
    }

    func acceptsResults(from completed: UUID) -> Bool {
        !loading && completed == generation
    }

    func publishHandoffRefresh(_ value: RuntimeConfiguration, generation reviewedGeneration: UUID,
                               revision reviewedRevision: UUID) -> Bool {
        guard acceptsResults(from: reviewedGeneration), revision == reviewedRevision else { return false }
        let unchanged = value.matches(configuration)
        if !unchanged {
            generation = UUID()
            revision = UUID()
        }
        configuration = value
        return unchanged && value.catalog.isManaged && value.catalog.support?.recipient != nil
    }

    func reload() {
        guard !loading else { return }
        let started = beginReload()
        Task {
            let value = await Task.detached(priority: .utility) { RuntimeConfiguration.production() }.value
            finishReload(value, generation: started)
        }
    }
}
