import Foundation
#if canImport(Security)
import Security
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

extension Smoke {
    @MainActor
    static func supportHandoff(base: URL) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("Library/Application Support/MyMac")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        defer { try? fm.removeItem(at: root) }
        let catalog = folder.appendingPathComponent(RuntimeFile.catalog.rawValue)
        @Sendable func load(_ root: URL, _ base: URL) -> RuntimeConfiguration {
            RuntimeConfiguration.load(root: root, reader: .init(owner: getuid()), base: base)
        }
        func write(_ data: String) throws {
            try Data(data.utf8).write(to: catalog, options: .atomic)
            precondition(chmod(catalog.path, 0o644) == 0)
        }
        let a = #"{"schema":1,"targets":[],"support":{"mailbox":"a@example.invalid"}}"#
        let b = #"{"schema":1,"targets":[],"support":{"mailbox":"b@example.invalid"}}"#
        for (replacement, expected, allowed) in [
            (a as String?, "a@example.invalid" as String?, true),
            (b, "b@example.invalid", false),
            (nil, nil, false),
            ("{}", nil, false)
        ] {
            try write(a)
            let state = RuntimeConfigurationState()
            let generation = state.beginReload()
            state.finishReload(load(root, base), generation: generation)
            let revision = state.revision
            let session = PanelSession()
            session.drafts.open(.init(checkPath: nil), generated: "Before review", routingRevision: revision)
            session.showDraft()
            session.drafts.text = "Reviewed draft text"
            session.confirmRecipient(revision)
            if let replacement { try write(replacement) } else { try fm.removeItem(at: catalog) }
            let fresh = await Task.detached { load(root, base) }.value
            precondition(session.recipientIsReviewed(revision))
            precondition(state.publishHandoffRefresh(fresh, generation: generation, revision: revision) == allowed)
            precondition(state.configuration?.catalog.support?.recipient == expected)
            precondition(session.drafts.text == "Reviewed draft text" && session.showsDraft)
            precondition(session.recipientIsReviewed(state.revision) == allowed)
            if !allowed { precondition(!state.acceptsResults(from: generation)) }
            let superseding = state.beginReload()
            precondition(!state.publishHandoffRefresh(fresh, generation: generation, revision: revision))
            state.finishReload(fresh, generation: superseding)
            let review = session.handoffReview
            session.backFromDraft()
            session.resumeDraft()
            precondition(session.handoffReview != review)
        }

        #if canImport(AppKit)
        var requirement: SecRequirement?
        precondition(SecRequirementCreateWithString(OutlookHandoff.requirement as CFString, [], &requirement) == errSecSuccess
                     && requirement != nil)
        let app = URL(fileURLWithPath: OutlookHandoff.path)
        precondition(OutlookHandoff.eligibleApplication(nil, protected: { _ in true }, signed: { _ in true }) == nil)
        precondition(OutlookHandoff.eligibleApplication(URL(fileURLWithPath: "/Applications/Other.app"),
                                                       protected: { _ in true }, signed: { _ in true }) == nil)
        precondition(OutlookHandoff.eligibleApplication(app, protected: { _ in false }, signed: { _ in
            fatalError("Untrusted paths must be rejected before signature verification.")
        }) == nil)
        for rejected in ["unsigned", "wrong signer", "incorrect identifier"] {
            precondition(OutlookHandoff.eligibleApplication(app, protected: { _ in true },
                                                           signed: { _ in rejected == "verified" }) == nil)
        }
        precondition(OutlookHandoff.eligibleApplication(app, protected: { $0 == app }, signed: { $0 == app }) == app)
        #endif
        print("PASS: asynchronous fresh routing, removed and invalid config, supersession, draft retention and Outlook verification gates.")
    }

    static func importedHelp(_ url: URL, base: KnowledgeBase) throws {
        let imported = KnowledgeBase.decode(try Data(contentsOf: url))!
        let combined = base.adding(imported)!
        let article = imported.articles[0]
        for search in ["VPN not connecting", "VPN not working", "KB-1001", "VPN not connecitng"] {
            guard case .one(let match) = combined.match(search) else { fatalError("Expected the imported article.") }
            precondition(match.id == article.id)
        }
        guard case .unknown = combined.match("Moon radar tuning guide") else { fatalError("Expected unknown fallback.") }
        var raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        var values = raw["articles"] as! [[String: Any]]
        values[1]["kbNumber"] = "kb 1001"
        raw["articles"] = values
        let shared = base.adding(KnowledgeBase.decode(try JSONSerialization.data(withJSONObject: raw)))!
        guard case .choices(let matches) = shared.match("KB-1001") else { fatalError("Expected KB reference choices.") }
        precondition(matches.count == 2)
        print("PASS: browser-exported KB decoded and matched by Swift Ask, including alias, shared reference, fuzzy and unknown queries.")
    }
}
