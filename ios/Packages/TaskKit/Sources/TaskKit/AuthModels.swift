import Foundation

/// The signed-in user (`User` in openapi.yaml).
public struct AuthUser: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum Role: String, Codable, Sendable {
        case user = "USER"
        case admin = "ADMIN"
    }

    public var id: UUID
    public var email: String?
    public var displayName: String
    public var role: Role

    public var isAdmin: Bool { role == .admin }

    public init(id: UUID = UUID(), email: String?, displayName: String, role: Role = .user) {
        self.id = id
        self.email = email
        self.displayName = displayName
        self.role = role
    }
}

/// The body of a successful sign-in or refresh (`TokenResponse` in openapi.yaml).
public struct TokenResponse: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var tokenType: String
    /// Access token lifetime in seconds.
    public var expiresIn: Int
    public var user: AuthUser

    public init(
        accessToken: String, refreshToken: String, tokenType: String = "Bearer", expiresIn: Int,
        user: AuthUser
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.expiresIn = expiresIn
        self.user = user
    }
}

/// What the app keeps between launches: the tokens and who they belong to.
public struct StoredSession: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    /// When the access token expires (computed from `expiresIn` on receipt).
    public var accessTokenExpiresAt: Date
    public var user: AuthUser

    public init(accessToken: String, refreshToken: String, accessTokenExpiresAt: Date, user: AuthUser) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.accessTokenExpiresAt = accessTokenExpiresAt
        self.user = user
    }

    public init(_ response: TokenResponse, receivedAt: Date) {
        self.init(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            accessTokenExpiresAt: receivedAt.addingTimeInterval(TimeInterval(response.expiresIn)),
            user: response.user
        )
    }
}
