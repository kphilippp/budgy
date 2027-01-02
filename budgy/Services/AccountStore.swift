import Foundation
import AuthenticationServices
import CryptoKit
import Observation
import SwiftData

/// The signed-in Budgy user.
struct UserProfile: Codable, Equatable {
    /// Budgy's account ID on the server.
    var id: String
    /// Apple's stable identifier for this person (the same on every Budgy server).
    var appleUserID: String
    var name: String
    var email: String
    var createdAt: Date
    /// Debug builds only: a local profile for screenshots that never talks to the server.
    var isLocalDemo = false

    var firstName: String? {
        name.split(separator: " ").first.map(String.init)
    }

    /// What to call this person when Apple didn't share a name.
    var displayName: String { name.isEmpty ? "Your Budgy account" : name }
}

/// Signing in with Apple, the server session, signing out, and deleting the account.
@Observable
final class AccountStore {
    private(set) var currentUser: UserProfile?
    private(set) var hasCompletedOnboarding: Bool
    /// True while first-run setup (saving data, moving banks) runs right after signing in, so the
    /// sign-in screen stays up until it's done.
    var isFinishingSetup = false
    @ObservationIgnored let api = APIClient()

    var isSignedIn: Bool { currentUser != nil }

    private enum Keys {
        static let profile = "signedInUser"
        static let onboarding = SettingsKeys.onboarded
    }

    enum AccountError: LocalizedError {
        case appleSignInFailed

        var errorDescription: String? {
            switch self {
            case .appleSignInFailed: "Sign in with Apple didn't finish. Please try again."
            }
        }
    }

    init() {
        let defaults = UserDefaults.standard
        hasCompletedOnboarding = defaults.bool(forKey: Keys.onboarding)
        if let data = defaults.data(forKey: Keys.profile), let user = try? JSONDecoder().decode(UserProfile.self, from: data),
           api.isSignedIn || user.isLocalDemo {
            currentUser = user
        } else {
            // Keychain items outlive the app, so a reinstall can find an old session: start signed out.
            api.clearSession()
        }
        Self.removePreAccountLeftovers()
        api.onSessionEnded = { [weak self] in self?.setUser(nil) }
    }

    // MARK: Sign in with Apple

    /// A fresh random nonce for one Sign in with Apple request. Apple gets its SHA-256; the server
    /// gets the raw value and checks they match, so a stolen identity token can't be replayed.
    static func makeNonce() -> String {
        Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Signs in (or creates the account) with a Sign in with Apple result. Returns whether this is
    /// a brand-new Budgy account.
    @discardableResult
    func signIn(with credential: ASAuthorizationAppleIDCredential, rawNonce: String) async throws -> Bool {
        guard let tokenData = credential.identityToken, let identityToken = String(data: tokenData, encoding: .utf8) else {
            throw AccountError.appleSignInFailed
        }
        let code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        let name = credential.fullName.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }
        let response = try await api.signInWithApple(
            identityToken: identityToken,
            authorizationCode: code,
            rawNonce: rawNonce,
            fullName: name?.isEmpty == false ? name : nil
        )
        setUser(UserProfile(
            id: response.user.id,
            appleUserID: credential.user,
            name: response.user.name,
            email: response.user.email ?? credential.email ?? "",
            createdAt: Date(timeIntervalSince1970: TimeInterval(response.user.createdAt) / 1000)
        ))
        return response.isNewUser ?? false
    }

    /// Signs out if the person stopped using Sign in with Apple with Budgy (in Settings → Apple ID).
    func checkAppleCredential() async {
        guard let user = currentUser, !user.isLocalDemo else { return }
        let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: user.appleUserID)
        if state == .revoked || state == .notFound {
            await signOut()
        }
    }

    func completeOnboarding() {
        hasCompletedOnboarding = true
        UserDefaults.standard.set(true, forKey: Keys.onboarding)
    }

    /// Shows setup again, still signed in.
    func restartOnboarding() {
        hasCompletedOnboarding = false
        UserDefaults.standard.set(false, forKey: Keys.onboarding)
        UserDefaults.standard.removeObject(forKey: SettingsKeys.skippedSavings)
    }

    /// Signs out of this iPhone. Budgy's data stays on the phone for when you sign back in; if
    /// someone else signs in instead, it's erased first.
    func signOut() async {
        await api.signOut()
        setUser(nil)
    }

    /// Deletes the Budgy account: disconnects every bank, deletes everything on the server, stops
    /// Sign in with Apple for Budgy, then erases this iPhone's copy.
    func deleteAccount(context: ModelContext, sync: SyncService) async throws {
        if currentUser?.isLocalDemo != true {
            try await api.deleteAccount()
        }
        AccountSetup.eraseLocalData(context: context, sync: sync)
        AccountSetup.forgetDevice()
        api.clearSession()
        setUser(nil)
        hasCompletedOnboarding = false
        UserDefaults.standard.set(false, forKey: Keys.onboarding)
    }

    #if DEBUG
    /// A local profile for screenshots and design review (`-BudgyDemo YES`); never talks to the server.
    func useLocalDemoProfile() {
        setUser(UserProfile(id: "local-demo", appleUserID: "local-demo", name: "Alex Rivera", email: "", createdAt: .now, isLocalDemo: true))
    }

    /// Signs in to the dev server as a named test user (simulators can't always use Sign in with
    /// Apple). Returns whether the account is new.
    @discardableResult
    func signInForTesting(name: String, secret: String) async throws -> Bool {
        precondition(ServerConfig.usesDevServer, "Test sign-in only exists on the dev server")
        let response = try await api.devLogin(secret: secret, name: name)
        setUser(UserProfile(
            id: response.user.id, appleUserID: "dev:\(name)", name: response.user.name, email: response.user.email ?? "",
            createdAt: Date(timeIntervalSince1970: TimeInterval(response.user.createdAt) / 1000)
        ))
        return response.isNewUser ?? false
    }

    /// Switches between the production and dev servers. Signs out, since sessions belong to one server.
    func switchServer(toDev useDev: Bool) async {
        await api.signOut()
        ServerConfig.usesDevServer = useDev
        api.reloadSession()
        setUser(nil)
    }
    #endif

    // MARK: Helpers

    private func setUser(_ user: UserProfile?) {
        currentUser = user
        if let user, let data = try? JSONEncoder().encode(user) {
            UserDefaults.standard.set(data, forKey: Keys.profile)
        } else {
            UserDefaults.standard.removeObject(forKey: Keys.profile)
        }
    }

    /// Before accounts lived on the server, Budgy kept a local password hash in the Keychain and a
    /// relay server URL and token in settings. None of that is used anymore.
    private static func removePreAccountLeftovers() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "removedPreAccountLeftovers") else { return }
        struct LegacyProfile: Decodable { let email: String }
        if let data = defaults.data(forKey: Keys.profile), let legacy = try? JSONDecoder().decode(LegacyProfile.self, from: data),
           (try? JSONDecoder().decode(UserProfile.self, from: data)) == nil {
            Keychain.delete("account.\(legacy.email)")
            defaults.removeObject(forKey: Keys.profile)
        }
        Keychain.delete("plaidAppToken")
        defaults.removeObject(forKey: "plaidServerURL")
        defaults.set(true, forKey: "removedPreAccountLeftovers")
    }
}
