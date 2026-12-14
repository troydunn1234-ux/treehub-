// The redirect URI pulselab://whoop-callback uses the app's existing "pulselab" URL scheme (Info.plist CFBundleURLTypes).
// The WHOOP Client ID / Secret are NOT in the repo: Info.plist has WhoopClientID = $(WHOOP_CLIENT_ID) and
// WhoopClientSecret = $(WHOOP_CLIENT_SECRET), filled at build time from GitHub secrets (.github/workflows/testflight.yml).
// Pulse Lab never talks to any server except WHOOP's.

import Foundation
import AuthenticationServices
import Security
import UIKit

/// OAuth 2.0 (authorization code) for the WHOOP Developer API.
/// Client ID/secret and tokens live only in this iPhone's Keychain and are never logged.
@MainActor
final class WhoopAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = WhoopAuth()

    static let redirectURI = "pulselab://whoop-callback"
    static let callbackScheme = "pulselab"
    static let dashboardURL = URL(string: "https://developer-dashboard.whoop.com")!
    static let scopes = "offline read:recovery read:cycles read:sleep read:workout read:profile read:body_measurement"

    private static let authorizeURL = "https://api.prod.whoop.com/oauth/oauth2/auth"
    private static let tokenURL = URL(string: "https://api.prod.whoop.com/oauth/oauth2/token")!

    enum AuthError: LocalizedError {
        case missingCredentials, cancelled, stateMismatch, noCode, tokenFailed(String), notConnected
        case signInExpired, keychainLocked, wrongClient

        var errorDescription: String? {
            switch self {
            case .missingCredentials: return "WHOOP connection not set up yet."
            case .cancelled: return "Sign-in was cancelled."
            case .stateMismatch: return "WHOOP sign-in check failed. Try again."
            case .noCode: return "WHOOP didn't send back a sign-in code. Check the redirect URI is pulselab://whoop-callback."
            case .tokenFailed(let why): return "WHOOP sign-in failed: \(why)"
            case .notConnected: return "WHOOP isn't connected."
            case .signInExpired: return "WHOOP needs you to sign in again. Tap Reconnect WHOOP."
            case .keychainLocked: return "WHOOP will sync once the iPhone has been unlocked."
            case .wrongClient: return "WHOOP didn't accept this app's keys."
            }
        }
    }

    // MARK: credentials

    /// Built into the app from build settings (GitHub secrets). Empty when the build had no secrets.
    static func bundled(_ key: String) -> String? {
        let v = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // An unset build setting can leave the literal "$(WHOOP_CLIENT_ID)" behind; treat that as empty.
        return v.isEmpty || v.hasPrefix("$(") ? nil : v
    }
    static var bundledClientID: String? { bundled("WhoopClientID") }
    static var bundledClientSecret: String? { bundled("WhoopClientSecret") }
    /// True when this build carries WHOOP app credentials.
    static var isConfigured: Bool { bundledClientID != nil && bundledClientSecret != nil }

    /// Optional: keys pasted by hand (advanced fallback when the build has none).
    var clientID: String? {
        get { WhoopKeychain.get("clientID") }
        set { WhoopKeychain.set(newValue, for: "clientID") }
    }
    var clientSecret: String? {
        get { WhoopKeychain.get("clientSecret") }
        set { WhoopKeychain.set(newValue, for: "clientSecret") }
    }
    var hasPastedCredentials: Bool { !(clientID ?? "").isEmpty && !(clientSecret ?? "").isEmpty }
    /// Credentials to sign in with: the build's own first, pasted ones otherwise.
    var signInCredentials: (id: String, secret: String)? {
        if let id = Self.bundledClientID, let secret = Self.bundledClientSecret { return (id, secret) }
        if let id = clientID, let secret = clientSecret, !id.isEmpty, !secret.isEmpty { return (id, secret) }
        return nil
    }
    var hasCredentials: Bool { signInCredentials != nil }
    /// Tokens can only be refreshed with the same app credentials that issued them, so those are remembered.
    private var tokenCredentials: (id: String, secret: String)? {
        if let id = WhoopKeychain.get("tokenClientID"), let secret = WhoopKeychain.get("tokenClientSecret") { return (id, secret) }
        // Connected before credentials were remembered: that was always with pasted keys.
        if let id = clientID, let secret = clientSecret, !id.isEmpty, !secret.isEmpty { return (id, secret) }
        return signInCredentials
    }
    /// Signed in to WHOOP. The UserDefaults flag keeps this true while the Keychain can't be read
    /// (a background wake before the first unlock), so a locked phone never looks like a disconnect.
    var isConnected: Bool {
        UserDefaults.standard.bool(forKey: Self.signedInKey)
            || WhoopKeychain.get("refreshToken") != nil || WhoopKeychain.get("accessToken") != nil
    }

    private var session: ASWebAuthenticationSession?
    private var refreshTask: Task<String, Error>?

    // MARK: sign in

    func connect() async throws {
        guard let creds = signInCredentials else { throw AuthError.missingCredentials }
        let id = creds.id, secret = creds.secret
        let state = Self.randomState()
        var comps = URLComponents(string: Self.authorizeURL)!
        comps.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: id),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "state", value: state),
        ]
        guard let url = comps.url else { throw AuthError.missingCredentials }

        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: Self.callbackScheme) { url, error in
                if let url { cont.resume(returning: url); return }
                if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin {
                    cont.resume(throwing: AuthError.cancelled)
                } else {
                    cont.resume(throwing: error ?? AuthError.noCode)
                }
            }
            s.presentationContextProvider = self
            s.prefersEphemeralWebBrowserSession = false
            self.session = s
            if !s.start() { cont.resume(throwing: AuthError.cancelled) }
        }
        session = nil

        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let err = items.first(where: { $0.name == "error" })?.value {
            let desc = items.first(where: { $0.name == "error_description" })?.value ?? err
            throw AuthError.tokenFailed(desc)
        }
        guard items.first(where: { $0.name == "state" })?.value == state else { throw AuthError.stateMismatch }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else { throw AuthError.noCode }

        try await requestToken([
            "grant_type": "authorization_code",
            "code": code,
            "client_id": id,
            "client_secret": secret,
            "redirect_uri": Self.redirectURI,
        ])
        WhoopKeychain.set(id, for: "tokenClientID")
        WhoopKeychain.set(secret, for: "tokenClientSecret")
    }

    func disconnect() {
        refreshTask?.cancel(); refreshTask = nil; refreshGeneration = nil
        clearTokens()
        for k in ["tokenClientID", "tokenClientSecret"] { WhoopKeychain.set(nil, for: k) }
        needsReconnect = false
        UserDefaults.standard.set(0, forKey: Self.softFailKey)
    }

    /// Forget everything, including the pasted Client ID / Secret.
    func forgetCredentials() {
        disconnect()
        clientID = nil
        clientSecret = nil
    }

    // MARK: tokens

    private static let needsReconnectKey = "whoopNeedsReconnect"
    private static let signedInKey = "whoopSignedIn"
    private static let softFailKey = "whoopRefreshSoftFailures"

    /// True when WHOOP turned the saved sign-in down for good, so only signing in again helps.
    /// Cleared by the next successful sign-in or token renewal.
    var needsReconnect: Bool {
        get { UserDefaults.standard.bool(forKey: Self.needsReconnectKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.needsReconnectKey) }
    }

    /// A valid access token, refreshing first if it expires within 2 minutes.
    func validAccessToken() async throws -> String {
        WhoopKeychain.flushUnsaved()
        if let t = freshAccessToken() { return t }
        return try await refresh()
    }

    /// The saved access token while it still has more than 2 minutes left.
    private func freshAccessToken() -> String? {
        guard let t = WhoopKeychain.get("accessToken"),
              let exp = WhoopKeychain.get("expiresAt").flatMap(Double.init),
              Date().timeIntervalSince1970 < exp - 120 else { return nil }
        return t
    }

    /// Renew the access token. Only one renewal ever runs at a time: WHOOP rotates the refresh token on every
    /// renewal, so two at once would have the second use a token the first just used up (and WHOOP then refuses
    /// the sign-in for good). Callers that hit a 401 pass the token that failed; if another renewal has already
    /// replaced it, the new one is returned without asking WHOOP again.
    @discardableResult
    func refresh(replacing failed: String? = nil) async throws -> String {
        if let running = refreshTask { return try await running.value }
        if let failed, let current = freshAccessToken(), current != failed { return current }
        let generation = UUID()
        refreshGeneration = generation
        let task = Task<String, Error> { @MainActor in
            defer { if self.refreshGeneration == generation { self.refreshTask = nil } }
            return try await self.withBackgroundTime { try await self.performRefresh() }
        }
        refreshTask = task
        return try await task.value
    }
    private var refreshGeneration: UUID?

    private func performRefresh() async throws -> String {
        guard let rt = WhoopKeychain.get("refreshToken") else {
            // Before the first unlock after a restart the Keychain can't be read: try again later, don't give up.
            if WhoopKeychain.lastReadFailed { throw AuthError.keychainLocked }
            // Signed in before but the token is gone (e.g. restored onto a new iPhone: the Keychain items are
            // this-device-only): offer the one-tap reconnect.
            if UserDefaults.standard.bool(forKey: Self.signedInKey) {
                UserDefaults.standard.set(false, forKey: Self.signedInKey)
                needsReconnect = true
                throw AuthError.signInExpired
            }
            throw AuthError.notConnected
        }
        guard let creds = tokenCredentials else { throw AuthError.missingCredentials }
        do {
            return try await refreshRequest(rt, creds)
        } catch AuthError.wrongClient {
            // The app's WHOOP keys changed since this sign-in was made: try the build's current keys once.
            guard let b = signInCredentials, b.id != creds.id || b.secret != creds.secret else {
                throw AuthError.tokenFailed("WHOOP didn't accept this app's keys (invalid_client).")
            }
            let t = try await refreshRequest(rt, b)
            WhoopKeychain.set(b.id, for: "tokenClientID")
            WhoopKeychain.set(b.secret, for: "tokenClientSecret")
            return t
        }
    }

    private func refreshRequest(_ rt: String, _ creds: (id: String, secret: String)) async throws -> String {
        try await requestToken([
            "grant_type": "refresh_token",
            "refresh_token": rt,
            "client_id": creds.id,
            "client_secret": creds.secret,
            "scope": "offline",
        ])
        guard let t = WhoopKeychain.get("accessToken") else { throw AuthError.notConnected }
        return t
    }

    /// Keeps the app running (up to ~30 s) if it goes to the background mid-renewal, so WHOOP's reply,
    /// with the new refresh token, is always saved. Losing that reply would leave only a used-up token.
    private func withBackgroundTime<T>(_ work: () async throws -> T) async throws -> T {
        let box = BackgroundTaskBox()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "WHOOP sign-in renewal") {
            if box.id != .invalid { UIApplication.shared.endBackgroundTask(box.id); box.id = .invalid }
        }
        defer { if box.id != .invalid { UIApplication.shared.endBackgroundTask(box.id); box.id = .invalid } }
        return try await work()
    }

    private func requestToken(_ form: [String: String]) async throws {
        var req = URLRequest(url: Self.tokenURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = Self.formEncode(form).data(using: .utf8)
        let isRefresh = form["grant_type"] == "refresh_token"

        let data: Data, code: Int
        do {
            let (d, resp) = try await URLSession.shared.data(for: req)
            data = d
            code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            // No reply (offline, timeout): keep everything and try again on the next sync.
            throw AuthError.tokenFailed("couldn't reach WHOOP (\(error.localizedDescription)). Will try again.")
        }
        guard code == 200 else {
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let err = json?["error"] as? String
            let msg = json.flatMap { ($0["error_description"] as? String) ?? ($0["error"] as? String) } ?? "HTTP \(code)"
            guard isRefresh else { throw AuthError.tokenFailed(msg) }
            if Self.refreshTokenIsDead(status: code, error: err) {
                // The refresh token is used up or revoked: nothing but a new sign-in can fix this.
                // (Unless a sign-in finished meanwhile and saved a new one: then leave that alone.)
                if WhoopKeychain.get("refreshToken") == form["refresh_token"] {
                    clearTokens()
                    needsReconnect = true
                }
                throw AuthError.signInExpired
            }
            if err == "invalid_client" { throw AuthError.wrongClient }
            if (400..<500).contains(code) && code != 429 {
                // A request WHOOP keeps refusing. Keep the tokens (it may pass later), but after a few
                // refusals in a row offer the one-tap reconnect instead of failing quietly forever.
                let n = UserDefaults.standard.integer(forKey: Self.softFailKey) + 1
                UserDefaults.standard.set(n, forKey: Self.softFailKey)
                if n >= 3 { needsReconnect = true }
            }
            throw AuthError.tokenFailed("couldn't renew the sign-in (\(msg)). Will try again.")
        }
        struct TokenResponse: Decodable {
            let access_token: String
            let refresh_token: String?
            let expires_in: Double?
        }
        guard let t = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            throw AuthError.tokenFailed("WHOOP sent an unreadable token reply. Will try again.")
        }
        // The new refresh token first: after a renewal WHOOP no longer accepts the old one.
        if let r = t.refresh_token, !r.isEmpty { WhoopKeychain.set(r, for: "refreshToken") }
        WhoopKeychain.set(t.access_token, for: "accessToken")
        // Never trust a lifetime shorter than 5 minutes or longer than a day (guards odd replies and clock jumps).
        let life = min(max(t.expires_in ?? 3600, 300), 86_400)
        WhoopKeychain.set(String(Date().timeIntervalSince1970 + life), for: "expiresAt")
        UserDefaults.standard.set(true, forKey: Self.signedInKey)
        UserDefaults.standard.set(0, forKey: Self.softFailKey)
        needsReconnect = false
    }

    private func clearTokens() {
        for k in ["accessToken", "refreshToken", "expiresAt"] { WhoopKeychain.set(nil, for: k) }
        UserDefaults.standard.set(false, forKey: Self.signedInKey)
    }

    // MARK: helpers

    /// Whether a failed refresh means the saved refresh token can never work again (so WHOOP must be connected
    /// again). Only `invalid_grant` (revoked or expired token), or a bare 401 with no OAuth error code, says that.
    /// Anything else (a WHOOP outage, rate limit, a request or app-credential problem) keeps the tokens, so the
    /// next sync can simply try again instead of silently disconnecting you.
    nonisolated static func refreshTokenIsDead(status: Int, error: String?) -> Bool {
        if let error { return error == "invalid_grant" }
        return status == 401
    }

    private static func randomState() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func formEncode(_ form: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return form.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&")
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first ?? ASPresentationAnchor()
        }
    }
}

/// Holds a background-task id for `withBackgroundTime` (its expiry handler and the normal end share it).
private final class BackgroundTaskBox { var id: UIBackgroundTaskIdentifier = .invalid }

/// Keychain storage for WHOOP secrets (this device only, readable after first unlock so background
/// refreshes work). Values are also kept in memory for this run of the app, so a write the Keychain refuses
/// (or a read while it's unavailable) never loses a freshly rotated refresh token; refused writes are retried.
enum WhoopKeychain {
    private static let service = "com.troydunn.pulselab.whoop"
    private static let lock = NSLock()
    /// Known values this run (`.some(nil)` = known to be absent).
    nonisolated(unsafe) private static var memory: [String: String?] = [:]
    /// Keys whose last write the Keychain refused.
    nonisolated(unsafe) private static var unsaved: Set<String> = []
    /// True when the last Keychain read failed for a reason other than "not there" (e.g. before first unlock).
    nonisolated(unsafe) private(set) static var lastReadFailed = false

    static func set(_ value: String?, for key: String) {
        let v = (value?.isEmpty == false) ? value : nil
        lock.lock(); defer { lock.unlock() }
        memory[key] = .some(v)
        if write(v, key) { unsaved.remove(key) } else { unsaved.insert(key) }
    }

    static func get(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let known = memory[key] { return known }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        switch status {
        case errSecSuccess:
            lastReadFailed = false
            let v = (out as? Data).flatMap { String(data: $0, encoding: .utf8) }
            memory[key] = .some(v)
            return v
        case errSecItemNotFound:
            lastReadFailed = false
            memory[key] = .some(nil)
            return nil
        default:
            lastReadFailed = true   // not cached: try the Keychain again next time
            return nil
        }
    }

    /// Retry writes the Keychain refused earlier (e.g. it was unavailable).
    static func flushUnsaved() {
        lock.lock(); defer { lock.unlock() }
        for key in unsaved {
            if let v = memory[key], write(v, key) { unsaved.remove(key) }
        }
    }

    /// Update in place (also moving old items to after-first-unlock access); add if missing.
    private static func write(_ value: String?, _ key: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: key]
        guard let value, let data = value.data(using: .utf8) else {
            let s = SecItemDelete(base as CFDictionary)
            return s == errSecSuccess || s == errSecItemNotFound
        }
        let attrs: [String: Any] = [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var s = SecItemUpdate(base as CFDictionary, attrs as CFDictionary)
        if s == errSecItemNotFound {
            s = SecItemAdd(base.merging(attrs) { $1 } as CFDictionary, nil)
        }
        return s == errSecSuccess
    }
}
