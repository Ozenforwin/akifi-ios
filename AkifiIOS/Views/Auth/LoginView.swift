import SwiftUI
import UIKit
import AuthenticationServices
@preconcurrency import GoogleSignIn

/// The welcome screen — the app's first impression (2026-11-29 redesign):
/// a living mesh backdrop, Аки among floating account cards and category
/// chips, one bold headline, three live value-prop pages, then sign-in.
/// Apple first, Google on glass, email and the Telegram code behind
/// «Другие способы».
struct LoginView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Apple's button is a fixed-height control; scale it with the text.
    @ScaledMetric(relativeTo: .body) private var appleButtonHeight: CGFloat = 50
    @State private var showMigration = false
    @State private var showEmailAuth = false
    @State private var showMoreOptions = false
    @State private var errorMessage: String?
    @State private var currentNonce: String?
    @State private var isGoogleLoading = false
    @State private var isAppleLoading = false

    private var isSigningIn: Bool { isGoogleLoading || isAppleLoading }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // MARK: - Hero
                // The hero takes what the screen can spare: everything down
                // to the legal links fits on a 6.1" phone without scrolling.
                WelcomeHeroView()
                    .containerRelativeFrame(.vertical) { height, _ in
                        typeSize.isAccessibilitySize ? 250 : min(330, max(200, height * 0.31))
                    }

                // MARK: - Headline
                // One big line of copy; the pages below say the rest.
                Text(String(localized: "welcome.headline"))
                    .font(.largeTitle.weight(.heavy))
                    .fontDesign(.rounded)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 24)

                // MARK: - Value props
                WelcomeValueProps()
                    .padding(.top, 10)

                Spacer(minLength: 10)

                // MARK: - Session ended (Y1)
                // The SDK ended the session on its own, or entries that
                // never reached the server wait for this account.
                let unsynced = appViewModel.dataStore.offlineQueue.unsyncedCount
                if appViewModel.authManager.sessionEndedUnexpectedly || unsynced > 0 {
                    SessionEndedNotice(
                        showTitle: appViewModel.authManager.sessionEndedUnexpectedly,
                        unsyncedCount: unsynced
                    )
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                }

                // MARK: - Auth Buttons
                buttons
                    .padding(.horizontal, 24)

                // MARK: - Legal links
                // One line when it fits, stacked at large text sizes.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        privacyLink
                        Text(verbatim: "·")
                        termsLink
                    }
                    VStack(spacing: 8) {
                        privacyLink
                        termsLink
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.top, 2)
                .padding(.bottom, 8)
            }
            // Taller than the screen at large Dynamic Type: scroll.
            .fitsOrScrolls()
            .background { AuthBackdrop() }
            .sheet(isPresented: $showMigration) {
                MigrationCodeView()
            }
            .sheet(isPresented: $showEmailAuth) {
                EmailAuthView()
            }
            .errorToast($errorMessage)
            .toolbar(.hidden, for: .navigationBar)
        }
        // Signed out there is no tab view setting the app tint (and no
        // AccentColor asset) — buttons, links and the sheets use the accent.
        .tint(Color.accent)
    }

    // MARK: - Buttons

    private var buttons: some View {
        VStack(spacing: 10) {
            // Sign in with Apple — Apple's own button (HIG: black on a
            // light background, white on a dark one), the primary way in.
            SignInWithAppleButton(.signIn) { request in
                let nonce = String.randomNonce()
                currentNonce = nonce
                request.requestedScopes = [.fullName, .email]
                request.nonce = nonce.sha256
            } onCompletion: { result in
                Task { await handleAppleSignIn(result) }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            // The style is read once; rebuild on appearance changes.
            .id(colorScheme)
            .frame(height: min(appleButtonHeight, 66))
            .clipShape(Capsule())
            // The sheet closes long before the server answers: a spinner
            // over the button, like Google's (it used to show nothing).
            .overlay {
                if isAppleLoading {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white : Color.black)
                        .overlay { ProgressView().tint(colorScheme == .dark ? .black : .white) }
                        .accessibilityElement()
                        .accessibilityLabel(String(localized: "auth.signingIn"))
                }
            }
            .disabled(isSigningIn)

            // Continue with Google — on glass.
            Button {
                Task { await handleGoogleSignIn() }
            } label: {
                HStack(spacing: 8) {
                    if isGoogleLoading {
                        ProgressView()
                    } else {
                        Image("GoogleLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 20, height: 20)
                            .accessibilityHidden(true)
                    }
                    Text(String(localized: "auth.continueGoogle"))
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.akifiSecondary)
            .controlSize(.large)
            .tint(.primary)
            .disabled(isSigningIn)

            if showMoreOptions {
                VStack(spacing: 12) {
                    Button {
                        showEmailAuth = true
                    } label: {
                        Label(String(localized: "auth.continueEmail"), systemImage: "envelope.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.akifiSecondary)
                    .controlSize(.large)
                    .tint(.primary)

                    // Telegram migration link
                    Button(String(localized: "auth.telegramCode")) {
                        showMigration = true
                    }
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                Button {
                    HapticManager.light()
                    withAnimation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion)) {
                        showMoreOptions = true
                    }
                } label: {
                    Text(String(localized: "auth.otherOptions"))
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityHint(String(localized: "auth.otherOptions.hint"))
            }
        }
        .buttonBorderShape(.capsule)
    }

    private var privacyLink: some View {
        Link(String(localized: "auth.privacyPolicy"), destination: AuthLinks.privacy)
    }

    private var termsLink: some View {
        Link(String(localized: "auth.termsOfService"), destination: AuthLinks.terms)
    }

    // MARK: - Apple Sign In

    private func handleAppleSignIn(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let idToken = String(data: tokenData, encoding: .utf8) else {
                errorMessage = AuthErrorMapper.message(for: NSError(domain: "", code: -1))
                return
            }

            guard let nonce = currentNonce else { return }

            isAppleLoading = true
            defer { isAppleLoading = false }
            do {
                try await appViewModel.authManager.signInWithApple(idToken: idToken, nonce: nonce)
                HapticManager.success()
            } catch {
                AppLogger.auth.error("Apple sign-in failed: \(error.localizedDescription)")
                errorMessage = AuthErrorMapper.message(for: error)
            }

        case .failure(let error):
            // Error 1001 = user canceled — silently ignore
            let nsError = error as NSError
            if nsError.code == ASAuthorizationError.canceled.rawValue ||
               nsError.code == ASAuthorizationError.unknown.rawValue {
                return
            }
            errorMessage = AuthErrorMapper.message(for: error)
        }
    }

    // MARK: - Google Sign In

    private func handleGoogleSignIn() async {
        isGoogleLoading = true
        defer { isGoogleLoading = false }

        do {
            guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                  let rootVC = windowScene.windows.first?.rootViewController else { return }

            let idToken = try await GIDSignInHelper.signIn(presenting: rootVC)
            try await appViewModel.authManager.signInWithGoogle(idToken: idToken)
            HapticManager.success()
        } catch let error as GIDSignInError where error.code == .canceled {
            // User canceled — silently ignore
            return
        } catch {
            AppLogger.auth.error("Google sign-in failed: \(error.localizedDescription)")
            errorMessage = AuthErrorMapper.message(for: error)
        }
    }
}

// MARK: - Supporting Views

/// «Сессия истекла — войдите снова» and the count of entries that wait for
/// the same account (the owner-tagged offline queue survives a forced
/// sign-out, Y1).
private struct SessionEndedNotice: View {
    let showTitle: Bool
    let unsyncedCount: Int

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.title3)
                .foregroundStyle(Color.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if showTitle {
                    Text(String(localized: "auth.sessionEnded.title"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                if unsyncedCount > 0 {
                    Text(String(format: String(localized: "auth.sessionEnded.unsynced"), unsyncedCount))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Google Sign In Helper

enum GIDSignInHelper {
    @MainActor
    static func signIn(presenting viewController: UIViewController) async throws -> String {
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: viewController)
        guard let idToken = result.user.idToken?.tokenString else {
            throw NSError(domain: "GIDSignIn", code: -1, userInfo: [NSLocalizedDescriptionKey: "No ID token"])
        }
        return idToken
    }
}
