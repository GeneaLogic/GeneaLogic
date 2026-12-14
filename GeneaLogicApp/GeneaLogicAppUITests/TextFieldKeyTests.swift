import XCTest

/// A command's shortcut typed in a text field is the field's (slice 82, #109). Not in
/// `KeyboardTests`: the field is reached with a click, and what's tested is the key.
extension AccessibilityAuditTests {
    /// ⌘⌫ typed in the sidebar search deletes the text, not the selected artifact.
    func testCommandDeleteInAFieldDeletesText() throws {
        select(.artifact, "Gravestone of Marcus", prefix: true)
        // The Trash row says its count in its name: "Trash", "Trash, 1 item".
        let trash = window.buttons
            .matching(NSPredicate(format: "label == 'Trash' OR label BEGINSWITH 'Trash, '"))
            .firstMatch
        XCTAssertTrue(trash.waitForExistence(timeout: 5), "No Trash row")
        let trashBefore = trash.label
        let search = window.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "No sidebar search")
        search.click()
        app.typeText("Gravestone")
        app.typeKey(.delete, modifierFlags: .command)

        XCTAssertTrue(
            waitFor { !((search.value as? String) ?? "").contains("Gravestone") },
            "⌘⌫ left the search reading \(search.value ?? "nothing")")
        // A move to the Trash lands asynchronously, so give one the time to.
        let row = sidebar.staticTexts.matching(identifier: RowKind.artifact.identifier)
            .matching(NSPredicate(format: "value BEGINSWITH %@", "Gravestone of Marcus"))
            .firstMatch
        XCTAssertFalse(
            waitFor { !row.exists || trash.label != trashBefore },
            "⌘⌫ in the search moved the artifact to the Trash")
        XCTAssertEqual(trash.label, trashBefore)
    }
}
