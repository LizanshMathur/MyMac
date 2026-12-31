import Foundation

extension Smoke {
    @MainActor
    static func deviceAndNavigation() async {
        #if canImport(SwiftUI)
        presentationLayout()
        #endif
        deviceReadingState()
        draftNavigation()
        await deviceController()
    }

    #if canImport(SwiftUI)
    @MainActor
    private static func presentationLayout() {
        precondition(PanelAppearance.system.toggled(system: .light) == .dark)
        precondition(PanelAppearance.system.toggled(system: .dark) == .light)
        precondition(PanelAppearance.light.toggled(system: .dark) == .dark)
        precondition(PanelAppearance.dark.toggled(system: .light) == .light)
        precondition(PanelAppearance.system.colorScheme == nil)
        let readings = deviceCards(unavailable: ["Storage"], desktop: true).map {
            DeviceReading(card: $0, checkedAt: Date(timeIntervalSince1970: 0), stale: $0.title == "Uptime")
        }
        let pairs = [["Battery", "Storage"], ["macOS", "FileVault"],
                     ["Network path", "Uptime"], ["Memory", "Hardware"]]
        let normal = DeviceView.readingRows(readings, twoColumns: true)
        precondition(normal.map { $0.map(\.id) } == pairs)
        precondition(normal[0][0].card.quality == .notApplicable && normal[0][1].card.quality == .unavailable)
        precondition(normal[2][1].stale)
        precondition(DeviceView.readingRows(readings, twoColumns: false).map { $0.map(\.id) }
                     == pairs.flatMap { $0 }.map { [$0] })
        print("PASS: Appearance toggles from System, Light and Dark, and device rows preserve all reading states.")
    }
    #endif

    private static func deviceCards(version: String = "1", unavailable: Set<String> = [],
                                    desktop: Bool = false) -> [DeviceCard] {
        DeviceRefreshState.titles.map { title in
            if unavailable.contains(title) {
                return DeviceCard(title: title, value: "Unavailable", detail: "Fixture", quality: .unavailable)
            }
            if title == "Battery", desktop {
                return DeviceCard(title: title, value: "No battery reported", detail: "Fixture", quality: .notApplicable)
            }
            return DeviceCard(title: title, value: version, detail: "Fixture")
        }
    }

    private static func deviceReadingState() {
        let firstTime = Date(timeIntervalSince1970: 1_800_000_000)
        let later = firstTime.addingTimeInterval(600)
        var state = DeviceRefreshState()
        precondition(state.start(at: firstTime, uptime: .zero) == nil)
        state.setVisible(true)
        let first = state.start(at: firstTime, uptime: .zero)!
        precondition(state.running && state.lastAttempt == firstTime && state.deadline == nil)
        precondition(state.start(at: firstTime, uptime: .zero) == nil)
        precondition(state.finish(first, cards: deviceCards(desktop: true), at: firstTime, uptime: .zero))
        precondition(state.outcome == .complete && state.lastComplete == firstTime && state.lastCompleted == firstTime)
        precondition(state.readings.first { $0.id == "Battery" }?.card.quality == .notApplicable)
        precondition(!state.isDue(at: .seconds(59)) && state.isDue(at: .seconds(60)))
        precondition(DeviceStatus.battery("Now drawing from 'AC Power'\n") == "No battery reported")
        precondition(DeviceStatus.storageCard(free: 100, available: 101, total: 99).quality == .unavailable)

        let partial = state.start(at: later, uptime: .seconds(600))!
        precondition(state.readings.allSatisfy(\.stale))
        precondition(state.finish(partial, cards: deviceCards(version: "2", unavailable: ["Storage"], desktop: true),
                                  at: later, uptime: .seconds(600)))
        precondition(state.outcome == .partial && state.lastComplete == firstTime && state.lastCompleted == later)
        precondition(state.deadline == .seconds(660) && !state.isDue(at: .seconds(600)))
        let storage = state.readings.first { $0.id == "Storage" }!
        precondition(storage.stale && storage.card.value == "1" && storage.checkedAt == firstTime)
        precondition(state.readings.first?.card.value == "2" && state.readings.first?.stale == false)

        let early = later.addingTimeInterval(-3_600)
        let unavailable = state.start(at: early, uptime: .seconds(610))!
        precondition(state.finish(unavailable, cards: deviceCards(unavailable: Set(DeviceRefreshState.titles)),
                                  at: early, uptime: .seconds(610)))
        precondition(state.outcome == .unavailable && state.lastCompleted == early && state.lastComplete == firstTime)
        precondition(state.readings.allSatisfy(\.stale))
        let malformed = state.start(at: later, uptime: .seconds(620))!
        precondition(state.finish(malformed, cards: [], at: later, uptime: .seconds(620)))
        precondition(state.outcome == .failed && state.lastAttempt == later && state.lastCompleted == early)
        precondition(state.readings.first?.card.value == "2")
        precondition(!DeviceRefreshState.isSnapshot([]) && !DeviceRefreshState.isSnapshot(Array(deviceCards().dropLast())))
        precondition(!DeviceRefreshState.isSnapshot(deviceCards(version: "  ")))

        let obsolete = state.start(at: later, uptime: .seconds(630))!
        state.setVisible(false)
        precondition(!state.running && !state.isDue(at: .seconds(1_000)))
        precondition(!state.finish(obsolete, cards: deviceCards(version: "old"), at: later, uptime: .seconds(631)))
        state.setVisible(true)
        let latest = state.start(at: later, uptime: .seconds(632))!
        precondition(state.finish(latest, cards: deviceCards(version: "recovered"), at: later, uptime: .seconds(633)))
        precondition(!state.finish(obsolete, cards: deviceCards(version: "late"), at: early, uptime: .seconds(634)))
        precondition(state.outcome == .complete && state.lastComplete == later)
        precondition(state.readings.allSatisfy { !$0.stale && $0.card.value == "recovered" })
        print("PASS: Device completeness, not applicable, failed/malformed input, per-card stale evidence and recovery.")
    }

    @MainActor
    private static func deviceController() async {
        let collector = TestDeviceCollector()
        let timer = TestDeviceTimer()
        let clock = TestDeviceClock()
        let refresh = DeviceRefresh(date: { clock.date }, uptime: { clock.uptime },
                                    sleep: { await timer.wait($0) },
                                    collect: { await collector.collect() })
        refresh.refresh()
        refresh.setVisible(true)
        refresh.refresh()
        await waitForDevice { await collector.started == 1 }
        refresh.setVisible(false)
        refresh.refreshIfDue()
        refresh.setVisible(true)
        await waitForDevice { await collector.started == 2 }
        await collector.finish(2, cards: deviceCards(version: "new"))
        await waitForDevice { !refresh.state.running }
        precondition(refresh.secondsRemaining == 60)
        await collector.finish(1, cards: deviceCards(version: "obsolete"))

        clock.uptime = .seconds(59)
        clock.date = clock.date.addingTimeInterval(-3_600)
        refresh.refreshIfDue()
        precondition(refresh.secondsRemaining == 1 && !refresh.state.running)
        await waitForDevice { await timer.delay == .seconds(60) }
        clock.uptime = .seconds(60)
        await timer.fire()
        await waitForDevice { await collector.started == 3 }
        await collector.finish(3, cards: deviceCards(version: "scheduled"))
        await waitForDevice { !refresh.state.running }
        await waitForDevice { await timer.delay == .seconds(60) }

        clock.uptime = .seconds(600)
        refresh.refreshIfDue()
        await timer.fire()
        refresh.refreshIfDue()
        refresh.refresh()
        await waitForDevice { await collector.started == 4 }
        precondition(refresh.state.readings.first?.card.value == "scheduled" && refresh.state.readings.first?.stale == true)
        await collector.finish(4, cards: deviceCards(version: "after wake"))
        await waitForDevice { !refresh.state.running }
        precondition(refresh.state.deadline == .seconds(660))
        await waitForDevice { await timer.delay == .seconds(60) }
        refresh.refresh()
        await waitForDevice { await collector.started == 5 }
        refresh.setVisible(false)
        await timer.fire()
        clock.uptime = .seconds(1_200)
        refresh.refreshIfDue()
        await collector.finish(5, cards: deviceCards(version: "hidden"))
        precondition(!refresh.state.running && refresh.state.lastComplete == clock.date)
        precondition(refresh.state.readings.first?.card.value == "after wake")

        refresh.setVisible(true)
        await waitForDevice { await collector.started == 6 }
        refresh.setVisible(false)
        refresh.setVisible(true)
        await waitForDevice { await collector.started == 7 }
        refresh.setVisible(false)
        refresh.setVisible(true)
        refresh.refresh()
        precondition(!refresh.state.running)
        await collector.finish(6, cards: deviceCards(version: "previous tab"))
        await waitForDevice { await collector.started == 8 }
        precondition(refresh.state.running && refresh.state.readings.first?.card.value == "after wake")
        refresh.setVisible(false)
        await collector.finish(7, cards: deviceCards(version: "older tab"))
        await collector.finish(8, cards: deviceCards(version: "hidden tab"))
        print("PASS: Device visibility owner, overlapping old/new collectors, coalescing, manual refresh and monotonic wake handling.")
    }

    @MainActor
    private static func waitForDevice(_ ready: () async -> Bool) async {
        for _ in 0..<2_000 {
            if await ready() { return }
            try? await Task.sleep(for: .milliseconds(1))
        }
        preconditionFailure("Device collector fixture timed out.")
    }

    @MainActor
    private static func draftNavigation() {
        let session = PanelSession()
        let before = UUID()
        let after = UUID()
        let evidence = UUID()
        let target = SupportDrafts.Target(checkPath: "/Applications/Example Writer.app", bundleID: "org.example.writer")
        session.select(.apps)
        session.drafts.open(target, generated: "Fixture draft", routingRevision: before,
                            checkGeneration: before, evidenceVersion: evidence)
        session.showDraft()
        precondition(session.showsDraft && !session.recipientIsReviewed(before) && !session.drafts.hasEdits)
        session.confirmRecipient(before)
        precondition(session.recipientIsReviewed(before) && !session.recipientIsReviewed(after))
        session.drafts.text = "Edited by the user"
        session.select(.device)
        precondition(!session.showsDraft && session.drafts.hasEdits)
        session.select(.ask)
        precondition(!session.newQuestion() && session.drafts.text == "Edited by the user")
        session.select(.apps)
        precondition(session.showsDraft && session.drafts.hasStaleCheck(after))
        session.backFromDraft()
        precondition(!session.showsDraft && session.drafts.canResume && !session.newQuestion())
        session.resumeDraft()
        precondition(session.showsDraft && session.drafts.text == "Edited by the user")
        precondition(session.drafts.hasHistoricalEvidence(UUID()) && !session.recipientIsReviewed(after))
        session.confirmRecipient(after)
        precondition(session.recipientIsReviewed(after))
        precondition(session.newQuestion(discardEdits: true) && session.section == .ask && !session.drafts.canResume)
        session.drafts.open(target, generated: "Unedited fixture")
        session.showDraft()
        precondition(session.newQuestion() && !session.showsDraft)
        print("PASS: Draft navigation, session edits, recipient confirmation and explicit discard.")
    }
}

@MainActor
private final class TestDeviceClock {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
    var uptime: Duration = .zero
}

private actor TestDeviceCollector {
    private(set) var started = 0
    private var waiting: [Int: CheckedContinuation<[DeviceCard], Never>] = [:]

    func collect() async -> [DeviceCard] {
        started += 1
        return await withCheckedContinuation { waiting[started] = $0 }
    }

    func finish(_ request: Int, cards: [DeviceCard]) {
        waiting.removeValue(forKey: request)!.resume(returning: cards)
    }
}

private actor TestDeviceTimer {
    private var pending: (Duration, CheckedContinuation<Void, Never>)?
    var delay: Duration? { pending?.0 }

    func wait(_ delay: Duration) async {
        await withCheckedContinuation { pending = (delay, $0) }
    }

    func fire() {
        let current = pending
        pending = nil
        current?.1.resume()
    }
}
