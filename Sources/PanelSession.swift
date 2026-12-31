import Foundation
import Observation

enum PanelSection: String { case ask = "Ask", apps = "Apps", device = "Device" }

@MainActor @Observable
final class PanelSession {
    private(set) var section: PanelSection = .ask
    private var draftSection: PanelSection?
    private var recipientReview: UUID?
    private(set) var handoffReview = UUID()
    var drafts = SupportDrafts()

    func invalidateHandoff() { handoffReview = UUID() }

    var showsDraft: Bool { drafts.isOpen && draftSection == section }

    func select(_ section: PanelSection) {
        invalidateHandoff()
        self.section = section
    }

    func showDraft() {
        invalidateHandoff()
        draftSection = section
        recipientReview = nil
    }

    func resumeDraft() {
        drafts.resume()
        if drafts.isOpen { showDraft() }
    }

    func backFromDraft() {
        invalidateHandoff()
        drafts.back()
        draftSection = nil
        recipientReview = nil
    }

    func confirmRecipient(_ revision: UUID) {
        guard showsDraft else { return }
        invalidateHandoff()
        drafts.confirmRouting(revision)
        recipientReview = revision
    }

    func recipientIsReviewed(_ revision: UUID) -> Bool {
        showsDraft && recipientReview == revision && drafts.routingIsCurrent(revision)
    }

    @discardableResult
    func newQuestion(discardEdits: Bool = false) -> Bool {
        guard discardEdits || !drafts.hasEdits else { return false }
        invalidateHandoff()
        drafts = SupportDrafts()
        draftSection = nil
        recipientReview = nil
        section = .ask
        return true
    }
}
