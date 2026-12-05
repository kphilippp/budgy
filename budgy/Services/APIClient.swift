import Foundation
import OSLog

private let apiLog = Logger(subsystem: "com.kevinphilip.budgy", category: "API")

/// Budgy's own sign-in session: a one-hour access token and a refresh token that rotates on use.
struct ServerSession: Codable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
}

struct ServerProfile: Decodable, Sendable {
    let id: String
    let email: String?
    let name: String
    let createdAt: Int64
}

enum APIError: LocalizedError {
    case signedOut
    case offline
    case server(status: Int, code: String, message: String)
    case unexpectedResponse

    var errorDescription: String? {
        switch self {
        case .signedOut: "Your session ended. Please sign in again."
        case .offline: "You're offline. Budgy will catch up when you're back online."
        case .server(_, _, let message): message
        case .unexpectedResponse: "Budgy's server sent something unexpected. Please try again."
        }
    }

    var code: String? {
        if case .server(_, let code, _) = self { return code }
        return nil
    }
}

/// Talks to Budgy's server. Keeps the session in the Keychain, refreshes it before it expires
/// (one refresh at a time), and retries a request once if the server says the token went stale.
@MainActor
final class APIClient {
    private(set) var session: ServerSession?
    /// Called when the server ends the session for good, so the app can show sign-in.
    var onSessionEnded: (() -> Void)?

    private var refreshTask: Task<ServerSession, Error>?
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    init() {
        session = Self.loadSession()
    }

    var isSignedIn: Bool { session != nil }

    // MARK: Session storage

    private static var sessionKey: String { "session.\(ServerConfig.storageKey)" }

    private static func loadSession() -> ServerSession? {
        guard let stored = Keychain.read(sessionKey), let data = stored.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ServerSession.self, from: data)
    }

    @discardableResult
    private func store(_ tokens: TokenResponse) -> ServerSession {
        let session = ServerSession(accessToken: tokens.accessToken, refreshToken: tokens.refreshToken, expiresAt: .now.addingTimeInterval(tokens.expiresIn))
        self.session = session
        if let data = try? JSONEncoder().encode(session), let text = String(data: data, encoding: .utf8) {
            Keychain.save(text, for: Self.sessionKey)
        }
        return session
    }

    /// Forgets the session on this iPhone (after signing out, deleting the account, or switching servers).
    func clearSession() {
        session = nil
        Keychain.delete(Self.sessionKey)
    }

    /// Re-reads the stored session, e.g. after switching servers in a Debug build.
    func reloadSession() {
        session = Self.loadSession()
    }

    // MARK: Auth

    struct TokenResponse: Decodable {
        let accessToken: String
        let refreshToken: String
        let expiresIn: Double
        let user: ServerProfile
        let isNewUser: Bool?
    }

    func signInWithApple(identityToken: String, authorizationCode: String?, rawNonce: String, fullName: String?) async throws -> TokenResponse {
        struct Body: Encodable {
            let identityToken: String
            let authorizationCode: String?
            let rawNonce: String
            let fullName: String?
            let timeZone: String
        }
        let response: TokenResponse = try await send(
            "POST", "/auth/apple",
            body: Body(identityToken: identityToken, authorizationCode: authorizationCode, rawNonce: rawNonce, fullName: fullName, timeZone: TimeZone.current.identifier),
            authenticated: false
        )
        store(response)
        return response
    }

    #if DEBUG
    /// Debug builds against the dev server only: signs in as a named test user without Apple,
    /// using the dev-only secret passed in at launch. The production server has no such route.
    func devLogin(secret: String, name: String) async throws -> TokenResponse {
        struct Body: Encodable {
            let secret: String
            let name: String
        }
        let response: TokenResponse = try await send("POST", "/dev/login", body: Body(secret: secret, name: name), authenticated: false)
        store(response)
        return response
    }
    #endif

    /// Ends this device's session on the server (best effort) and forgets it here.
    func signOut() async {
        if let refreshToken = session?.refreshToken {
            struct Body: Encodable { let refreshToken: String }
            let _: Empty? = try? await send("POST", "/auth/signout", body: Body(refreshToken: refreshToken), authenticated: false)
        }
        clearSession()
    }

    private func validAccessToken() async throws -> String {
        guard let session else { throw APIError.signedOut }
        if session.expiresAt.timeIntervalSinceNow > 60 { return session.accessToken }
        return try await refreshSession().accessToken
    }

    private func refreshSession() async throws -> ServerSession {
        if let refreshTask { return try await refreshTask.value }
        guard let refreshToken = session?.refreshToken else { throw APIError.signedOut }
        struct Body: Encodable {
            let refreshToken: String
            let timeZone: String
        }
        let task = Task { () throws -> ServerSession in
            let response: TokenResponse = try await self.send(
                "POST", "/auth/refresh",
                body: Body(refreshToken: refreshToken, timeZone: TimeZone.current.identifier),
                authenticated: false
            )
            return self.store(response)
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            return try await task.value
        } catch let error as APIError {
            if case .server(401, _, _) = error { endSession() }
            throw error
        }
    }

    private func endSession() {
        apiLog.info("Session ended by the server")
        clearSession()
        onSessionEnded?()
    }

    // MARK: Requests

    struct Empty: Codable {}

    /// {"error": {"code", "message"}} — every server error looks like this.
    private struct ServerErrorBody: Decodable {
        struct Detail: Decodable {
            let code: String
            let message: String
        }
        let error: Detail
    }

    func get<Response: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> Response {
        try await send("GET", path, query: query, body: Empty?.none)
    }

    func post<Response: Decodable, Body: Encodable>(_ path: String, body: Body) async throws -> Response {
        try await send("POST", path, body: body)
    }

    func delete(_ path: String) async throws {
        let _: Empty = try await send("DELETE", path, body: Empty?.none)
    }

    private func send<Response: Decodable, Body: Encodable>(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: Body?,
        authenticated: Bool = true,
        isRetry: Bool = false
    ) async throws -> Response {
        var components = URLComponents(url: ServerConfig.baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.timeoutInterval = 30
        if let body {
            request.httpBody = try encoder.encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if authenticated {
            request.setValue("Bearer \(try await validAccessToken())", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost].contains(error.code) {
            apiLog.error("\(method, privacy: .public) \(path, privacy: .public) network: \(error.code.rawValue, privacy: .public)")
            throw APIError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status == 401 && authenticated {
            // The token may have expired in flight; refresh once and retry before giving up.
            guard !isRetry else {
                endSession()
                throw APIError.signedOut
            }
            _ = try await refreshSession()
            return try await send(method, path, query: query, body: body, authenticated: true, isRetry: true)
        }

        guard (200..<300).contains(status) else {
            let detail = try? decoder.decode(ServerErrorBody.self, from: data).error
            apiLog.error("\(method, privacy: .public) \(path, privacy: .public) failed \(status, privacy: .public): \(detail?.code ?? "unknown", privacy: .public)")
            throw APIError.server(status: status, code: detail?.code ?? "http_\(status)", message: detail?.message ?? "Budgy's server returned an error (\(status)).")
        }

        do {
            return try decoder.decode(Response.self, from: data.isEmpty ? Data("{}".utf8) : data)
        } catch {
            // Logs the shape problem, never the data.
            apiLog.error("\(method, privacy: .public) \(path, privacy: .public) decode: \(String(describing: error), privacy: .public)")
            throw APIError.unexpectedResponse
        }
    }
}

// MARK: - Endpoints

extension APIClient {
    struct LinkSession: Decodable {
        let linkToken: String
        let hostedLinkUrl: String
    }

    struct LinkedItem: Decodable {
        let id: String
        let institutionName: String
        let isInvestments: Bool
    }

    struct LinkResult: Decodable {
        let items: [LinkedItem]
        let reconnected: Bool
        let finished: Bool
    }

    /// Starts Plaid Hosted Link. Pass `itemID` to reconnect a bank that needs attention.
    func createLink(investments: Bool, itemID: String? = nil) async throws -> LinkSession {
        struct Body: Encodable {
            let kind: String
            let itemId: String?
        }
        return try await post("/link/create", body: Body(kind: investments ? "investments" : "bank", itemId: itemID))
    }

    func completeLink(_ linkToken: String) async throws -> LinkResult {
        struct Body: Encodable { let linkToken: String }
        return try await post("/link/complete", body: Body(linkToken: linkToken))
    }

    /// Disconnects a bank at Plaid, which also stops billing for it.
    func removeItem(_ itemID: String) async throws {
        try await delete("/items/\(itemID)")
    }

    /// Asks the server to fetch new bank data now. Returns whether more is still on the way.
    @discardableResult
    func refreshBanks() async throws -> Bool {
        struct Response: Decodable { let pending: Bool }
        let response: Response = try await post("/sync/plaid", body: Empty())
        return response.pending
    }

    /// Moves the bank connections from Budgy's old single-user relay into this account.
    func claimLegacyBanks() async throws -> [LinkedItem] {
        struct Response: Decodable { let items: [LinkedItem] }
        let response: Response = try await post("/migrate/claim-legacy", body: Empty())
        return response.items
    }

    func deleteAccount() async throws {
        try await delete("/me")
    }
}
