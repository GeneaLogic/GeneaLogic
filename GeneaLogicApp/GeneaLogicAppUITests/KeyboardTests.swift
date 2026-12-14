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

    /// The tree zooms from the keyboard: ⌘= and ⌘+ in, ⌘- out, ⌘0 back. Read from the
    /// canvas's accessibility value: a card's frame reaches accessibility unzoomed.
    func testTreeZoomsFromTheKeyboard() throws {
        menu("View", "Tree")
        let canvas = window.scrollViews["ZoomableCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "No tree")
        XCTAssertEqual(canvas.value as? String, "100%")
        for (key, expected) in [("=", "125%"), ("0", "100%"), ("+", "125%"), ("-", "100%")] {
            app.typeKey(key, modifierFlags: .command)
            XCTAssertTrue(
                waitFor { canvas.value as? String == expected },
                "⌘\(key) left the tree at \(canvas.value ?? "nothing"), not \(expected)")
        }
    }

    /// A sheet gives the keyboard back to what had it: the sidebar's list, here.
    func testASheetGivesFocusBack() throws {
        select(.person, "Marcus Hanner")
        XCTAssertEqual(sidebar.value(forKey: "hasKeyboardFocus") as? Bool, true)
        menu("Person", "Add Name…")
        let sheet = window.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertEqual(sidebar.value(forKey: "hasKeyboardFocus") as? Bool, true)
    }

    /// Deleting the selected artifact selects the next one, and the list keeps the
    /// keyboard, so ⌘⌫ works down the list as in Mail.
    func testDeletingTheSelectionSelectsTheNextRow() throws {
        select(.artifact, "Family portrait, Brooklyn, 1925 (reverse)")
        app.typeKey(.delete, modifierFlags: .command)
        let next = sidebar.outlineRows.containing(
            NSPredicate(format: "value BEGINSWITH %@", "Gravestone of Marcus")
        ).firstMatch
        XCTAssertTrue(waitFor { next.isSelected }, "The next row wasn't selected")
        XCTAssertEqual(sidebar.value(forKey: "hasKeyboardFocus") as? Bool, true)
    }

    /// Polls `condition` for a few seconds: a zoom animates, a write lands.
    func waitFor(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }
}
