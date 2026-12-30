import SwiftUI

/// Faithful port of the Expo NeighborhoodPickerScreen: custom search, sticky
/// borough headers, tap-to-select (keyboard drops), bottom confirm CTA.
struct NeighborhoodPickerView: View {
    var currentValue: Neighborhood?
    var title: String = "Home Neighborhood"
    /// Label for the confirm CTA given the picked name (default "MOVE TO X")
    var confirmCta: ((String) -> String)? = nil
    /// The Feed's extras at the top of the list: home, All NYC, recently viewed
    /// and recently active neighborhoods. Nil everywhere else (choosing a home
    /// neighborhood has no "All NYC").
    var shortcuts: Shortcuts? = nil
    var onConfirm: (Neighborhood) -> Void

    struct Shortcuts {
        var homeName: String?
        /// The neighborhood the person is standing in, when it is not home.
        var hereName: String?
        var recentNames: [String] = []
        var onPickCity: () -> Void
    }

    @State private var active: [ActiveNeighborhood] = []

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var picked = ""
    @State private var neighborhoods: [Neighborhood] = []
    @FocusState private var searchFocused: Bool

    private let boroughOrder = ["Manhattan", "Brooklyn", "Queens", "Bronx", "Staten Island"]

    private var sections: [(borough: String, items: [Neighborhood])] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return boroughOrder.compactMap { b in
            let items = neighborhoods.filter {
                $0.borough == b && (q.isEmpty || "\($0.name) \($0.shortCode)".lowercased().contains(q))
            }
            return items.isEmpty ? nil : (borough: b, items: items)
        }
    }

    private var dirty: Bool { picked != (currentValue?.name ?? "") }
    private var canConfirm: Bool { dirty && !picked.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            header
            searchBar
            list
            // The Feed's list opens a neighborhood on one tap, so it has no
            // confirm step. Choosing a home neighborhood still confirms.
            if shortcuts == nil { confirmBar }
        }
        .background(Color.btBg.ignoresSafeArea())
        // Let the stack run to the physical screen bottom so the confirm bar's
        // equal top/bottom padding truly centers the button (the home-indicator
        // area sits inside the bottom padding, not added beneath it).
        .ignoresSafeArea(.container, edges: .bottom)
        .task {
            if neighborhoods.isEmpty {
                // Use the local directory as the display source so every
                // neighborhood is always shown (the Supabase table may not
                // have all ~280 entries). The real Supabase ID is resolved
                // by name at profile-creation time (UsernameCreationView.finish).
                neighborhoods = NeighborhoodDirectory.all.map {
                    Neighborhood(id: UUID(), name: $0.name, shortCode: $0.shortCode, borough: $0.borough)
                }

                // Overlay real Supabase IDs where available so that picks
                // that DO exist in the DB work without a second lookup.
                let service = NeighborhoodService()
                if let fetched = try? await service.fetchAll(), !fetched.isEmpty {
                    // Match on NeighborhoodService.key, never the raw name: the
                    // list says "Flatiron District" / "Nolita", the table says
                    // "Flatiron" / "NoLita". A raw match left those rows with a
                    // made-up ID, so the feed opened from here came up empty.
                    let byKey = Dictionary(fetched.map { (NeighborhoodService.key($0.name), $0) }, uniquingKeysWith: { _, b in b })
                    neighborhoods = neighborhoods.map { local in
                        byKey[NeighborhoodService.key(local.name)] ?? local
                    }
                }
            }
            if picked.isEmpty { picked = currentValue?.name ?? "" }
            if shortcuts != nil, active.isEmpty { await loadActive() }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: BTSpacing.xs) {
            Button { dismiss() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.btText2)
                    Text(title)
                        .font(BTFont.display(size: 20))
                        .foregroundStyle(Color.btText)
                }
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.btBg)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.btLine).frame(height: 1) }
    }

    // MARK: - Search

    private var searchBar: some View {
        HStack(spacing: BTSpacing.sm) {
            Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(Color.btText3)
            TextField("Search neighborhoods", text: $query)
                .font(BTFont.body(size: 13))
                .foregroundStyle(Color.btText)
                .focused($searchFocused)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark").font(.system(size: 12)).foregroundStyle(Color.btText3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(Color.btSurface)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.btLine, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 14)
        // Top 12; bottom 4 + the first header's 8 top = 12, so the space
        // above and below the field is identical.
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    // MARK: - List

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                if sections.isEmpty {
                    Text("No neighborhoods match \"\(query)\".")
                        .font(BTFont.body(size: 13))
                        .foregroundStyle(Color.btText3)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(36)
                } else {
                    if showsShortcuts { shortcutRows }
                    ForEach(sections, id: \.borough) { section in
                        Section {
                            ForEach(section.items) { n in
                                row(n)
                                Rectangle().fill(Color.btLine).frame(height: 1)
                            }
                        } header: {
                            Text(section.borough.uppercased())
                                .font(BTFont.bodyBold(size: 15))
                                .tracking(1.0)
                                .foregroundStyle(Color.btLime)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 18)
                                // Uniform padding so every borough sits at the
                                // same height when it pins to the top on scroll.
                                .padding(.top, 8)
                                .padding(.bottom, 8)
                                .background(Color.btBg)
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Shortcuts (Feed only)

    /// Only while not searching: a search should show plain matches.
    private var showsShortcuts: Bool {
        shortcuts != nil && query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func find(_ name: String) -> Neighborhood? {
        neighborhoods.first { NeighborhoodService.sameNeighborhood($0.name, name) }
    }

    private func loadActive() async {
        #if DEBUG
        if FeedDemo.isOn { active = FeedDemo.active; return }
        #endif
        guard let all = try? await PostService().neighborhoodActivity() else { return }
        active = DiscoverViewModel.recentlyActive(all)
    }

    /// Recently active neighborhoods not already listed above, newest first.
    private var activeRows: [(hood: Neighborhood, note: String)] {
        let taken = (shortcuts?.recentNames ?? []) + [shortcuts?.homeName, shortcuts?.hereName].compactMap { $0 }
        return active
            .filter { a in !taken.contains { NeighborhoodService.sameNeighborhood($0, a.name) } }
            .prefix(6)
            .compactMap { a in
                guard let hood = find(a.name) else { return nil }
                let note = a.latestAt.map { "LAST POST \(RelativeTime.long(since: $0).uppercased())" } ?? "ACTIVE"
                return (hood, note)
            }
    }

    private func shortcutHeader(_ title: String) -> some View {
        Text(title)
            .font(BTFont.mono(size: 10)).tracking(0.8)
            .foregroundStyle(Color.btText3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 4)
    }

    private var divider: some View { Rectangle().fill(Color.btLine).frame(height: 1) }

    @ViewBuilder
    private var shortcutRows: some View {
        if let home = shortcuts?.homeName.flatMap(find) {
            row(home, note: "HOME")
            divider
        }
        if let here = shortcuts?.hereName.flatMap(find),
           !NeighborhoodService.sameNeighborhood(here.name, shortcuts?.homeName ?? "") {
            row(here, note: "YOU ARE HERE")
            divider
        }
        Button {
            shortcuts?.onPickCity()
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("All NYC").font(BTFont.bodyMedium(size: 14)).foregroundStyle(Color.btText)
                    Text("EVERY NEIGHBORHOOD").font(BTFont.mono(size: 10)).tracking(0.4)
                        .foregroundStyle(Color.btText3)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        divider

        let recents = (shortcuts?.recentNames ?? []).compactMap(find)
        if !recents.isEmpty {
            shortcutHeader("RECENT")
            // Keyed apart from the borough lists below: the same neighborhood
            // appears there too, and a shared id makes the list reuse that row.
            ForEach(recents.map { (key: "recent-\($0.name)", hood: $0) }, id: \.key) { item in
                row(item.hood, note: "RECENTLY VIEWED")
                divider
            }
        }
        if !activeRows.isEmpty {
            shortcutHeader("ACTIVE NOW")
            ForEach(activeRows.map { (key: "active-\($0.hood.name)", row: $0) }, id: \.key) { keyed in
                let item = keyed.row
                row(item.hood, note: item.note)
                divider
            }
        }
    }

    private func row(_ n: Neighborhood, note: String? = nil) -> some View {
        let isPicked = n.name == picked
        let isCurrent = n.name == currentValue?.name
        return Button {
            searchFocused = false       // drop the keyboard
            picked = n.name             // select (confirm via the bottom bar)
            if shortcuts != nil {       // Feed's list: open it right away
                onConfirm(n)
                dismiss()
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(n.name).font(BTFont.bodyMedium(size: 14)).foregroundStyle(Color.btText)
                    Text(note ?? (isCurrent ? "\(n.shortCode)  ·  CURRENT" : n.shortCode))
                        .font(BTFont.mono(size: 10)).tracking(0.4)
                        .foregroundStyle(Color.btText3)
                }
                Spacer()
                if isPicked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.btLime)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(isPicked ? Color.btLime.opacity(0.05) : Color.clear)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Confirm bar

    private var confirmBar: some View {
        Button {
            if canConfirm, let n = neighborhoods.first(where: { $0.name == picked }) {
                onConfirm(n)
                dismiss()
            }
        } label: {
            Text(confirmLabel)
                .font(BTFont.bodyBold(size: 12))
                .tracking(1.2)
                .foregroundStyle(canConfirm ? Color.btOnAccent : Color.btText3)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(canConfirm ? Color.btLime : Color.btSurface2)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(!canConfirm)
        .padding(.horizontal, 14)
        // Equal top/bottom padding — with the stack extended to the physical
        // bottom, this centers the button (equal black above and below).
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .background(Color.btBg)
        .overlay(alignment: .top) { Rectangle().fill(Color.btLine).frame(height: 1) }
    }

    private var confirmLabel: String {
        if picked.isEmpty { return "SELECT A NEIGHBORHOOD" }
        if !dirty { return "NO CHANGE" }
        if let cta = confirmCta { return cta(picked) }
        return "MOVE TO \(picked.uppercased())"
    }
}

#Preview {
    NeighborhoodPickerView(currentValue: Neighborhood(id: UUID(), name: "Lower East Side", shortCode: "LES", borough: "Manhattan")) { n in print("picked \(n.name)") }
        .preferredColorScheme(.dark)
}
