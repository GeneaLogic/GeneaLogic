import XCTest

/// The keyboard paths slice 89b added, driven with the keyboard alone: no click lands
/// on what they reach. In the audit's class, so they share its launch mode and helpers.
extension AccessibilityAuditTests {
    /// The tree's Choose Focus… popover is worked like Open Quickly: typing filters, the
    /// first match is highlighted, ↑ and ↓ move it, and Return picks.
    func testChooseFocusByKeyboardAlone() throws {
        menu("View", "Tree")
        let focus = window.buttons["Tree focus"]
        XCTAssertTrue(focus.waitForExistence(timeout: 5), "No Tree focus button")

        menu("View", "Choose Focus…")
        let popover = window.popovers.firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 5), "Choose Focus… showed no popover")
        app.typeText("Rose")
        // Down past the end and back: the highlight stops at the ends.
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])

        XCTAssertTrue(popover.waitForNonExistence(timeout: 5), "Return didn't pick")
        XCTAssertEqual(focus.value as? String, "Rose Hanner")
        audit("Tree, refocused by keyboard")
    }

    /// A person-picker sheet picks by keyboard too: Add Relationship… with a name typed
    /// and Return relates the person and closes the sheet.
    func testAddRelationshipByKeyboardAlone() throws {
        select(.person, "Marcus Hanner")
        menu("Person", "Add Relationship…")
        let sheet = window.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "Add Relationship… showed no sheet")
        app.typeText("Zelig")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Return didn't pick")
        XCTAssertTrue(
            window.buttons["Zelig Feldberg"].waitForExistence(timeout: 5),
            "Zelig Feldberg isn't among Marcus Hanner's relationships")
    }
}
