// Oura sign-in (OAuth 2.0, authorization code). The redirect pulselab://oura-callback uses the app's
// existing "pulselab" URL scheme. The Client ID and Secret are filled at build time from GitHub secrets
// (OURA_CLIENT_ID / OURA_CLIENT_SECRET) and are never committed. Tokens live only in this iPhone's Keychain.

import Foundation
import AuthenticationServices
import Security
import UIKit

@MainActor
final class OuraAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = OuraAuth()

    static let redirectURI = "pulselab://oura-callback"
    static let callbackScheme = "pulselab"
    /// Scopes must match the ones ticked on the Oura developer app.
    static let scopes = "personal daily"

    private static let authorizeURL = "https://cloud.ouraring.com/oauth/authorize"
    private static let tokenURL = URL(string: "https://api.ouraring.com/oauth/token")!

    enum AuthError: LocalizedError {
        case missingCredentials, cancelled, stateMismatch, noCode, tokenFailed(String), notConnected

        var errorDescription: String? {
            switch self {
            case .missingCredentials: return "Oura connection isn't set up in this build yet."
            case .cancelled: return "Sign-in was cancelled."
            case .stateMismatch: return "Oura sign-in check failed. Try again."
            case .noCode: return "Oura didn't send back a sign-in code. Check the redirect URI is pulselab://oura-callback."
            case .tokenFailed(let why): return "Oura sign-in failed: \(why)"
            case .notConnected: return "Oura isn't connected."
            }
        }
    }

    /// Read from Info.plist (filled from build settings). Empty when the build had no secrets.
    static func bundled(_ key: String) -> String? {
        let v = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return v.isEmpty || v.hasPrefix("$(") ? nil : v
    }
    static var bundledClientID: String? { bundled("OuraClientID") }
    static var bundledClientSecret: String? { bundled("OuraClientSecret") }

    /// Keys pasted into the app (Settings → Oura). Kept only in this iPhone's Keychain.
    var pastedClientID: String? {
        get { OuraKeychain.get("pastedID") }
        set { OuraKeychain.set(newValue, for: "pastedID") }
    }
    var pastedClientSecret: String? {
        get { OuraKeychain.get("pastedSecret") }
        set { OuraKeychain.set(newValue, for: "pastedSecret") }
    }

    /// Build settings first, then the keys pasted into the app.
    var credentials: (id: String, secret: String)? {
        if let id = Self.bundledClientID, let secret = Self.bundledClientSecret { return (id, secret) }
        if let id = pastedClientID, let secret = pastedClientSecret, !id.isEmpty, !secret.isEmpty { return (id, secret) }
        return nil
    }
    var isConfigured: Bool { credentials != nil }

    var isConnected: Bool { OuraKeychain.get("refreshToken") != nil }

    private var session: ASWebAuthenticationSession?

    // MARK: sign in

    func connect() async throws {
        guard let creds = credentials else { throw AuthError.missingCredentials }
        let id = creds.id, secret = creds.secret
        let state = UUID().uuidString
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
            throw AuthError.tokenFailed(items.first(where: { $0.name == "error_description" })?.value ?? err)
        }
        guard items.first(where: { $0.name == "state" })?.value == state else { throw AuthError.stateMismatch }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else { throw AuthError.noCode }

        try await requestToken([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Self.redirectURI,
            "client_id": id,
            "client_secret": secret,
        ])
    }

    func disconnect() {
        OuraKeychain.set(nil, for: "accessToken")
        OuraKeychain.set(nil, for: "refreshToken")
        OuraKeychain.set(nil, for: "expiry")
    }

    // MARK: tokens

    /// A valid access token, refreshed when it is close to expiring.
    func validAccessToken() async throws -> String {
        guard isConnected else { throw AuthError.notConnected }
        if let token = OuraKeychain.get("accessToken"), let exp = OuraKeychain.get("expiry").flatMap(Double.init),
           exp - Date().timeIntervalSince1970 > 300 {
            return token
        }
        guard let refresh = OuraKeychain.get("refreshToken"), let creds = credentials else {
            throw AuthError.notConnected
        }
        let id = creds.id, secret = creds.secret
        try await requestToken([
            "grant_type": "refresh_token",
            "refresh_token": refresh,
            "client_id": id,
            "client_secret": secret,
        ])
        guard let token = OuraKeychain.get("accessToken") else { throw AuthError.notConnected }
        return token
    }

    private func requestToken(_ form: [String: String]) async throws {
        var req = URLRequest(url: Self.tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw AuthError.tokenFailed("HTTP \(code)")
        }
        struct Token: Decodable {
            let access_token: String
            let refresh_token: String?
            let expires_in: Double?
        }
        let t = try JSONDecoder().decode(Token.self, from: data)
        OuraKeychain.set(t.access_token, for: "accessToken")
        if let r = t.refresh_token { OuraKeychain.set(r, for: "refreshToken") }
        OuraKeychain.set(String(Date().timeIntervalSince1970 + (t.expires_in ?? 86_400)), for: "expiry")
    }

    // MARK: presentation

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}

extension CharacterSet {
    /// Characters allowed in a form value (everything except the separators).
    static let urlQueryValueAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "+&=?/")
        return set
    }()
}

/// Keychain storage for the Oura tokens (this device only).
enum OuraKeychain {
    private static let service = "com.pulselab.oura"

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ value: String?, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard let value, let d = value.data(using: .utf8) else { return }
        var add = base
        add[kSecValueData as String] = d
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
