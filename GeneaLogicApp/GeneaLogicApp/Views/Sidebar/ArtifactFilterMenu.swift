import SwiftUI

/// The Artifacts header's Filter menu (slice 84): the uncatalogued filter, then the
/// archive's tags.
///
/// Each tag is a toggle showing how many artifacts carry it; selected tags AND-combine
/// with each other and with the search field (the engine applies both in one
/// `ArtifactQuery`, ARCHITECTURE.md §5.1). **Uncatalogued Only** narrows the list to the
/// artifacts with no source tier, for a cataloguing pass; it is offered only while
/// there are some. The icon fills while any filter is on, and Clear Filters resets them
/// all, leaving the search alone.
struct ArtifactFilterMenu: View {
    @Environment(ArchiveModel.self) private var model

    var body: some View {
        let isActive = !model.selectedTags.isEmpty || model.uncataloguedOnly
        Menu {
            ArtifactFilterItems(model: model)
        } label: {
            Image(
                systemName: isActive
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle")
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!model.canFilterArtifacts)
        .help("Filter artifacts")
        .accessibilityLabel("Filter")
    }
}

/// Filter's choices, shared by the header's menu and View ▸ Filter Artifacts (slice 89), as
/// `SortPickers` is by Sort's: so the filter has one definition. The menu bar's copy is
/// how VoiceOver and the keyboard reach it, since a sidebar section header reaches
/// accessibility as one element and its menus are lost.
struct ArtifactFilterItems: View {
    @Bindable var model: ArchiveModel

    var body: some View {
        let facets = model.tagFacets
        let uncataloguedCount = model.uncataloguedCount
        if uncataloguedCount > 0 || model.uncataloguedOnly {
            Toggle(isOn: $model.uncataloguedOnly) {
                Text("Uncatalogued Only  (\(uncataloguedCount))")
            }
            .help("Artifacts whose source has not been characterised yet.")
        }
        if !facets.isEmpty {
            Section("Tags") {
                ForEach(facets) { facet in
                    Toggle(isOn: binding(for: facet.key)) {
                        Text("\(facet.display)  (\(facet.count))")
                    }
                }
            }
        }
        if !model.selectedTags.isEmpty || model.uncataloguedOnly {
            Divider()
            Button("Clear Filters") {
                model.uncataloguedOnly = false
                model.clearTagFilter()
            }
        }
    }

    /// A two-way binding over one tag's membership in the selection, so a `Toggle` can
    /// drive `toggleTag` (which also re-runs the filter).
    private func binding(for key: String) -> Binding<Bool> {
        Binding(
            get: { model.selectedTags.contains(key) },
            set: { _ in model.toggleTag(key) })
    }
}
