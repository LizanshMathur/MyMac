import Foundation

struct SupportContact: Decodable, Sendable {
    let mailbox: String?
    let assignmentGroup: String?
    let subject: String?

    var recipient: String? {
        guard let mailbox, mailbox.utf8.count <= 254,
              mailbox.range(of: #"\A[A-Z0-9_+%-]+(?:\.[A-Z0-9_+%-]+)*@[A-Z0-9](?:[A-Z0-9-]*[A-Z0-9])?(?:\.[A-Z0-9](?:[A-Z0-9-]*[A-Z0-9])?)+\z"#,
                            options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return mailbox
    }

    var draftAssignmentGroup: String? { singleLine(assignmentGroup, limit: 160) }

    func composeURL(issue: String?, body: String) -> URL? {
        let subject = singleLine(subject, limit: 120)
            ?? singleLine(issue, limit: 100).map { "My Mac: \($0)" }
            ?? "My Mac support request"
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var components = URLComponents()
        components.scheme = "mailto"
        guard let recipient,
              let encodedSubject = subject.addingPercentEncoding(withAllowedCharacters: unreserved),
              let encodedBody = body.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        components.path = recipient
        components.percentEncodedQuery = "subject=\(encodedSubject)&body=\(encodedBody)"
        // shortcut: bound the compose URL, use the copy fallback for longer drafts.
        guard let url = components.url, url.absoluteString.utf8.count <= 8_192 else { return nil }
        return url
    }

    private func singleLine(_ value: String?, limit: Int) -> String? {
        guard let value else { return nil }
        let text = value.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(limit))
    }
}

struct SubmittedSearch: Sendable {
    let question: String
    let articleID: String?
}

struct SupportRequestContext: Sendable {
    let search: SubmittedSearch?
    let appName: String?
    let evidence: [String]
    let installOutcome: String
    let reviewCopy: String?
    var reviewScope: String? = nil
    var checkExpiresAt: Date? = nil
}

extension SupportRequestContext {
    init(search: SubmittedSearch?, check: AppObservation?, group: AppCheckGroup?, scanStatus: AppInventory.Status?,
         now: Date) {
        let others = group?.copies.filter { $0.expectedPath != check?.expectedPath } ?? []
        let included = others.prefix(5)
        self.init(search: search, appName: check?.appName,
                  evidence: (check.map { [$0.supportEvidence(at: now)] } ?? []) + included.map { $0.supportEvidence(at: now) },
                  installOutcome: "Unknown", reviewCopy: group == nil ? nil : check?.expectedPath)
        checkExpiresAt = (included.compactMap(\.approvalExpiresAt) + [check?.approvalExpiresAt].compactMap { $0 }).min()
        if group != nil {
            let count = others.count + 1
            let scope = scanStatus == .complete ? "\(count) observed copies" : "At least \(count) observed copies; scan incomplete"
            let omitted = others.count - included.count
            reviewScope = scope + (omitted > 0 ? "; \(omitted) other copies omitted from this draft." : ".")
        } else if check != nil {
            switch scanStatus {
            case .partial: reviewScope = "The installed app scan covered only part of the Applications folders."
            case .unavailable: reviewScope = "The installed app scan was unavailable."
            default: break
            }
        }
    }
}

struct SupportDrafts {
    struct Target: Hashable {
        let checkPath: String?
        var bundleID: String? = nil
        var copyReview = false
        var question: String? = nil
    }

    private struct Edit {
        let text: String
        let generated: String
        let issue: String?
        let routingRevision: UUID?
        let checkGeneration: UUID?
        let evidenceVersion: UUID?
        let checkExpiresAt: Date?
    }

    private var edits: [Target: Edit] = [:]
    private var lastEdited: Target?
    private var current: (target: Target, generated: String, issue: String?)?
    private var routingRevision: UUID?
    private var checkGeneration: UUID?
    private var evidenceVersion: UUID?
    private(set) var checkExpiresAt: Date?
    var issue: String? { current?.issue }
    var checkPath: String? { current?.target.checkPath }
    var text = ""
    var isOpen: Bool { current != nil }
    var hasEdits: Bool {
        current.map { text != $0.generated } == true || edits.keys.contains { $0 != current?.target }
    }
    var canResume: Bool { isOpen || lastEdited.flatMap { edits[$0] } != nil }

    mutating func open(_ target: Target, generated: String, issue: String? = nil,
                       routingRevision: UUID? = nil, checkGeneration: UUID? = nil, checkExpiresAt: Date? = nil,
                       evidenceVersion: UUID? = nil) {
        if isOpen { back() }
        current = (target, generated, issue)
        if let edit = edits[target] {
            current?.issue = edit.issue
            text = edit.text
            self.routingRevision = edit.routingRevision
            self.checkGeneration = edit.checkGeneration
            self.evidenceVersion = edit.evidenceVersion
            self.checkExpiresAt = edit.checkExpiresAt
        } else {
            text = generated
            self.routingRevision = routingRevision
            self.checkGeneration = checkGeneration
            self.evidenceVersion = evidenceVersion
            self.checkExpiresAt = checkExpiresAt
        }
    }

    func routingIsCurrent(_ revision: UUID) -> Bool {
        isOpen && routingRevision == revision
    }

    func hasStaleCheck(_ generation: UUID) -> Bool {
        checkGeneration.map { $0 != generation } ?? false
    }

    func hasExpiredCheck(at now: Date) -> Bool {
        checkExpiresAt.map { now > $0 } ?? false
    }

    func hasHistoricalEvidence(_ version: UUID) -> Bool {
        evidenceVersion.map { $0 != version } ?? false
    }

    func textForHandoff(at now: Date, historical: Bool = false) -> String {
        var notices: [String] = []
        if historical { notices.append("The local app evidence is historical. Recheck for current results.") }
        if hasExpiredCheck(at: now) {
            notices.append("Snapshot approval expired. Any version comparison in this draft is historical. Recheck for current approval.")
        }
        return (notices + [text]).joined(separator: "\n\n")
    }

    mutating func confirmRouting(_ revision: UUID) {
        guard isOpen else { return }
        routingRevision = revision
    }

    mutating func resume() {
        guard !isOpen, let lastEdited, let edit = edits[lastEdited] else { return }
        open(lastEdited, generated: edit.generated)
    }

    mutating func back() {
        if let current {
            if text != current.generated {
                edits[current.target] = Edit(text: text, generated: current.generated, issue: current.issue,
                                             routingRevision: routingRevision, checkGeneration: checkGeneration,
                                             evidenceVersion: evidenceVersion, checkExpiresAt: checkExpiresAt)
                lastEdited = current.target
            } else {
                edits[current.target] = nil
                if lastEdited == current.target { lastEdited = edits.keys.first }
            }
        }
        current = nil
        routingRevision = nil
        checkGeneration = nil
        evidenceVersion = nil
        checkExpiresAt = nil
        text = ""
    }
}

func supportDraft(context: SupportRequestContext, stepsTried: String, assignmentGroup: String? = nil) -> String {
    let issue = context.search?.question.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let tried = stepsTried.trimmingCharacters(in: .whitespacesAndNewlines)
    var lines = ["Issue or question: \(issue.isEmpty ? context.appName ?? "Not provided" : String(issue.prefix(500)))"]
    if let articleID = context.search?.articleID {
        lines.append("Reviewed reference: \(articleID)")
    }
    lines.append("Steps reported tried: \(tried.isEmpty ? "Not reported." : String(tried.prefix(1000)))")
    if let appName = context.appName { lines.append("App checked: \(appName)") }
    if let reviewCopy = context.reviewCopy {
        lines.append("Reason for review: Multiple local copies with the same bundle identifier.")
        lines.append("Selected copy for review: \(reviewCopy)")
    }
    if let scope = context.reviewScope { lines.append(scope) }
    lines.append(contentsOf: context.evidence.map { "Local check: \($0)" })
    lines.append("Install outcome: \(context.installOutcome)")
    if let assignmentGroup { lines.append("Assignment group: \(assignmentGroup)") }
    return lines.joined(separator: "\n")
}
