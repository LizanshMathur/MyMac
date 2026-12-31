import AppKit
import SwiftUI

@MainActor
struct Panel: View {
    private enum AppRequest {
        case inventory
        case query(String)
        case app(AppChoice)

        var section: PanelSection {
            if case .query = self { return .ask }
            return .apps
        }
    }

    private struct AppResults {
        let snapshot: InventorySnapshot
        let choices: [AppChoice]
        let groups: [AppCheckGroup]
        let evidence: UUID
    }

    let configuration: RuntimeConfigurationState
    @Bindable var session: PanelSession

    @AppStorage("appearance") private var appearance = PanelAppearance.system
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool
    @FocusState private var appFilterFocused: Bool
    @AccessibilityFocusState private var sectionHeadingFocused: Bool

    @State private var query = ""
    @State private var submittedSearch: SubmittedSearch?
    @State private var match: KnowledgeBase.Match?
    @State private var fixed = false
    @State private var notice = ""
    @State private var showingConfiguration = false
    @State private var confirmDiscard = false
    @State private var openingOutlook = false
    @State private var panelVisible = false
    @State private var availableSize: CGSize?
    @State private var panelHeights: [PanelRegion: CGFloat] = [:]

    @State private var discovery = AppDiscovery()
    @State private var inventory: InventorySnapshot?
    @State private var appFilter = ""
    @State private var appOrigin: SubmittedSearch?
    @State private var appWork: Task<Void, Never>?
    @State private var appWorkID: UUID?
    @State private var runningRequest: AppRequest?
    @State private var askResults: AppResults?
    @State private var appResults: AppResults?
    @State private var selectedApp: AppChoice?
    @State private var selectedCopy: String?
    @State private var evidenceVersion = UUID()
    @State private var approvalClock = Date.distantPast
    @State private var loadedRevision: UUID?

    @State private var deviceRefresh = DeviceRefresh()
    @State private var expandedReading: String?

    private var theme: PanelTheme {
        PanelTheme(scheme: appearance.colorScheme ?? systemScheme, highContrast: contrast == .increased)
    }

    private var section: PanelSection { session.section }
    private var draftVisible: Bool { session.showsDraft && !showingConfiguration }
    private var bank: KnowledgeBase? { configuration.configuration?.knowledgeBase }
    private var catalog: AppTargetCatalog { configuration.configuration?.catalog ?? .load(nil) }

    private var panelSize: CGSize {
        let available = availableSize ?? NSScreen.main?.visibleFrame.size ?? CGSize(width: 520, height: 560)
        return CGSize(width: min(500, available.width), height: min(560, available.height))
    }

    private var compactHeight: Bool { panelSize.height < 340 }

    private var scrollHeight: CGFloat {
        let chrome = (panelHeights[.top] ?? 86) + (panelHeights[.bottom] ?? 0) + 24
        return max(1, min(panelHeights[.content] ?? 260, panelSize.height - chrome))
    }

    private var nextApprovalExpiry: Date? {
        guard panelVisible, !showingConfiguration else { return nil }
        let dates: [Date]
        if draftVisible { dates = [session.drafts.checkExpiresAt].compactMap { $0 } }
        else if section == .device { dates = [] }
        else { dates = (section == .ask ? askResults : appResults)?.groups.flatMap(\.rows).compactMap(\.approvalExpiresAt) ?? [] }
        return dates.filter { $0 >= approvalClock }.min()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 0).id("top").accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 12) {
                            if compactHeight { contextControls }
                            content
                            if compactHeight { contextualActions }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(3)
                    .background { measure(.content) }
                }
                .frame(height: scrollHeight)
                .onChange(of: section) { scroll.scrollTo("top", anchor: .top) }
                .onChange(of: draftVisible) { scroll.scrollTo("top", anchor: .top) }
                .onChange(of: showingConfiguration) { scroll.scrollTo("top", anchor: .top) }
                .onChange(of: submittedSearch?.question) { scroll.scrollTo("top", anchor: .top) }
            }
            if !compactHeight {
                contextualActions
                    .background { measure(.bottom) }
            }
        }
        .padding(12)
        .frame(width: panelSize.width)
        .onPreferenceChange(PanelHeight.self) { panelHeights = $0 }
        .background {
            if reduceTransparency || theme.highContrast { theme.canvas }
            else { Rectangle().fill(.regularMaterial).overlay(theme.canvas.opacity(0.88)) }
        }
        .background(PanelWindowReader(changed: windowChanged))
        .foregroundStyle(theme.ink)
        .tint(theme.accent)
        .preferredColorScheme(appearance.colorScheme)
        .transaction {
            if reduceMotion { $0.disablesAnimations = true }
        }
        .onExitCommand(perform: backOrClose)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            deviceRefresh.refreshIfDue()
        }
        .onDisappear { windowChanged(false, nil) }
        .onChange(of: configuration.loading) { _, loading in
            guard !loading else { return }
            configurationDidLoad()
        }
        .onChange(of: configuration.revision) { _, _ in
            if !configuration.loading && loadedRevision != configuration.revision { configurationDidLoad() }
        }
        .task(id: nextApprovalExpiry) {
            guard let expiry = nextApprovalExpiry else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow) + 0.01))
                approvalClock = Date()
            } catch { }
        }
        .alert("Discard edited support drafts?", isPresented: $confirmDiscard) {
            Button("Keep drafts", role: .cancel) {}
            Button("Discard and start over", role: .destructive) { newQuestion(discardEdits: true) }
        } message: {
            Text("Starting a new question here clears the drafts saved in this session.")
        }
    }

    private var topBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            navigation
            if !compactHeight { contextControls }
        }
        .padding(.bottom, 8)
        .background { measure(.top) }
    }

    @ViewBuilder private var contextControls: some View {
        if !showingConfiguration, !configuration.loading, configuration.configuration?.mode == .error {
            configurationWarning
        }
        if !showingConfiguration && !draftVisible && section == .apps { appControls }
    }

    private func measure(_ region: PanelRegion) -> some View {
        GeometryReader { geometry in
            Color.clear.preference(key: PanelHeight.self, value: [region: geometry.size.height])
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            wordmark
            logoSlot
            appearanceButton
            Menu {
                Button("New question") { newQuestion() }
                if session.drafts.canResume && !draftVisible {
                    Button("Continue support draft") {
                        showingConfiguration = false
                        session.resumeDraft()
                        updateDeviceVisibility()
                        cancelAppWork()
                    }
                }
                Picker("Appearance", selection: $appearance) {
                    ForEach(PanelAppearance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Divider()
                Button("Configuration details") { showConfiguration(true) }
                Button("Reload configuration", action: reloadConfiguration).disabled(configuration.loading)
                Divider()
                Button("Close panel") { NSApp.keyWindow?.close() }
                Button("Quit MyMac") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3)
                    .frame(minWidth: 34, minHeight: 34)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("MyMac options")
            .help("MyMac options")
        }
    }

    private var wordmark: some View {
        HStack(spacing: 8) {
            Image(systemName: "questionmark.bubble.fill")
                .foregroundStyle(theme.accent)
                .frame(width: 27, height: 27)
                .background(theme.accentSurface, in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            Text("MyMac").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
        }
        .fixedSize()
    }

    private var logoSlot: some View {
        GeometryReader { space in
            if let logo = configuration.visibleOrganizationLogo?.image, space.size.width >= 26 {
                HStack(spacing: 8) {
                    Rectangle().fill(theme.stroke).frame(width: 1, height: 18).accessibilityHidden(true)
                    Image(logo, scale: 1, label: Text("Organization logo"))
                        .resizable().scaledToFit()
                        .frame(width: min(110, space.size.width - 9, 24 * CGFloat(logo.width) / CGFloat(logo.height)),
                               height: 24)
                }
            }
        }
        .frame(height: 24)
    }

    private var appearanceButton: some View {
        let next = appearance.toggled(system: systemScheme)
        let label = next == .light ? "Switch to light appearance" : "Switch to dark appearance"
        return Button { appearance = next } label: {
            Image(systemName: next == .light ? "sun.max" : "moon")
        }
        .buttonStyle(PanelButtonStyle(theme: theme, kind: .icon))
        .accessibilityLabel(label)
        .accessibilityValue(appearance.rawValue)
        .help(label)
    }

    private var navigation: some View {
        HStack(spacing: 6) {
            tab(.ask, icon: "bubble.left")
            tab(.apps, icon: "square.grid.2x2")
            tab(.device, icon: "laptopcomputer")
        }
        .padding(4)
        .background(theme.track, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    private func tab(_ destination: PanelSection, icon: String) -> some View {
        let selected = section == destination && !showingConfiguration
        return Button { navigate(to: destination) } label: {
            ViewThatFits(in: .horizontal) {
                Label(destination.rawValue, systemImage: icon)
                Text(destination.rawValue)
            }
        }
        .buttonStyle(PanelButtonStyle(theme: theme, kind: .tab(selected)))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var content: some View {
        if showingConfiguration { configurationDetails }
        else if draftVisible { draftView }
        else {
            switch section {
            case .ask: askContent
            case .apps:
                if configuration.loading {
                    heading("Apps")
                    ProgressView("Reading configuration…").controlSize(.small)
                } else { appsContent }
            case .device:
                DeviceView(refresh: deviceRefresh, theme: theme, width: panelSize.width - 30,
                           expanded: $expandedReading)
            }
        }
    }

    @ViewBuilder private var contextualActions: some View {
        if draftVisible || !notice.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if !notice.isEmpty { Text(notice).font(.footnote).fixedSize(horizontal: false, vertical: true) }
                if draftVisible { draftActions }
            }
            .padding(.top, 8)
        }
    }

    private var configurationWarning: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Managed configuration could not be loaded", systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold)).foregroundStyle(theme.error)
            Text("Local checks and copy-only support are available.").font(.footnote)
            HStack {
                Button("Details") { showConfiguration(true) }.accessibilityLabel("Configuration details")
                Button("Reload", action: reloadConfiguration).accessibilityLabel("Reload configuration")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.warningSurface, in: RoundedRectangle(cornerRadius: 10))
    }

    private var configurationDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Configuration")
            if let current = configuration.configuration {
                Text(current.mode.rawValue).font(.headline)
                if current.mode == .personal { Text("Help and checks use local data. Support summaries can be copied.") }
                ForEach(current.notices(), id: \.self) { notice in
                    Label(notice, systemImage: "info.circle").foregroundStyle(theme.attention)
                }
                if current.mode == .managed, current.organizationLogo == nil {
                    if current.organizationLogoInvalid {
                        Text("Ask IT to replace the managed logo with a supported PNG, then reload configuration.")
                    } else {
                        Text("No organization logo was supplied.")
                    }
                }
            }
            Button("Reload configuration", action: reloadConfiguration)
                .buttonStyle(PanelButtonStyle(theme: theme))
                .disabled(configuration.loading)
            Button("Back") { showConfiguration(false) }
                .buttonStyle(PanelButtonStyle(theme: theme))
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            TextField("Ask a question about your Mac", text: $query,
                      prompt: Text("Search local help").foregroundStyle(theme.muted))
                .focused($searchFocused)
                .onSubmit(search)
                .modifier(PanelField(theme: theme, focused: searchFocused))
            Button("Search", action: search)
                .buttonStyle(PanelButtonStyle(theme: theme, kind: .primary))
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .disabled(configuration.loading)
    }

    private var askContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                heading("How can we help?")
                searchBar
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.hero, in: RoundedRectangle(cornerRadius: 13))
            if configuration.loading && bank == nil {
                ProgressView("Loading local help…")
            } else if bank == nil {
                heading("Local help is unavailable")
                Text("You can still check apps or prepare a support summary.").foregroundStyle(theme.muted)
                helpButton
            } else {
                switch match {
                case nil:
                    if let articles = bank?.articles.prefix(3), !articles.isEmpty {
                        Text("Popular questions").font(.headline)
                        questionGroup(Array(articles))
                    }
                    helpButton
                case .one(let item): answerView(item)
                case .choices(let items):
                    heading("Which question matches yours?")
                    questionGroup(items)
                    helpButton
                case .clarify(let prompt, let item):
                    heading(prompt)
                    Button("Show installation guidance") { select(item, question: item.question) }
                        .buttonStyle(PanelButtonStyle(theme: theme, kind: .primary))
                    helpButton
                case .unknown:
                    heading("No matching help article")
                    Text("Try an app name, a help reference, or a short description of the issue.").foregroundStyle(theme.muted)
                    helpButton
                }
            }
            if runningRequest?.section == .ask { ProgressView("Checking local apps…").controlSize(.small) }
            if let results = askResults { askAppResults(results) }
        }
    }

    private func questionGroup(_ articles: [Article]) -> some View {
        VStack(spacing: 0) {
            ForEach(articles) { article in
                if article.id != articles.first?.id {
                    Divider().overlay(theme.stroke).padding(.horizontal, 12)
                }
                questionRow(article)
            }
        }
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    private func questionRow(_ item: Article) -> some View {
        let icon: String
        switch item.action {
        case .checkApp: icon = "magnifyingglass"
        case .checkCopies: icon = "square.on.square"
        case .chooseApp: icon = "square.grid.2x2"
        case .none: icon = "book"
        }
        return Button { select(item, question: submittedSearch?.question ?? item.question) } label: {
            HStack {
                Image(systemName: icon).foregroundStyle(theme.accent).frame(width: 20).accessibilityHidden(true)
                Text(verbatim: item.question).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").foregroundStyle(theme.muted).accessibilityHidden(true)
            }
        }
        .buttonStyle(PanelButtonStyle(theme: theme, kind: .groupedRow))
    }

    private func answerView(_ item: Article) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            heading(item.question)
            if let kb = item.kbNumber { Text(verbatim: kb).font(.footnote).foregroundStyle(theme.muted) }
            Text(verbatim: item.answer).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(item.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1).").foregroundStyle(theme.muted).monospacedDigit()
                    Text(verbatim: step).fixedSize(horizontal: false, vertical: true)
                }
            }
            articleActions(item)
            Divider()
            if fixed { Label("Marked fixed for this session", systemImage: "checkmark.circle").foregroundStyle(theme.accent) }
            else {
                Text("Did this fix it?").font(.headline)
                PanelActionBar {
                    Button("Yes, fixed") { fixed = true }.buttonStyle(PanelButtonStyle(theme: theme))
                    Button("Still need help") { prepareRequest() }.buttonStyle(PanelButtonStyle(theme: theme))
                }
            }
        }
        .modifier(PanelCard(theme: theme))
    }

    @ViewBuilder
    private func articleActions(_ item: Article) -> some View {
        switch item.action {
        case .checkApp(let id): articleCheck(id, label: item.installAliases.isEmpty ? "Check app" : "Check installation")
        case .checkCopies(let id): articleCheck(id, label: "Check app copies")
        case .chooseApp: Button("Choose an app") { openApps() }.buttonStyle(PanelButtonStyle(theme: theme))
        case .none: EmptyView()
        }
    }

    private func articleCheck(_ id: String, label: String) -> some View {
        let checked = selectedApp?.id == id && appResults != nil
        return Button(checked ? "Check again" : label) {
            let name = catalog.targets.first { $0.bundleID == id }?.appName
                ?? inventory?.inventory.copies.first { $0.bundleID == id }?.name ?? id
            openApps(AppChoice(id: id, name: name), refresh: checked)
        }
        .buttonStyle(PanelButtonStyle(theme: theme, kind: .primary))
    }

    private var appControls: some View {
        HStack(spacing: 8) {
            TextField("Filter apps by name, bundle ID or alias", text: $appFilter,
                      prompt: Text("Name, bundle ID or alias").foregroundStyle(theme.muted))
                .focused($appFilterFocused)
                .modifier(PanelField(theme: theme, focused: appFilterFocused))
            Button {
                readApps(selectedApp.map(AppRequest.app) ?? .inventory, refresh: true)
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(PanelButtonStyle(theme: theme))
            .accessibilityLabel("Refresh installed apps")
        }
        .disabled(configuration.loading)
    }

    private var appsContent: some View {
        let filter = String(appFilter.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.prefix(500))
        let source = inventory?.inventory
        var choices = source?.choices(targets: catalog.targets, matching: filter) ?? []
        if let selectedApp, choices.allSatisfy({ $0.id != selectedApp.id }), filter == selectedApp.id {
            choices.append(selectedApp)
        }
        let copiesByID = Dictionary(grouping: source?.copies ?? [], by: \.bundleID)
        let configuredIDs = Set(catalog.targets.map(\.bundleID))
        return VStack(alignment: .leading, spacing: 12) {
            heading("Third-party apps").accessibilityFocused($sectionHeadingFocused)
            if configuration.loading || runningRequest?.section == .apps {
                ProgressView(selectedApp == nil ? "Scanning installed apps…" : "Checking installed copies…").controlSize(.small)
            }
            if let inventory { inventoryStatus(inventory) }
            if choices.isEmpty && runningRequest == nil && !configuration.loading {
                if let inventory {
                    Text(noMatches(inventory.inventory.status, filtered: !filter.isEmpty))
                } else {
                    Text("Use Refresh to start an installed app scan.")
                }
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(choices) { choice in
                    if choice.id != choices.first?.id {
                        Divider().overlay(theme.stroke).padding(.horizontal, 12)
                    }
                    let isOpen = selectedApp?.id == choice.id
                    let group = isOpen ? appResults?.groups.first : nil
                    appRow(choice, summary: appSummary(copiesByID[choice.id] ?? [], configured: configuredIDs.contains(choice.id),
                                                      status: source?.status, group: group), open: isOpen) {
                        if isOpen {
                            selectedApp = nil
                            selectedCopy = nil
                            appOrigin = nil
                            appResults = nil
                            cancelAppWork()
                        } else {
                            selectApp(choice, origin: nil)
                        }
                    }
                    if isOpen {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(verbatim: choice.id).font(.footnote).foregroundStyle(theme.muted).textSelection(.enabled)
                            if let result = appResults {
                                resultGroups(result)
                            } else if runningRequest == nil, !configuration.loading {
                                Button("Check this app") { readApps(.app(choice)) }.buttonStyle(PanelButtonStyle(theme: theme))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                    }
                }
            }
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
            helpButton
        }
    }

    private func appSummary(_ copies: [DiscoveredApp], configured: Bool, status: AppInventory.Status?,
                            group: AppCheckGroup?) -> String {
        if let group, let row = group.rows.first, group.rows.count == 1 {
            return [configured && copies.isEmpty ? "Configured target" : nil,
                    row.installedVersion.map { "Version \($0)" }, checkStatus(row, historical: appResults?.evidence != evidenceVersion)]
                .compactMap { $0 }.joined(separator: " · ")
        }
        if copies.count > 1 {
            return status == .complete ? "\(copies.count) installed copies" : "At least \(copies.count) installed copies"
        }
        if let copy = copies.first {
            let version = copy.version.map { "Version \($0)" } ?? "Version unknown"
            return version + (configured ? " · Configured target available" : "")
        }
        if configured { return "Configured target · Check the exact path" }
        return "Check for an installed copy"
    }

    private func appRow(_ choice: AppChoice, summary: String, open: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "app").foregroundStyle(theme.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: choice.name).font(.headline)
                    Text(summary).font(.footnote).foregroundStyle(theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: open ? "chevron.up" : "chevron.down").foregroundStyle(theme.muted).accessibilityHidden(true)
            }
        }
        .buttonStyle(PanelButtonStyle(theme: theme, kind: .groupedRow))
        .accessibilityHint(open ? "Collapse app details" : "Check exact copies and show details")
    }

    private func inventoryStatus(_ snapshot: InventorySnapshot) -> some View {
        let status = snapshot.inventory.status
        let text = switch status {
        case .complete: "Third-party app scan complete"
        case .partial: "Partial scan — some apps may be missing"
        case .unavailable: "Installed app folders couldn’t be scanned."
        }
        return VStack(alignment: .leading, spacing: 4) {
            Label(text, systemImage: status == .complete ? "checkmark.circle" : "info.circle")
                .foregroundStyle(status == .complete ? theme.muted : theme.attention)
            DisclosureGroup {
                Text("Last scan \(snapshot.completedAt.formatted(date: .abbreviated, time: .shortened))")
                Text("Automatic discovery checks /Applications and ~/Applications for third-party apps. Apple apps can appear as configured targets.")
                ForEach(AppInventory.Diagnostic.allCases.filter { snapshot.inventory.diagnostics.contains($0) },
                        id: \.self) { reason in Text(reason.rawValue) }
            } label: {
                Text("Last scan \(snapshot.completedAt.formatted(date: .omitted, time: .shortened))")
            }
            .foregroundStyle(theme.muted)
        }
        .font(.footnote)
    }

    private func noMatches(_ status: AppInventory.Status, filtered: Bool = true) -> String {
        switch status {
        case .complete: return filtered ? "No matching third-party copies in the scanned folders." : "No third-party apps found in the scanned folders."
        case .partial: return "No matching third-party copy was verified within this partial scan."
        case .unavailable: return "Third-party app discovery was unavailable."
        }
    }

    private func askAppResults(_ result: AppResults) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Local app results").font(.headline).accessibilityAddTraits(.isHeader)
            inventoryStatus(result.snapshot)
            if result.choices.count > 1 {
                Text("Select an app to check its copies.")
                ForEach(result.choices) { choice in
                    appRow(choice, summary: choice.id, open: false) { openApps(choice) }
                }
            } else {
                resultGroups(result)
            }
            if let choice = result.choices.first, result.choices.count == 1 {
                Button("View in Apps") { openApps(choice) }.buttonStyle(PanelButtonStyle(theme: theme))
            }
            if let search = submittedSearch {
                Button("Recheck local apps") { readApps(.query(search.question), refresh: true) }
                    .buttonStyle(PanelButtonStyle(theme: theme))
            }
        }
        .modifier(PanelCard(theme: theme))
    }

    @ViewBuilder
    private func resultGroups(_ result: AppResults) -> some View {
        if !result.groups.contains(where: { !$0.copies.isEmpty }) {
            Text(noMatches(result.snapshot.inventory.status)).foregroundStyle(theme.muted)
        }
        ForEach(result.groups) { group in
            let copies = group.copies
            if copies.count > 1 {
                Text(result.snapshot.inventory.status == .complete ? "Multiple copies found (\(copies.count))"
                     : "At least \(copies.count) copies found. Scan incomplete.")
                    .font(.headline).accessibilityAddTraits(.isHeader)
            }
            ForEach(group.rows) { row in
                copyRow(row, result: result,
                        review: copies.count > 1 && copies.contains { $0.expectedPath == row.expectedPath } ? group : nil)
            }
        }
    }

    private func copyRow(_ row: AppObservation, result: AppResults, review: AppCheckGroup?) -> some View {
        let historical = result.evidence != evidenceVersion
        let status = checkStatus(row, historical: historical)
        let expanded = Binding(get: { selectedCopy == row.expectedPath },
                               set: { selectedCopy = $0 ? row.expectedPath : nil })
        return DisclosureGroup(isExpanded: expanded) {
            VStack(alignment: .leading, spacing: 8) {
                if let observedID = row.bundleID { Text(verbatim: observedID).textSelection(.enabled) }
                if row.isReadableCopy { Text("Build \(row.installedBuild ?? "unknown")") }
                Text("Checked \(row.observedAt.formatted(date: .abbreviated, time: .shortened))")
                switch row.approval {
                case .explicit(let version): Text("Configured approval \(version)")
                case .snapshot(let approval):
                    Text("Snapshot approval at check \(approval.version)")
                    Text("Expires \(approval.expiresAt.formatted(date: .abbreviated, time: .shortened))")
                case .none(let reason) where row.isReadableCopy: Text(reason.message)
                default: EmptyView()
                }
                if let review {
                    Button("Request review of this copy") { prepareRequest(check: row, group: review, result: result) }
                        .accessibilityHint(row.expectedPath)
                }
                Button("Use this check in support summary") { prepareRequest(check: row, result: result) }
            }
            .font(.footnote)
            .foregroundStyle(theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: row.expectedPath).font(.body.weight(.medium))
                Text([row.installedVersion.map { "Version \($0)" } ?? (row.isReadableCopy ? "Version unknown" : nil), status]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(checkColor(row, historical: historical))
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(PanelCard(theme: theme))
    }

    private func checkStatus(_ row: AppObservation, historical: Bool) -> String {
        if historical { return "Historical check" }
        if let expiry = row.approvalExpiresAt, Date() > expiry { return "Snapshot approval expired" }
        return switch row.status(at: Date()) {
        case .verifiedMatch: "Matches approval"
        case .versionMismatch: "Version differs from approval"
        case .installedNoApprovedTarget, .installedNoApprovedVersion: "No current approval"
        case .notFound: "Missing at configured path"
        case .couldNotVerify: row.isReadableCopy ? "Version couldn’t be verified" : "Copy couldn’t be verified"
        case .unexpectedBundleID: "Unexpected bundle ID at configured path"
        }
    }

    private func checkColor(_ row: AppObservation, historical: Bool) -> Color {
        if historical || row.approvalExpiresAt.map({ Date() > $0 }) == true { return theme.attention }
        switch row.status(at: Date()) {
        case .verifiedMatch: return theme.accent
        case .versionMismatch, .unexpectedBundleID: return theme.attention
        default: return theme.muted
        }
    }

    private var draftView: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Support summary")
            Text("Remove private details before sharing.").foregroundStyle(theme.muted)
            if let path = session.drafts.checkPath {
                Text(verbatim: path).font(.footnote).foregroundStyle(theme.muted).textSelection(.enabled)
            }
            if draftEvidenceIsHistorical {
                Label("The app evidence is historical. Recheck for current results.", systemImage: "clock")
                    .foregroundStyle(theme.attention)
            }
            if session.drafts.hasExpiredCheck(at: Date()) {
                Label("Snapshot approval has expired.", systemImage: "exclamationmark.circle").foregroundStyle(theme.attention)
            }
            if !configuration.loading, let recipient = catalog.support?.recipient {
                Text("To: \(recipient)").font(.headline).textSelection(.enabled)
                if !session.recipientIsReviewed(configuration.revision) {
                    if !session.drafts.routingIsCurrent(configuration.revision) {
                        Text("Support routing changed. Review the current recipient.").foregroundStyle(theme.attention)
                    }
                    Button("Confirm recipient") { session.confirmRecipient(configuration.revision) }
                        .buttonStyle(PanelButtonStyle(theme: theme))
                }
            }
            TextField("Editable support summary", text: $session.drafts.text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(4...)
                .accessibilityHint("Edit the text before copying or opening an Outlook draft")
                .padding(12)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(theme.boundary).allowsHitTesting(false) }
        }
    }

    private var draftActions: some View {
        PanelActionBar {
            Button("Back", action: backFromDraft).buttonStyle(PanelButtonStyle(theme: theme))
            if catalog.support?.recipient != nil {
                Button("Open Outlook draft", action: openOutlook)
                    .buttonStyle(PanelButtonStyle(theme: theme))
                    .disabled(!canOpenOutlook)
            }
            Button(action: copy) { Label("Copy summary", systemImage: "doc.on.doc") }
                .buttonStyle(PanelButtonStyle(theme: theme, kind: .support))
                .disabled(draftIsEmpty)
        }
    }

    private var helpButton: some View {
        Button { prepareRequest() } label: {
            HStack(spacing: 8) {
                Label("Prepare support summary", systemImage: "text.bubble")
                    .foregroundStyle(theme.amethyst)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(theme.amethyst).accessibilityHidden(true)
            }
        }
        .buttonStyle(PanelButtonStyle(theme: theme, kind: .groupedRow))
        .background(theme.amethystSurface, in: RoundedRectangle(cornerRadius: 10))
    }

    private func openApps(_ choice: AppChoice? = nil, refresh: Bool = false) {
        let origin = section == .ask ? submittedSearch : nil
        navigate(to: .apps, startReading: false)
        if draftVisible { backFromDraft() }
        if let choice {
            appFilter = choice.id
            selectApp(choice, refresh: refresh, origin: origin)
        } else {
            appFilter = ""
            selectedApp = nil
            appResults = nil
            appOrigin = origin
            readApps(.inventory)
        }
    }

    private func selectApp(_ choice: AppChoice, refresh: Bool = false, origin: SubmittedSearch?) {
        if selectedApp?.id != choice.id {
            appResults = nil
            selectedCopy = nil
        }
        appOrigin = origin
        selectedApp = choice
        readApps(.app(choice), refresh: refresh)
    }

    private func cancelAppWork() {
        appWork?.cancel()
        appWork = nil
        appWorkID = nil
        runningRequest = nil
    }

    private func readApps(_ request: AppRequest, refresh: Bool = false) {
        guard panelVisible, section == request.section, !configuration.loading, !showingConfiguration, !draftVisible else { return }
        cancelAppWork()
        let id = UUID()
        let generation = configuration.generation
        let catalog = catalog
        runningRequest = request
        appWorkID = id
        appWork = Task {
            guard let snapshot = await discovery.snapshot(refresh: refresh),
                  acceptsApps(id, request: request, generation: generation) else { return }
            let work = Task.detached(priority: .utility) {
                switch request {
                case .inventory: return ([AppChoice](), [AppCheckGroup]())
                case .query(let question):
                    let choices = snapshot.inventory.choices(targets: catalog.targets, matching: question)
                    let groups = choices.count == 1 ? snapshot.inventory.checks(ids: [choices[0].id], catalog: catalog) : []
                    return (choices, groups)
                case .app(let choice):
                    return ([choice], snapshot.inventory.checks(ids: [choice.id], catalog: catalog))
                }
            }
            let (choices, groups) = await work.value
            guard acceptsApps(id, request: request, generation: generation),
                  snapshot.generation >= (inventory?.generation ?? 0) else { return }
            if snapshot.generation != inventory?.generation || !groups.isEmpty { evidenceVersion = UUID() }
            inventory = snapshot
            let result = AppResults(snapshot: snapshot, choices: choices, groups: groups, evidence: evidenceVersion)
            switch request {
            case .inventory: break
            case .query: askResults = result
            case .app: appResults = result
            }
            appWork = nil
            appWorkID = nil
            runningRequest = nil
        }
    }

    private func acceptsApps(_ id: UUID, request: AppRequest, generation: UUID) -> Bool {
        !Task.isCancelled && id == appWorkID && panelVisible && section == request.section
            && configuration.acceptsResults(from: generation)
    }

    private func readVisibleApps() {
        guard !draftVisible, !showingConfiguration else { return }
        switch section {
        case .ask:
            if let search = submittedSearch, askResults == nil { readApps(.query(search.question)) }
        case .apps:
            readApps(selectedApp.map(AppRequest.app) ?? .inventory)
        case .device: break
        }
    }

    private func select(_ item: Article, question: String) {
        if question != submittedSearch?.question {
            cancelAppWork()
            askResults = nil
        }
        query = question
        submittedSearch = SubmittedSearch(question: question, articleID: item.kbNumber ?? item.id)
        match = .one(item)
        fixed = false
        searchFocused = false
    }

    private func search() {
        guard !configuration.loading else { return }
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        guard input.unicodeScalars.count <= 500 else { notice = "Keep the question under 500 characters."; return }
        askResults = nil
        fixed = false
        notice = ""
        let found = bank?.match(input) ?? .unknown
        match = found
        if case .one(let item) = found {
            submittedSearch = SubmittedSearch(question: input, articleID: item.kbNumber ?? item.id)
        } else {
            submittedSearch = SubmittedSearch(question: input, articleID: nil)
        }
        readApps(.query(input))
        searchFocused = false
    }

    private func resetAsk() {
        query = ""
        submittedSearch = nil
        match = nil
        askResults = nil
        fixed = false
    }

    private func newQuestion(discardEdits: Bool = false) {
        guard session.newQuestion(discardEdits: discardEdits) else { confirmDiscard = true; return }
        cancelAppWork()
        showingConfiguration = false
        updateDeviceVisibility()
        resetAsk()
        notice = ""
        searchFocused = true
    }

    private func navigate(to destination: PanelSection, startReading: Bool = true) {
        guard section != destination || showingConfiguration else { return }
        searchFocused = false
        appFilterFocused = false
        notice = ""
        cancelAppWork()
        showingConfiguration = false
        session.select(destination)
        updateDeviceVisibility()
        if startReading { readVisibleApps() }
        if destination == .apps { sectionHeadingFocused = true }
    }

    private func updateDeviceVisibility() {
        deviceRefresh.setVisible(panelVisible && section == .device && !draftVisible && !showingConfiguration)
    }

    private func configurationDidLoad() {
        if let loadedRevision, loadedRevision != configuration.revision {
            resetAsk()
            selectedApp = nil
            selectedCopy = nil
            appFilter = ""
            appOrigin = nil
        }
        loadedRevision = configuration.revision
        readVisibleApps()
    }

    private func windowChanged(_ visible: Bool, _ size: CGSize?) {
        if let size, availableSize != size { availableSize = size }
        guard panelVisible != visible else { return }
        session.invalidateHandoff()
        panelVisible = visible
        updateDeviceVisibility()
        if visible { reloadConfiguration() }
        else { cancelAppWork() }
    }

    private func reloadConfiguration() {
        guard !configuration.loading else { return }
        cancelAppWork()
        askResults = nil
        appResults = nil
        notice = ""
        configuration.reload()
    }

    private func showConfiguration(_ show: Bool) {
        session.invalidateHandoff()
        showingConfiguration = show
        cancelAppWork()
        updateDeviceVisibility()
        if !show { readVisibleApps() }
    }

    private func backOrClose() {
        if showingConfiguration { showConfiguration(false) }
        else if draftVisible { backFromDraft() }
        else if section == .apps, selectedCopy != nil { selectedCopy = nil }
        else if section == .apps, selectedApp != nil {
            selectedApp = nil
            appResults = nil
            cancelAppWork()
        } else if section == .device, expandedReading != nil { expandedReading = nil }
        else { NSApp.keyWindow?.close() }
    }

    private func backFromDraft() {
        session.backFromDraft()
        notice = ""
        updateDeviceVisibility()
        if section == .apps, inventory == nil { readVisibleApps() }
    }

    private var draftEvidenceIsHistorical: Bool {
        session.drafts.hasStaleCheck(configuration.generation) || session.drafts.hasHistoricalEvidence(evidenceVersion)
    }

    private var draftIsEmpty: Bool {
        session.drafts.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canOpenOutlook: Bool {
        panelVisible && draftVisible && !configuration.loading && session.recipientIsReviewed(configuration.revision)
            && !openingOutlook && !draftIsEmpty && catalog.isManaged && catalog.support?.recipient != nil
    }

    private func openOutlook() {
        guard canOpenOutlook else { return }
        let manualStep = "Copy the summary and paste it into a new Outlook message."
        let generation = configuration.generation
        let revision = configuration.revision
        let reviewedDraft = session.handoffReview
        let text = session.drafts.text
        openingOutlook = true
        Task { @MainActor in
            let (outlook, fresh) = await Task.detached(priority: .userInitiated) {
                let outlook = OutlookHandoff.trustedApplication()
                return (outlook, RuntimeConfiguration.production())
            }.value
            let stillReviewed = draftVisible && panelVisible && session.handoffReview == reviewedDraft
                && session.drafts.text == text && session.recipientIsReviewed(revision)
            let samePolicy = configuration.publishHandoffRefresh(fresh, generation: generation, revision: revision)
            guard stillReviewed, samePolicy, let support = catalog.support else {
                openingOutlook = false
                if stillReviewed && !samePolicy { notice = "Support routing needs a new review. \(manualStep)" }
                return
            }
            guard let outlook else {
                notice = "A verified Outlook installation is unavailable. \(manualStep)"
                openingOutlook = false
                return
            }
            guard let message = support.composeURL(issue: session.drafts.issue,
                                                   body: session.drafts.textForHandoff(at: Date(), historical: draftEvidenceIsHistorical)) else {
                notice = "The full draft could not be passed to Outlook. \(manualStep)"
                openingOutlook = false
                return
            }
            NSWorkspace.shared.open([message], withApplicationAt: outlook, configuration: .init()) { _, error in
                Task { @MainActor in
                    openingOutlook = false
                    guard draftVisible, panelVisible, session.handoffReview == reviewedDraft,
                          configuration.acceptsResults(from: generation) else { return }
                    notice = error == nil ? "Review the new Outlook draft before sending." : "Couldn’t open the Outlook draft. \(manualStep)"
                }
            }
        }
    }

    private func prepareRequest(check: AppObservation? = nil, group: AppCheckGroup? = nil, result: AppResults? = nil) {
        let issue = section == .ask ? submittedSearch : appOrigin
        let context = SupportRequestContext(search: issue, check: check, group: group,
                                            scanStatus: result?.snapshot.inventory.status, now: Date())
        let target = SupportDrafts.Target(checkPath: check?.expectedPath, bundleID: check?.bundleID, copyReview: group != nil,
                                          question: check == nil ? issue?.question : nil)
        session.drafts.open(target, generated: supportDraft(context: context, stepsTried: "",
                                                            assignmentGroup: catalog.support?.draftAssignmentGroup),
                            issue: issue?.question ?? check?.appName, routingRevision: configuration.revision,
                            checkGeneration: check == nil ? nil : configuration.generation, checkExpiresAt: context.checkExpiresAt,
                            evidenceVersion: result?.evidence)
        session.showDraft()
        notice = ""
        updateDeviceVisibility()
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        notice = NSPasteboard.general.setString(session.drafts.textForHandoff(at: Date(), historical: draftEvidenceIsHistorical),
                                                forType: .string) ?
            "Summary copied. Nothing was sent." : "Couldn’t copy. Select the text and copy it manually."
    }
}

private enum PanelRegion { case top, content, bottom }

private struct PanelHeight: PreferenceKey {
    static let defaultValue: [PanelRegion: CGFloat] = [:]

    static func reduce(value: inout [PanelRegion: CGFloat], nextValue: () -> [PanelRegion: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newest in newest })
    }
}

private struct PanelWindowReader: NSViewRepresentable {
    let changed: (Bool, CGSize?) -> Void

    func makeNSView(context: Context) -> Reader { Reader() }

    func updateNSView(_ view: Reader, context: Context) {
        let first = view.changed == nil
        view.changed = changed
        if first { view.readWindow() }
    }

    final class Reader: NSView {
        var changed: ((Bool, CGSize?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification,
                             NSWindow.didBecomeKeyNotification, NSWindow.didMoveNotification] {
                    NotificationCenter.default.addObserver(self, selector: #selector(readWindow), name: name, object: window)
                }
                NotificationCenter.default.addObserver(self, selector: #selector(closing),
                                                       name: NSWindow.willCloseNotification, object: window)
                NotificationCenter.default.addObserver(self, selector: #selector(readWindow),
                                                       name: NSApplication.didChangeScreenParametersNotification, object: nil)
            }
            readWindow()
        }

        @objc func readWindow() {
            let visible = window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false
            let size = window.flatMap { window in window.screen.map { screen in
                let frame = screen.visibleFrame
                return CGSize(width: max(1, frame.width - 20),
                              height: max(1, min(window.frame.maxY, frame.maxY) - frame.minY - 12))
            } }
            DispatchQueue.main.async { [weak self] in self?.changed?(visible, size) }
        }

        @objc private func closing() {
            DispatchQueue.main.async { [weak self] in self?.changed?(false, nil) }
        }
    }
}
