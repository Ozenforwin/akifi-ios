import SwiftUI

/// «У меня есть код из Telegram» (2026-11-29 redesign): Аки over the
/// welcome backdrop, the code in a big glass field.
struct MigrationCodeView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @FocusState private var isCodeFocused: Bool
    @ScaledMetric(relativeTo: .title2) private var fieldHeight: CGFloat = 64

    private var canSubmit: Bool { code.count >= 6 && !isLoading }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    AuthScreenHeader(
                        mood: .happy,
                        title: String(localized: "migration.title"),
                        subtitle: String(localized: "migration.instructions")
                    )

                    TextField(String(localized: "migration.codePlaceholder"), text: $code)
                        .font(.title2.monospaced().weight(.semibold))
                        .multilineTextAlignment(.center)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($isCodeFocused)
                        .onSubmit {
                            if canSubmit { Task { await migrate() } }
                        }
                        .frame(minHeight: fieldHeight)
                        .padding(.horizontal, 16)
                        .akifiGlass(in: RoundedRectangle(cornerRadius: AuthTextField.cornerRadius, style: .continuous))

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    Button {
                        Task { await migrate() }
                    } label: {
                        ZStack {
                            Text(String(localized: "migration.linkAccount"))
                                .font(.headline)
                                .opacity(isLoading ? 0 : 1)
                            if isLoading {
                                ProgressView()
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.akifiPrimary)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .disabled(!canSubmit)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .authSheetBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.close")) { dismiss() }
                }
            }
        }
    }

    private func migrate() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil

        do {
            try await appViewModel.authManager.migrateWithCode(code.uppercased())
            HapticManager.success()
            await appViewModel.loadAfterAuth()
            dismiss()
        } catch {
            HapticManager.error()
            errorMessage = String(localized: "migration.invalidCode")
        }

        isLoading = false
    }
}
