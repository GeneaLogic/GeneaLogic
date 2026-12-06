import SwiftUI

/// What VoiceOver is told when an action's result isn't where VoiceOver is (slice 89b,
/// fork 5): a Review decision, a move to the Trash, a merge, damage found, a change from
/// another writer. Not every write: an edit in a field speaks for itself.
enum Announcement {
    /// The last text posted, so tests can read what VoiceOver would have heard.
    @MainActor private(set) static var last: String?

    @MainActor static func post(_ text: String) {
        last = text
        AccessibilityNotification.Announcement(text).post()
    }
}

/// A Review decision on its way to the archive, and what to say when it lands (slice
/// 89b). `before` and `selected` are the worklist and selection as the decision began,
/// so where the selection moves on to can be worked out when it lands.
struct ReviewDecisionAnnouncement {
    /// The verb's outcome: "Confirmed", "Recorded", "Dismissed".
    let outcome: String
    let before: [ReviewTarget]
    let selected: String?

    /// "Confirmed. Next: Marcus Honner." when the selection moves on to `next`, else the
    /// outcome alone.
    func text(next: String?) -> String {
        guard let next else { return "\(outcome)." }
        return "\(outcome). Next: \(next)."
    }
}
