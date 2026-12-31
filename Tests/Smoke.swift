import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

@main
struct Smoke {
    @MainActor
    static func main() async throws {
        try approvalParity(URL(fileURLWithPath: CommandLine.arguments[2]))
        #if canImport(ImageIO) && canImport(Darwin)
        try organizationBranding(base: URL(fileURLWithPath: CommandLine.arguments[1]))
        #endif
        try discoveryAndHelp(base: URL(fileURLWithPath: CommandLine.arguments[1]))
        try await inventoryLifecycle()
        await deviceAndNavigation()
        let base = URL(fileURLWithPath: CommandLine.arguments[1])
        try await supportHandoff(base: base)
        let kb = KnowledgeBase.load(base)!
        if let sample = ProcessInfo.processInfo.environment["MYMAC_KB_SAMPLE"] {
            try importedHelp(URL(fileURLWithPath: sample), base: kb)
        }
        func article(_ id: String) -> Article? {
            kb.articles.first { $0.id == id }
        }
        func matches(_ query: String, _ id: String) -> Bool {
            if case .one(let result) = kb.match(query) { return result.id == id }
            return false
        }
        precondition(matches("HOW!!! do I INSTALL Chrome??", "KB-MAC-001"))
        if case .one(let result) = kb.match("How do I install Chrome?") {
            precondition(result.question == "How do I install Chrome?")
        } else {
            fatalError("A direct search should retain the selected knowledge-base question.")
        }
        precondition(matches("How do I install Chorme?", "KB-MAC-001"))
        precondition(matches("My app wont opne", "KB-MAC-002"))
        precondition(matches("duplicate Photoshop", "KB-MAC-003"))
        precondition(matches("I can’t install Chrome", "KB-MAC-006"))
        precondition(matches("Chrome won't install from Self Service", "KB-MAC-006"))
        precondition(matches("Chrome is installed but won’t open", "KB-MAC-002"))
        precondition(matches("How do I install Chrome if it’s not in Self Service?", "KB-MAC-004"))
        if case .clarify(_, let item) = kb.match("I do not want to install Chrome") {
            precondition(item.id == "KB-MAC-001")
        } else {
            fatalError("A negated install request must be clarified, not answered confidently.")
        }
        if case .choices(let suggestions) = kb.match("Chrome") {
            precondition(suggestions.contains { $0.id == "KB-MAC-001" })
            precondition(suggestions.count <= 3)
        } else {
            fatalError("An app-only query should ask the user to choose an intent.")
        }
        precondition(matches("please help me install chrome", "KB-MAC-001"))
        if case .unknown = kb.match("Why does my VPN keep closing?") {} else {
            fatalError("An unmatched query must offer support rather than guessing.")
        }

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }

        func writeApp(path: String, bundleID: String, version: String?) throws {
            let relative = String(path.dropFirst("/Applications/".count))
            let contents = temp.appendingPathComponent(relative).appendingPathComponent("Contents")
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            var plist: [String: String] = ["CFBundleIdentifier": bundleID]
            if let version { plist["CFBundleShortVersionString"] = version }
            let data = try PropertyListSerialization.data(
                fromPropertyList: plist, format: .xml, options: 0
            )
            try data.write(to: contents.appendingPathComponent("Info.plist"))
        }

        let managedPath = "/Applications/Fictional Browser.app"
        let managedConfigURL = temp.appendingPathComponent("managed-targets.json")
        let managedJSON = """
        {
          "schema": 1,
          "targets": [
            {
              "appName": "Fictional Browser",
              "bundleID": "org.example.FictionalBrowser",
              "expectedPath": "\(managedPath)",
              "approvedVersion": "4.2",
              "selfServiceDestination": "bundleID:org.example.FictionalSelfService"
            }
          ],
          "supportChannel": "https://support.example.invalid/help",
          "support": {"mailbox":"pilot@example.invalid", "assignmentGroup":"Example Mac Support"}
        }
        """
        try Data(managedJSON.utf8).write(to: managedConfigURL)
        let catalog = AppTargetCatalog.load(managedConfigURL)
        precondition(catalog.isManaged && catalog.configurationError == nil)
        precondition(catalog.support?.recipient == "pilot@example.invalid")
        precondition(catalog.targets.count == 1 && catalog.targets.first?.appName == "Fictional Browser")

        try writeApp(path: managedPath, bundleID: "org.example.FictionalBrowser", version: "4.2")
        let managedTarget = catalog.targets.first { $0.expectedPath == managedPath }!
        precondition(AppCheck.run([managedTarget], root: temp).first?.status == .verifiedMatch("4.2"))

        let mismatch = AppTarget(appName: "Fictional Browser", bundleID: "org.example.FictionalBrowser",
                                 expectedPath: managedPath, approvedVersion: "4.3", isManaged: true)
        precondition(AppCheck.run([mismatch], root: temp).first?.status ==
                     .versionMismatch(installed: "4.2", approved: "4.3"))

        let missing = AppTarget(appName: "Missing Fixture", bundleID: "org.example.MissingFixture",
                                expectedPath: "/Applications/Missing Fixture.app", approvedVersion: "1.0", isManaged: true)
        precondition(AppCheck.run([missing], root: temp).first?.status == .notFound)

        let wrongBundle = AppTarget(appName: "Wrong Bundle Fixture", bundleID: "org.example.Expected",
                                    expectedPath: managedPath, approvedVersion: nil, isManaged: true)
        precondition(AppCheck.run([wrongBundle], root: temp).first?.status == .unexpectedBundleID)

        let unknownVersion = AppTarget(appName: "Unknown Version Fixture",
                                       bundleID: "org.example.FictionalBrowser",
                                       expectedPath: managedPath, approvedVersion: "4.2", isManaged: true)
        try writeApp(path: managedPath, bundleID: "org.example.FictionalBrowser", version: nil)
        precondition(AppCheck.run([unknownVersion], root: temp).first?.status == .couldNotVerify)
        try writeApp(path: managedPath, bundleID: "org.example.FictionalBrowser", version: "4.2")

        let unapproved = AppTarget(appName: "Personal Fixture", bundleID: "org.example.FictionalBrowser",
                                  expectedPath: managedPath, approvedVersion: nil, isManaged: false)
        precondition(AppCheck.run([unapproved], root: temp).first?.status ==
                     .installedNoApprovedTarget("4.2"))
        let managedWithoutVersion = AppTarget(
            appName: "Managed Fixture", bundleID: "org.example.FictionalBrowser",
            expectedPath: managedPath, approvedVersion: nil, isManaged: true
        )
        precondition(AppCheck.run([managedWithoutVersion], root: temp).first?.status ==
                     .installedNoApprovedVersion("4.2"))
        let personalCatalog = AppTargetCatalog.load(nil)
        precondition(!personalCatalog.isManaged && personalCatalog.configurationError == nil)
        precondition(personalCatalog.targets.contains { $0.appName == "Google Chrome" })

        let version25Path = "/Applications/Fictional Suite 2025.app"
        let version26Path = "/Applications/Fictional Suite 2026.app"
        try writeApp(path: version25Path, bundleID: "org.example.FictionalSuite", version: "25.1")
        try writeApp(path: version26Path, bundleID: "org.example.FictionalSuite", version: "26.2")
        let copies = [
            AppTarget(appName: "Fictional Suite 2025", bundleID: "org.example.FictionalSuite",
                      expectedPath: version25Path, approvedVersion: "25.2", isManaged: true),
            AppTarget(appName: "Fictional Suite 2026", bundleID: "org.example.FictionalSuite",
                      expectedPath: version26Path, approvedVersion: "26.2", isManaged: true)
        ]
        let copyResults = AppCheck.run(copies, root: temp)
        precondition(copyResults.map(\.expectedPath) == [version25Path, version26Path])
        precondition(copyResults.map(\.status) == [
            .versionMismatch(installed: "25.1", approved: "25.2"),
            .verifiedMatch("26.2")
        ])

        let oldQuery = "My Fictional Suite 2025 closes on launch."
        var editableSearchField = oldQuery
        let submitted = SubmittedSearch(question: oldQuery, articleID: "KB-MAC-002")
        let selectedCopy = copyResults[0]
        let context = SupportRequestContext(
            search: submitted,
            appName: selectedCopy.appName,
            evidence: ["\(selectedCopy.appName) at \(selectedCopy.expectedPath): \(selectedCopy.detail)"],
            installOutcome: selectedCopy.detail,
            reviewCopy: "\(selectedCopy.appName), \(selectedCopy.expectedPath), version \(selectedCopy.installedVersion ?? "unknown")"
        )
        editableSearchField = "Unrelated edited query must not replace the submitted issue."
        let assignmentGroup = "Example Mac Support"
        let draft = supportDraft(context: context, stepsTried: "Restarted the fictional app.", assignmentGroup: assignmentGroup)
        precondition(draft.contains(oldQuery) && !draft.contains(editableSearchField))
        precondition(draft.contains("Restarted the fictional app."))
        precondition(draft.contains(version25Path) && !draft.contains(version26Path))
        precondition(draft.contains(assignmentGroup))
        precondition(!draft.contains("serial") && !draft.contains("username") &&
                     !draft.localizedCaseInsensitiveContains("installer log") &&
                     !draft.localizedCaseInsensitiveContains("email"))
        precondition(!draft.contains("Device status"))

        let removalDraft = supportDraft(
            context: context,
            stepsTried: "Compared the listed copies."
        )
        precondition(removalDraft.contains("Selected copy for review: Fictional Suite 2025"))
        precondition(removalDraft.contains("review"))

        var drafts = SupportDrafts()
        let firstCopy = SupportDrafts.Target(checkPath: version25Path)
        let secondCopy = SupportDrafts.Target(checkPath: version26Path)
        drafts.open(firstCopy, generated: removalDraft)
        drafts.text = "My edited removal request"
        drafts.back()
        precondition(!drafts.isOpen)
        drafts.open(secondCopy, generated: "Second copy request")
        precondition(drafts.text == "Second copy request")
        drafts.back()
        drafts.open(secondCopy, generated: "Updated second copy request")
        precondition(drafts.text == "Updated second copy request")
        drafts.back()
        drafts.open(firstCopy, generated: "Updated first copy request")
        precondition(drafts.text == "My edited removal request")

        let storage = DeviceStatus.storageCard(free: 41_810_000_000, available: 60_390_000_000, total: 245_050_000_000)
        let storageFormatter = ByteCountFormatter()
        storageFormatter.countStyle = .file
        precondition(storage.value == "\(storageFormatter.string(fromByteCount: 60_390_000_000)) available")
        precondition(storage.detail.contains("\(storageFormatter.string(fromByteCount: 41_810_000_000)) free now"))
        precondition(storage.fraction == 60_390_000_000.0 / 245_050_000_000.0)
        for unavailableEstimate: Int64? in [nil, 0] {
            let fallback = DeviceStatus.storageCard(free: 41_810_000_000, available: unavailableEstimate, total: 245_050_000_000)
            precondition(fallback.value == "\(storageFormatter.string(fromByteCount: 41_810_000_000)) free")
            precondition(fallback.fraction == 41_810_000_000.0 / 245_050_000_000.0)
        }

        precondition(DeviceStatus.battery("Now drawing from 'AC Power'\n 86%; charged") == "86% · AC power")
        precondition(DeviceStatus.battery("No batteries") == "No battery reported")
        precondition(DeviceStatus.batteryPercent("86% · AC power") == 86)
        precondition(DeviceStatus.batteryPercent("No battery reported") == nil && DeviceStatus.batteryPercent("105%") == nil)
        precondition(DeviceStatus.isLowBattery("17% · Battery power"))
        precondition(DeviceStatus.isLowBattery("20% · Battery power"))
        precondition(!DeviceStatus.isLowBattery("21% · Battery power"))
        precondition(!DeviceStatus.isLowBattery("17% · AC power"))
        precondition(DeviceStatus.batteryPowerState("17% · Battery power") == "Low battery · On battery")
        precondition(DeviceStatus.batteryPowerState("21% · Battery power") == "On battery")
        let dischargingOnAC = DeviceStatus.battery("Now drawing from 'AC Power'\n -InternalBattery-0\t10%; discharging; 0:29 remaining present: true")
        precondition(DeviceStatus.isLowBattery(dischargingOnAC))
        precondition(DeviceStatus.batteryPowerState(dischargingOnAC) == "Low battery · Discharging on AC power")
        precondition(!DeviceStatus.isLowBattery(DeviceStatus.battery("Now drawing from 'AC Power'\n 10%; not charging")))
        precondition(DeviceStatus.vault("FileVault is Off.\nDeferred enablement appears to be active.") == "Enablement deferred")
        precondition(DeviceStatus.vault(nil) == "Not verified")

        let ticket = supportDraft(
            context: SupportRequestContext(search: nil, appName: "Fictional Browser",
                                           evidence: [], installOutcome: "Not checked in this session.",
                                           reviewCopy: nil),
            stepsTried: "",
            assignmentGroup: assignmentGroup
        )
        precondition(ticket.contains("Issue or question: Fictional Browser"))
        precondition(ticket.contains("Steps reported tried: Not reported."))
        precondition(ticket.components(separatedBy: "Assignment group: \(assignmentGroup)").count == 2)

        let emptyContext = SupportRequestContext(search: nil, appName: nil, evidence: [],
                                                 installOutcome: "Not checked in this session.", reviewCopy: nil)
        let publicDraft = supportDraft(context: emptyContext, stepsTried: "")
        precondition(publicDraft == """
        Issue or question: Not provided
        Steps reported tried: Not reported.
        Install outcome: Not checked in this session.
        """)
        precondition(supportDraft(context: emptyContext, stepsTried: "", assignmentGroup: assignmentGroup)
                     == publicDraft + "\nAssignment group: " + assignmentGroup)

        let support = SupportContact(mailbox: "pilot+qa@example.invalid", assignmentGroup: assignmentGroup, subject: nil)
        let edited = "Café + résumé & ? # %\nSecond line\n"
        let compose = support.composeURL(issue: "Écran\nne s’ouvre pas", body: edited)!
        let fields = URLComponents(url: compose, resolvingAgainstBaseURL: false)!
        precondition(fields.scheme == "mailto" && fields.path == "pilot+qa@example.invalid")
        precondition(fields.queryItems == [
            URLQueryItem(name: "subject", value: "My Mac: Écran ne s’ouvre pas"),
            URLQueryItem(name: "body", value: edited)
        ])
        precondition(compose.absoluteString.contains("%2B") && !compose.absoluteString.contains("Café"))
        precondition(support.composeURL(issue: nil, body: String(repeating: "é", count: 8_200)) == nil)
        for mailbox: String? in [nil, "", "x@example.invalid?bcc=other@example.invalid", "x..y@example.invalid", "x@example.invalid\n"] {
            precondition(SupportContact(mailbox: mailbox, assignmentGroup: nil, subject: nil).composeURL(issue: nil, body: edited) == nil)
        }
        let preset = SupportContact(mailbox: "pilot@example.invalid", assignmentGroup: nil, subject: "Approved test subject")
        precondition(URLComponents(url: preset.composeURL(issue: "Other", body: edited)!,
                                   resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "Approved test subject")

        let privateKB = temp.appendingPathComponent("fixture-kb.json")
        let kbFixture = """
        {"schema":1,"articles":[
          {"id":"fixture-one","kbNumber":"TEST-1027","question":"My fictional app is frozen",
           "answer":"Fictional frozen state instructions.","aliases":["fictional app frozen after launch"]},
          {"id":"fixture-two","kbNumber":"TEST-1027","question":"The fictional app audio is muted",
           "answer":"Fictional muted state instructions.","aliases":["fictional app no sound"]},
          {"id":"fixture-three","kbNumber":"TEST-1027","question":"The fictional app window is blank","answer":"Fictional blank state instructions."},
          {"id":"fixture-four","kbNumber":"TEST-1027","question":"The fictional app print view is blank","answer":"Fictional print state instructions."}
        ]}
        """
        try Data(kbFixture.utf8).write(to: privateKB)
        let combined = KnowledgeBase.bundled(URL(fileURLWithPath: CommandLine.arguments[1]), addition: privateKB)!
        if case .choices(let references) = combined.match("test 1027") {
            precondition(references.count == 4 && references.allSatisfy { $0.kbNumber == "TEST-1027" })
        } else {
            fatalError("All issues under one KB number must be shown.")
        }
        if case .one(let entry) = combined.match("fictional app no sound") {
            precondition(entry.id == "fixture-two" && entry.answer == "Fictional muted state instructions." && entry.action == .none)
        } else {
            fatalError("Alternate phrasing must find the right issue within a shared KB number.")
        }
        if case .unknown = combined.match("Why is the moon purple?") {} else { fatalError("Unknown fixture query") }
        try Data(kbFixture.replacingOccurrences(of: "Fictional muted state instructions.", with: " ").utf8).write(to: privateKB)
        precondition(KnowledgeBase.load(privateKB) == nil)
        precondition(KnowledgeBase.bundled(URL(fileURLWithPath: CommandLine.arguments[1]), addition: privateKB)?.articles.count == kb.articles.count)
        try Data(kbFixture.replacingOccurrences(of: "fixture-two", with: "fixture-one").utf8).write(to: privateKB)
        precondition(KnowledgeBase.load(privateKB) == nil)

        precondition(AppTargetCatalog.load(nil, managed: true).targets.isEmpty)
        for invalidID in [".org.example", "org.example.", "org..example", "org.example!", "org.example\n"] {
            let config = ["schema": 1, "targets": [["appName": "Fixture", "bundleID": invalidID, "expectedPath": managedPath]]] as [String: Any]
            try JSONSerialization.data(withJSONObject: config).write(to: managedConfigURL)
            precondition(AppTargetCatalog.load(managedConfigURL).configurationError != nil)
        }
        for invalidPath in ["/Applications//Fixture.app", "/Applications/../Fixture.app", "/Applications/.app", "/Other/Fixture.app"] {
            precondition(AppCheck.pathComponents(invalidPath) == nil)
        }
        let sevenTargets = ["Chrome", "Edge", "Acrobat", "Bridge", "Illustrator", "InDesign", "Photoshop"].map { name in
            ["appName": "Fictional \(name)", "bundleID": "org.example.\(name)",
             "expectedPath": "/Applications/Fictional \(name).app"]
        }
        let staged = ["schema": 1, "targets": sevenTargets, "support": ["mailbox": "invalid"]] as [String: Any]
        try JSONSerialization.data(withJSONObject: staged).write(to: managedConfigURL)
        let stagedCatalog = AppTargetCatalog.load(managedConfigURL)
        precondition(stagedCatalog.targets.count == 7 && stagedCatalog.support?.recipient == nil)
        precondition(stagedCatalog.configurationError == nil)

        let nestedWebex = "/Applications/Cisco/Webex.app"
        try writeApp(path: nestedWebex, bundleID: "org.example.webex", version: "42.7")
        try writeApp(path: "/Applications/Cisco/Webex.app/Contents/Helpers/Helper.app",
                     bundleID: "org.example.helper", version: "1")
        let aliasURL = temp.appendingPathComponent("Alias.app")
        try fm.createSymbolicLink(at: aliasURL, withDestinationURL: temp.appendingPathComponent("Cisco/Webex.app"))
        let discovered = AppDiscovery.read(roots: [.init(url: temp)]).copies
        guard let webex = discovered.first(where: { $0.bundleID == "org.example.webex" }) else {
            fatalError("Publisher subfolders must be indexed")
        }
        precondition(webex.version == "42.7" && webex.observation.status == .installedNoApprovedTarget("42.7"))
        precondition(discovered.filter { $0.bundleID == "org.example.webex" }.count == 1)
        precondition(!discovered.contains { $0.bundleID == "org.example.helper" })
        precondition(AppDiscovery.matches(name: webex.name, bundleID: webex.bundleID, question: "Cisco Webex won't launch"))
        precondition(!AppDiscovery.matches(name: webex.name, bundleID: webex.bundleID, question: "Webexology"))
        precondition(AppDiscovery.product(in: "Cisco Webex version") == "Webex")

        let webexKB = """
        {"schema":1,"articles":[{"id":"test-webex","kbNumber":"TEST-WEBEX-1","question":"Webex won't launch",
         "aliases":["Cisco Webex won't launch"],"answer":"Fictional Webex fixture instructions."}]}
        """
        try Data(webexKB.utf8).write(to: privateKB)
        guard case .one(let matchingKB) = KnowledgeBase.load(privateKB)?.match("Cisco Webex won't launch") else {
            fatalError("The independent KB lookup must find the Webex fixture")
        }
        precondition(matchingKB.kbNumber == "TEST-WEBEX-1")
        let emptyIndexURL = temp.appendingPathComponent("empty", isDirectory: true)
        try fm.createDirectory(at: emptyIndexURL, withIntermediateDirectories: false)
        precondition(AppDiscovery.read(roots: [.init(url: emptyIndexURL)]).copies.isEmpty)
        guard case .one = KnowledgeBase.load(privateKB)?.match("TEST-WEBEX-1") else {
            fatalError("No local copy must leave exact KB lookup usable")
        }

        let localWebex = AppTarget(appName: "Webex", bundleID: "org.example.webex", expectedPath: nestedWebex,
                                  approvedVersion: nil, isManaged: true)
        let stamp = ISO8601DateFormatter().date(from: "2026-12-17T08:00:00Z")!
        let snapshotURL = temp.appendingPathComponent("snapshot.json")
        let snapshot = """
        {"schemaVersion":1,"population":"fixture-tahoe","generatedAt":"2026-12-17T08:00:00Z",
         "targets":[{"path":"\(nestedWebex)","bundleId":"org.example.webex","approvedVersion":"42.7"}]}
        """
        try Data(snapshot.utf8).write(to: snapshotURL)
        let policy = VersionApprovals.Policy(population: "fixture-tahoe", maxAgeHours: 24)
        let versions = VersionApprovals.load(snapshotURL, policy: policy)
        try writeApp(path: nestedWebex, bundleID: localWebex.bundleID, version: "42.7.0")
        precondition(AppCheck.run([localWebex], root: temp, approvals: versions, now: stamp)[0].status
                     == .versionMismatch(installed: "42.7.0", approved: "42.7"))
        try writeApp(path: nestedWebex, bundleID: localWebex.bundleID, version: "42.7")
        precondition(AppCheck.run([localWebex], root: temp, approvals: versions, now: stamp).first?.status == .verifiedMatch("42.7"))
        precondition(AppCheck.run([localWebex], root: temp, approvals: versions, now: stamp).first?.approvalDate == stamp)
        let extraCopy = AppTarget(appName: "Webex", bundleID: "org.example.webex", expectedPath: "/Applications/Webex.app",
                                  approvedVersion: nil, isManaged: true)
        try writeApp(path: extraCopy.expectedPath, bundleID: extraCopy.bundleID, version: "42.7")
        precondition(AppCheck.run([extraCopy], root: temp, approvals: versions, now: stamp).first?.status == .installedNoApprovedVersion("42.7"))
        let stale = stamp.addingTimeInterval(86_401)
        precondition(versions.notice(now: stale)?.contains("outdated") == true)
        precondition(AppCheck.run([localWebex], root: temp, approvals: versions, now: stale).first?.status == .installedNoApprovedVersion("42.7"))
        let boundary = stamp.addingTimeInterval(86_400)
        let row = AppCheck.run([localWebex], root: temp, approvals: versions, now: boundary)[0]
        precondition(row.status(at: boundary) == .verifiedMatch("42.7") && row.approvalExpiresAt == boundary)
        let after = boundary.addingTimeInterval(0.001)
        precondition(row.observedAt == boundary && row.status(at: after) == .installedNoApprovedVersion("42.7"))
        precondition(row.supportEvidence(at: after).contains("outdated") && !row.supportEvidence(at: after).contains("matched"))
        var expiredDraft = SupportDrafts()
        expiredDraft.open(.init(checkPath: nestedWebex, bundleID: localWebex.bundleID),
                          generated: row.supportEvidence(at: boundary), checkExpiresAt: row.approvalExpiresAt)
        expiredDraft.text += "\nEdited by the user."
        let editedEvidence = expiredDraft.text
        precondition(expiredDraft.textForHandoff(at: boundary) == editedEvidence)
        precondition(expiredDraft.textForHandoff(at: after).contains("historical") && expiredDraft.text == editedEvidence)
        expiredDraft.back()
        expiredDraft.open(.init(checkPath: nestedWebex, bundleID: localWebex.bundleID), generated: "New evidence")
        precondition(expiredDraft.hasExpiredCheck(at: after) && expiredDraft.text == editedEvidence)
        let staticTarget = AppTarget(appName: "Webex", bundleID: "org.example.webex", expectedPath: nestedWebex,
                                     approvedVersion: "42.8", isManaged: true)
        precondition(AppCheck.run([staticTarget], root: temp, approvals: versions, now: stamp).first?.status
                     == .versionMismatch(installed: "42.7", approved: "42.8"))
        let direct = AppCheck.run([staticTarget], root: temp, approvals: versions, now: after)[0]
        precondition(direct.status(at: after) == .versionMismatch(installed: "42.7", approved: "42.8")
                     && direct.approvalExpiresAt == nil)
        precondition(VersionApprovals.load(snapshotURL, policy: .init(population: "other", maxAgeHours: 24)).notice(now: stamp) != nil)
        precondition(VersionApprovals.load(nil, policy: policy).notice(now: stamp) != nil)

        let brokenConfigURL = temp.appendingPathComponent("broken-managed-targets.json")
        try Data("{}".utf8).write(to: brokenConfigURL)
        let brokenCatalog = AppTargetCatalog.load(brokenConfigURL)
        precondition(brokenCatalog.isManaged && brokenCatalog.targets.isEmpty)
        precondition(brokenCatalog.configurationError != nil)

        try await runtimeConfiguration(base: URL(fileURLWithPath: CommandLine.arguments[1]), apps: temp,
                                 directPath: version26Path, snapshotPath: version25Path, browserPath: managedPath)

        print("PASS: typo, punctuation, ambiguous intent, negated install, and unknown search handling.")
        print("PASS: managed and personal target modes, match/mismatch/missing/unknown checks, and side-by-side copies.")
        print("PASS: submitted-search context, exact-copy drafts, draft edit retention, and manual support handoff.")
        print("PASS: legacy config, catalog validation, KB number lookup and fallback, and Outlook draft encoding.")
        print("PASS: visible refresh schedule, discovery and Webex KB lookup, and scoped snapshot approval.")
        print("PASS: storage estimates and fallback, and local battery and FileVault output parsing.")
    }

    @MainActor
    private static func runtimeConfiguration(base: URL, apps: URL, directPath: String,
                                             snapshotPath: String, browserPath: String) async throws {
        let fm = FileManager.default
        let root = apps.appendingPathComponent("runtime-root", isDirectory: true)
        let parent = root.appendingPathComponent("Library/Application Support", isDirectory: true)
        let directory = parent.appendingPathComponent("MyMac", isDirectory: true)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let reader = RuntimeConfigurationReader(owner: getuid())
        let suiteID = "org.example.FictionalSuite"
        let catalogA = """
        {"schema":1,"targets":[
          {"appName":"Example Suite","bundleID":"\(suiteID)","expectedPath":"\(directPath)","approvedVersion":"26.2"},
          {"appName":"Example Suite","bundleID":"\(suiteID)","expectedPath":"\(snapshotPath)"}],
         "support":{"mailbox":"a@example.invalid"},"approvalSnapshot":{"population":"lab-a","maxAgeHours":24}}
        """
        let catalogB = """
        {"schema":1,"targets":[{"appName":"Example Browser","bundleID":"org.example.FictionalBrowser",
          "expectedPath":"\(browserPath)","approvedVersion":"4.2"}],"support":{"mailbox":"b@example.invalid"}}
        """
        func articleJSON(_ id: String) -> String {
            """
            {"id":"\(id)","question":"Example setup help for \(id)","answer":"Fictional instructions."}
            """
        }
        func knowledge(_ id: String) -> String { "{\"schema\":1,\"articles\":[\(articleJSON(id))]}" }
        let now = ISO8601DateFormatter().date(from: "2026-12-28T12:00:00Z")!
        let snapshot = """
        {"schemaVersion":1,"population":"lab-a","generatedAt":"2026-12-28T11:00:00Z","targets":[
          {"path":"\(directPath)","bundleId":"\(suiteID)","approvedVersion":"90.0"},
          {"path":"\(snapshotPath)","bundleId":"\(suiteID)","approvedVersion":"25.1"}]}
        """
        let legacy = RuntimeInputs(catalog: .bytes(Data(catalogA.utf8)), knowledgeBase: .bytes(Data(knowledge("legacy-only").utf8)),
                                   snapshot: .bytes(Data(snapshot.utf8)))
        func resolve(useLegacy: Bool = true, owner: uid_t = getuid()) -> RuntimeConfiguration {
            RuntimeConfiguration.load(root: root, reader: .init(owner: owner), base: base) { useLegacy ? legacy : nil }
        }
        func write(_ content: String, to file: RuntimeFile) throws {
            let url = directory.appendingPathComponent(file.rawValue)
            try Data(content.utf8).write(to: url, options: .atomic)
            precondition(chmod(url.path, 0o644) == 0)
        }
        func hasArticle(_ id: String, in configuration: RuntimeConfiguration) -> Bool {
            configuration.knowledgeBase?.articles.contains { $0.id == id } == true
        }
        func check(_ configuration: RuntimeConfiguration) -> [AppObservation] {
            AppCheck.run(configuration.catalog.targets, root: apps, approvals: configuration.catalog.approvals, now: now)
        }
        func isCopyOnly(_ configuration: RuntimeConfiguration, mode: RuntimeConfiguration.Mode) {
            precondition(configuration.mode == mode && !configuration.catalog.isManaged)
            precondition(configuration.catalog.support == nil && configuration.catalog.approvals == nil)
            precondition(configuration.catalog.targets.allSatisfy { !$0.isManaged && $0.approvedVersion == nil })
            precondition(configuration.knowledgeBase?.articles.count == KnowledgeBase.load(base)?.articles.count)
        }

        isCopyOnly(resolve(useLegacy: false), mode: .personal)
        precondition(resolve().mode == .legacy && hasArticle("legacy-only", in: resolve()))
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
        isCopyOnly(resolve(), mode: .error)
        try write(catalogA, to: .catalog)
        let catalogOnly = resolve()
        precondition(catalogOnly.mode == .managed && catalogOnly.catalog.support?.recipient == "a@example.invalid")
        precondition(!hasArticle("legacy-only", in: catalogOnly) && catalogOnly.catalog.approvals?.notice(now: now) != nil)
        precondition(check(catalogOnly).map(\.status) == [.verifiedMatch("26.2"), .installedNoApprovedVersion("25.1")])

        try write(knowledge("lab-a-help"), to: .knowledgeBase)
        try write(snapshot, to: .snapshot)
        let orgA = resolve()
        precondition(hasArticle("lab-a-help", in: orgA) && !hasArticle("legacy-only", in: orgA))
        precondition(check(orgA).map(\.status) == [.verifiedMatch("26.2"), .verifiedMatch("25.1")])
        precondition(check(orgA)[0].approvalDate == nil && check(orgA)[1].approvalDate != nil)
        let wrongID = AppTarget(appName: "Wrong ID", bundleID: "org.example.Other", expectedPath: snapshotPath,
                                approvedVersion: nil, isManaged: true)
        let wrongPath = AppTarget(appName: "Wrong Path", bundleID: suiteID, expectedPath: browserPath,
                                  approvedVersion: nil, isManaged: true)
        precondition(orgA.catalog.approvals?.resolve(for: wrongID, now: now).reason == .missingTarget)
        precondition(orgA.catalog.approvals?.resolve(for: wrongPath, now: now).reason == .missingTarget)
        try write(catalogA.replacingOccurrences(of: suiteID, with: wrongID.bundleID), to: .catalog)
        try write(snapshot.replacingOccurrences(of: suiteID, with: wrongID.bundleID), to: .snapshot)
        precondition(check(resolve()).allSatisfy { $0.status == .unexpectedBundleID && $0.approvedVersion == nil && $0.approvalDate == nil })
        try write(catalogA, to: .catalog)
        for badSnapshot in [snapshot.replacingOccurrences(of: "lab-a", with: "lab-b"),
                            snapshot.replacingOccurrences(of: "T11:00", with: "T13:00"),
                            snapshot.replacingOccurrences(of: "2026-12-28", with: "2026-12-01"),
                            String(repeating: " ", count: RuntimeFile.snapshot.limit + 1)] {
            try write(badSnapshot, to: .snapshot)
            let stale = resolve()
            precondition(stale.mode == .managed && stale.notices(now: now).contains { $0.contains("snapshot") })
            precondition(check(stale).map(\.status) == [.verifiedMatch("26.2"), .installedNoApprovedVersion("25.1")])
        }
        try write(snapshot, to: .snapshot)
        for badPolicy in [catalogA.replacingOccurrences(of: "\"maxAgeHours\":24", with: "\"maxAgeHours\":0"),
                          catalogA.replacingOccurrences(of: "\"maxAgeHours\":24", with: "\"maxAgeHours\":\"invalid\"")] {
            try write(badPolicy, to: .catalog)
            precondition(check(resolve()).map(\.status) == [.verifiedMatch("26.2"), .installedNoApprovedVersion("25.1")])
        }
        try write(catalogA, to: .catalog)
        let duplicate = articleJSON("duplicate")
        let badAction = articleJSON("unsafe-action").dropLast() + ",\"action\":{\"type\":\"chooseApp\",\"bundleID\":\"org.example.writer\"}}"
        for badKB in ["{", knowledge("kb.mac 001"), "{\"schema\":1,\"articles\":[\(duplicate),\(duplicate)]}",
                      "{\"schema\":1,\"articles\":[\(badAction)]}",
                      String(repeating: " ", count: RuntimeFile.knowledgeBase.limit + 1)] {
            try write(badKB, to: .knowledgeBase)
            let fallback = resolve()
            precondition(fallback.mode == .managed && fallback.notices(now: now).contains { $0.contains("built-in help") })
            precondition(fallback.knowledgeBase?.articles.count == KnowledgeBase.load(base)?.articles.count)
            precondition(fallback.catalog.support?.recipient == "a@example.invalid" && !fallback.catalog.targets.isEmpty)
        }

        // Publish the entire fictional org set, with no inherited snapshot.
        try fm.removeItem(at: directory.appendingPathComponent(RuntimeFile.snapshot.rawValue))
        try write(catalogB, to: .catalog)
        try write(knowledge("lab-b-help"), to: .knowledgeBase)
        let orgB = resolve()
        precondition(orgB.catalog.support?.recipient == "b@example.invalid" && orgB.catalog.approvals == nil)
        precondition(hasArticle("lab-b-help", in: orgB) && !hasArticle("lab-a-help", in: orgB))
        precondition(check(orgB).map(\.status) == [.verifiedMatch("4.2")])
        try write(catalogB.replacingOccurrences(of: "b@example.invalid", with: "invalid"), to: .catalog)
        let invalidMailbox = resolve()
        precondition(invalidMailbox.mode == .managed && invalidMailbox.catalog.support?.recipient == nil)
        precondition(invalidMailbox.catalog.support?.composeURL(issue: nil, body: "Copy me") == nil)

        let catalogURL = directory.appendingPathComponent(RuntimeFile.catalog.rawValue)
        for badCatalog in ["{", "{\"schema\":1}",
                           catalogA.replacingOccurrences(of: snapshotPath, with: directPath),
                           catalogB + String(repeating: " ", count: RuntimeFile.catalog.limit), ""] {
            try write(badCatalog, to: .catalog)
            isCopyOnly(resolve(), mode: .error)
        }
        try write(catalogB, to: .catalog)
        isCopyOnly(resolve(owner: getuid() == 0 ? 1 : 0), mode: .error)
        for mode in [0o664, 0o646, 0o600] as [mode_t] {
            precondition(chmod(catalogURL.path, mode) == 0)
            isCopyOnly(resolve(), mode: .error)
        }
        precondition(chmod(catalogURL.path, 0o644) == 0 && chmod(parent.path, 0o775) == 0)
        isCopyOnly(resolve(), mode: .error)
        precondition(chmod(parent.path, 0o755) == 0)
        #if canImport(Darwin)
        let acl = Process()
        acl.executableURL = URL(fileURLWithPath: "/bin/chmod")
        acl.arguments = ["+a", "everyone allow write", catalogURL.path]
        try acl.run()
        acl.waitUntilExit()
        precondition(acl.terminationStatus == 0)
        isCopyOnly(resolve(), mode: .error)
        #endif
        try fm.removeItem(at: catalogURL)
        precondition(mkfifo(catalogURL.path, 0o644) == 0)
        isCopyOnly(resolve(), mode: .error)
        try fm.removeItem(at: catalogURL)
        try fm.createSymbolicLink(at: catalogURL, withDestinationURL: apps.appendingPathComponent("missing-catalog.json"))
        isCopyOnly(resolve(), mode: .error)
        try fm.removeItem(at: directory)
        try fm.createSymbolicLink(at: directory, withDestinationURL: parent.appendingPathComponent("missing-org"))
        isCopyOnly(resolve(), mode: .error)
        try fm.removeItem(at: directory)
        let removed = resolve(useLegacy: false)
        isCopyOnly(removed, mode: .personal)
        let absent = try reader.read(root: root)
        precondition(absent == nil)
        precondition(resolve().mode == .legacy)
        precondition(AppDiscovery.read(roots: [.init(url: apps)]).copies.contains { $0.path.hasSuffix("Fictional Browser.app") })

        let state = RuntimeConfigurationState()
        let first = state.beginReload()
        state.finishReload(orgA, generation: first)
        let revisionA = state.revision
        var draft = SupportDrafts()
        let target = SupportDrafts.Target(checkPath: snapshotPath)
        draft.open(target, generated: "Generated check evidence", routingRevision: revisionA, checkGeneration: first)
        draft.text = "My edited fictional summary"
        precondition(draft.routingIsCurrent(revisionA) && state.acceptsResults(from: first))
        let (resumeCheck, continuation) = AsyncStream<Void>.makeStream()
        let pending = Task.detached {
            for await _ in resumeCheck { break }
            return AppCheck.run(orgA.catalog.targets, root: apps, approvals: orgA.catalog.approvals, now: now)
        }
        let obsolete = state.beginReload()
        let second = state.beginReload()
        precondition(!state.acceptsResults(from: first) && !state.acceptsResults(from: second))
        state.finishReload(orgA, generation: obsolete)
        precondition(state.loading && state.revision == revisionA)
        state.finishReload(orgB, generation: second)
        continuation.yield(())
        continuation.finish()
        let oldResults = await pending.value
        precondition(oldResults[1].status == .verifiedMatch("25.1") && !state.acceptsResults(from: first))
        precondition(!state.loading && state.configuration?.catalog.support?.recipient == "b@example.invalid")
        precondition(!state.acceptsResults(from: first) && state.acceptsResults(from: second))
        precondition(!draft.routingIsCurrent(state.revision) && draft.hasStaleCheck(second))
        precondition(draft.text == "My edited fictional summary")
        draft.back()
        draft.open(target, generated: "A new draft", routingRevision: state.revision, checkGeneration: second)
        precondition(!draft.routingIsCurrent(state.revision) && draft.text == "My edited fictional summary")
        draft.confirmRouting(state.revision)
        precondition(draft.routingIsCurrent(state.revision))
        let revisionB = state.revision
        state.finishReload(orgB, generation: state.beginReload())
        precondition(state.revision == revisionB && draft.routingIsCurrent(state.revision))
        state.finishReload(removed, generation: state.beginReload())
        precondition(state.configuration?.mode == .personal && !draft.routingIsCurrent(state.revision))
        precondition(draft.text == "My edited fictional summary")

        print("PASS: runtime trust, isolated org configuration, approval freshness, precedence, and reload-safe edited drafts.")
    }

    private static func approvalParity(_ url: URL) throws {
        struct Cases: Decodable {
            struct Case: Decodable {
                let name: String
                let expected: String
                let snapshot: String?
                let policy: String?
                let now: String?
                let lookupPath: String?
                let lookupBundle: String?
                let version: String?
                let padTo: Int?
            }
            let policy: String
            let now: String
            let cases: [Case]
        }
        let fixtures = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
        precondition(VersionApprovals.timestamp("0001-01-01T00:00:00Z")?.timeIntervalSince1970 == -62_135_596_800)
        for row in fixtures.cases {
            let now = VersionApprovals.timestamp(row.now ?? fixtures.now)!
            var snapshot = row.snapshot.map { Data($0.utf8) }
            if let length = row.padTo, let size = snapshot?.count {
                snapshot?.append(Data(repeating: 32, count: length - size))
            }
            let catalogData = Data("""
            {"schema":1,"targets":[],"approvalSnapshot":\(row.policy ?? fixtures.policy)}
            """.utf8)
            let target = AppTarget(appName: "Example Browser", bundleID: row.lookupBundle ?? "org.example.browser",
                                   expectedPath: row.lookupPath ?? "/Applications/Example Browser.app",
                                   approvedVersion: nil, isManaged: true)
            let catalog = AppTargetCatalog.decode(catalogData, snapshot: snapshot)
            precondition(catalog.configurationError == nil, row.name)
            switch catalog.approvals?.resolve(for: target, now: now) ?? .unavailable(.noPolicy) {
            case .valid(let approval):
                precondition(row.expected == "valid" && approval.version == (row.version ?? "10.2"), row.name)
            case .unavailable(let reason):
                precondition(row.expected == reason.rawValue, "\(row.name): \(reason.rawValue)")
            }
        }
        print("PASS: \(fixtures.cases.count) shared Swift approval contract cases.")
    }
}
