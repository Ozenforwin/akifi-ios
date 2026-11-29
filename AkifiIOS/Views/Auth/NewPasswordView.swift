import SwiftUI

/// Shown after a password-reset link signed the user in (A1). Before this
/// screen existed the reset could never be finished: the link led to the
/// old web site and the app had nowhere to type the new password.
/// 2026-11-29 redesign: Аки over the welcome backdrop, glass fields, a
/// celebration when the new password is saved.
struct NewPasswordView: View {
    @Environment(AppViewModel.self) private var appViewModel

    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var hasInteractedConfirm = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var isDone = false
    @State private var confetti = 0
    @FocusState private var focus: AuthField?

    /// Same rules as sign-up (EmailAuthView).
    nonisolated static func isAcceptable(_ password: String, confirmation: String) -> Bool {
        password.count >= 8
            && password.range(of: "[A-Z]", options: .regularExpression) != nil
            && password.range(of: "[a-z]", options: .regularExpression) != nil
            && password.range(of: "[0-9]", options: .regularExpression) != nil
            && password == confirmation
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if isDone {
                        doneView
                    } else {
                        formView
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .authSheetBackground()
            .overlay { ConfettiBurst(trigger: confetti) }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isDone {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "auth.newPassword.later")) {
                            appViewModel.authManager.dismissPasswordRecovery()
                        }
                    }
                }
            }
        }
        .tint(Color.accent)
        .errorToast($errorMessage)
    }

    private var formView: some View {
        VStack(spacing: 20) {
            AuthScreenHeader(
                mood: .calm,
                title: String(localized: "auth.newPassword.title"),
                subtitle: String(localized: "auth.newPassword.subtitle")
            )

            AuthTextField(
                icon: "lock",
                placeholder: String(localized: "auth.newPassword.field"),
                text: $password,
                isSecure: true,
                textContentType: .newPassword,
                submitLabel: .next,
                onSubmit: { focus = .confirmPassword },
                focus: $focus,
                field: .password
            )

            if !password.isEmpty {
                PasswordStrengthView(password: password)
                    .padding(.horizontal, 4)
            }

            AuthTextField(
                icon: "lock.badge.checkmark",
                placeholder: String(localized: "auth.confirmPassword"),
                text: $confirmPassword,
                isSecure: true,
                textContentType: .newPassword,
                errorMessage: hasInteractedConfirm && !confirmPassword.isEmpty && confirmPassword != password
                    ? String(localized: "auth.error.passwordsMismatch") : nil,
                submitLabel: .done,
                onSubmit: { Task { await save() } },
                focus: $focus,
                field: .confirmPassword
            )
            .onChange(of: confirmPassword) { hasInteractedConfirm = true }

            AuthButton(
                title: String(localized: "auth.newPassword.save"),
                isLoading: isSaving,
                disabled: !Self.isAcceptable(password, confirmation: confirmPassword)
            ) {
                Task { await save() }
            }
            .buttonBorderShape(.capsule)
        }
    }

    private var doneView: some View {
        VStack(spacing: 24) {
            AuthScreenHeader(
                mood: .party,
                title: String(localized: "auth.newPassword.done")
            )
            .padding(.top, 32)
            AuthButton(title: String(localized: "auth.newPassword.continue")) {
                appViewModel.authManager.dismissPasswordRecovery()
            }
            .buttonBorderShape(.capsule)
        }
    }

    private func save() async {
        guard Self.isAcceptable(password, confirmation: confirmPassword), !isSaving else { return }
        isSaving = true
        errorMessage = nil
        do {
            try await appViewModel.authManager.updatePassword(password)
            HapticManager.success()
            withAnimation(WelcomeMotion.spring) { isDone = true }
            confetti += 1
        } catch {
            errorMessage = AuthErrorMapper.message(for: error)
        }
        isSaving = false
    }
}
