import Foundation

/// The sign-in endpoints (`/api/auth/*`). New sign-in methods (Sign in with
/// Apple, passkeys) add a method here that returns the same `TokenResponse`.
public protocol AuthAPI: Sendable {
    func signIn(email: String, password: String) async throws(APIError) -> TokenResponse
    func refresh(refreshToken: String) async throws(APIError) -> TokenResponse
    func signOut(refreshToken: String) async throws(APIError)
    func currentUser(accessToken: String) async throws(APIError) -> AuthUser
}

public struct HTTPAuthAPI: AuthAPI {
    private let client: HTTPClient

    public init(client: HTTPClient) {
        self.client = client
    }

    private struct PasswordSignIn: Encodable {
        var email: String
        var password: String
    }

    private struct RefreshTokenRequest: Encodable {
        var refreshToken: String
    }

    public func signIn(email: String, password: String) async throws(APIError) -> TokenResponse {
        let body = client.encode(PasswordSignIn(email: email, password: password))
        return try client.decode(await client.perform("POST", path: "auth/password", body: body))
    }

    public func refresh(refreshToken: String) async throws(APIError) -> TokenResponse {
        let body = client.encode(RefreshTokenRequest(refreshToken: refreshToken))
        return try client.decode(await client.perform("POST", path: "auth/refresh", body: body))
    }

    public func signOut(refreshToken: String) async throws(APIError) {
        let body = client.encode(RefreshTokenRequest(refreshToken: refreshToken))
        _ = try await client.perform("POST", path: "auth/logout", body: body)
    }

    public func currentUser(accessToken: String) async throws(APIError) -> AuthUser {
        try client.decode(await client.perform("GET", path: "auth/me", bearerToken: accessToken))
    }
}

/// An in-memory `AuthAPI` with the server's rules (email normalization, the
/// same 401 messages, single-use refresh tokens). Used by previews and UI tests.
public actor InMemoryAuthAPI: AuthAPI {
    public struct Account: Sendable {
        public var user: AuthUser
        public var password: String

        public init(user: AuthUser, password: String) {
            self.user = user
            self.password = password
        }
    }

    /// The development users of `cargo run --bin users -- seed`.
    public static let developmentAccounts = [
        Account(user: AuthUser(email: "alice@example.com", displayName: "Alice"), password: "password"),
        Account(user: AuthUser(email: "bob@example.com", displayName: "Bob"), password: "password"),
    ]

    private var accounts: [String: Account]
    private var accessTokens: [String: UUID] = [:]
    private var refreshTokens: [String: UUID] = [:]
    private let expiresIn: Int

    public init(accounts: [Account] = developmentAccounts, expiresIn: Int = 900) {
        self.accounts = Dictionary(
            uniqueKeysWithValues: accounts.map { ($0.user.email ?? "", $0) })
        self.expiresIn = expiresIn
    }

    public func signIn(email: String, password: String) async throws(APIError) -> TokenResponse {
        var issues: [ValidationIssue] = []
        if email.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(ValidationIssue(path: "email", message: "Email address is required"))
        }
        if password.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(ValidationIssue(path: "password", message: "Password is required"))
        }
        guard issues.isEmpty else { throw .validation(issues) }

        let key = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard let account = accounts[key], account.password == password else {
            throw .unauthorized("Try another email address or password.")
        }
        return issue(for: account.user)
    }

    public func refresh(refreshToken: String) async throws(APIError) -> TokenResponse {
        guard let userID = refreshTokens.removeValue(forKey: refreshToken),
            let account = accounts.values.first(where: { $0.user.id == userID })
        else { throw .unauthorized("Invalid or expired refresh token") }
        return issue(for: account.user)
    }

    public func signOut(refreshToken: String) async throws(APIError) {
        refreshTokens[refreshToken] = nil
    }

    public func currentUser(accessToken: String) async throws(APIError) -> AuthUser {
        guard let userID = accessTokens[accessToken],
            let account = accounts.values.first(where: { $0.user.id == userID })
        else { throw .unauthorized("Invalid or expired access token") }
        return account.user
    }

    /// Makes every issued access token invalid (simulates expiry in tests).
    public func expireAccessTokens() {
        accessTokens.removeAll()
    }

    /// Makes every refresh token invalid (simulates a revoked session in tests).
    public func revokeRefreshTokens() {
        refreshTokens.removeAll()
    }

    public func isValid(accessToken: String) -> Bool {
        accessTokens[accessToken] != nil
    }

    private func issue(for user: AuthUser) -> TokenResponse {
        let access = "access-\(UUID().uuidString)"
        let refresh = "refresh-\(UUID().uuidString)"
        accessTokens[access] = user.id
        refreshTokens[refresh] = user.id
        return TokenResponse(
            accessToken: access, refreshToken: refresh, expiresIn: expiresIn, user: user)
    }
}
