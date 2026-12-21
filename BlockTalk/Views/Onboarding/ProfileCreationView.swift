import SwiftUI
import UIKit

/// Copy shared between onboarding and Settings so the username rules never
/// contradict each other.
enum ProfileCopy {
    static let usernameGuide = "BlockTalk is anonymous. Don't use your real name, or anything that points back to you. You can only set a username once, and it can't be changed."
    static let aliasGuide = "No real names, nothing traceable. That's the whole point of this place."
    static let locationRule = "You post wherever you're physically located."
}

/// Generates anonymous, NYC-flavored aliases (e.g. "orchard_ghost", "feral_pigeon").
/// It only SUGGESTS — uniqueness is guaranteed server-side (ProfileViewModel checks
/// the users table). The big word lists keep clean two-word handles common for early
/// users; a number suffix is the fallback once the clean space fills, so it never runs
/// dry at scale (words × words × numbers ≈ millions). [PROD: the server appends a
/// number or re-suggests when a generated alias collides with an existing one.]
enum AliasGenerator {
    // Streets, neighborhoods, transit, NYC texture.
    private static let places = [
        "orchard", "ludlow", "delancey", "rivington", "stanton", "essex", "allen", "bowery",
        "canal", "mott", "mulberry", "houston", "clinton", "norfolk", "forsyth", "chrystie",
        "grand", "hester", "broome", "spring", "prince", "bleecker", "macdougal", "astor",
        "dyckman", "bushwick", "ridgewood", "astoria", "flatbush", "gowanus", "greenpoint",
        "bedstuy", "harlem", "inwood", "chelsea", "tribeca", "soho", "nolita", "dumbo",
        "redhook", "canarsie", "flushing", "corona", "rockaway", "fordham", "pelham",
        "ftrain", "ltrain", "gtrain", "jtrain", "atrain", "qtrain", "crosstown", "uptown",
        "downtown", "midtown", "bodega", "deli", "stoop", "hydrant", "walkup", "rooftop",
        "alley", "gutter", "curb", "turnstile", "platform", "subway", "express", "halalcart",
    ]
    // Creatures + NYC archetypes + mythic.
    private static let characters = [
        "rat", "ratking", "pigeon", "roach", "raccoon", "possum", "squirrel", "seagull",
        "waterbug", "alleycat", "ghost", "menace", "saint", "prophet", "oracle", "gremlin",
        "wraith", "hermit", "mayor", "villain", "phantom", "lurker", "sage", "goblin",
        "specter", "baron", "duke", "hustler", "myth", "legend", "native", "transplant",
        "local", "regular", "insomniac", "nightowl", "wanderer", "drifter", "sentinel",
        "watcher", "bard", "poet", "critic", "skeptic", "truther", "whisperer", "snob",
        "renegade", "outlaw", "bandit", "banshee", "gargoyle", "vagrant", "stray", "recluse",
        "enigma", "cryptid", "apostle",
    ]
    // Flavor adjectives for extra variety.
    private static let adjectives = [
        "feral", "nocturnal", "unbothered", "chronic", "reluctant", "humble", "restless",
        "weary", "jaded", "hungover", "crosstown", "downtown", "uptown", "perpetual",
    ]

    /// One alias, lowercase, obeying the app's [a-z0-9_] 3–20 rule.
    static func generate() -> String {
        for _ in 0..<12 {
            let candidate = build()
            if (3...20).contains(candidate.count) { return candidate }
        }
        return "\(pick(places))\(number())"   // guaranteed-valid fallback
    }

    private static func build() -> String {
        switch Int.random(in: 0..<20) {
        case 0..<8:   return "\(pick(places))_\(pick(characters))"              // orchard_ghost
        case 8..<13:  return "\(pick(adjectives))_\(pick(characters))"          // feral_pigeon
        case 13..<17: return "\(pick(characters))_\(pick(places))"              // baron_bowery
        default:      return "\(pick(places))_\(pick(characters))_\(number())"  // + number
        }
    }
    private static func pick(_ list: [String]) -> String { list.randomElement() ?? "block" }
    private static func number() -> String { String(Int.random(in: 2...99)) }
}

// MARK: - Shared onboarding chrome

/// Progress bar used by both profile steps (fill = current/total).
@ViewBuilder
private func onboardingStepBar(_ current: Int, _ total: Int, onBack: (() -> Void)? = nil) -> some View {
    HStack(spacing: BTSpacing.sm) {
        // Back to the previous step — nothing is saved until the final step, so
        // going back to fix your neighborhood/username is safe.
        if let onBack {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.btText2)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.btSurface2).frame(height: 3)
                RoundedRectangle(cornerRadius: 2).fill(Color.btLime)
                    .frame(width: geo.size.width * CGFloat(current) / CGFloat(total), height: 3)
            }
        }
        .frame(height: 3)
        Text(String(format: "%02d / %02d", current, total))
            .font(BTFont.mono(size: 10)).foregroundStyle(Color.btText3).tracking(1).fixedSize()
    }
    .padding(.top, BTSpacing.sm)
    .padding(.horizontal, BTSpacing.xxl)
}

private func onboardingFieldLabel(_ text: String, tag: String, tagColor: Color) -> some View {
    HStack(spacing: 7) {
        Text(text)
            .font(BTFont.bodyBold(size: 13)).foregroundStyle(Color.btText).tracking(1.4)
        Text(tag)
            .font(BTFont.monoBold(size: 9.5)).tracking(0.9).foregroundStyle(tagColor)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(tagColor.opacity(0.18)).clipShape(Capsule())
    }
}

// MARK: - Step 1: Home neighborhood

struct ProfileCreationView: View {
    @Environment(AppState.self) private var appState
    @State private var viewModel = ProfileViewModel()
    @State private var showNeighborhoodPicker = false
    @Environment(LocationService.self) private var locationService
    @State private var locate: LocateState = .idle

    /// "Not sure? Locate me": where the one-off location lookup stands.
    private enum LocateState: Equatable {
        case idle
        case locating
        /// What was found, each paired with its pickable neighborhood.
        case found([LocateOption])
        case failed(String)
    }

    private struct LocateOption: Equatable {
        let neighborhood: Neighborhood
        let isHere: Bool
    }

    private var hasNeighborhood: Bool { viewModel.selectedNeighborhood != nil }

    var body: some View {
        VStack(spacing: 0) {
            onboardingStepBar(2, 3, onBack: { appState.advanceTo(.tone) })

            VStack(alignment: .leading, spacing: BTSpacing.xl) {
                heading
                neighborhoodSection
                locateSection
            }
            .padding(.horizontal, BTSpacing.xxl)
            .padding(.top, BTSpacing.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            continueBar
        }
        .background(Color.btBg.ignoresSafeArea())
        // Coming back from the alias step: show the neighborhood already chosen.
        .onAppear {
            if viewModel.selectedNeighborhood == nil, let picked = appState.onboardingNeighborhood {
                viewModel.selectedNeighborhood = picked
            }
        }
        .fullScreenCover(isPresented: $showNeighborhoodPicker) {
            NeighborhoodPickerView(
                currentValue: viewModel.selectedNeighborhood,
                confirmCta: { "Use \($0)" }
            ) { neighborhood in
                viewModel.selectedNeighborhood = neighborhood
                showNeighborhoodPicker = false
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Where are you based?")
                .font(BTFont.display(size: 30))
                .foregroundStyle(Color.btText)
                .tracking(-0.6)
            Text("Pick your home neighborhood. It's your badge and the feed you land in. You can change it later in Settings, once every 90 days.")
                .font(BTFont.body(size: 14))
                .foregroundStyle(Color.btText2)
                .lineSpacing(3)
        }
    }

    private var neighborhoodSection: some View {
        VStack(alignment: .leading, spacing: BTSpacing.sm) {
            onboardingFieldLabel("HOME NEIGHBORHOOD", tag: "REQUIRED", tagColor: Color.btLime)

            Button {
                showNeighborhoodPicker = true
            } label: {
                HStack(spacing: BTSpacing.md) {
                    Image(systemName: "house.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(hasNeighborhood ? Color.btText2 : Color.btLime)
                    if let n = viewModel.selectedNeighborhood {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(n.name).font(BTFont.bodyMedium(size: 16)).foregroundStyle(Color.btText)
                            Text(n.borough.uppercased())
                                .font(BTFont.monoBold(size: 8.5)).tracking(0.8).foregroundStyle(Color.btText3)
                        }
                    } else {
                        Text("Tap to pick where you live")
                            .font(BTFont.body(size: 15)).foregroundStyle(Color.btText3)
                    }
                    Spacer()
                    Image(systemName: hasNeighborhood ? "checkmark" : "chevron.down")
                        .font(.system(size: 14, weight: hasNeighborhood ? .semibold : .regular))
                        .foregroundStyle(hasNeighborhood ? Color.btLime : Color.btText3)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 15)
                .background(Color.btSurface)
                .cornerRadius(BTRadius.lg)
                .overlay(
                    RoundedRectangle(cornerRadius: BTRadius.lg)
                        .stroke(Color.btLime.opacity(hasNeighborhood ? 0.4 : 0.5), lineWidth: 1)
                )
            }

            Text("You still post wherever you're physically located.")
                .font(BTFont.body(size: 12)).foregroundStyle(Color.btText3)
        }
    }

    // MARK: Locate me

    @ViewBuilder
    private var locateSection: some View {
        VStack(alignment: .leading, spacing: BTSpacing.sm) {
            switch locate {
            case .idle, .locating:
                Button { startLocate() } label: {
                    HStack(spacing: BTSpacing.sm) {
                        if locate == .locating {
                            ProgressView().tint(Color.btLime)
                        } else {
                            BTIconView(icon: .locate, size: 16).foregroundStyle(Color.btLime)
                        }
                        Text(locate == .locating ? "Finding you…" : "Not sure? Locate me")
                            .font(BTFont.bodySemibold(size: 14))
                            .foregroundStyle(Color.btText)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .overlay(RoundedRectangle(cornerRadius: BTRadius.lg).stroke(Color.btLine2, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: BTRadius.lg))
                }
                .buttonStyle(.plain)
                .disabled(locate == .locating)

                Text("Works if you're home right now. Your location isn't saved.")
                    .font(BTFont.body(size: 12)).foregroundStyle(Color.btText3)

            case .found(let options):
                locateResult(options)
                Text("Not home right now? Tap the field above to pick from the list.")
                    .font(BTFont.body(size: 12)).foregroundStyle(Color.btText3)

            case .failed(let message):
                VStack(alignment: .leading, spacing: BTSpacing.xs) {
                    Text("Couldn't place you")
                        .font(BTFont.bodySemibold(size: 14)).foregroundStyle(Color.btText)
                    Text(message)
                        .font(BTFont.body(size: 12)).foregroundStyle(Color.btText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.btSurface)
                .overlay(RoundedRectangle(cornerRadius: BTRadius.lg).stroke(Color.btLine2, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))

                Button("Try again") { startLocate() }
                    .font(BTFont.bodySemibold(size: 12))
                    .foregroundStyle(Color.btLime)
            }
        }
    }

    private func locateResult(_ options: [LocateOption]) -> some View {
        VStack(alignment: .leading, spacing: BTSpacing.sm) {
            if options.count == 1, let only = options.first {
                Text(only.isHere ? "YOU'RE IN" : "CLOSEST TO YOU")
                    .font(BTFont.monoBold(size: 9.5)).tracking(1).foregroundStyle(Color.btLime)
                Text(only.neighborhood.name)
                    .font(BTFont.display(size: 20)).tracking(-0.2).foregroundStyle(Color.btText)
                Text(only.neighborhood.borough)
                    .font(BTFont.body(size: 12)).foregroundStyle(Color.btText3)
            } else {
                Text("YOU'RE ON THE EDGE OF A FEW")
                    .font(BTFont.monoBold(size: 9.5)).tracking(1).foregroundStyle(Color.btLime)
                ForEach(options, id: \.neighborhood.name) { option in
                    let selected = viewModel.selectedNeighborhood?.name == option.neighborhood.name
                    Button {
                        viewModel.selectedNeighborhood = option.neighborhood
                    } label: {
                        HStack {
                            Text(option.neighborhood.name)
                                .font(BTFont.bodyMedium(size: 14))
                                .foregroundStyle(selected ? Color.btLime : Color.btText)
                            Spacer()
                            Text(option.isHere ? "YOU'RE HERE" : "NEXT DOOR")
                                .font(BTFont.mono(size: 10)).foregroundStyle(Color.btText3)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .background(Color.btSurface2)
                        .overlay(RoundedRectangle(cornerRadius: BTRadius.md)
                            .stroke(selected ? Color.btLime : Color.clear, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.btSurface)
        .overlay(RoundedRectangle(cornerRadius: BTRadius.lg).stroke(Color.btLime.opacity(0.45), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
    }

    /// Asks for location if needed, waits for one fix, then offers the
    /// neighborhood it lands in (and any within half a block). Nothing is
    /// stored: the person still confirms with Continue.
    private func startLocate() {
        locate = .locating
        Task { @MainActor in
            locationService.checkPermission()
            if locationService.permissionState == .undetermined {
                locationService.requestPermission()
            }
            // Wait while the iOS permission prompt is up.
            var waited = 0.0
            while locationService.permissionState == .undetermined, waited < 60 {
                try? await Task.sleep(for: .milliseconds(300)); waited += 0.3
            }
            guard locationService.permissionState == .granted else {
                locate = .failed("Location is off for BlockTalk. Turn it on in Settings, or pick from the list.")
                return
            }
            locationService.startUpdating()
            waited = 0
            while locationService.currentLocation == nil, waited < 10 {
                try? await Task.sleep(for: .milliseconds(300)); waited += 0.3
            }
            guard let coordinate = locationService.currentLocation else {
                locate = .failed("We couldn't get your location. Pick from the list.")
                return
            }
            let options = HomeLocator.matches(at: coordinate, in: NeighborhoodPolygonLoader.load())
                .compactMap { match in
                    HomeLocator.neighborhood(for: match.name).map { LocateOption(neighborhood: $0, isHere: match.isHere) }
                }
            guard let first = options.first else {
                locate = .failed("You look to be outside the five boroughs right now. Pick from the list.")
                return
            }
            viewModel.selectedNeighborhood = first.neighborhood
            locate = .found(options)
        }
    }

    private var continueBar: some View {
        Button {
            if hasNeighborhood {
                appState.onboardingNeighborhood = viewModel.selectedNeighborhood
                appState.advanceTo(.username)
            } else {
                showNeighborhoodPicker = true
            }
        } label: {
            Text(hasNeighborhood ? "Continue" : "Pick your neighborhood")
                .font(BTFont.bodyBold(size: 14))
                .tracking(0.4)
                .lineLimit(1)
                .foregroundStyle(hasNeighborhood ? Color.btOnAccent : Color.btText)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(hasNeighborhood ? Color.btLime : Color.btSurface2)
                .overlay(
                    RoundedRectangle(cornerRadius: BTRadius.lg)
                        .stroke(hasNeighborhood ? Color.clear : Color.btLine, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
        }
        .padding(.horizontal, BTSpacing.xxl)
        .padding(.top, BTSpacing.sm)
        .padding(.bottom, BTSpacing.lg)
    }
}

// MARK: - Step 2: Username (a forced choice, not a skippable field)

struct UsernameCreationView: View {
    @Environment(AppState.self) private var appState
    @State private var viewModel = ProfileViewModel()
    @FocusState private var fieldFocused: Bool
    /// Surfaced if the final profile insert fails — otherwise "Continue" looks
    /// dead and the user is stranded on the last onboarding screen.
    @State private var saveError: String?
    /// Last alias that passed validation, so the preview never shows a broken one.
    @State private var previewAlias = ""

    private var displayName: String {
        viewModel.username.trimmingCharacters(in: .whitespaces)
    }
    private var isErrorState: Bool {
        switch viewModel.usernameState {
        case .taken, .invalid, .blocked, .hate: return true
        default: return false
        }
    }
    private var usernameError: String? {
        switch viewModel.usernameState {
        case .invalid: return "3–20 characters · letters, numbers, underscores"
        case .taken:   return "That alias is taken. Shuffle or tweak it."
        case .blocked: return "That alias isn't allowed."
        case .hate:    return "Watch your language. No hate speech."
        default:       return nil
        }
    }
    private var canConfirm: Bool { viewModel.usernameState == .valid }

    var body: some View {
        VStack(spacing: 0) {
            onboardingStepBar(3, 3, onBack: {
                appState.onboardingAlias = viewModel.username
                appState.advanceTo(.profile)
            })

            ScrollView {
                VStack(alignment: .leading, spacing: BTSpacing.xl) {
                    heading
                    aliasField
                    preview
                }
                .padding(.horizontal, BTSpacing.xxl)
                .padding(.top, BTSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.btBg.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { bottomBar }
        .onAppear {
            // Everyone starts with a generated NYC alias, never a "BlockTalker"
            // default. Coming back from a later step restores what they typed.
            if let draft = appState.onboardingAlias, !draft.isEmpty {
                viewModel.username = draft
            } else if viewModel.username.caseInsensitiveCompare("BlockTalker") == .orderedSame {
                shuffle()
            }
        }
        .onChange(of: viewModel.username) { _, _ in
            viewModel.checkUsernameTaken()
        }
        .onChange(of: viewModel.usernameState) { _, state in
            if state == .valid { previewAlias = displayName }
        }
        .alert("Couldn't finish setting up", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "Something went wrong. Check your connection and try again.")
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Set an alias. Not your name.")
                .font(BTFont.display(size: 30))
                .foregroundStyle(Color.btText)
                .tracking(-0.5)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(ProfileCopy.aliasGuide)
                .font(BTFont.body(size: 14))
                .foregroundStyle(Color.btText2)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var aliasField: some View {
        VStack(alignment: .leading, spacing: BTSpacing.sm) {
            onboardingFieldLabel("YOUR ALIAS", tag: "ANONYMOUS", tagColor: Color.btLime)

            HStack(spacing: BTSpacing.sm) {
                Text("@").font(BTFont.body(size: 15)).foregroundStyle(Color.btText3)
                TextField("your alias", text: $viewModel.username)
                    .font(BTFont.body(size: 15))
                    .foregroundStyle(Color.btText)
                    .focused($fieldFocused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if viewModel.usernameState == .valid {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.btLime)
                } else if isErrorState {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.btPink)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 14)
            .background(isErrorState ? Color.btPink.opacity(0.05) : Color.btSurface)
            .cornerRadius(BTRadius.lg)
            .overlay(RoundedRectangle(cornerRadius: BTRadius.lg).stroke(isErrorState ? Color.btPink : Color.btLine, lineWidth: 1))

            if let msg = usernameError {
                Text(msg).font(BTFont.body(size: 12)).foregroundStyle(Color.btPink)
            }

            // Says outright that the suggested alias is only a starting point.
            Text("We picked this one to get you started. Keep it, shuffle for another, or write your own.")
                .font(BTFont.body(size: 12)).foregroundStyle(Color.btText3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: BTSpacing.sm) {
                aliasAction("Write my own", icon: "pencil", accent: false) {
                    viewModel.username = ""
                    fieldFocused = true
                }
                aliasAction("Shuffle", icon: "shuffle", accent: true) { shuffle() }
            }

            Text("You can change it later in Settings, once every 30 days.")
                .font(BTFont.body(size: 12)).foregroundStyle(Color.btText3)
        }
    }

    private func aliasAction(_ title: String, icon: String, accent: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                Text(title).font(BTFont.bodySemibold(size: 13))
            }
            .foregroundStyle(accent ? Color.btLime : Color.btText)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(accent ? Color.btLime.opacity(0.10) : Color.clear)
            .overlay(RoundedRectangle(cornerRadius: BTRadius.md)
                .stroke(accent ? Color.btLime.opacity(0.35) : Color.btLine2, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
            .contentShape(RoundedRectangle(cornerRadius: BTRadius.md))
        }
        .buttonStyle(.plain)
    }

    // MARK: Preview

    /// How they'll appear on a post: the alias, the Transplant I badge everyone
    /// starts with, and the home badge from the previous step. Built from the
    /// real badge views so it matches what they see after signup.
    private var preview: some View {
        VStack(alignment: .leading, spacing: BTSpacing.sm) {
            Text("HOW YOU'LL SHOW UP")
                .font(BTFont.monoBold(size: 9.5))
                .tracking(1.5)
                .foregroundStyle(Color.btText3)

            VStack(alignment: .leading, spacing: BTSpacing.sm) {
                HStack(spacing: 6) {
                    Text("@\(previewAlias.isEmpty ? "your_alias" : previewAlias)")
                        .font(BTFont.bodySemibold(size: 11))
                        .foregroundStyle(Color.btText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    AuthorityBadge(level: AuthorityLevel(index: 1))
                    HomeBadge(shortCode: appState.onboardingNeighborhood?.shortCode ?? "NYC")
                    Spacer(minLength: 0)
                }

                Text("Your first post goes here. Only the alias is yours; nothing else is traceable.")
                    .font(BTFont.body(size: 13))
                    .foregroundStyle(Color.btText2)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    VotePills(score: 0, upvoteCount: 0, downvoteCount: 0, onUpvote: {}, onDownvote: {})
                    Spacer(minLength: 0)
                    (Text("now · ").foregroundStyle(Color.btText3)
                     + Text("0").foregroundStyle(Color.btText)
                     + Text(" replies").foregroundStyle(Color.btText2))
                        .font(BTFont.monoBold(size: 11))
                }
                .allowsHitTesting(false)
            }
            .padding(BTSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.btSurface)
            .overlay(RoundedRectangle(cornerRadius: BTRadius.lg).stroke(Color.btLine, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
        }
    }

    // Everyone leaves with an alias — the generated one, an edit of it, or a
    // fresh shuffle. No "BlockTalker" default to skim past.
    private var bottomBar: some View {
        primaryButton(canConfirm ? "Continue as @\(displayName)" : "Continue",
                      enabled: canConfirm) {
            finish(username: displayName)
        }
        .padding(.horizontal, BTSpacing.xxl)
        .padding(.top, BTSpacing.sm)
        .padding(.bottom, BTSpacing.lg)
    }

    private func shuffle() {
        viewModel.username = AliasGenerator.generate()
    }

    // Disabled state dims the lime (keeps it reading as the SAME button), never
    // greys out — the format shouldn't change when you tap into the field.
    private func primaryButton(_ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(BTFont.bodyBold(size: 14)).tracking(0.4).lineLimit(1)
                .foregroundStyle(Color.btOnAccent.opacity(enabled ? 1 : 0.65))
                .frame(maxWidth: .infinity).frame(height: 50)
                .background(Color.btLime.opacity(enabled ? 1 : 0.4))
                .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
        }
        .disabled(!enabled)
    }

    private func finish(username: String) {
        fieldFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)

        guard let userId = appState.session?.user.id else {
            print("Cannot finish onboarding: no authenticated session")
            return
        }
        guard let hood = appState.onboardingNeighborhood else {
            print("Cannot finish onboarding: no neighborhood selected")
            return
        }

        Task {
            do {
                // If the picker fell back to the local directory, the ID is a
                // random UUID. Resolve the REAL Supabase ID by name so the DB
                // always stores a valid foreign key. If it can't be resolved, ABORT
                // with a neighborhood-specific message — never write the synthetic
                // UUID (the insert would fail and surface a misleading "alias taken").
                let service = NeighborhoodService()
                let lookup: Neighborhood?
                do {
                    lookup = try await service.fetchByName(hood.name)
                } catch {
                    // The lookup itself failed (no connection, timeout). That says
                    // nothing about the neighborhood, so don't blame it.
                    await MainActor.run {
                        saveError = "Couldn't reach BlockTalk. Check your connection and try again."
                    }
                    return
                }
                guard let resolvedHood = lookup else {
                    await MainActor.run {
                        saveError = "\(hood.name) isn't available yet. Please pick another neighborhood."
                    }
                    return
                }

                let authService = AuthService()
                try await authService.createUserProfile(
                    userId: userId,
                    username: username,
                    neighborhoodId: resolvedHood.id
                )

                // Fetch the created user back to get server-generated fields
                let users: [BlockTalkUser] = try await supabase.from("users")
                    .select()
                    .eq("id", value: userId.uuidString)
                    .execute()
                    .value

                guard let user = users.first else {
                    await MainActor.run {
                        saveError = "Your profile was created but couldn't be loaded. Force-quit the app and open it again."
                    }
                    return
                }

                appState.currentUser = user
                // Without this, Settings says "Not set" until the next launch.
                appState.homeNeighborhood = resolvedHood
                appState.viewingNeighborhood = resolvedHood
                // Do NOT seed physicalNeighborhood from the picked home — it's GPS-only,
                // so a new user can only post once GPS confirms where they physically are.
                appState.hasResolvedInitialNeighborhood = true
                appState.selectedTab = 0
                Analytics.identify(userId: user.id, isSeed: false)
                Analytics.signupCompleted()
                appState.advanceTo(.app)
            } catch {
                print("Failed to create user profile: \(error)")
                await MainActor.run {
                    saveError = "We couldn't create your profile. That alias may have just been taken. Try Shuffle, or check your connection."
                }
            }
        }
    }
}

#Preview("Step 1 — Neighborhood") {
    ProfileCreationView()
        .environment(AppState())
        .preferredColorScheme(.dark)
}

#Preview("Step 2 — Username") {
    UsernameCreationView()
        .environment(AppState())
        .preferredColorScheme(.dark)
}
