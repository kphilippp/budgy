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
    /// Sitting on a stream, which is deep in light and dark mode alike.
    var isOnStream = false
    /// Called once signed in and set up, with whether the account is brand new.
    var onSignedIn: (_ isNewUser: Bool) -> Void

    @State private var nonce = ""
    @State private var phase: Phase = .idle
    @State private var errorMessage: String?

    private enum Phase: Equatable {
        case idle, signingIn, savingData

        var message: String {
            switch self {
            case .idle: ""
            case .signingIn: "Signing in…"
            case .savingData: "Saving your budget to your account…"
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
            .signInWithAppleButtonStyle(isOnStream || colorScheme == .dark ? .white : .black)
            // The style is read once when the button is made; rebuild it when the appearance changes.
            .id(colorScheme)
            .frame(height: 54)
            .clipShape(.capsule)
            .disabled(phase != .idle)
            .opacity(phase == .idle ? 1 : 0.5)

            if phase != .idle {
                HStack(spacing: 10) {
                    ProgressView().tint(isOnStream ? .onStream : .inkSecondary)
                    Text(phase.message)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isOnStream ? .onStream : .inkSecondary)
                        .contentTransition(.opacity)
                }
                .transition(.opacity)
            } else if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.negative)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.canvas, in: .rect(cornerRadius: 14))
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
            let setupProblem = await AccountSetup.resume(api: accounts.api, context: context, sync: sync) { _ in
                phase = .savingData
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
    var body: some View {
        StreamStage(step: 0, landsOpening: true, scene: { SetupStreams.account($0) }) {
            StageTitle("Welcome back", detail: "Sign in to pick up where you left off. Your budget is saved to your account, so it's safe on any iPhone.")
                .padding(.top, 60)
        } controls: {
            AppleSignInButton(isOnStream: true) { _ in }
        }
        .background { BudgyBackground() }
    }
}
