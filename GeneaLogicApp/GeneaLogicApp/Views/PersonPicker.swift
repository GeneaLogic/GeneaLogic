import GeneaLogicArchive
import GeneaLogicModel
import SwiftUI

/// A searchable list of people to pick one from, worked like Open Quickly (slice 89b):
/// the search field keeps focus, ↑ and ↓ move a highlight through the results, and
/// Return picks the highlighted person. The first match is highlighted as you type.
///
/// Shared by every person-picker sheet (`PersonPickerSheet`) and the tree's Choose Focus
/// popover, which had each drawn the field over a stack of buttons that the keyboard
/// could reach only with Full Keyboard Access on, one Tab per person.
struct PersonPickList<Empty: View>: View {
    /// The people to offer, in order. The caller searches; this only presents.
    let results: [PersonSummary]
    @Binding var searchText: String
    /// The trailing call-to-action on each row, e.g. "Link", "Add", "Focus".
    let actionLabel: String
    /// Shown in place of the list when there are no results.
    @ViewBuilder let empty: () -> Empty
    let onSelect: (PersonID) -> Void

    @State private var highlight = PickHighlight()
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PersonSearchField(text: $searchText, isFocused: $isSearchFocused)
                .onKeyPress(.downArrow) { move(by: 1) }
                .onKeyPress(.upArrow) { move(by: -1) }
                .onSubmit { if let person = highlight.person { onSelect(person) } }
            Divider()
            if results.isEmpty {
                empty()
            } else {
                list
            }
        }
        .onAppear {
            highlight.follow(ids)
            isSearchFocused = true
        }
        .onChange(of: ids) { highlight.follow(ids) }
    }

    private var ids: [PersonID] { results.map(\.uid) }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(results, id: \.uid) { person in
                        PersonPickRow(
                            person: person, actionLabel: actionLabel,
                            isHighlighted: person.uid == highlight.person
                        ) {
                            onSelect(person.uid)
                        }
                        .id(person.uid)
                    }
                }
            }
            .onChange(of: highlight.person) { _, person in
                if let person { proxy.scrollTo(person) }
            }
            // Named (slice 89): the stack reached accessibility unnamed.
            .accessibilityElement(children: .contain)
            .accessibilityLabel("People")
        }
    }

    private func move(by offset: Int) -> KeyPress.Result {
        guard !results.isEmpty else { return .ignored }
        highlight.move(by: offset, in: ids)
        // Focus stays in the field, so VoiceOver would otherwise hear nothing as the
        // highlight moves.
        if let person = results.first(where: { $0.uid == highlight.person }) {
            Announcement.post(
                "\(person.displayName ?? "Unnamed person"), \(person.browseSubtitle)")
        }
        return .handled
    }
}

/// Which result a person picker has highlighted (slice 89b), kept apart from the view so
/// its rules are tested: it stays on the same person while the results change around
/// them, and falls back to the first result when they drop out.
struct PickHighlight: Equatable {
    private(set) var person: PersonID?

    /// Keeps the highlight on its person if they're still offered, else the first.
    mutating func follow(_ results: [PersonID]) {
        if let person, results.contains(person) { return }
        person = results.first
    }

    /// Moves the highlight `offset` rows, stopping at either end.
    mutating func move(by offset: Int, in results: [PersonID]) {
        guard !results.isEmpty else {
            person = nil
            return
        }
        let current = person.flatMap { results.firstIndex(of: $0) } ?? 0
        let target = min(max(current + offset, 0), results.count - 1)
        person = results[target]
    }
}

/// A full-row selectable person, in a `PersonPickList`. Shows the display name over its
/// browse subtitle (primary date · fact count) with a trailing accent action label; the
/// whole row is one `.plain` button so it's clickable edge to edge, with the standard
/// hover chrome. The keyboard's highlight draws as a selection.
struct PersonPickRow: View {
    let person: PersonSummary
    /// The trailing call-to-action, e.g. "Link" (resolve) or "Add" (relationship).
    let actionLabel: String
    /// The keyboard's highlight: Return picks this row.
    var isHighlighted = false
    let onSelect: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.displayName ?? "Unnamed person")
                        .fontWeight(.medium)
                    Text(person.browseSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(actionLabel)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverRowBackground(isHovering: isHovering, isSelected: isHighlighted)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }
}

/// The rounded, magnifying-glass "Search people" field shared by the person-picker
/// sheets. A thin wrapper over a plain `TextField` so both sheets present it identically.
struct PersonSearchField: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search people", text: $text, prompt: Text("Search people"))
                .textFieldStyle(.plain)
                .focused(isFocused)
                // Named outright (slice 89): the audit found the field had no name.
                .accessibilityLabel("Search people")
                .accessibilityHint("Up and down arrows choose a person; Return picks.")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .overlay {
            RoundedRectangle(cornerRadius: Layout.rowCornerRadius)
                .stroke(.separator, lineWidth: 0.5)
        }
    }
}
