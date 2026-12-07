import GeneaLogicArchive
import GeneaLogicModel
import SwiftUI

/// The artifact's attached files, with an "Attach File…" action that adds another
/// file to *this* artifact (attach-to-existing). Attached files get a default role
/// (slice 32) that's corrected afterward via each row's ⋯ ▸ Role menu. Creating a
/// new artifact instead is the toolbar `+` (Add Media); the two are distinct verbs
/// multiplexed over one importer via `ArchiveModel.ImportMode`.
struct FilesSection: View {
    @Environment(ArchiveModel.self) private var model
    let artifactID: ArtifactID
    let files: [FileEntry]
    @Binding var selectedFileID: FileID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Files")
                    .font(.headline)
                Spacer()
                // A plain Button (not a SwiftUI Menu) so the shared Continuity path can
                // pop **one** connected AppKit menu — Attach File… above the flat scan
                // items — exactly like the toolbar `+`, instead of a SwiftUI menu that
                // then pops a second, disconnected AppKit menu (a slice 32 follow-up).
                // Not `model.perform(.attachFile)`: the menu bar's version goes straight to
                // the importer, because the connected menu can't anchor to a menu item.
                CommandAffordance(
                    command: .attachFile, subject: .artifact(artifactID), opensMenu: true,
                    action: { model.beginAttachOrScan(to: artifactID) })
            }

            if files.isEmpty {
                Text("No files attached. Use Attach File… to add one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                if selectedFileID == nil {
                    Label("Select a file to preview it.", systemImage: "eye")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(files, id: \.uid) { entry in
                        FileRow(
                            artifactID: artifactID, entry: entry,
                            isSelected: entry.uid == selectedFileID,
                            selectedFileID: $selectedFileID)
                    }
                }
            }
        }
        .padding(.top, 8)
    }
}

/// One attached-file row: original name + role badge, with the package-assigned
/// path and size/format beneath, and a per-file actions menu. Clicking the row
/// selects it as the previewed document (highlighted while selected). The menu
/// covers export (Open in Default App, Save a Copy…, separate window) and editing
/// (Replace…/Delete). Delete is destructive but **undoable** (the engine stages the
/// bytes), so it confirms once rather than blocking.
///
/// Takes `isSelected` to read and the selection binding only to write, so selecting a
/// file redraws the two rows whose highlight changes and no others.
private struct FileRow: View {
    let artifactID: ArtifactID
    let entry: FileEntry
    let isSelected: Bool
    @Binding var selectedFileID: FileID?

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            // The whole left region is one plain Button, so clicking anywhere on the
            // row's text/icon selects it for preview (not just the empty margins).
            // `textSelection` is intentionally omitted — it would swallow the click.
            Button {
                selectedFileID = entry.uid
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "doc")
                        .imageScale(.large)
                        .foregroundStyle(.secondary)
                        // Decorative: VoiceOver read its raw symbol name (89b).
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(entry.originalName)
                                .fontWeight(.medium)
                            RoleBadge(role: entry.role)
                        }
                        Text(subtitle)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to preview")

            Menu {
                FileCommandsMenu(artifactID: artifactID, entry: entry)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .imageScale(.large)
                    .frame(width: Layout.iconButtonHitSize, height: Layout.iconButtonHitSize)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            // Names the image-only ⋯ control for VoiceOver. No `.help` tooltip: the
            // ellipsis is a conventional "more actions" affordance (unlike the
            // trash/pop-out glyphs, which get one), and an identical help string
            // would just make VoiceOver announce "File actions" twice.
            .accessibilityLabel("File actions")
        }
        .hoverRowBackground(isHovering: isHovering, isSelected: isSelected)
        .onHover { isHovering = $0 }
        // The ⋯ menu's contents, on a right-click anywhere on the row (slice 83b).
        .contextMenu { FileCommandsMenu(artifactID: artifactID, entry: entry) }
    }

    private var subtitle: String {
        let size = ByteCountFormatter.string(fromByteCount: entry.byteLength, countStyle: .file)
        return "\(entry.path) · \(entry.format) · \(size)"
    }
}

/// A file's verbs: the Artifact ▸ Selected File items in the same order (slice 82), plus
/// Quick Look (87), which the menu bar has as File ▸ Quick Look on the artifact, opening
/// at the selected file. One menu for every surface that shows a file: a Files row's ⋯
/// and context menus, and the document pane's chip and preview (87's hand-test). The
/// detail view runs them, Replace…'s importer included.
struct FileCommandsMenu: View {
    @Environment(ArchiveModel.self) private var model
    let artifactID: ArtifactID
    let entry: FileEntry

    var body: some View {
        let file = CommandSubject.file(entry.uid, in: artifactID)
        CommandButton(.openFileInWindow, on: file)
        CommandButton(.openFileInDefaultApp, on: file)
        CommandButton(.quickLookFile, on: file)
        CommandButton(.saveFileCopy, on: file)
        CommandButton(.copyFile, on: file)
        CommandButton(.scanFileForMetadata, on: file)
        Divider()
        // Change the file's archival role after the fact (slice 32). A Picker renders the
        // four roles with a checkmark on the current one.
        Picker("Role", selection: roleBinding) {
            ForEach(FileRole.allCases, id: \.self) { role in
                Text(role.displayName).tag(role)
            }
        }
        Divider()
        CommandButton(.replaceFile, on: file)
        CommandButton(.deleteFile, on: file)
    }

    /// Bridges the file's current role to the Role picker: reads `entry.role`
    /// (always fresh — the menu rebuilds from the reloaded record after a change)
    /// and routes a new selection through the undoable `setFileRole`.
    private var roleBinding: Binding<FileRole> {
        Binding(
            get: { entry.role },
            set: { model.setFileRole(entry.uid, in: artifactID, to: $0) })
    }
}

/// A small capsule showing a file's role.
struct RoleBadge: View {
    let role: FileRole

    var body: some View {
        Text(role.displayName)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.secondary.opacity(0.15), in: Capsule())
            .foregroundStyle(.secondary)
    }
}
