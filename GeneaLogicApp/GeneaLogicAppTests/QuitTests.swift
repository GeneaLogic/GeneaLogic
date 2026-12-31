import AppKit
import GeneaLogicModel
import SwiftUI
import Testing

@testable import GeneaLogicApp
@testable import GeneaLogicArchive

/// Slice 97 — quitting, or closing the window, loses nothing that was typed or queued.
@MainActor
@Suite struct QuitTests {

    // MARK: - Holding the quit

    @Test func aQuitWithNothingToSaveGoesStraightThrough() throws {
        let staged = try Staged()
        defer { staged.cleanUp() }
        #expect(staged.quit() == .terminateNow)
        #expect(staged.replies.isEmpty)
    }

    /// An edit held up by another process is on disk before the app may go.
    @Test func aQuitWaitsForAQueuedEdit() async throws {
        let staged = try Staged()
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")

        try await AppTestSupport.withCompetitor(holdingTheLockAt: staged.root) {
            staged.model.updateMetadata(of: id) { $0.title = "After" }
            #expect(staged.quit() == .terminateLater)
            try await Task.sleep(for: .milliseconds(100))
            #expect(staged.replies.isEmpty)
        }
        #expect(await staged.reply() == true)
        #expect(try staged.titleOnDisk(id) == "After")
    }

    @Test func aQuitWaitsForAWindowAlreadyClosed() async throws {
        let staged = try Staged()
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        staged.model.windowDidOpen()

        try await AppTestSupport.withCompetitor(holdingTheLockAt: staged.root) {
            staged.model.updateMetadata(of: id) { $0.title = "After" }
            staged.model.windowDidClose()
            #expect(staged.quit() == .terminateLater)
        }
        #expect(await staged.reply() == true)
        #expect(try staged.titleOnDisk(id) == "After")
    }

    // MARK: - The panel

    /// What landed stays, the rest is left out without an error, and the edit queued
    /// behind the import is written.
    @Test func stoppingAnImportStillWritesTheEditBehindIt() async throws {
        let staged = try Staged(grace: .zero)
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        let files = try staged.makeFiles(5)
        staged.panel.answer = { content in
            guard case .adding = content.work else { return nil }
            return .stopAdding
        }

        try await AppTestSupport.withBatch(
            of: staged.model, heldAfter: 2,
            start: {
                staged.model.ingest(files)
                staged.model.updateMetadata(of: id) { $0.title = "After" }
            }
        ) { gate in
            #expect(staged.quit() == .terminateLater)
            #expect(await AppTestSupport.poll { staged.pending.adding == nil })
            gate.open()
            #expect(await staged.reply() == true)
        }

        #expect(try staged.artifactsOnDisk() - 1 == 2)
        #expect(try staged.titleOnDisk(id) == "After")
        #expect(staged.model.actionError == nil)
        #expect(staged.model.fileBatches.isEmpty)
        #expect(staged.panel.shown.contains { $0.message.contains("2 of 5 added") })
    }

    @Test func dontQuitLetsTheImportFinish() async throws {
        let staged = try Staged(grace: .zero)
        defer { staged.cleanUp() }
        let files = try staged.makeFiles(40)
        staged.panel.answer = { _ in .dontQuit }

        staged.model.ingest(files)
        #expect(staged.quit() == .terminateLater)
        #expect(await staged.reply() == false)
        await staged.model.writesSettled()
        #expect(try staged.artifactsOnDisk() == 40)
    }

    /// Left alone, the panel closes itself and the quit goes ahead.
    @Test func anImportLeftAloneFinishesAndQuits() async throws {
        let staged = try Staged(grace: .zero)
        defer { staged.cleanUp() }
        staged.model.ingest(try staged.makeFiles(40))
        #expect(staged.quit() == .terminateLater)
        #expect(await staged.reply() == true)
        #expect(try staged.artifactsOnDisk() == 40)
    }

    /// Stopped, and then the app stays after all: what was left out is said.
    @Test func aStoppedImportIsReportedIfTheAppStays() async throws {
        let staged = try Staged(grace: .zero)
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        let files = try staged.makeFiles(5)
        // The edit behind the import waits for as long as the second panel takes to come up.
        staged.archive.lockTimeout = 60
        staged.panel.answer = { content in
            if case .adding = content.work { .stopAdding } else { .dontQuit }
        }

        try await AppTestSupport.withBatch(
            of: staged.model, heldAfter: 2,
            start: {
                staged.model.ingest(files)
                staged.model.updateMetadata(of: id) { $0.title = "After" }
            }
        ) { gate in
            try await AppTestSupport.withCompetitor(holdingTheLockAt: staged.root) {
                #expect(staged.quit() == .terminateLater)
                #expect(await AppTestSupport.poll { staged.pending.adding == nil })
                gate.open()
                #expect(await staged.reply() == false)
            }
        }
        #expect(await AppTestSupport.poll { staged.model.actionInfo != nil })

        let notice = try #require(staged.model.actionInfo)
        #expect(notice.hasPrefix("3 of 5 files weren’t added"), "got: \(notice)")
        #expect(try staged.artifactsOnDisk() - 1 == 2)
        #expect(staged.model.actionError == nil)
    }

    /// An app on its way out can't be answered, so it asks nothing.
    @Test func anExitShowsNoAlert() async throws {
        let staged = try Staged(grace: .zero)
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        staged.archive.lockTimeout = 0.1
        staged.model.windowDidOpen()
        staged.pending.isExiting = true

        try await AppTestSupport.withCompetitor(holdingTheLockAt: staged.root) {
            staged.model.updateMetadata(of: id) { $0.title = "After" }
            staged.model.windowDidClose()
            #expect(staged.quit() == .terminateLater)
            _ = await staged.reply()
        }
        #expect(staged.panel.shown.isEmpty)
        #expect(staged.windowless.isEmpty)
    }

    /// Any other write gets the panel with no way to stop it, and hears who is in the way.
    @Test func aSlowEditOffersNoStop() async throws {
        let staged = try Staged(grace: .milliseconds(50))
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")

        try await AppTestSupport.withCompetitor(holdingTheLockAt: staged.root) {
            staged.model.updateMetadata(of: id) { $0.title = "After" }
            #expect(staged.quit() == .terminateLater)
            #expect(
                await AppTestSupport.poll {
                    staged.panel.shown.contains(
                        QuitPanelContent(work: .saving(isWaitingOnAnotherProcess: true)))
                })
        }
        #expect(await staged.reply() == true)
        #expect(staged.panel.shown.allSatisfy { !$0.offersStop })
    }

    /// A scan's pages exist nowhere else, so nothing offers to leave them out.
    @Test func aScanCantBeStopped() async throws {
        let staged = try Staged(grace: .zero)
        defer { staged.cleanUp() }
        let pages = try staged.makeFiles(20)
        staged.model.ingestScanned(pages, mode: .addMedia)
        #expect(staged.pending.adding == nil)
        staged.pending.stopAdding()
        await staged.model.writesSettled()
        #expect(try staged.artifactsOnDisk() == 20)
        #expect(staged.model.keptScans.isEmpty)
    }

    // MARK: - A write that fails

    @Test func aFailedWriteCallsOffTheQuit() async throws {
        let staged = try Staged()
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        staged.archive.lockTimeout = 0.1

        try await AppTestSupport.withCompetitor(holdingTheLockAt: staged.root) {
            staged.model.updateMetadata(of: id) { $0.title = "After" }
            #expect(staged.quit() == .terminateLater)
            #expect(await staged.reply() == false)
        }
        #expect(staged.model.actionError != nil)
        #expect(staged.windowless.isEmpty)
    }

    /// Its window has closed, so the app shows the error, and names the archive.
    @Test func aFailureWithNoWindowIsShownByTheApp() async throws {
        let staged = try Staged()
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        staged.archive.lockTimeout = 0.1
        staged.model.windowDidOpen()

        try await AppTestSupport.withCompetitor(holdingTheLockAt: staged.root) {
            staged.model.updateMetadata(of: id) { $0.title = "After" }
            staged.model.windowDidClose()
            #expect(staged.quit() == .terminateLater)
            #expect(await staged.reply() == false)
        }
        await staged.model.writesSettled()
        #expect(staged.windowless.map(\.archiveName) == [staged.root.lastPathComponent])
        #expect(staged.model.actionError == nil)
    }

    // MARK: - Text in a field

    @Test func aQuitSavesTheFieldBeingTypedIn() async throws {
        let staged = try Staged()
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        let window = try await staged.fieldsWindow(for: id)
        defer { window.close() }
        try await staged.type("After", over: "Before", in: window)
        #expect(staged.archive.artifact(withID: id)?.title == "Before")

        #expect(staged.quit() == .terminateLater)
        #expect(await staged.reply() == true)
        #expect(try staged.titleOnDisk(id) == "After")
    }

    /// The quit is called off, the user types on, and then the write it queued lands.
    @Test func typingAfterDontQuitSurvivesTheWriteLanding() async throws {
        let staged = try Staged(grace: .zero)
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        let window = try await staged.fieldsWindow(for: id)
        try await staged.type("After", over: "Before", in: window)
        staged.panel.answer = { _ in .dontQuit }

        try await AppTestSupport.withCompetitor(holdingTheLockAt: staged.root) {
            #expect(staged.quit() == .terminateLater)
            #expect(await staged.reply() == false)
            try await staged.type("After, and more", over: "After", in: window)
        }
        await staged.model.writesSettled()
        #expect(try staged.titleOnDisk(id) == "After")
        try staged.show(id, in: window)
        try await Task.sleep(for: .milliseconds(50))

        window.contentView = nil
        window.close()
        #expect(await AppTestSupport.poll { (try? staged.titleOnDisk(id)) == "After, and more" })
    }

    /// Text the record put in a field is not the user's to save: read back from the field,
    /// this tag would become two.
    @Test func anotherWritersTagsAreNotRewritten() async throws {
        let staged = try Staged()
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        let window = try await staged.fieldsWindow(for: id)
        #expect(await AppTestSupport.poll { !staged.model.fieldEdits.isEmpty })
        _ = try staged.archive.updateMetadata(of: id) { $0.tags = ["Smith, John"] }
        try staged.show(id, in: window)
        #expect(await AppTestSupport.poll { staged.shows("Smith, John", in: window) })

        #expect(staged.quit() == .terminateNow)
        window.contentView = nil
        window.close()
        try await Task.sleep(for: .milliseconds(100))
        #expect(staged.archive.artifact(withID: id)?.tags == ["Smith, John"])
    }

    /// Closing the window, or leaving the area, takes the fields away with the focus
    /// still in one.
    @Test func fieldsThatGoAwaySaveTheOneBeingTypedIn() async throws {
        let staged = try Staged()
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        let window = try await staged.fieldsWindow(for: id)
        try await staged.type("After", over: "Before", in: window)

        window.contentView = nil
        window.close()
        #expect(await AppTestSupport.poll { (try? staged.titleOnDisk(id)) == "After" })
        #expect(staged.model.fieldEdits.isEmpty)
    }

    /// The whole window, whose inspector goes away after the rest of it: access to the
    /// archive lasts until the text is saved. The archives here need no access to be
    /// written, so this looks at when it is given up.
    @Test func closingTheWindowKeepsItsAccessUntilTheTypingIsSaved() async throws {
        let staged = try Staged()
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        let window = try await staged.archiveWindow(showing: id)
        defer { staged.forgetWindowState() }
        try await staged.type("After", over: "Before", in: window)

        try await AppTestSupport.withCompetitor(holdingTheLockAt: staged.root) {
            window.performClose(nil)
            try await Task.sleep(for: .milliseconds(300))
            #expect(ArchiveAccessStore.shared.isHolding(staged.root))
        }
        #expect(
            await AppTestSupport.poll { !ArchiveAccessStore.shared.isHolding(staged.root) })
        #expect(try staged.titleOnDisk(id) == "After")
    }

    /// An import that ends selects what it added, whoever is typing.
    @Test func showingAnotherArtifactSavesTheFieldBeingTypedIn() async throws {
        let staged = try Staged()
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        let other = try staged.addArtifact("Other")
        let window = try await staged.fieldsWindow(for: id)
        defer { window.close() }
        try await staged.type("After", over: "Before", in: window)

        try staged.show(other, in: window)
        #expect(await AppTestSupport.poll { (try? staged.titleOnDisk(id)) == "After" })
        #expect(try staged.titleOnDisk(other) == "Other")
        #expect(staged.model.fieldEdits.count == 1)
    }

    /// An artifact that went away under the cursor has nowhere to save to, which is no
    /// error of the user's.
    @Test func fieldsOfAnArtifactThatIsGoneSaveNothing() async throws {
        let staged = try Staged()
        defer { staged.cleanUp() }
        let id = try staged.addArtifact("Before")
        let window = try await staged.fieldsWindow(for: id)
        try await staged.type("After", over: "Before", in: window)
        _ = try staged.archive.removeArtifact(id)

        window.contentView = nil
        window.close()
        try await Task.sleep(for: .milliseconds(100))
        #expect(staged.model.actionError == nil)
    }
}

/// One archive with a quit of its own, so suites running beside this one aren't waited for.
@MainActor
private final class Staged {
    let model: ArchiveModel
    let root: URL
    let archive: Archive
    let pending = PendingWrites()
    let panel = FakePanel()
    private(set) var replies: [Bool] = []
    private(set) var windowless: [WindowlessError] = []
    private let coordinator: QuitCoordinator
    private let folder: URL
    private let identity: String

    init(grace: Duration = .seconds(30)) throws {
        (model, root) = try AppTestSupport.makeModel(undo: false)
        archive = try #require(model.archive)
        identity = ArchiveBookmarks.identity(of: root)
        coordinator = QuitCoordinator(pending: pending, panel: panel, grace: grace)
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("genealogic-quit-tests-\(UUID().uuidString)")
        model.pendingWrites = pending
        pending.presentWithoutWindow = { [unowned self] in windowless.append($0) }
    }

    func cleanUp() {
        AppTestSupport.remove(root)
        try? FileManager.default.removeItem(at: folder)
    }

    func quit() -> NSApplication.TerminateReply {
        coordinator.shouldTerminate { [unowned self] in replies.append($0) }
    }

    /// The held quit's one answer.
    func reply() async -> Bool? {
        _ = await AppTestSupport.poll(for: .seconds(30)) { !replies.isEmpty }
        #expect(replies.count == 1)
        return replies.first
    }

    func addArtifact(_ title: String) throws -> ArtifactID {
        try archive.addArtifact(ArtifactDraft(title: title, mediaType: .image)).uid
    }

    func makeFiles(_ count: Int) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try (0..<count).map { index in
            let file = folder.appendingPathComponent("page-\(index).txt")
            try Data("page \(index)".utf8).write(to: file)
            return file
        }
    }

    /// Read by a second `Archive`, as the next launch would.
    func titleOnDisk(_ id: ArtifactID) throws -> String? {
        try Archive.open(at: root).artifact(withID: id)?.title
    }

    func artifactsOnDisk() throws -> Int { try Archive.open(at: root).artifacts().count }

    /// The inspector's fields for `id`, in a real window.
    func fieldsWindow(for id: ArtifactID) async throws -> NSWindow {
        model.windowDidOpen()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 500), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: try inspector(id))
        window.orderFrontRegardless()
        return window
    }

    /// The archive's own window, opened by the app's scene on `id`. A view in a window of
    /// the test's goes away all at once when it closes, which a scene's does not.
    func archiveWindow(showing id: ArtifactID) async throws -> NSWindow {
        var state = WindowState()
        state.selectedArtifactID = id.description
        ArchiveBookmarks.shared.setWindowState(state, forIdentity: identity)
        ArchiveOpenCoordinator.shared.open(root)

        let title = root.deletingPathExtension().lastPathComponent
        var window: NSWindow?
        _ = await AppTestSupport.poll(for: .seconds(30)) {
            window = NSApp.windows.first { $0.title == title }
            return window != nil
        }
        return try #require(window)
    }

    /// Takes the archive's record out of the app's defaults.
    func forgetWindowState() {
        let key = "archiveWindowStates"
        var states = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        states[identity] = nil
        UserDefaults.standard.set(states, forKey: key)
    }

    func show(_ id: ArtifactID, in window: NSWindow) throws {
        try #require(window.contentView as? NSHostingView<Inspector>).rootView = try inspector(id)
    }

    /// The whole inspector, since it is what tells one artifact's fields from another's.
    private func inspector(_ id: ArtifactID) throws -> Inspector {
        Inspector(model: model, artifact: try #require(archive.artifact(withID: id)))
    }

    struct Inspector: View {
        let model: ArchiveModel
        let artifact: Artifact

        var body: some View {
            ArtifactInspector(
                artifactID: artifact.uid, slug: "", primaryDate: nil, detail: artifact,
                transcript: nil, files: [], links: [], relationshipSuggestions: [],
                selectedFileID: .constant(nil), sheet: .constant(nil)
            )
            .environment(model)
        }
    }

    func shows(_ text: String, in window: NSWindow) -> Bool {
        window.contentView.flatMap { Self.field(showing: text, in: $0) } != nil
    }

    func type(_ text: String, over current: String, in window: NSWindow) async throws {
        var field: NSTextField?
        #expect(
            await AppTestSupport.poll {
                field = window.contentView.flatMap { Self.field(showing: current, in: $0) }
                return field != nil
            })
        window.makeFirstResponder(try #require(field))
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(50))
    }

    private static func field(showing text: String, in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable, field.stringValue == text {
            return field
        }
        return view.subviews.lazy.compactMap { self.field(showing: text, in: $0) }.first
    }
}

/// Answers for the user, and keeps what it was asked to show.
@MainActor
private final class FakePanel: QuitPanel {
    /// `nil` leaves the panel up.
    var answer: (QuitPanelContent) -> QuitAnswer? = { _ in nil }
    private(set) var shown: [QuitPanelContent] = []

    func ask(_ content: @escaping @MainActor () -> QuitPanelContent?) async -> QuitAnswer {
        var first: QuitPanelContent?
        while let now = content(), now.offersStop == (first ?? now).offersStop {
            first = first ?? now
            if shown.last != now { shown.append(now) }
            if let answer = answer(now) { return answer }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return .over
    }
}
