import SwiftUI
import UIKit

/// «Забыли пароль?» (2026-11-29 redesign): Аки thinking over the welcome
/// backdrop, the address the user already typed on the sign-in form, then
/// «check your inbox» with Аки happy and an envelope bobbing.
struct ForgotPasswordView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var email: String
    @State private var emailError: String?
    @State private var hasInteracted = false
    @State private var isLoading = false
    @State private var isSent = false
    @State private var errorMessage: String?
    @State private var resendCountdown = 0
    @FocusState private var focus: AuthField?

    /// `initialEmail`: what the sign-in form holds — retyping it was the
    /// first thing everyone had to do here.
    init(initialEmail: String = "") {
        _email = State(initialValue: initialEmail.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var isEmailValid: Bool {
        EmailValidator.isValid(email)
    }

    var body: some View {
        @Bindable var auth = appViewModel.authManager
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if isSent {
                        sentView
                    } else {
                        inputView
                    }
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
        .errorToast($errorMessage)
        // A reset link that failed while this sheet is up (A1).
        .errorToast($auth.authLinkError)
    }

    // MARK: - Input View

    private var inputView: some View {
        VStack(spacing: 24) {
            AuthScreenHeader(
                mood: .calm,
                title: String(localized: "auth.resetPassword.title"),
                subtitle: String(localized: "auth.resetPassword.subtitle")
            ) {
                AkiBadge(systemImage: "questionmark")
            }

            AuthTextField(
                icon: "envelope",
                placeholder: "Email",
                text: $email,
                keyboardType: .emailAddress,
                textContentType: .emailAddress,
                errorMessage: hasInteracted ? emailError : nil,
                isValid: hasInteracted && emailError == nil && !email.isEmpty ? true : nil,
                submitLabel: .send,
                onSubmit: { Task { await sendResetLink() } },
                focus: $focus,
                field: .email
            )
            .onChange(of: email) {
                hasInteracted = true
                if email.isEmpty {
                    emailError = String(localized: "auth.error.emailRequired")
                } else if !isEmailValid {
                    emailError = String(localized: "auth.error.emailInvalid")
                } else {
                    emailError = nil
                }
            }

            AuthButton(
                title: String(localized: "auth.sendResetLink"),
                isLoading: isLoading,
                disabled: !isEmailValid
            ) {
                Task { await sendResetLink() }
            }
            .buttonBorderShape(.capsule)
        }
    }

    // MARK: - Sent View

    private var sentView: some View {
        VStack(spacing: 20) {
            AuthScreenHeader(
                mood: .happy,
                title: String(localized: "auth.checkInbox"),
                subtitle: String(localized: "auth.resetPassword.sentTo.\(email)")
            ) {
                AkiBadge(systemImage: "envelope.fill", bobs: true)
            }

            // The link opens the app's new-password screen (A1) — only
            // on the device that asked for it (PKCE).
            Text(String(localized: "auth.resetPassword.sameDeviceHint"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 12) {
                OpenMailButton()

                // Resend button
                Button {
                    Task { await sendResetLink() }
                } label: {
                    if resendCountdown > 0 {
                        Text(String(localized: "auth.resendIn.\(resendCountdown)"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(String(localized: "auth.resend"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.accent)
                    }
                }
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
                .disabled(resendCountdown > 0 || isLoading)

                // Back to sign in
                Button(String(localized: "auth.backToSignIn")) {
                    dismiss()
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
            }
        }
    }

    // MARK: - Actions

    private func sendResetLink() async {
        hasInteracted = true
        guard isEmailValid, !isLoading else { return }

        isLoading = true
        errorMessage = nil

        do {
            try await appViewModel.authManager.resetPassword(email: email)
            HapticManager.success()
            withAnimation(WelcomeMotion.spring) { isSent = true }
            startCountdown()
        } catch {
            errorMessage = AuthErrorMapper.message(for: error)
        }

        isLoading = false
    }

    private func startCountdown() {
        resendCountdown = 60
        Task {
            while resendCountdown > 0 {
                try? await Task.sleep(for: .seconds(1))
                resendCountdown -= 1
            }
        }
    }
}

/// «Открыть почту» — opens the Mail app. No `canOpenURL` check: without
/// the scheme in `LSApplicationQueriesSchemes` it always answered «no»,
/// so the button never appeared; opening the URL needs no declaration.
struct OpenMailButton: View {
    static let mailURL = URL(string: "message://")!

    var body: some View {
        Button {
            UIApplication.shared.open(Self.mailURL)
        } label: {
            Label(String(localized: "auth.openEmailApp"), systemImage: "envelope.open")
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.akifiPrimary)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }
}
