import SwiftUI

struct SearchView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PinStore.self) private var pinStore
    @Environment(BlockStore.self) private var blockStore
    @State private var viewModel = SearchViewModel()
    @State private var showSort = false
    @FocusState private var searchFocused: Bool

    /// Where the search starts: the neighborhood (from its feed) or all of NYC
    /// (from All NYC or Discover). The two tabs under the field switch between
    /// them without retyping.
    var scope: SearchViewModel.SearchScope = .neighborhood
    /// The neighborhood for a within-neighborhood search. Without one, only
    /// "All NYC" is offered.
    var neighborhood: Neighborhood?
    /// Search opens in the order the feed is using.
    var initialSort: PostSort = .newest

    private var trimmedQuery: String {
        viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasQuery: Bool { !trimmedQuery.isEmpty }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                fieldRow
                tabRow
                Divider().background(Color.btLine)
                resultsArea
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.btBg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Post.self) { post in
                PostDetailView(post: post)
            }
        }
        .onAppear {
            viewModel.scope = neighborhood == nil ? .global : scope
            viewModel.sort = initialSort
            searchFocused = true
        }
        // Debounce typing (~300ms) — was a DB query per keystroke.
        .task(id: viewModel.query) {
            if hasQuery {
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            }
            await viewModel.search(neighborhoodId: neighborhood?.id)
        }
        .onChange(of: viewModel.sort) { _, _ in performSearch() }
        .onChange(of: viewModel.scope) { _, _ in performSearch() }
        // Resolve pins for any street comments in the results (corner + map).
        .onChange(of: viewModel.results.map(\.id)) { _, _ in
            Task { await pinStore.ensureLoaded(for: viewModel.results) }
        }
        .sheet(isPresented: $showSort) { SortSheet(sort: $viewModel.sort) }
    }

    // MARK: - Field row (back, plain field, clear)

    private var fieldRow: some View {
        HStack(spacing: BTSpacing.sm) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.btLime)
                    .frame(width: 28, height: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close search")

            TextField("Search posts", text: $viewModel.query)
                .font(BTFont.bodyMedium(size: 16))
                .foregroundStyle(Color.btText)
                .tint(Color.btLime)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($searchFocused)

            if !viewModel.query.isEmpty {
                Button { viewModel.query = "" } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.btText3)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, BTSpacing.lg)
        .padding(.top, BTSpacing.xs)
    }

    // MARK: - Tabs (where to search) and sort

    private var tabRow: some View {
        HStack(spacing: BTSpacing.xl) {
            if let neighborhood {
                scopeTab(neighborhood.name, .neighborhood)
            }
            scopeTab("All NYC", .global)
                .layoutPriority(1)

            Spacer(minLength: BTSpacing.md)

            Button {
                showSort = true
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(viewModel.sort == .newest ? Color.btText2 : Color.btLime)
                    .frame(width: 36, height: 38, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(2)
            .accessibilityLabel("Sort results. Now \(viewModel.sort.shortLabel)")
        }
        .padding(.horizontal, BTSpacing.lg)
    }

    private func scopeTab(_ title: String, _ value: SearchViewModel.SearchScope) -> some View {
        let isOn = viewModel.scope == value
        return Button {
            viewModel.scope = value
        } label: {
            Text(title)
                .font(BTFont.bodySemibold(size: 15))
                .foregroundStyle(isOn ? Color.btText : Color.btText3)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(height: 38)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(isOn ? Color.btLime : Color.clear).frame(height: 2)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: - Results

    @ViewBuilder
    private var resultsArea: some View {
        if !hasQuery {
            // Nothing until they type: the keyboard is up and the field says what to do.
            Spacer()
        } else if viewModel.isSearching {
            Spacer(); ProgressView().tint(Color.btText3); Spacer()
        } else if viewModel.error != nil {
            LoadErrorView { performSearch() }
        } else if viewModel.results.isEmpty {
            nothingFound
            Spacer()
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    HStack {
                        Text("\(viewModel.results.count) \(viewModel.results.count == 1 ? "RESULT" : "RESULTS")")
                            .font(BTFont.mono(size: 10))
                            .tracking(1.0)
                            .foregroundStyle(Color.btText3)
                        Spacer()
                    }
                    .padding(.horizontal, BTSpacing.lg)
                    .padding(.top, BTSpacing.md)
                    .padding(.bottom, BTSpacing.xs)

                    ForEach(viewModel.results.filter { !blockStore.isBlocked($0.userId) }) { post in
                        NavigationLink(value: post) {
                            PostCard(post: post, photoOpensPost: true)
                        }
                        .buttonStyle(.plain)
                        Divider().background(Color.btLine)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    /// One sentence, and the way to widen the search when there is one.
    private var nothingFound: some View {
        let inHood = viewModel.scope == .neighborhood && neighborhood != nil
        return VStack(alignment: .leading, spacing: BTSpacing.md) {
            (Text("Nothing in ")
             + Text(inHood ? (neighborhood?.name ?? "this neighborhood") : "NYC")
                .font(BTFont.bodySemibold(size: 15)).foregroundColor(Color.btText)
             + Text(" matches \u{201C}\(trimmedQuery)\u{201D}."))
                .font(BTFont.body(size: 15))
                .foregroundStyle(Color.btText2)
                .fixedSize(horizontal: false, vertical: true)
            if inHood {
                Button {
                    viewModel.scope = .global
                } label: {
                    Text("Search all of NYC \u{2192}")
                        .font(BTFont.bodySemibold(size: 15))
                        .foregroundStyle(Color.btLime)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, BTSpacing.lg)
        .padding(.top, BTSpacing.xxl)
    }

    private func performSearch() {
        Task { await viewModel.search(neighborhoodId: neighborhood?.id) }
    }
}

// MARK: - Shared search field

/// The one canonical search input — used by SearchView and the place picker so
/// every search field looks and behaves the same (magnifier + field + clear X,
/// body-15, radius md). The caller owns debounce/results.
struct BTSearchField: View {
    @Binding var text: String
    var placeholder: String
    var autocapitalization: TextInputAutocapitalization = .never
    var focus: FocusState<Bool>.Binding? = nil

    var body: some View {
        HStack(spacing: BTSpacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(Color.btText3)
            fieldView
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.btText3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, BTSpacing.md)
        .padding(.vertical, 11)
        .background(Color.btSurface)
        .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
    }

    @ViewBuilder private var fieldView: some View {
        let tf = TextField(placeholder, text: $text)
            .font(BTFont.body(size: 15))
            .foregroundStyle(Color.btText)
            .autocorrectionDisabled()
            .textInputAutocapitalization(autocapitalization)
            .submitLabel(.search)
        if let focus {
            tf.focused(focus)
        } else {
            tf
        }
    }
}

#Preview {
    SearchView(scope: .neighborhood, neighborhood: nil)
        .preferredColorScheme(.dark)
}
