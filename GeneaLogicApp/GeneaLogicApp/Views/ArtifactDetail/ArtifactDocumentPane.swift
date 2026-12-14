import GeneaLogicArchive
import GeneaLogicModel
import SwiftUI

/// The detail pane's primary content: the artifact's title, the selected file's
/// preview, and — for a multi-file artifact — a strip to switch between files. A
/// metadata-only artifact (no files) shows an attach affordance instead.
struct ArtifactDocumentPane: View {
    @Environment(ArchiveModel.self) private var model
    let artifactID: ArtifactID
    let title: String
    let files: [FileEntry]
    @Binding var selectedFileID: FileID?

    var body: some View {
        VStack(spacing: 0) {
            DocumentHeader(artifactID: artifactID, title: title, selectedFile: selectedFile)
            Divider()
            if files.isEmpty {
                ContentUnavailableView {
                    Label("No Files Yet", systemImage: "tray")
                } description: {
                    Text(
                        "This artifact has no attached files. Attach a document, photo, or "
                            + "scan to see it here.")
                } actions: {
                    // The in-pane Attach File…, with the scan options (see `FilesSection`).
                    Button(ArchiveCommand.attachFile.title) {
                        // Offered as every in-pane surface is (`canOffer`), and asked as
                        // `perform` asks before it opens anything.
                        if model.canPerform(.attachFile, on: .artifact(artifactID)) {
                            model.beginAttachOrScan(to: artifactID)
                        }
                    }
                    .disabled(!model.canOffer(.attachFile, on: .artifact(artifactID)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    // A single file needs no selector.
                    if files.count > 1 {
                        FileSelectorStrip(
                            artifactID: artifactID, files: files, selectedFileID: $selectedFileID)
                        Divider()
                    }
                    DocumentPreview(artifactID: artifactID, title: title, file: selectedFile)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The currently previewed file entry, or `nil` when nothing is selected or the
    /// selection names a file that has gone.
    private var selectedFile: FileEntry? {
        guard let selectedFileID else { return nil }
        return files.first { $0.uid == selectedFileID }
    }
}

/// The artifact's title above the document, with a pop-out button for the file on show.
private struct DocumentHeader: View {
    @Environment(ArchiveModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let artifactID: ArtifactID
    let title: String
    let selectedFile: FileEntry?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.title2)
                .fontWeight(.semibold)
                .lineLimit(1)
                .truncationMode(.tail)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            if let selectedFile {
                Button {
                    ArtifactFileActions(
                        model: model, artifactID: artifactID, openWindow: openWindow
                    )
                    .popOut(selectedFile)
                } label: {
                    Image(systemName: "macwindow.on.rectangle")
                        .frame(width: Layout.iconButtonHitSize, height: Layout.iconButtonHitSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Open in separate window")
                .help("Open this file in a separate window")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

/// Horizontal strip of the artifact's files; selecting one previews it.
private struct FileSelectorStrip: View {
    let artifactID: ArtifactID
    let files: [FileEntry]
    @Binding var selectedFileID: FileID?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(files, id: \.uid) { entry in
                    FileChip(
                        artifactID: artifactID, entry: entry,
                        isSelected: entry.uid == selectedFileID, selectedFileID: $selectedFileID)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
    }
}

/// The selected file's preview, or why there isn't one. Its context menu is the file's
/// (87's hand-test), where the preview's own view has none of its own.
private struct DocumentPreview: View {
    @Environment(ArchiveModel.self) private var model
    let artifactID: ArtifactID
    /// The artifact's title, which an image is read as.
    let title: String
    /// The file to preview: `nil` when nothing is selected.
    let file: FileEntry?

    var body: some View {
        if let file {
            if let url = model.fileURL(of: file.uid, in: artifactID) {
                // `.id` resets the preview's own state (scroll, loaded image) when another
                // file is selected, **or this one's bytes are replaced** (#3): Replace keeps
                // the `uid` and moves the bytes to a new path, and keyed on the `uid` alone
                // the pane kept drawing the old file until you went away and back.
                FilePreviewContent(url: url, name: ArtifactTitle.display(title))
                    .id(PreviewIdentity(file))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contextMenu { FileCommandsMenu(artifactID: artifactID, entry: file) }
            } else {
                ContentUnavailableView(
                    "File Unavailable", systemImage: "exclamationmark.triangle",
                    description: Text("The file's bytes couldn't be found in the archive."))
            }
        } else {
            ContentUnavailableView(
                "Select a File", systemImage: "doc",
                description: Text("Choose a file from the strip above to preview it."))
        }
    }
}

/// A selectable chip in the document pane's file strip: a small icon, the file's
/// name, and its role badge. Highlighted while it's the file being previewed.
///
/// Takes `isSelected` to read and the selection binding only to write, so selecting a
/// file redraws the two chips whose highlight changes and no others.
private struct FileChip: View {
    let artifactID: ArtifactID
    let entry: FileEntry
    let isSelected: Bool
    @Binding var selectedFileID: FileID?

    var body: some View {
        Button {
            selectedFileID = entry.uid
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "doc")
                    .foregroundStyle(.secondary)
                    // Decorative: VoiceOver read its raw symbol name (89b).
                    .accessibilityHidden(true)
                Text(entry.originalName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: Layout.fileNameChipMaxWidth)
                RoleBadge(role: entry.role)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(
                isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: Layout.rowCornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Layout.rowCornerRadius)
                    .stroke(isSelected ? Color.accentColor.opacity(0.5) : .clear, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(entry.originalName)
        .contextMenu { FileCommandsMenu(artifactID: artifactID, entry: entry) }
    }
}

/// What a file's preview is drawn from: the file, where its bytes are, and which bytes.
private struct PreviewIdentity: Hashable {
    let uid: FileID
    let path: String
    let sha256: String

    init(_ file: FileEntry) {
        uid = file.uid
        path = file.path
        sha256 = file.sha256
    }
}
