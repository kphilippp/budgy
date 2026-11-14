import SwiftUI
import SwiftData
import AuthenticationServices
import OSLog

private let signInLog = Logger(subsystem: "com.kevinphilip.budgy", category: "SignIn")

/// Sign in with Apple, wired to Budgy's account and its first-run setup.
struct AppleSignInButton: View {
    @Environment(AccountStore.self) private var accounts
    @Environment(SyncService.self) private var sync
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    /// Called once signed in and set up, with whether the account is brand new.
    var onSignedIn: (_ isNewUser: Bool) -> Void

    @State private var nonce = ""
    @State private var phase: Phase = .idle
    @State private var errorMessage: String?

    private enum Phase: Equatable {
        case idle, signingIn, savingData, movingBanks

        var message: String {
            switch self {
            case .idle: ""
            case .signingIn: "Signing in…"
            case .savingData: "Saving your budget to your account…"
            case .movingBanks: "Moving your bank connections…"
            }
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            SignInWithAppleButton(.continue) { request in
                nonce = AccountStore.makeNonce()
                request.requestedScopes = [.fullName, .email]
                request.nonce = AccountStore.sha256(nonce)
            } onCompletion: { result in
                Task { await handle(result) }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            // The style is read once when the button is made; rebuild it when the appearance changes.
            .id(colorScheme)
            .frame(height: 54)
            .clipShape(.capsule)
            .disabled(phase != .idle)
            .opacity(phase == .idle ? 1 : 0.5)

            if phase != .idle {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(phase.message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                }
                .transition(.opacity)
            } else if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.negative)
                    .transition(.opacity)
            }
        }
        .animation(Motion.standard, value: phase)
        .animation(Motion.standard, value: errorMessage)
    }

    private func handle(_ result: Result<ASAuthorization, Error>) async {
        errorMessage = nil
        let credential: ASAuthorizationAppleIDCredential
        switch result {
        case .failure(let error):
            let code = (error as NSError).code
            signInLog.error("Sign in with Apple failed: \((error as NSError).domain, privacy: .public) \(code, privacy: .public)")
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            errorMessage = "Sign in with Apple didn't finish (\(code)). Please try again."
            return
        case .success(let authorization):
            guard let appleCredential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                errorMessage = "Sign in with Apple didn't finish. Please try again."
                return
            }
            credential = appleCredential
        }

        phase = .signingIn
        accounts.isFinishingSetup = true
        defer {
            phase = .idle
            accounts.isFinishingSetup = false
        }
        do {
            let isNewUser = try await accounts.signIn(with: credential, rawNonce: nonce)
            if let user = accounts.currentUser {
                AccountSetup.prepare(for: user, isNewUser: isNewUser, context: context, sync: sync)
            }
            // If a setup step fails, Budgy retries it on the next launch; signing in still worked.
            let setupProblem = await AccountSetup.resume(api: accounts.api, context: context, sync: sync) { step in
                phase = step == .savingData ? .savingData : .movingBanks
            }
            if let setupProblem {
                signInLog.error("First-run setup will retry: \(setupProblem, privacy: .public)")
            }
            onSignedIn(isNewUser)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Shown when Budgy has been set up before but nobody is signed in (after signing out, or the
/// first launch after accounts moved to Sign in with Apple).
struct SignInView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image("IconPreview-Teal")
                .resizable()
                .frame(width: 96, height: 96)
                .clipShape(.rect(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                .accessibilityHidden(true)
            VStack(spacing: 10) {
                Text("Welcome back")
                    .font(.display(.largeTitle))
                Text("Sign in to pick up where you left off. Budgy saves your budget to your account, so it's safe on any iPhone.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            VStack(spacing: 16) {
                AppleSignInButton { _ in }
                Text("Budgy uses your Apple ID only to sign you in. Your bank password always stays with your bank.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 32)
        .opacity(isShown ? 1 : 0)
        .offset(y: isShown || reduceMotion ? 0 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .budgyCanvas()
        .onAppear {
            withAnimation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion)) { isShown = true }
        }
    }
}
