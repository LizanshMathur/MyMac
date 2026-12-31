import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

extension Smoke {
    @MainActor
    static func inventoryLifecycle() async throws {
        let clock = InventoryTestClock()
        let scans = InventoryTestScans()
        let discovery = AppDiscovery(uptime: { clock.now() }, scan: { await scans.next() })
        let configuration = RuntimeConfigurationState()
        let olderConfiguration = configuration.beginReload()
        let fixtureRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let personal = RuntimeConfiguration.load(root: fixtureRoot, base: nil) { nil }
        configuration.finishReload(personal, generation: olderConfiguration)

        let first = Task { await discovery.snapshot() }
        await eventually { await scans.started == 1 }
        let cancelledQuery = Task { await discovery.snapshot() }
        let currentQuery = Task { await discovery.snapshot() }
        await eventually { await discovery.waitingRequests == 3 }
        cancelledQuery.cancel()
        let discarded = await cancelledQuery.value
        precondition(discarded == nil)
        await scans.complete(version: "1")
        let initial = await first.value!
        let joined = await currentQuery.value!
        precondition(initial.generation == 1 && joined.generation == initial.generation)
        precondition(initial.startedAt <= initial.completedAt && initial.inventory.copies.first?.version == "1")

        clock.set(.seconds(59))
        let cached = await discovery.snapshot()
        precondition(cached?.generation == initial.generation)

        clock.set(.seconds(60))
        let expired = Task { await discovery.snapshot() }
        await eventually { await scans.started == 2 }
        let forceOne = Task { await discovery.snapshot(refresh: true) }
        let forceTwo = Task { await discovery.snapshot(refresh: true) }
        await eventually { await discovery.queuedRefreshRequests == 2 }
        let followingQuery = Task { await discovery.snapshot() }
        await eventually { await discovery.queuedRefreshRequests == 3 }
        let reload = configuration.beginReload()
        configuration.finishReload(personal, generation: reload)
        await scans.complete(version: "2")
        let old = await expired.value!
        precondition(old.generation == 2 && old.inventory.copies.first?.version == "2")
        precondition(!configuration.acceptsResults(from: olderConfiguration) && configuration.acceptsResults(from: reload))
        await eventually { await scans.started == 3 }
        await scans.complete(version: nil)
        let refreshed = await forceOne.value!
        let coalesced = await forceTwo.value!
        let followed = await followingQuery.value!
        precondition(refreshed.generation == 3 && refreshed.inventory.copies.isEmpty)
        precondition(coalesced.generation == refreshed.generation && followed.generation == refreshed.generation)

        let freshForce = Task { await discovery.snapshot(refresh: true) }
        await eventually { await scans.started == 4 }
        let closingPanel = Task { await discovery.snapshot(refresh: true) }
        await eventually { await discovery.queuedRefreshRequests == 1 }
        closingPanel.cancel()
        await scans.complete(version: "4")
        let closed = await closingPanel.value
        precondition(closed == nil)
        let final = await freshForce.value!
        let latest = await discovery.snapshot()
        let count = await scans.started
        precondition(final.generation == 4 && latest?.generation == 4 && count == 4)
        print("PASS: Inventory generations, monotonic TTL, forced follow-up, coalescing, query cancellation and reload guard.")
    }

    @MainActor
    private static func eventually(_ condition: () async -> Bool) async {
        for _ in 0..<2_000 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(1))
        }
        preconditionFailure("Inventory fixture timed out.")
    }

    static func discoveryAndHelp(base: URL) throws {
        let resources = base.deletingLastPathComponent()
        let example = resources.appendingPathComponent("knowledge-base.import.example.json")
        let primary = KnowledgeBase.load(base)!
        precondition(primary.articles.map(\.action) == [
            .checkApp("com.google.Chrome"), .chooseApp, .checkCopies("com.adobe.Photoshop"), .none, .none, .none
        ])
        let combined = primary.adding(KnowledgeBase.load(example))!
        let writerID = "org.example.writer"
        if case .one(let item) = combined.match("EXAMPLE-1002") {
            precondition(item.action == .checkCopies(writerID))
        } else { preconditionFailure("The fictional article must work by reference.") }
        if case .clarify(_, let item) = combined.match("I don’t want to install Atelier Écriture") {
            precondition(item.action == .checkApp(writerID))
        } else { preconditionFailure("Fictional negated installation must clarify.") }
        if case .clarify = combined.match("I can’t install Example Writer") {
            preconditionFailure("Install failure must not be read as negated intent.")
        }
        try kbValidation(primary)

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let apps = root.appendingPathComponent("Apps")
        let user = root.appendingPathComponent("User")
        let roots: [AppDiscovery.Root] = [
            .init(url: apps, displayPath: "/Applications"),
            .init(url: user, optional: true, displayPath: "/Fixture/Applications")
        ]
        precondition(AppDiscovery.localRoots.map { $0.url.path } == [
            "/Applications", URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications").path
        ])
        precondition(AppDiscovery.localRoots.last?.optional == true)
        try fm.createDirectory(at: apps, withIntermediateDirectories: false)
        precondition(AppDiscovery.read(roots: roots).status == .complete)
        precondition(AppDiscovery.read(roots: roots).checks(ids: [writerID], catalog: .load(nil), root: apps).isEmpty)

        func install(_ root: URL, _ relative: String, name: String, id: String, version: String?) throws {
            let contents = root.appendingPathComponent(relative).appendingPathComponent("Contents")
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            var plist = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleVersion": "77"]
            plist["CFBundleShortVersionString"] = version
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
        let writerName = "Example Writer"
        let primaryPath = "/Applications/Example Writer.app"
        let otherID = "org.example.other"
        let wrongPath = "/Applications/Wrong.app"
        let appleID = "CoM.ApPlE.Fixture"
        try install(apps, "Native.app", name: "Fixture Native", id: appleID, version: "4")
        try install(user, "Namespace Root.app", name: "Fixture Namespace", id: "com.apple", version: "1")
        let appleOnly = AppDiscovery.read(roots: roots)
        precondition(appleOnly.status == .complete && appleOnly.copies.isEmpty && appleOnly.diagnostics.isEmpty)
        let limitedAppleOnly = AppDiscovery.read(roots: roots, limits: .init(bundles: 1))
        precondition(limitedAppleOnly.status == .partial && limitedAppleOnly.diagnostics == [.bundles])
        let explicitApple = tryDecode(["schema": 1, "targets": [[
            "appName": "Fixture Native", "bundleID": appleID,
            "expectedPath": "/Applications/Native.app", "approvedVersion": "4"
        ]]])
        precondition(appleOnly.choices(targets: [], matching: appleID).isEmpty)
        precondition(appleOnly.choices(targets: explicitApple.targets, matching: appleID).map(\.id) == [appleID])
        let explicitCheck = appleOnly.checks(ids: [appleID], catalog: explicitApple, root: apps)
        precondition(explicitCheck.first?.copies.map(\.status) == [.verifiedMatch("4")])
        let differentCase = tryDecode(["schema": 1, "targets": [[
            "appName": "Fixture Native", "bundleID": appleID.lowercased(),
            "expectedPath": "/Applications/Native.app", "approvedVersion": "4"
        ]]])
        precondition(appleOnly.checks(ids: [appleID.lowercased()], catalog: differentCase, root: apps)
            .first?.rows.first?.status == .unexpectedBundleID)

        try install(apps, "Example Writer.app", name: writerName, id: writerID, version: "2.4")
        try install(apps, "Wrong.app", name: "Actual Different App", id: otherID, version: "8")
        try install(user, "Publisher/Renamed.app", name: "Renamed Editor", id: writerID, version: "2.4")
        try install(user, "Writer Copy.app", name: writerName, id: writerID, version: nil)
        try install(user, "Same Label.app", name: writerName, id: otherID, version: "3")
        try install(apps, "Fruit Writer.app", name: "Apple Orchard", id: "com.appleton.example", version: "1")
        try install(apps, ".Hidden/Hidden.app", name: writerName, id: writerID, version: "1")
        try install(apps, "Example Writer.app/Contents/Helper.app", name: writerName, id: writerID, version: "1")
        try fm.createSymbolicLink(at: apps.appendingPathComponent("Link.app"),
                                  withDestinationURL: apps.appendingPathComponent("Example Writer.app"))
        let broken = apps.appendingPathComponent("Broken.app")
        try fm.createDirectory(at: broken, withIntermediateDirectories: false)

        let fixture = AppDiscovery.read(roots: roots)
        precondition(fixture.status == .partial && fixture.diagnostics == [.metadata] && fixture.copies.count == 6)
        precondition(fixture.copies.contains { $0.bundleID == "com.appleton.example" && $0.name == "Apple Orchard" })
        precondition(fixture.copies.filter { $0.bundleID == writerID }.map(\.path) == [
            primaryPath, "/Fixture/Applications/Publisher/Renamed.app", "/Fixture/Applications/Writer Copy.app"
        ])
        let unavailable = AppDiscovery.read(roots: [.init(url: root.appendingPathComponent("Absent"))])
        precondition(unavailable.status == .unavailable && unavailable.diagnostics == [.root])
        let inaccessible = root.appendingPathComponent("Unreadable")
        try fm.createDirectory(at: inaccessible, withIntermediateDirectories: false, attributes: [.posixPermissions: 0])
        if geteuid() != 0 {
            let denied = AppDiscovery.read(roots: [.init(url: inaccessible)] + roots)
            precondition(denied.status == .partial && denied.diagnostics.contains(.root))
        }
        for (limits, reason) in [(AppDiscovery.Limits(entries: 1), AppInventory.Diagnostic.entries),
                                 (.init(bundles: 1), .bundles), (.init(depth: 0), .depth)] {
            let limited = AppDiscovery.read(roots: roots, limits: limits)
            precondition(limited.status == .partial && limited.diagnostics.contains(reason))
        }
        precondition(AppDiscovery.read(roots: roots, limits: .init(time: .zero)).diagnostics == [.time])
        precondition(AppDiscovery.read(roots: roots, isCancelled: { true }).diagnostics == [.cancelled])

        let exampleCatalogURL = resources.appendingPathComponent("managed-targets.example.json")
        let exampleCatalog = AppTargetCatalog.load(exampleCatalogURL)
        precondition(exampleCatalog.targets.first { $0.bundleID == writerID }?.aliases == ["Atelier Écriture", "Writing Desk"])
        let raw = try Data(contentsOf: exampleCatalogURL)
        var file = try JSONSerialization.jsonObject(with: raw) as! [String: Any]
        var writer = (file["targets"] as! [[String: Any]]).first { $0["bundleID"] as? String == writerID }!
        let absent = ["appName": writerName, "bundleID": writerID, "expectedPath": "/Applications/Missing.app"]
        let wrong = ["appName": writerName, "bundleID": writerID, "expectedPath": wrongPath]
        let similar = ["appName": writerName, "bundleID": otherID, "expectedPath": "/Applications/Other.app",
                       "aliases": ["Writing Desk"]] as [String: Any]
        for invalid: Any in [NSNull(), [" "], ["A\u{200F}B"], [String(repeating: "é", count: 121)],
                             Array(repeating: "A", count: 21), "Writing Desk"] {
            var target = writer
            target["aliases"] = invalid
            file["targets"] = [target]
            precondition(tryDecode(file).configurationError != nil)
        }
        file["targets"] = [writer, absent, wrong, similar]
        file["approvalSnapshot"] = ["population": "example-lab", "maxAgeHours": 24]
        let stamp = ISO8601DateFormatter().date(from: "2026-12-28T09:00:00Z")!
        let snapshot = Data("""
        {"schemaVersion":1,"population":"example-lab","generatedAt":"2026-12-28T09:00:00Z",
         "targets":[{"path":"\(primaryPath)","bundleId":"\(writerID)","approvedVersion":"2.4"}]}
        """.utf8)
        let managed = tryDecode(file, snapshot: snapshot)
        precondition(managed.configurationError == nil)
        precondition(fixture.choices(targets: managed.targets, matching: "Open Atelier Ecriture").map(\.id) == [writerID])
        precondition(fixture.choices(targets: managed.targets, matching: "Writing Desktop").isEmpty)
        precondition(Set(fixture.choices(targets: managed.targets, matching: "Writing Desk").map(\.id)) == [writerID, otherID])
        precondition(fixture.choices(targets: managed.targets, matching: writerID).map(\.id) == [writerID])
        precondition(fixture.choices(targets: [], matching: "Renamed Editor").map(\.id) == [writerID])
        precondition(AppDiscovery.matches(name: "Adobe Photoshop 2026", bundleID: "com.adobe.Photoshop", question: "duplicate Photoshop"))
        precondition(AppDiscovery.matches(name: "Google Chrome", bundleID: "com.google.Chrome", question: "check Chrome"))
        precondition(!AppDiscovery.matches(name: "Google Chrome", bundleID: "com.google.Chrome", question: "Chromebook"))
        let localOnly = fixture.checks(ids: [writerID], catalog: .load(nil), root: apps)[0]
        precondition(localOnly.copies.count == 3 && localOnly.rows.allSatisfy { $0.approvedVersion == nil })
        let groups = fixture.checks(ids: [writerID, otherID], catalog: managed, root: apps, now: stamp)
        let writers = groups.first { $0.id == writerID }!
        let others = groups.first { $0.id == otherID }!
        let selected = writers.copies.first { $0.expectedPath == primaryPath }!
        precondition(writers.copies.count == 3 && writers.rows.count == 5)
        precondition(writers.copies.filter { $0.installedVersion == "2.4" }.count == 2)
        precondition(writers.copies.contains { $0.installedVersion == nil && $0.installedBuild == "77" })
        precondition(writers.rows.contains { $0.status == .notFound })
        precondition(writers.rows.contains { $0.status == .unexpectedBundleID && $0.approvedVersion == nil })
        precondition(others.copies.count == 2 && others.copies.contains { $0.expectedPath == wrongPath && $0.installedVersion == "8" })
        precondition(selected.status == .verifiedMatch("2.4") && writers.copies.filter { $0.approvedVersion != nil }.count == 1)
        let samePhysicalRoot = AppDiscovery.read(roots: roots + [.init(url: apps, displayPath: "/Fixture/Alias")])
        let deduped = samePhysicalRoot.checks(ids: [writerID], catalog: managed, root: apps, now: stamp)[0]
        precondition(deduped.copies.count == 3 && !deduped.copies.contains { $0.expectedPath.hasPrefix("/Fixture/Alias") })
        let stale = stamp.addingTimeInterval(86_401)
        precondition(fixture.checks(ids: [writerID], catalog: managed, root: apps, now: stale)[0].copies
            .allSatisfy { $0.approvedVersion == nil })
        writer["approvedVersion"] = "2.4"
        file["targets"] = [writer, absent, wrong, similar]
        let pinned = tryDecode(file, snapshot: snapshot)
        try install(apps, "Example Writer.app", name: writerName, id: writerID, version: "3")
        let reread = fixture.checks(ids: [writerID], catalog: pinned, root: apps, now: stale)[0]
        precondition(reread.copies.first { $0.expectedPath == primaryPath }?.status == .versionMismatch(installed: "3", approved: "2.4"))
        try fm.removeItem(at: user.appendingPathComponent("Publisher/Renamed.app"))
        let rescanned = AppDiscovery.read(roots: roots)
        precondition(rescanned.checks(ids: [writerID], catalog: pinned, root: apps, now: stale)[0].copies.count == 2)

        let context = SupportRequestContext(search: nil, check: selected, group: writers, scanStatus: fixture.status, now: stamp)
        let draft = supportDraft(context: context, stepsTried: "")
        precondition(draft.contains("Selected copy for review: " + primaryPath) && draft.contains(writerID))
        precondition(draft.contains("2.4") && draft.contains("Build 77") && draft.contains(stamp.ISO8601Format()))
        precondition(draft.contains("At least 3 observed copies") && draft.contains("Snapshot approval"))
        precondition(draft.contains("Install outcome: Unknown") && !draft.contains(otherID) && !draft.contains(wrongPath))
        var drafts = SupportDrafts()
        let version = UUID()
        let target = SupportDrafts.Target(checkPath: primaryPath, bundleID: writerID, copyReview: true)
        drafts.open(target, generated: draft, issue: "Original issue", checkExpiresAt: context.checkExpiresAt, evidenceVersion: version)
        drafts.text += "\nFictional user edit."
        drafts.back()
        drafts.open(target, generated: "Fresh evidence", issue: "New context", evidenceVersion: UUID())
        precondition(drafts.issue == "Original issue")
        precondition(drafts.hasHistoricalEvidence(UUID()) && !drafts.hasHistoricalEvidence(version))
        let handoff = drafts.textForHandoff(at: stale, historical: true)
        precondition(handoff.contains("historical") && handoff.contains("expired") && handoff.hasSuffix(drafts.text))
        print("PASS: Bounded fixture scans, exact identity and approval, JSON-only app actions and aliases, and edited copy review.")
    }

    private static func tryDecode(_ file: [String: Any], snapshot: Data? = nil) -> AppTargetCatalog {
        AppTargetCatalog.decode(try! JSONSerialization.data(withJSONObject: file), snapshot: snapshot)
    }

    private static func kbValidation(_ primary: KnowledgeBase) throws {
        let base: [String: Any] = ["id": "fixture-id", "kbNumber": "KB MAC 001", "question": "Fixture question",
                                   "answer": "Fixture answer"]
        func read(_ articles: [[String: Any]]) throws -> KnowledgeBase? {
            KnowledgeBase.decode(try JSONSerialization.data(withJSONObject: ["schema": 1, "articles": articles]))
        }
        let same = base.merging(["id": "FIXTURE.ID"]) { _, new in new }
        let collision = base.merging(["id": "kb.mac.001"]) { _, new in new }
        let merged = try primary.adding(read([base]))!
        if case .one(let result) = merged.match("kb mac 001") { precondition(result.id == "KB-MAC-001") }
        else { preconditionFailure("Article ID must precede a shared KB number.") }
        let duplicate = try read([base, same])
        let cross = try read([collision])
        precondition(duplicate == nil && primary.adding(cross) == nil)
        let actions: [([String: String], ArticleAction)] = [
            (["type": "checkApp", "bundleID": "org.example.writer"], .checkApp("org.example.writer")),
            (["type": "checkCopies", "bundleID": "org.example.writer"], .checkCopies("org.example.writer")),
            (["type": "chooseApp"], .chooseApp), (["type": "none"], .none)
        ]
        for (form, expected) in actions {
            let decoded = try read([base.merging(["action": form]) { _, new in new }])
            precondition(decoded?.articles.first?.action == expected)
        }
        for invalid: Any in [NSNull(), [], 5, "other", ["type": "launch"],
                             ["type": "checkApp"], ["type": "checkCopies", "bundleID": "invalid/id"],
                             ["type": "chooseApp", "recipient": "secret-example.invalid"],
                             ["type": "checkApp", "bundleID": "org.example.writer", "path": "/tmp/Writer.app"]] {
            let decoded = try read([base.merging(["action": invalid]) { _, new in new }])
            precondition(decoded == nil)
        }
        let tooLong = try read([base.merging(["steps": [String(repeating: "z", count: 1_001)]]) { _, new in new }])
        precondition(tooLong == nil)
    }
}

private final class InventoryTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var elapsed: Duration = .zero

    func now() -> Duration {
        lock.withLock { elapsed }
    }

    func set(_ value: Duration) {
        lock.withLock { elapsed = value }
    }
}

private actor InventoryTestScans {
    private(set) var started = 0
    private var pending: CheckedContinuation<AppInventory, Never>?

    func next() async -> AppInventory {
        started += 1
        return await withCheckedContinuation { pending = $0 }
    }

    func complete(version: String?) {
        let copies = version.map {
            [DiscoveredApp(path: "/Fixture/Applications/Writer.app", name: "Writer", bundleID: "org.example.writer",
                           version: $0, build: "2")]
        } ?? []
        pending!.resume(returning: AppInventory(copies: copies, status: .complete, diagnostics: []))
        pending = nil
    }
}
