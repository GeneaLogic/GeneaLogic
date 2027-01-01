import AppKit
import GeneaLogicArchive
import SwiftUI

/// The menu bar. New/Open present AppKit panels and then open a window for the
/// result, so they work with **no window present** (no `ensureWindow` dance — that
/// was slice 3's workaround, now unnecessary). Every archive verb is an
/// `ArchiveCommand` on whichever archive window is key, via `@FocusedValue`, and is
/// spelled there, not here (slice 82).
struct ArchiveCommands: Commands {
    @Environment(\.openURL) private var openURL
    @FocusedValue(\.archiveModel) private var activeModel
    /// The persisted recents, read here so File ▸ Open Recent updates live as
    /// archives are opened (the store is `@Observable`).
    @State private var bookmarks = ArchiveBookmarks.shared
    /// Read here so Check for Updates… is disabled while a check is going.
    @State private var updater = AppUpdater.shared

    var body: some Commands {
        // The standard item and panel, with the version said in full (slice 102).
        CommandGroup(replacing: .appInfo) {
            Button("About GeneaLogic") {
                NSApp.orderFrontStandardAboutPanel(
                    options: BuildVersion.aboutPanelOptions(for: .current))
            }
            // These two are about the app, not an archive, so they are plain items, as New
            // Archive… is (slices 104, 105).
            Button("Check for Updates…") { updater.checkNow() }
                .disabled(!updater.canCheck)
            Button("Install Command Line Tool…") {
                Task { await CommandLineToolInstall.shared.run() }
            }
        }

        CommandGroup(replacing: .newItem) {
            Button("New Archive…") { newArchive() }
                .keyboardShortcut("n", modifiers: [.command])

            Button("Open Archive…") { openArchive() }
                .keyboardShortcut("o", modifiers: [.command])

            openRecentMenu
        }

        CommandGroup(after: .newItem) {
            Divider()
            item(.addArtifact)
            item(.newPerson)
            Divider()
            // Finder's, in its File menu (slice 87).
            item(.quickLook)
            Divider()
            item(.verifyIntegrity)
            item(.showTrash)
            item(.emptyTrash)
            DeleteMenuItem(model: activeModel)
        }

        // The window has no Find of its own: the Edit menu's Find submenu comes with a
        // text view, and the sidebar's `.searchable` field takes no key (measured).
        CommandGroup(after: .pasteboard) {
            Divider()
            item(.find)
        }

        viewMenuAdditions
        artifactMenu
        personMenu
        reviewMenu
        helpMenu
    }

    /// The menu-bar item for `command`, on the key window's model.
    private func item(_ command: ArchiveCommand) -> CommandMenuItem {
        CommandMenuItem(command: command, model: activeModel)
    }

    // MARK: - Help menu

    /// Until the user guide exists (#50), Help points at the project page, whose README
    /// is the guide for now, and at the issue templates (slice 81, G8). Not "GeneaLogic
    /// Help": that name promises a guide. The menu's search field is the system's.
    private var helpMenu: some Commands {
        CommandGroup(replacing: .help) {
            Button("GeneaLogic on GitHub") { openURL(ProjectLinks.home) }
            Button("Report an Issue…") { openURL(ProjectLinks.newIssue) }
        }
    }

    // MARK: - View menu (tabs, inspector toggle, sort)

    /// The four tabs on ⌘1–⌘4 (G2) above the standard **View** menu's Show Sidebar, then
    /// the inspector toggle, Sort Artifacts By and Filter Artifacts after it.
    private var viewMenuAdditions: some Commands {
        Group {
            CommandGroup(before: .sidebar) {
                ForEach(ArchiveTab.numbered) { tab in
                    TabMenuItem(tab: tab, model: activeModel)
                }
                Divider()
            }

            CommandGroup(after: .sidebar) {
                item(.toggleInspector)

                // **Each names the section it acts on** (89's hand-test). Since slice 84 the
                // one sidebar shows Review, Artifacts and People together, on every area,
                // so a bare "Sort By" named no list, and gating it on the area greyed it
                // out with the Artifacts section in view. A section that gains a sort or a
                // filter gets its own pair (Sort People By…); past a few, a submenu each.
                Menu("Sort Artifacts By") {
                    // Same two pickers as the sidebar Sort menu (shared `SortPickers`).
                    SortPickers(key: sortKeyBinding, ascending: sortAscendingBinding)
                }
                .disabled(!hasArchive)

                // The header's Filter menu, here too (slice 89): a sidebar section header
                // reaches accessibility as one element, so its menu was out of reach.
                Menu("Filter Artifacts") {
                    if let activeModel { ArtifactFilterItems(model: activeModel) }
                }
                .disabled(!hasArchive || activeModel?.canFilterArtifacts != true)

                // No Tree menu (slice 83, fork 5): a card's verbs act on the card, and
                // what has a menu-bar subject, the focus and the depths, goes here.
                Divider()
                item(.moreAncestors)
                item(.fewerAncestors)
                item(.moreDescendants)
                item(.fewerDescendants)
                item(.chooseFocus)
                item(.zoomIn)
                item(.zoomOut)
                item(.actualSize)
            }
        }
    }

    // MARK: - Artifact menu

    /// The verbs on the selected artifact (F6, slice 82). Each item is off with no
    /// selection, off the Artifacts tab, and while a sheet is up.
    private var artifactMenu: some Commands {
        CommandMenu("Artifact") {
            item(.addEvent)
            item(.addPlace)
            item(.addMention)
            item(.editTranscript)
            item(.attachFile)

            Menu("Selected File") {
                // AppKit greys a submenu's *title* only when every child is disabled,
                // which each item is, on its own, with no file selected.
                item(.openFileInWindow)
                item(.openFileInDefaultApp)
                item(.saveFileCopy)
                item(.copyFile)
                item(.scanFileForMetadata)
                Divider()
                item(.replaceFile)
                item(.deleteFile)
            }
        }
    }

    // MARK: - Person menu

    /// The verbs on the selected person (slice 82), the People tab's counterpart of the
    /// Artifact menu, as Mail has a menu for each of Message and Mailbox.
    private var personMenu: some Commands {
        CommandMenu("Person") {
            item(.addName)
            item(.addFact)
            item(.addRelationship)
            Divider()
            item(.showInTree)
            item(.showInPeople)
            Divider()
            item(.mergePerson)
        }
    }

    // MARK: - Review menu

    /// The verbs on the selected row of Review's worklist (slice 83). A menu of its own:
    /// they act on a suggestion, which is neither an artifact nor a person.
    private var reviewMenu: some Commands {
        CommandMenu("Review") {
            item(.acceptSuggestion)
            item(.declineSuggestion)
            Divider()
            item(.mergeDuplicate)
            item(.somebodyNew)
            Divider()
            item(.refreshReview)
        }
    }

    /// Whether a command on a whole sidebar section (Sort Artifacts By, Filter Artifacts)
    /// has one to act on: an archive window is in front. Not the area, since slice 84
    /// shows every section on every area.
    private var hasArchive: Bool {
        activeModel?.archive != nil
    }

    private var sortKeyBinding: Binding<ArchiveModel.ArtifactSortKey> {
        Binding(get: { activeModel?.sortKey ?? .title }, set: { activeModel?.sortKey = $0 })
    }

    private var sortAscendingBinding: Binding<Bool> {
        Binding(
            get: { activeModel?.sortAscending ?? true }, set: { activeModel?.sortAscending = $0 })
    }

    /// File ▸ Open Recent — the persisted recent archives, plus Clear Menu.
    /// Disabled (showing only a dimmed Clear) when there are none.
    @ViewBuilder
    private var openRecentMenu: some View {
        let recents = bookmarks.recentURLs()
        Menu("Open Recent") {
            ForEach(recents, id: \.self) { url in
                Button(url.deletingPathExtension().lastPathComponent) { openRecent(url) }
            }
            if !recents.isEmpty {
                Divider()
                Button("Clear Menu") { bookmarks.clearRecents() }
            }
        }
        .disabled(recents.isEmpty)
    }

    /// Reopens a recent archive: re-derives access from its bookmark, then opens a
    /// window for it (the value group de-duplicates, so a recent that's already
    /// open just focuses its window). A bookmark that no longer resolves still
    /// opens a window — which then shows the "can no longer reach this archive"
    /// state — and `resolve` prunes the dead entry from the menu.
    private func openRecent(_ url: URL) {
        // `reopenRecent` re-derives access + bumps Recent (the shared policy); the
        // value group de-dups so a recent that's already open just focuses its window.
        ArchiveOpenCoordinator.shared.open(ArchiveAccessStore.shared.reopenRecent(url))
    }

    /// Create-on-disk, then open a window for the new archive. The window opens
    /// the just-created package itself (uniform with every other open path).
    private func newArchive() {
        guard let location = ArchiveLauncher.newArchiveLocation() else { return }
        do {
            ArchiveOpenCoordinator.shared.open(try ArchiveLauncher.create(at: location))
        } catch {
            presentFailure("Couldn't create the archive.", error)
        }
    }

    private func openArchive() {
        guard let url = ArchiveLauncher.openPanelURL() else { return }
        // Acquire on the original scoped URL; the coordinator canonicalizes the window
        // value.
        ArchiveAccessStore.shared.acquire(url)
        ArchiveOpenCoordinator.shared.open(url)
    }

    /// A `Commands` body isn't a view, so it can't host a SwiftUI `.alert`;
    /// surface the rare create failure with an AppKit alert instead.
    private func presentFailure(_ message: String, _ error: Error) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = (error as? ArchiveError)?.description ?? String(describing: error)
        alert.runModal()
    }
}

/// File's one Delete item: its label follows the tab (slice 83, fork 1), which is what lets
/// ⌘⌫ show on it. Two items would each hide the other's key (`ownsShortcut`). Review's
/// ⌘⌫ is Decline Suggestion's, and this item is dim there.
private struct DeleteMenuItem: View {
    let model: ArchiveModel?

    var body: some View {
        if let command = model.flatMap({ ArchiveCommand.delete(on: $0.activeTab) }) {
            CommandMenuItem(command: command, model: model)
        } else {
            Button(ArchiveCommand.idleDeleteTitle) {}
                .disabled(true)
        }
    }
}

/// A View-menu tab item: a checkmark on the tab that is showing, and ⌘1–⌘4 (G2).
private struct TabMenuItem: View {
    let tab: ArchiveTab
    let model: ArchiveModel?

    var body: some View {
        let command = ArchiveCommand.showTab(tab)
        let context = model?.commandContext(for: command) ?? CommandContext()
        Toggle(
            command.title,
            isOn: Binding(
                get: { context.hasArchive && context.activeTab == tab },
                set: { _ in
                    if NSApp.keyWindowIsUnderModal {
                        NSSound.beep()
                    } else {
                        model?.perform(command)
                    }
                })
        )
        .keyboardShortcut(command.shortcut)
        .disabled(!context.isAvailable(command))
    }
}
