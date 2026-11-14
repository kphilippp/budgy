import Foundation

/// Where Budgy's server lives. The address comes from the `BUDGY_API_BASE_URL` build setting
/// (the one place it's configured), passed through Config/Info.plist. Debug builds can switch to
/// the dev server in Settings → Developer.
enum ServerConfig {
    static var baseURL: URL {
        #if DEBUG
        if usesDevServer { return url(for: "BudgyDevAPIBaseURL") }
        #endif
        return url(for: "BudgyAPIBaseURL")
    }

    /// Identifies the server in stored state (sessions, one-time setup), so switching servers
    /// never mixes them up.
    static var storageKey: String { baseURL.host() ?? "server" }

    static var isProduction: Bool {
        #if DEBUG
        return !usesDevServer
        #else
        return true
        #endif
    }

    #if DEBUG
    static var usesDevServer: Bool {
        get { UserDefaults.standard.bool(forKey: "useDevServer") }
        set { UserDefaults.standard.set(newValue, forKey: "useDevServer") }
    }
    #endif

    private static func url(for key: String) -> URL {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String, let url = URL(string: value), url.scheme == "https" else {
            preconditionFailure("\(key) is missing from Info.plist; set BUDGY_API_BASE_URL in the project's build settings.")
        }
        return url
    }
}
