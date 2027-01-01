import XCTest

/// Apple's accessibility audit over every state of the app the sample reaches (slice 89).
///
/// Each test launches the app in its UI-test mode (`UITestLaunch`): a fresh sample, and
/// nothing read from or written to the developer's own recents and window states. The
/// walk reaches each state through the menu bar, the command map since slice 82, and the
/// audit fails on any issue that isn't on the reviewed list (`KnownAuditIssue`).
///
/// It takes over the screen while it runs. Run it with the `GeneaLogicAppUITests` scheme.
@MainActor
final class AccessibilityAuditTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-GeneaLogicUITest", "YES", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 30), "The sample's window never opened")
    }

    override func tearDown() async throws {
        app.terminate()
    }

    // MARK: - Windows and areas

    func testWelcomeWindow() throws {
        // Alone on screen, so nothing of the archive's window sits behind it.
        menu("File", "Close")
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
        let welcome = app.windows["Welcome to GeneaLogic"]
        if !welcome.exists { menu("Window", "Welcome to GeneaLogic") }
        XCTAssertTrue(welcome.waitForExistence(timeout: 5))
        audit("Welcome window", subject: welcome)
    }

    func testReviewLanes() throws {
        audit("Archive window, nothing selected")
        select(.reviewName, "Marcus Honner")
        audit("Review: a suggested link")
        select(.reviewFact, "Zelig Feldberg")
        audit("Review: suggested facts")
        select(.reviewRelationship, "Gitla Sternfeld is", prefix: true)
        audit("Review: a suggested relationship")
        select(.reviewDuplicate, "Marcus Hanner")
        audit("Review: duplicates")
    }

    func testArtifactPersonAndTree() throws {
        select(.artifact, "Death of Sidney Feldberg, 1938")
        audit("Artifact")
        select(.person, "Marcus Hanner")
        audit("Person")
        menu("View", "Tree")
        audit("Tree")
    }

    func testTrash() throws {
        select(.artifact, "Family portrait, Brooklyn, 1925 (reverse)")
        menu("File", "Move to Trash")
        menu("File", "Show Trash")
        audit("Trash, one artifact")
    }

    /// A development build, so the checkboxes are off and the line that says why is there.
    func testSettingsWindow() throws {
        menu("GeneaLogic", "Settings…")
        let settings = app.windows.containing(
            .any, identifier: "Automatically check for updates"
        ).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "No Settings window opened")
        audit("Settings window", subject: settings)
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5), "⌘W didn't close Settings")
    }

    func testFilePreviewWindow() throws {
        select(.artifact, "Death of Sidney Feldberg, 1938")
        window.buttons["Open in separate window"].click()
        let preview = app.windows.matching(
            NSPredicate(
                format: "title != %@ AND title != %@", sampleTitle, "Welcome to GeneaLogic")
        ).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10), "No preview window opened")
        audit("File preview window", subject: preview)
    }

    // MARK: - Sheets and popovers

    func testFileMenuSheets() throws {
        sheet("File", "New Person…")
        sheet("File", "Verify Integrity…")
    }

    func testArtifactSheets() throws {
        select(.artifact, "Death of Sidney Feldberg, 1938")
        for item in ["Add Event…", "Add Place…", "Add Person Mentioned…", "Edit Transcript…"] {
            sheet("Artifact", item)
        }
        // A mention's verbs are on its row (slice 83b): the father is unlinked, the
        // subject linked.
        sheet(fromRowStarting: "Solomon Feldberg, Parent", "Resolve…")
        sheet(fromRowStarting: "Sidney Feldberg, Subject", "Edit Mention…")
    }

    func testPersonSheets() throws {
        select(.person, "Marcus Hanner")
        for item in ["Add Name…", "Add Fact…", "Add Relationship…", "Merge Into…"] {
            sheet("Person", item)
        }
    }

    func testReviewSheets() throws {
        select(.reviewName, "Marcus Honner")
        sheet("Review", "This Is Somebody New…")
        select(.reviewDuplicate, "Marcus Hanner")
        sheet("Review", "Merge People…")
    }

    func testTreeFocusPopover() throws {
        menu("View", "Tree")
        menu("View", "Choose Focus…")
        let popover = window.popovers.firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 5), "Choose Focus… showed no popover")
        audit("Popover: Choose Focus…", subject: popover)
        app.typeKey(.escape, modifierFlags: [])
    }

    // MARK: - Getting around

    let sampleTitle = "Hanner Family Sample"
    var window: XCUIElement { app.windows[sampleTitle] }
    var sidebar: XCUIElement { window.outlines["Sidebar"] }

    /// The identifiers on a sidebar row's title (`SidebarRowTitle` in the app).
    enum RowKind: String {
        case artifact, person, reviewName, reviewFact, reviewRelationship, reviewDuplicate
        var identifier: String { "SidebarRowTitle.\(rawValue)" }
    }

    func menu(_ bar: String, _ item: String) {
        let barItem = app.menuBars.menuBarItems[bar]
        barItem.click()
        let menuItem = barItem.menuItems[item]
        XCTAssertTrue(menuItem.waitForExistence(timeout: 2), "No \(bar) ▸ \(item)")
        XCTAssertTrue(menuItem.isEnabled, "\(bar) ▸ \(item) is disabled")
        menuItem.click()
    }

    /// Selects the sidebar row of `kind` whose title is `title`.
    func select(_ kind: RowKind, _ title: String, prefix: Bool = false) {
        let match = NSPredicate(format: prefix ? "value BEGINSWITH %@" : "value == %@", title)
        let text = sidebar.staticTexts.matching(identifier: kind.identifier)
            .matching(match).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5), "No \(kind) row \(title)")
        text.click()
    }

    /// Opens a sheet from the menu bar, audits it, and cancels it.
    func sheet(_ bar: String, _ item: String) {
        menu(bar, item)
        auditSheet(item)
    }

    /// Opens a sheet from a row's context menu, audits it, and cancels it.
    func sheet(fromRowStarting label: String, _ item: String) {
        let row = window.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label))
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No row \(label)")
        row.rightClick()
        let menuItem = app.menuItems[item]
        XCTAssertTrue(menuItem.waitForExistence(timeout: 2), "No \(item) on \(label)")
        menuItem.click()
        auditSheet(item)
    }

    func auditSheet(_ item: String) {
        let sheet = window.sheets.firstMatch
        guard sheet.waitForExistence(timeout: 5) else {
            XCTFail("\(item) showed no sheet")
            return
        }
        audit("Sheet: \(item)", subject: sheet)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "\(item) didn't close on Escape")
    }

    // MARK: - The audit

    /// Audits the app with `subject` (the archive's window by default) as the state's
    /// subject, failing on each issue that isn't a known one.
    func audit(_ state: String, subject: XCUIElement? = nil) {
        XCTContext.runActivity(named: "Audit: \(state)") { _ in
            let scene = scene(subject: subject ?? window)
            var known: [String: Int] = [:]
            do {
                try app.performAccessibilityAudit { issue in
                    let element = try? issue.element?.snapshot()
                    guard let entry = KnownAuditIssue.first(matching: issue, element, in: scene)
                    else {
                        print(
                            "AUDIT-FAIL [\(state)] \(issue.compactDescription) | \(Self.describe(element))"
                        )
                        return false
                    }
                    known[entry.name, default: 0] += 1
                    return true
                }
            } catch {
                XCTFail("The audit of \(state) could not run: \(error)")
            }
            let summary = known.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
            print("AUDIT [\(state)] known — \(summary.joined(separator: "; "))")
        }
    }

    static func describe(_ element: XCUIElementSnapshot?) -> String {
        guard let element else { return "no element" }
        let value = element.value.map { "\($0)" } ?? ""
        return
            "type \(element.elementType.rawValue), id '\(element.identifier)', label '\(element.label)', value '\(value)', frame \(element.frame)"
    }

    /// The groups in a snapshot, to `depth` levels down.
    static func groups(in snapshot: XCUIElementSnapshot, depth: Int) -> [XCUIElementSnapshot] {
        guard depth > 0 else { return [] }
        return snapshot.children.flatMap { child in
            (child.elementType == .group ? [child] : []) + groups(in: child, depth: depth - 1)
        }
    }

    func scene(subject: XCUIElement) -> AuditScene {
        let windows = app.windows.allElementsBoundByIndex.map(\.frame)
        var translucent: [CGRect] = []
        if window.exists {
            let frame = window.frame
            if sidebar.exists {
                translucent.append(
                    CGRect(
                        x: frame.minX, y: frame.minY, width: sidebar.frame.maxX - frame.minX,
                        height: frame.height))
            }
            let toolbar = window.toolbars.firstMatch
            if toolbar.exists {
                translucent.append(
                    CGRect(
                        x: frame.minX, y: frame.minY, width: frame.width,
                        height: toolbar.frame.maxY - frame.minY))
            }
            // The inspector: a full-height column in the window's trailing half. From one
            // snapshot, since a query by index goes stale as the window redraws.
            if let snapshot = try? window.snapshot() {
                translucent += Self.groups(in: snapshot, depth: 8).map(\.frame).filter {
                    abs($0.height - frame.height) < 1 && $0.minX > frame.midX
                }
            }
            // The Tree's control bar, on `.bar`: the strip its depth steppers sit in.
            let depth = window.staticTexts.matching(
                NSPredicate(format: "value BEGINSWITH 'Ancestors:'")
            ).firstMatch
            if depth.exists {
                translucent.append(
                    CGRect(
                        x: frame.minX, y: depth.frame.minY - 10, width: frame.width,
                        height: depth.frame.height + 20))
            }
        }
        let subjectElements = (try? subject.snapshot()).map(AuditScene.keys(in:)) ?? []
        return AuditScene(
            subject: subject.frame, subjectElements: subjectElements, windows: windows,
            translucent: translucent)
    }
}
