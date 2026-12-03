import SwiftUI
import PhotosUI

/// Edit the body text of your own post or reply. Same character limit and the
/// same language gate as composing it in the first place. The pin never
/// changes. A photo can be added to a post that has none (when `onAddPhoto`
/// is given), but an existing photo is never swapped or removed here.
struct EditTextSheet: View {
    let title: String
    let limit: Int
    let original: String
    /// Returns an error message to show, or nil on success.
    let onSave: (String) async -> String?
    /// Set only when this post may still gain a photo. Uploads and attaches
    /// the image; returns an error message to show, or nil on success.
    var onAddPhoto: ((UIImage) async -> String?)? = nil

    @State private var pickedImage: UIImage?
    @State private var showAttachDialog = false
    @State private var showCamera = false
    @State private var showLibrary = false
    @State private var selectedPhotoItem: PhotosPickerItem?

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var isSaving = false
    @State private var error: String?
    @FocusState private var focused: Bool

    init(title: String, limit: Int, original: String,
         onAddPhoto: ((UIImage) async -> String?)? = nil,
         onSave: @escaping (String) async -> String?) {
        self.title = title
        self.limit = limit
        self.original = original
        self.onAddPhoto = onAddPhoto
        self.onSave = onSave
        _text = State(initialValue: original)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hateSpeech: Bool { LanguageCheck.containsHateSpeech(text) }
    private var overLimit: Bool { text.count > limit }
    private var canSave: Bool {
        !trimmed.isEmpty && !overLimit && !hateSpeech && !isSaving
            && (trimmed != original || pickedImage != nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BTSpacing.md) {
                    TextEditor(text: $text)
                        .font(BTFont.body(size: 15))
                        .foregroundStyle(Color.btText)
                        .scrollContentBackground(.hidden)
                        .focused($focused)
                        .padding(BTSpacing.md)
                        .frame(minHeight: 160)
                        .background(Color.btSurface)
                        .cornerRadius(BTRadius.md)
                        .overlay(
                            RoundedRectangle(cornerRadius: BTRadius.md)
                                .stroke(hateSpeech || overLimit ? Color.btPink : Color.btLine, lineWidth: 1)
                        )

                    HStack {
                        if hateSpeech {
                            HStack(spacing: BTSpacing.xs) {
                                Image(systemName: "exclamationmark.octagon")
                                    .font(.system(size: 12))
                                Text("Watch your language. BlockTalk doesn't allow hate speech.")
                                    .font(BTFont.bodySemibold(size: 12))
                            }
                            .foregroundStyle(Color.btPink)
                        }
                        Spacer()
                        Text("\(text.count.formatted()) / \(limit.formatted())")
                            .font(BTFont.mono(size: 11))
                            .foregroundStyle(overLimit ? Color.btPink : Color.btText3)
                    }

                    if onAddPhoto != nil { photoSection }

                    if let error {
                        Text(error)
                            .font(BTFont.body(size: 13))
                            .foregroundStyle(Color.btPink)
                    }
                }
                .padding(BTSpacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.btBg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(Color.btText2)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving {
                            ProgressView().tint(Color.btLime)
                        } else {
                            Text("Save").font(BTFont.bodySemibold(size: 15))
                        }
                    }
                    .foregroundStyle(canSave ? Color.btLime : Color.btText3)
                    .disabled(!canSave)
                }
            }
            .onAppear { focused = true }
            .confirmationDialog("Add a photo", isPresented: $showAttachDialog, titleVisibility: .hidden) {
                Button("Take Photo") {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { showCamera = true }
                }
                Button("Choose from Library") { showLibrary = true }
                Button("Cancel", role: .cancel) {}
            }
            .photosPicker(isPresented: $showLibrary, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: selectedPhotoItem) { _, newItem in
                Task {
                    if let data = try? await newItem?.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        pickedImage = image
                    }
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { image in pickedImage = image }
                    .ignoresSafeArea()
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// "Add a photo", or the chosen photo with a way to take it back.
    @ViewBuilder
    private var photoSection: some View {
        if let pickedImage {
            HStack(alignment: .top, spacing: BTSpacing.md) {
                Image(uiImage: pickedImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Photo ready to add")
                        .font(BTFont.bodySemibold(size: 13)).foregroundStyle(Color.btText)
                    Text("It's added when you tap Save, and can't be swapped afterwards.")
                        .font(BTFont.body(size: 12)).foregroundStyle(Color.btText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    self.pickedImage = nil
                    selectedPhotoItem = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.btText3)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove photo")
            }
        } else {
            Button { showAttachDialog = true } label: {
                HStack(spacing: BTSpacing.sm) {
                    Image(systemName: "camera")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.btLime)
                    Text("Add a photo")
                        .font(BTFont.bodySemibold(size: 14))
                        .foregroundStyle(Color.btText)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine2, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: BTRadius.md))
            }
            .buttonStyle(.plain)
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        error = nil
        if trimmed != original, let message = await onSave(trimmed) {
            error = message
            return
        }
        if let image = pickedImage, let onAddPhoto, let message = await onAddPhoto(image) {
            error = message
            return
        }
        dismiss()
    }
}

#Preview {
    EditTextSheet(title: "Edit post", limit: 1500,
                  original: "the bodega cat on 7th just stole someone's breakfast sandwich right off the counter. no regrets.") { _ in nil }
        .preferredColorScheme(.dark)
}
