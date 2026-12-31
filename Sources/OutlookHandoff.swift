#if canImport(AppKit)
import AppKit
import Darwin
import Security

enum OutlookHandoff {
    static let identifier = "com.microsoft.Outlook"
    static let path = "/Applications/Microsoft Outlook.app"
    static let requirement = #"anchor apple generic and identifier "com.microsoft.Outlook" and certificate leaf[subject.OU] = "UBF8T346G9""#

    static func trustedApplication() -> URL? {
        eligibleApplication(NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier),
                            protected: protectedApplication, signed: validSignature)
    }

    static func eligibleApplication(_ registered: URL?, protected: (URL) -> Bool, signed: (URL) -> Bool) -> URL? {
        guard let registered, registered.isFileURL, registered.path == path,
              protected(registered), signed(registered) else { return nil }
        return registered
    }

    private static func validSignature(_ url: URL) -> Bool {
        var code: SecStaticCode?
        var signer: SecRequirement?
        let flags = SecCSFlags(rawValue: UInt32(kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode))
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &signer) == errSecSuccess, let signer
        else { return false }
        return SecStaticCodeCheckValidity(code, flags, signer) == errSecSuccess
    }

    private static func protectedApplication(_ app: URL) -> Bool {
        let reader = RuntimeConfigurationReader()
        func protected(_ path: String, type: mode_t) -> Bool {
            let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { return false }
            defer { _ = close(fd) }
            return reader.trusted(fd, type: type, allowAdminGroupWrite: true) != nil
        }
        guard ["/", "/Applications", app.path].allSatisfy({ protected($0, type: S_IFDIR) }) else { return false }
        var failed = false
        guard let items = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil,
                                                         errorHandler: { _, _ in failed = true; return false })
        else { return false }
        for (index, element) in items.enumerated() {
            guard index < 100_000, let url = element as? URL else { return false }
            var entry = stat()
            guard lstat(url.path, &entry) == 0 else { return false }
            let type = entry.st_mode & mode_t(S_IFMT)
            switch type {
            case mode_t(S_IFDIR), mode_t(S_IFREG):
                guard protected(url.path, type: type) else { return false }
            case mode_t(S_IFLNK):
                let target = url.resolvingSymlinksInPath().path
                guard target != url.path, target.hasPrefix(app.path + "/") else { return false }
            default: return false
            }
        }
        return !failed
    }
}
#endif
