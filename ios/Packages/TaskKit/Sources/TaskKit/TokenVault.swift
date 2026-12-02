import Foundation

/// Hands out access tokens to API clients.
public protocol AccessTokenProvider: Sendable {
    /// A current access token, refreshed first if it is about to expire.
    func accessToken() async throws(APIError) -> String
    /// Called after the API rejected `rejected` with 401: returns a newer token
    /// (refreshing unless another request already did).
    func accessToken(replacing rejected: String) async throws(APIError) -> String
    /// Called when a freshly refreshed token was rejected too: the session is over.
    func endSession() async
}

/// Owns the tokens: stores them, refreshes them (once at a time, however many
/// requests need a new token), and ends the session when a refresh is refused.
public actor TokenVault: AccessTokenProvider {
    /// Refresh this long before the access token expires.
    public static let refreshMargin: TimeInterval = 30

    private let authAPI: any AuthAPI
    private let storage: any TokenStorage
    private let now: @Sendable () -> Date
    private var session: StoredSession?
    private var refreshing: Task<Result<StoredSession, APIError>, Never>?
    private var onSessionEnded: (@Sendable () async -> Void)?

    public init(
        authAPI: any AuthAPI, storage: any TokenStorage, now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.authAPI = authAPI
        self.storage = storage
        self.now = now
        self.session = storage.load()
    }

    /// Called (once per session) when the session ends without the user
    /// signing out: the refresh token was refused.
    public func setSessionEndedHandler(_ handler: @escaping @Sendable () async -> Void) {
        onSessionEnded = handler
    }

    /// The user of the stored session, if any.
    public var user: AuthUser? { session?.user }

    public func signIn(email: String, password: String) async throws(APIError) -> AuthUser {
        let response = try await authAPI.signIn(email: email, password: password)
        let session = StoredSession(response, receivedAt: now())
        store(session)
        return session.user
    }

    /// Forgets the tokens and asks the API to revoke them. Signing out works
    /// offline too: the revocation is best effort.
    public func signOut() async {
        guard let session else { return }
        clear()
        try? await authAPI.signOut(refreshToken: session.refreshToken)
    }

    /// The current user from the API (role changes show up here).
    public func fetchCurrentUser() async throws(APIError) -> AuthUser {
        let token = try await accessToken()
        let user: AuthUser
        do {
            user = try await authAPI.currentUser(accessToken: token)
        } catch .unauthorized {
            let fresh = try await accessToken(replacing: token)
            do {
                user = try await authAPI.currentUser(accessToken: fresh)
            } catch .unauthorized(let message) {
                await endSession()
                throw .unauthorized(message)
            }
        }
        if var session {
            session.user = user
            store(session)
        }
        return user
    }

    public func accessToken() async throws(APIError) -> String {
        guard let session else { throw .unauthorized(nil) }
        if session.accessTokenExpiresAt.timeIntervalSince(now()) > Self.refreshMargin {
            return session.accessToken
        }
        return try await refresh().accessToken
    }

    public func accessToken(replacing rejected: String) async throws(APIError) -> String {
        guard let session else { throw .unauthorized(nil) }
        if session.accessToken != rejected {
            return session.accessToken
        }
        return try await refresh().accessToken
    }

    public func endSession() async {
        guard session != nil else { return }
        clear()
        await onSessionEnded?()
    }

    /// Refreshes once, however many callers are waiting.
    private func refresh() async throws(APIError) -> StoredSession {
        if let refreshing {
            return try await refreshing.value.get()
        }
        guard let refreshToken = session?.refreshToken else { throw .unauthorized(nil) }
        let authAPI = self.authAPI
        let now = self.now
        let task = Task { () -> Result<StoredSession, APIError> in
            do throws(APIError) {
                let response = try await authAPI.refresh(refreshToken: refreshToken)
                return .success(StoredSession(response, receivedAt: now()))
            } catch {
                return .failure(error)
            }
        }
        refreshing = task
        let result = await task.value
        refreshing = nil

        switch result {
        case .success(let session):
            store(session)
            return session
        case .failure(.unauthorized(let message)):
            // The refresh token is gone (expired, revoked, or reused).
            await endSession()
            throw .unauthorized(message)
        case .failure(let error):
            // Offline or a server error: keep the tokens and let the caller retry.
            throw error
        }
    }

    private func store(_ session: StoredSession) {
        self.session = session
        storage.save(session)
    }

    private func clear() {
        session = nil
        storage.clear()
    }
}
