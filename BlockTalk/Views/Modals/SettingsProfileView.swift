import SwiftUI

struct SettingsProfileView: View {
    @Environment(AppState.self) private var appState
    @State private var isDeleting = false
    @State private var showDeleteConfirm = false
    @State private var showSetUsername = false
    @State private var showAliasLocked = false
    @State private var showNeighborhoodPicker = false
    /// The neighborhood picked in Settings, held until the person confirms.
    @State private var pendingHome: Neighborhood?
    @State private var showNeighborhoodLocked = false
    @State private var homeChangedAt: Date?
    /// Surfaced when account deletion or the neighborhood change fails, so the user
    /// gets real feedback instead of a silent no-op that looks like success.
    @State private var actionError: String?

    private let aliasLockDays: Double = 30

    private var aliasUnlockDate: Date? {
        guard let changedAt = appState.currentUser?.usernameChangedAt else { return nil }
        return changedAt.addingTimeInterval(aliasLockDays * 86_400)
    }
    private var aliasLocked: Bool {
        guard let u = aliasUnlockDate else { return false }
        return Date() < u
    }
    private var aliasUnlockLabel: String {
        aliasUnlockDate.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? ""
    }

    // Home neighborhood: 90-day cooldown. The server column home_changed_at is the
    // source of truth (written on every change); UserDefaults is only a fallback
    // for sessions restored before the column was populated.
    private let homeLockDays: Double = 90
    private var homeChangedAtKey: String { "homeNeighborhoodChangedAt_\(appState.currentUser?.id.uuidString ?? "")" }
    private var homeUnlockDate: Date? { homeChangedAt.map { $0.addingTimeInterval(homeLockDays * 86_400) } }
    private var homeLocked: Bool {
        guard let u = homeUnlockDate else { return false }
        return Date() < u
    }
    private var homeUnlockLabel: String {
        homeUnlockDate.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? ""
    }

    var body: some View {
        List {
            // Identity section
            Section {
                // User number
                HStack {
                    Text("User #")
                        .font(BTFont.bodyMedium(size: 15))
                        .foregroundStyle(Color.btText)
                    Spacer()
                    if let user = appState.currentUser {
                        Text("#\(user.userNumber.formatted(.number))")
                            .font(BTFont.mono(size: 14))
                            .foregroundStyle(Color.btText2)
                    }
                    chip("LOCKED")
                }

                // Alias — changeable once every 30 days (first change is instant).
                Button {
                    if aliasLocked { showAliasLocked = true } else { showSetUsername = true }
                } label: {
                    HStack {
                        Text("Alias")
                            .font(BTFont.bodyMedium(size: 15))
                            .foregroundStyle(Color.btText)
                        Spacer()
                        if let user = appState.currentUser {
                            Text("@\(user.username)")
                                .font(BTFont.bodyMedium(size: 14))
                                .foregroundStyle(Color.btText2)
                                .lineLimit(1)
                        }
                        if aliasLocked {
                            Text("UNLOCKS \(aliasUnlockLabel)")
                                .font(BTFont.mono(size: 9))
                                .foregroundStyle(Color.btWarn)
                                .padding(.horizontal, BTSpacing.sm)
                                .padding(.vertical, 2)
                                .background(Color.btWarn.opacity(0.15))
                                .cornerRadius(BTRadius.sm)
                        } else {
                            Text("CHANGE →").font(BTFont.bodySemibold(size: 12)).foregroundStyle(Color.btLime)
                        }
                    }
                }
                .buttonStyle(.plain)

                // Home neighborhood — changeable once every 90 days (first change
                // instant). Posting is GPS-gated regardless, so this only affects the
                // 🏠 badge + default feed.
                Button {
                    if homeLocked { showNeighborhoodLocked = true } else { showNeighborhoodPicker = true }
                } label: {
                    HStack {
                        Text("Neighborhood")
                            .font(BTFont.bodyMedium(size: 15))
                            .foregroundStyle(Color.btText)
                        Spacer()
                        Text(appState.homeNeighborhood?.name ?? "Not set")
                            .font(BTFont.bodyMedium(size: 14))
                            .foregroundStyle(Color.btText2)
                            .lineLimit(1)
                        if homeLocked {
                            Text("UNLOCKS \(homeUnlockLabel)")
                                .font(BTFont.mono(size: 9))
                                .foregroundStyle(Color.btWarn)
                                .padding(.horizontal, BTSpacing.sm)
                                .padding(.vertical, 2)
                                .background(Color.btWarn.opacity(0.15))
                                .cornerRadius(BTRadius.sm)
                        } else {
                            Text("CHANGE →").font(BTFont.bodySemibold(size: 12)).foregroundStyle(Color.btLime)
                        }
                    }
                }
                .buttonStyle(.plain)
            } header: {
                Text("IDENTITY")
                    .font(BTFont.mono(size: 11))
                    .foregroundStyle(Color.btText3)
            }
            // The "don't use your real name" guidance lives in the Set-username
            // sheet, shown only when you actually go to set one — not here at rest.
            .listRowBackground(Color.btSurface)
            .listRowSeparatorTint(Color.btLine)

            // Danger Zone
            Section {
                Button {
                    showDeleteConfirm = true
                } label: {
                    HStack {
                        Text("Delete Account")
                            .font(BTFont.bodyMedium(size: 15))
                            .foregroundStyle(Color.btPink)
                        Spacer()
                        if isDeleting {
                            ProgressView().tint(Color.btPink)
                        } else {
                            Image(systemName: "trash")
                                .foregroundStyle(Color.btPink)
                        }
                    }
                }
                .disabled(isDeleting)
            } header: {
                Text("DANGER ZONE")
                    .font(BTFont.mono(size: 11))
                    .foregroundStyle(Color.btPink)
            }
            .listRowBackground(Color.btPink.opacity(0.08))
            .listRowSeparatorTint(Color.btLine)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.btBg)
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .alert("Delete your BlockTalk account?", isPresented: $showDeleteConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Delete Account", role: .destructive) {
                deleteAccount()
            }
            .disabled(isDeleting)
        } message: {
            Text(isDeleting
                 ? "Deleting your account..."
                 : "This permanently deletes your account, posts, replies, and votes. This can't be undone.")
        }
        .alert("Alias locked", isPresented: $showAliasLocked) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("You can change your alias again on \(aliasUnlockLabel). Changes are limited to once every 30 days.")
        }
        .sheet(isPresented: $showSetUsername) {
            SetUsernameSheet()
        }
        .alert("Neighborhood locked", isPresented: $showNeighborhoodLocked) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("You can change your home neighborhood again on \(homeUnlockLabel). Changes are limited to once every 90 days.")
        }
        .sheet(isPresented: $showNeighborhoodPicker) {
            NeighborhoodPickerView(currentValue: appState.homeNeighborhood, title: "Home Neighborhood") { picked in
                showNeighborhoodPicker = false
                // Ask first: after this, home is locked for 90 days.
                pendingHome = picked
            }
        }
        .alert("Move your home to \(pendingHome?.name ?? "")?", isPresented: Binding(
            get: { pendingHome != nil },
            set: { if !$0 { pendingHome = nil } }
        )) {
            Button("Move") {
                if let picked = pendingHome { Task { await changeHomeNeighborhood(picked) } }
                pendingHome = nil
            }
            Button("Cancel", role: .cancel) { pendingHome = nil }
        } message: {
            Text("You can't change it again for 90 days.")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .onAppear {
            if let server = appState.currentUser?.homeChangedAt {
                homeChangedAt = server
            } else {
                let t = UserDefaults.standard.double(forKey: homeChangedAtKey)
                if t > 0 { homeChangedAt = Date(timeIntervalSince1970: t) }
            }
        }
    }

    private func chip(_ text: String, tone: Color = .btText3) -> some View {
        Text(text)
            .font(BTFont.monoBold(size: 9))
            .tracking(0.8)
            .foregroundStyle(tone)
            .padding(.horizontal, BTSpacing.sm)
            .padding(.vertical, 2)
            .background(tone.opacity(0.15))
            .clipShape(Capsule())
    }

    /// Resolve the picked neighborhood to its real Supabase id, persist it as the
    /// user's home, reflect it in app state, and stamp the local 90-day cooldown.
    private func changeHomeNeighborhood(_ picked: Neighborhood) async {
        guard let userId = appState.currentUser?.id else { return }
        do {
            // The picker uses the bundled directory (synthetic UUIDs); resolve the
            // real Supabase row before persisting — never store a synthetic id.
            guard let real = try await NeighborhoodService().fetchByName(picked.name) else {
                print("Couldn't resolve neighborhood id for \(picked.name)")
                await MainActor.run {
                    actionError = "\(picked.name) isn't available yet. Try a different neighborhood."
                }
                return
            }
            let now = Date()
            try await supabase.from("users")
                .update([
                    "home_neighborhood_id": real.id.uuidString,
                    "home_changed_at": ISO8601DateFormatter().string(from: now),
                ])
                .eq("id", value: userId.uuidString)
                .execute()
            await MainActor.run {
                appState.homeNeighborhood = real
                appState.currentUser?.homeNeighborhoodId = real.id
                appState.currentUser?.homeChangedAt = now
                UserDefaults.standard.set(now.timeIntervalSince1970, forKey: homeChangedAtKey)
                homeChangedAt = now
            }
        } catch {
            print("Failed to change home neighborhood: \(error)")
            await MainActor.run {
                actionError = "Couldn't update your neighborhood. Check your connection and try again."
            }
        }
    }

    /// Real account deletion (Apple requires this for any app with sign-in).
    /// Cascades all the user's data via the delete_user_and_data RPC, then signs
    /// out globally so the next launch starts fresh at onboarding.
    private func deleteAccount() {
        guard !isDeleting else { return }
        isDeleting = true
        let userId = appState.currentUser?.id
        Task {
            if let userId {
                do {
                    try await supabase.rpc("delete_user_and_data",
                                           params: ["p_user_id": userId.uuidString]).execute()
                } catch {
                    print("Account delete failed: \(error)")
                    await MainActor.run {
                        isDeleting = false
                        actionError = "Couldn't delete your account. Check your connection and try again."
                    }
                    return
                }
            }
            // Global scope clears the cached token so restoreSession() can't
            // auto-log the deleted account back in.
            try? await supabase.auth.signOut(scope: .global)
            await MainActor.run { appState.signOut() }
        }
    }
}

// MARK: - Change alias from Settings

/// Lets the user change their alias (subject to the 30-day cooldown enforced by
/// the server via the `update_username` RPC). Same rules + copy as onboarding (ProfileCopy).
struct SetUsernameSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel = ProfileViewModel()
    @State private var isSaving = false
    @State private var serverError: String?
    @FocusState private var focused: Bool

    private var displayName: String {
        let v = viewModel.username.trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? "" : v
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
        case .taken:   return "That alias is taken. Try another."
        case .blocked: return "That alias isn't allowed."
        case .hate:    return "Watch your language. No hate speech."
        default:       return nil
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: BTSpacing.lg) {
                Text("Change your alias")
                    .font(BTFont.display(size: 24)).foregroundStyle(Color.btText).tracking(-0.5)
                Text("You can change your alias once every 30 days.")
                    .font(BTFont.body(size: 13)).foregroundStyle(Color.btText2)

                HStack(spacing: 0) {
                    Text("@").font(BTFont.body(size: 15)).foregroundStyle(Color.btText3).padding(.trailing, 1)
                    TextField("your alias", text: $viewModel.username)
                        .font(BTFont.body(size: 15)).foregroundStyle(Color.btText)
                        .focused($focused)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        // Same availability check onboarding runs, so a taken alias
                        // never shows a green check here.
                        .onChange(of: viewModel.username) { _, _ in viewModel.checkUsernameTaken() }
                    if viewModel.usernameOk {
                        Image(systemName: "checkmark").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.btLime)
                    } else if isErrorState {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.btPink)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 14)
                .background(isErrorState ? Color.btPink.opacity(0.05) : Color.btSurface)
                .cornerRadius(BTRadius.lg)
                .overlay(RoundedRectangle(cornerRadius: BTRadius.lg).stroke(isErrorState ? Color.btPink : Color.btLine, lineWidth: 1))

                Text(usernameError ?? ProfileCopy.aliasGuide)
                    .font(BTFont.body(size: 12))
                    .foregroundStyle(usernameError == nil ? Color.btText3 : Color.btPink)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)

                Spacer()

                if let serverError {
                    Text(serverError)
                        .font(BTFont.body(size: 12))
                        .foregroundStyle(Color.btPink)
                }

                Button {
                    saveUsername()
                } label: {
                    HStack {
                        if isSaving {
                            ProgressView().tint(Color.btOnAccent)
                        }
                        Text("Save @\(displayName.isEmpty ? "alias" : displayName)")
                            .font(BTFont.bodyBold(size: 14)).tracking(0.4).lineLimit(1)
                    }
                    .foregroundStyle(Color.btOnAccent.opacity(viewModel.usernameOk ? 1 : 0.65))
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(Color.btLime.opacity(viewModel.usernameOk ? 1 : 0.4))
                    .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
                }
                .disabled(!viewModel.usernameOk || isSaving)
            }
            .padding(BTSpacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.btBg.ignoresSafeArea())
            .navigationTitle("Alias")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.btText2)
                }
            }
            .onAppear {
                viewModel.username = ""   // start empty — type the new alias
                focused = true
            }
        }
        .preferredColorScheme(.dark)
    }

    private struct UsernameResult: Decodable {
        let success: Bool
        let message: String?
        let username: String?
    }

    private func saveUsername() {
        guard let userId = appState.currentUser?.id else { return }
        isSaving = true
        serverError = nil
        Task {
            do {
                let result: UsernameResult = try await supabase.rpc(
                    "update_username",
                    params: ["p_user_id": userId.uuidString,
                             "p_new_username": displayName]
                ).execute().value

                await MainActor.run {
                    if result.success {
                        appState.currentUser?.username = displayName
                        appState.currentUser?.usernameChangedAt = Date()
                        isSaving = false
                        dismiss()
                    } else {
                        serverError = result.message ?? "Something went wrong. Try again."
                        isSaving = false
                    }
                }
            } catch {
                await MainActor.run {
                    serverError = "Network error. Check your connection."
                    isSaving = false
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        SettingsProfileView()
            .environment(AppState())
    }
    .preferredColorScheme(.dark)
}
