import SwiftUI
import PhotosUI

struct ProfileEditView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var fullName = ""
    @State private var email = ""
    @State private var avatarUrl: String?
    @State private var isLoading = true
    /// The name as last loaded: a server answer replaces only an untouched
    /// field (typing while it loads is kept).
    @State private var loadedName = ""
    @State private var isSaving = false
    @State private var isUploadingAvatar = false
    @State private var error: String?
    @State private var selectedPhoto: PhotosPickerItem?
    @ScaledMetric(relativeTo: .largeTitle) private var avatarSize: CGFloat = 96

    private let profileRepo = ProfileRepository()

    /// Nothing to show yet: no profile in memory and the fetch still runs.
    /// The fields would read as an empty profile (device feedback
    /// 2026-11-29) — a skeleton instead.
    private var isSkeleton: Bool { isLoading && appViewModel.dataStore.profile == nil }

    var body: some View {
        Form {
            // Avatar section
            Section {
                VStack(spacing: 12) {
                    ZStack {
                        if let avatarUrl, let url = URL(string: avatarUrl) {
                            CachedAsyncImage(url: url) {
                                avatarPlaceholder
                            }
                        } else {
                            avatarPlaceholder
                        }

                        if isUploadingAvatar {
                            Color.black.opacity(0.35)
                            ProgressView()
                                .tint(.white)
                        }
                    }
                    .frame(width: avatarSize, height: avatarSize)
                    .clipShape(Circle())

                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        Text(String(localized: "profile.changePhoto"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderless)

                    if avatarUrl != nil {
                        Button(String(localized: "profile.deletePhoto"), role: .destructive) {
                            avatarUrl = nil
                        }
                        .font(.subheadline)
                        .buttonStyle(.borderless)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .akifiSkeleton(isSkeleton)
            }

            Section(String(localized: "profile.personalData")) {
                TextField(String(localized: "profile.name"), text: $fullName)
                    .textContentType(.name)
                    .akifiSkeleton(isSkeleton)

                TextField("Email", text: $email)
                    .textContentType(.emailAddress)
                    .disabled(true)
                    .foregroundStyle(.secondary)
                    .akifiSkeleton(isSkeleton)
            }

            if appViewModel.dataStore.profile?.telegramLinkedAt != nil {
                Section("Telegram") {
                    Label(String(localized: "profile.telegramLinked"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }

            if let error {
                Section {
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.footnote)
                }
            }
        }
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "settings.profile"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "common.save")) {
                    Task { await save() }
                }
                // Not before there is a profile: an early tap saved the
                // empty field over the real name.
                .disabled(isSaving || isUploadingAvatar || isSkeleton)
            }
        }
        .task {
            // What is in memory right away, then the server's copy.
            if let cached = appViewModel.dataStore.profile { apply(cached) }
            await loadProfile()
        }
        .onChange(of: selectedPhoto) {
            Task { await uploadSelectedPhoto() }
        }
    }

    private var avatarPlaceholder: some View {
        Image(systemName: "person.crop.circle.fill")
            .resizable()
            .scaledToFit()
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.secondary)
    }

    private func loadProfile() async {
        do {
            apply(try await profileRepo.fetch())
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }

    private func apply(_ profile: Profile) {
        let name = profile.fullName ?? ""
        if fullName == loadedName { fullName = name }
        loadedName = name
        email = profile.email ?? appViewModel.authManager.currentUser?.email ?? ""
        if !isUploadingAvatar { avatarUrl = profile.avatarUrl }
    }

    private func uploadSelectedPhoto() async {
        guard let item = selectedPhoto else { return }
        isUploadingAvatar = true
        error = nil

        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                error = String(localized: "profile.error.loadImage")
                isUploadingAvatar = false
                return
            }

            // Resize to max 400x400 for avatar
            guard let uiImage = UIImage(data: data) else {
                error = String(localized: "profile.error.invalidFormat")
                isUploadingAvatar = false
                return
            }

            let resized = uiImage.downscaled(toMaxEdge: 400)
            guard let jpegData = resized.jpegData(compressionQuality: 0.8) else {
                error = String(localized: "profile.error.compression")
                isUploadingAvatar = false
                return
            }

            // Upload to Supabase Storage
            let userId = try await SupabaseManager.shared.currentUserId()
            let fileName = "avatars/\(userId).jpg"

            try await SupabaseManager.shared.client.storage
                .from("avatars")
                .upload(
                    fileName,
                    data: jpegData,
                    options: .init(contentType: "image/jpeg", upsert: true)
                )

            // Get public URL
            let publicURL = try SupabaseManager.shared.client.storage
                .from("avatars")
                .getPublicURL(path: fileName)

            // Add cache-busting parameter
            avatarUrl = publicURL.absoluteString + "?t=\(Int(Date().timeIntervalSince1970))"
        } catch {
            self.error = "\(String(localized: "profile.error.upload")): \(error.localizedDescription)"
        }

        isUploadingAvatar = false
        selectedPhoto = nil
    }

    private func save() async {
        isSaving = true
        error = nil
        do {
            try await profileRepo.update(fullName: fullName, avatarUrl: avatarUrl)
            // Refresh profile in DataStore
            await appViewModel.dataStore.loadAll()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
        isSaving = false
    }
}
