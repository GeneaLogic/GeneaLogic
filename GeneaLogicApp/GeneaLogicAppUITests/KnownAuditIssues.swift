import XCTest

/// What an audit runs against: the part of the screen its state is about, and the parts
/// drawn on a translucent material.
struct AuditScene {
    /// The window, sheet or popover the state is about.
    let subject: CGRect
    /// Each window's frame.
    let windows: [CGRect]
    /// The regions drawn on a material: the sidebar column, the toolbar, the inspector,
    /// the Tree's control bar.
    let translucent: [CGRect]
}

/// One kind of issue the audit reports that is not a defect, and why (slice 89, fork 3).
///
/// **Each entry is a reviewed claim, not an escape hatch.** Add one only with a reason
/// that says why the issue is not the app's to fix, and keep it as narrow as the reason.
/// A real defect is fixed, not listed.
@MainActor
struct KnownAuditIssue {
    let name: String
    let why: String
    let matches: (XCUIAccessibilityAuditIssue, XCUIElementSnapshot?, AuditScene) -> Bool

    static func first(
        matching issue: XCUIAccessibilityAuditIssue, _ element: XCUIElementSnapshot?,
        in scene: AuditScene
    ) -> KnownAuditIssue? {
        all.first { $0.matches(issue, element, scene) }
    }

    static let all: [KnownAuditIssue] = [
        KnownAuditIssue(
            name: "Not part of the state",
            why: """
                The audit covers every window in the app, on screen or not. A window behind a
                sheet, a popover or another window is audited in its own state; here its
                pixels are covered, and a row scrolled out of view has none. So an element
                outside the state's subject is not this state's to judge.
                """,
            matches: { _, element, scene in
                guard let element else { return false }
                return !scene.subject.insetBy(dx: -1, dy: -1).contains(element.frame)
            }),
        KnownAuditIssue(
            name: "Contrast on a translucent material",
            why: """
                The sidebar, the toolbar, the inspector and the Tree's control bar are drawn
                on a material, which shows what is behind it. The audit samples the screen,
                so the same text passes or fails with the wallpaper: in one run a row's
                title failed while the identical title above it passed. The text uses the
                system's label colours, which the system keeps legible on its materials.
                """,
            matches: { issue, element, scene in
                guard issue.auditType == .contrast, let element else { return false }
                return scene.translucent.contains {
                    $0.insetBy(dx: -1, dy: -1).contains(element.frame)
                }
            }),
        KnownAuditIssue(
            name: "SwiftUI's own containers",
            why: """
                SwiftUI wraps a window's content, each split-view column, a sheet's or a
                popover's content, and the search field in unnamed groups, and puts one
                around a single element it hosts: a list's section header, a hosting view's
                root. Nothing in the app's code creates them, and VoiceOver reads the
                elements inside them. A group the app makes is named where it is made.
                """,
            matches: { issue, element, scene in
                guard issue.auditType == .sufficientElementDescription, let element,
                    element.elementType == .group || element.elementType == .popover,
                    element.label.isEmpty
                else { return false }
                let spansAWindow = scene.windows.contains {
                    abs($0.minY - element.frame.minY) < 1
                        && abs($0.height - element.frame.height) < 1
                }
                let fillsTheSubject = element.frame.insetBy(dx: -1, dy: -1).contains(scene.subject)
                let wrapsSearch = element.children.contains { $0.elementType == .searchField }
                let wrapsOneNamedElement =
                    element.children.count == 1 && !element.children[0].label.isEmpty
                return spansAWindow || fillsTheSubject || wrapsSearch || wrapsOneNamedElement
            }),
        KnownAuditIssue(
            name: "ContentUnavailableView's text",
            why: """
                The empty states are SwiftUI's `ContentUnavailableView`, which styles its own
                title and description. The app can't restyle them short of drawing its own.
                """,
            matches: { issue, element, _ in
                guard issue.auditType == .contrast, let element else { return false }
                return contentUnavailableText.contains {
                    (element.value as? String)?.hasPrefix($0) == true
                }
            }),
        KnownAuditIssue(
            name: "AppKit's alert",
            why: """
                A confirmation (Merge People…) is AppKit's alert, built from AppKit's own
                nib (its views' identifiers start `_NS:`) on a material. System-drawn UI is
                outside the audit's scope (spec 89).
                """,
            matches: { issue, element, _ in
                issue.auditType == .contrast && element?.identifier.hasPrefix("_NS:") == true
            }),
        KnownAuditIssue(
            name: "The document itself",
            why: """
                The previewed image is the archived document: a scan's faded ink and the
                words printed on it are what is being preserved. The audit reads them as
                low-contrast, inaccessible text. Their accessible form is the artifact's
                transcript.
                """,
            matches: { issue, element, _ in
                guard issue.auditType == .contrast || issue.auditType == .elementDetection
                else { return false }
                return element?.identifier == "FilePreviewImage"
            }),
        KnownAuditIssue(
            name: "A menu-style Picker",
            why: """
                A SwiftUI `Picker` in a form is AppKit's pop-up button, which the audit
                reports as having no action. VoiceOver opens it with VO-Space (its Show
                Menu action); 89b's VoiceOver walk confirms that by hand.
                """,
            matches: { issue, element, _ in
                issue.auditType == .action && element?.elementType == .popUpButton
            }),
        KnownAuditIssue(
            name: "A parent/child mismatch with no element",
            why: """
                In some of SwiftUI's sheets the audit reports a parent/child mismatch but
                names no element, so neither the test nor the app can say which. 89b looks
                for it with Accessibility Inspector.
                """,
            matches: { issue, element, _ in
                issue.auditType == .parentChild && issue.element == nil && element == nil
            }),
    ]

    /// The titles and descriptions of the empty states the walk reaches.
    static let contentUnavailableText = [
        "Select an Artifact", "Choose an artifact from the list",
        "Archive Is Intact",
    ]
}
