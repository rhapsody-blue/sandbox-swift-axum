import Foundation
import Synchronization
import Testing

@testable import TaskKit

/// A clock the tests move by hand.
final class TestClock: Sendable {
    private let current = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
    var now: Date { current.withLock { $0 } }
    func advance(by seconds: TimeInterval) { current.withLock { $0.addTimeInterval(seconds) } }
}

/// Wraps an `AuthAPI`, counts refreshes, and can fail them.
actor CountingAuthAPI: AuthAPI {
    let base: InMemoryAuthAPI
    private(set) var refreshCount = 0
    private(set) var signOutCount = 0
    var refreshFailure: APIError?
    /// Holds refreshes until released, to check that concurrent callers share one.
    var holdRefreshes = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(base: InMemoryAuthAPI = InMemoryAuthAPI()) {
        self.base = base
    }

    func failRefreshes(with error: APIError?) { refreshFailure = error }
    func setHoldRefreshes(_ hold: Bool) { holdRefreshes = hold }

    func release() {
        holdRefreshes = false
        waiters.forEach { $0.resume() }
        waiters = []
    }

    func signIn(email: String, password: String) async throws(APIError) -> TokenResponse {
        try await base.signIn(email: email, password: password)
    }

    func refresh(refreshToken: String) async throws(APIError) -> TokenResponse {
        refreshCount += 1
        if holdRefreshes {
            await withCheckedContinuation { waiters.append($0) }
        }
        if let refreshFailure { throw refreshFailure }
        return try await base.refresh(refreshToken: refreshToken)
    }

    func signOut(refreshToken: String) async throws(APIError) {
        signOutCount += 1
        try await base.signOut(refreshToken: refreshToken)
    }

    func currentUser(accessToken: String) async throws(APIError) -> AuthUser {
        try await base.currentUser(accessToken: accessToken)
    }
}

struct TokenVaultTests {
    let clock = TestClock()
    let api = CountingAuthAPI()
    let storage = InMemoryTokenStorage()

    func makeVault() -> TokenVault {
        TokenVault(authAPI: api, storage: storage, now: { [clock] in clock.now })
    }

    @Test func signInStoresTheSessionForTheNextLaunch() async throws {
        let vault = makeVault()
        let user = try await vault.signIn(email: " Alice@Example.com", password: "password")
        #expect(user.email == "alice@example.com")

        let stored = try #require(storage.load())
        #expect(stored.user == user)
        #expect(stored.accessTokenExpiresAt == clock.now.addingTimeInterval(900))
        #expect(await makeVault().user == user)
    }

    @Test func reusesTheAccessTokenUntilItIsAboutToExpire() async throws {
        let vault = makeVault()
        _ = try await vault.signIn(email: "alice@example.com", password: "password")
        let first = try await vault.accessToken()

        clock.advance(by: 900 - TokenVault.refreshMargin - 1)
        #expect(try await vault.accessToken() == first)
        #expect(await api.refreshCount == 0)

        clock.advance(by: 2)
        let refreshed = try await vault.accessToken()
        #expect(refreshed != first)
        #expect(await api.refreshCount == 1)
        #expect(storage.load()?.accessToken == refreshed)
    }

    @Test func concurrentCallersShareOneRefresh() async throws {
        let vault = makeVault()
        _ = try await vault.signIn(email: "alice@example.com", password: "password")
        let rejected = try await vault.accessToken()
        await api.setHoldRefreshes(true)

        async let first = vault.accessToken(replacing: rejected)
        async let second = vault.accessToken(replacing: rejected)
        while await api.refreshCount == 0 { await Task.yield() }
        await api.release()
        let tokens = try await [first, second]

        #expect(tokens[0] == tokens[1])
        #expect(tokens[0] != rejected)
        #expect(await api.refreshCount == 1)
        // A caller holding an older rejected token gets the current one, no refresh.
        #expect(try await vault.accessToken(replacing: rejected) == tokens[0])
        #expect(await api.refreshCount == 1)
    }

    @Test func aRefusedRefreshEndsTheSession() async throws {
        let vault = makeVault()
        let ended = Mutex(0)
        await vault.setSessionEndedHandler { ended.withLock { $0 += 1 } }
        _ = try await vault.signIn(email: "alice@example.com", password: "password")
        await api.failRefreshes(with: .unauthorized("Invalid or expired refresh token"))
        clock.advance(by: 900)

        await #expect(throws: APIError.unauthorized("Invalid or expired refresh token")) {
            try await vault.accessToken()
        }
        #expect(ended.withLock { $0 } == 1)
        #expect(storage.load() == nil)
        #expect(await vault.user == nil)
        await #expect(throws: APIError.unauthorized(nil)) { try await vault.accessToken() }
    }

    @Test func aFailedRefreshWhileOfflineKeepsTheSession() async throws {
        let vault = makeVault()
        _ = try await vault.signIn(email: "alice@example.com", password: "password")
        await api.failRefreshes(with: .transport("offline"))
        clock.advance(by: 900)

        await #expect(throws: APIError.transport("offline")) { try await vault.accessToken() }
        #expect(storage.load() != nil)

        await api.failRefreshes(with: nil)
        _ = try await vault.accessToken()
    }

    @Test func signOutForgetsAndRevokesTheTokens() async throws {
        let vault = makeVault()
        _ = try await vault.signIn(email: "alice@example.com", password: "password")
        let refreshToken = try #require(storage.load()?.refreshToken)

        await vault.signOut()
        #expect(storage.load() == nil)
        #expect(await api.signOutCount == 1)
        await #expect(throws: APIError.unauthorized("Invalid or expired refresh token")) {
            try await api.base.refresh(refreshToken: refreshToken)
        }
    }

    @Test func fetchesTheCurrentUserRefreshingIfNeeded() async throws {
        let vault = makeVault()
        _ = try await vault.signIn(email: "alice@example.com", password: "password")
        await api.base.expireAccessTokens()

        let user = try await vault.fetchCurrentUser()
        #expect(user.email == "alice@example.com")
        #expect(await api.refreshCount == 1)
    }
}

@MainActor
struct AuthSessionTests {
    let api = InMemoryAuthAPI()
    let storage = InMemoryTokenStorage()

    func makeSession() async -> AuthSession {
        let vault = TokenVault(authAPI: api, storage: storage)
        let session = AuthSession(vault: vault, restoredUser: await vault.user)
        await session.start()
        return session
    }

    @Test func signsInAndOut() async {
        let session = await makeSession()
        #expect(session.state == .signedOut)

        #expect(await session.signIn(email: "bob@example.com", password: "password"))
        #expect(session.user?.email == "bob@example.com")
        #expect(session.errorMessage == nil)

        // The next launch restores the session.
        #expect(await makeSession().user?.email == "bob@example.com")

        await session.signOut()
        #expect(session.state == .signedOut)
        #expect(await makeSession().state == .signedOut)
    }

    @Test func showsTheAPIErrors() async {
        let session = await makeSession()
        #expect(await !session.signIn(email: "bob@example.com", password: "wrong"))
        #expect(session.errorMessage == "Try another email address or password.")
        #expect(session.state == .signedOut)

        #expect(await !session.signIn(email: "", password: ""))
        #expect(session.errorMessage == nil)
        #expect(
            session.fieldErrors == [
                "email": "Email address is required", "password": "Password is required",
            ])
    }

    @Test func anEndedSessionReturnsToSignInWithANotice() async {
        let session = await makeSession()
        await session.signIn(email: "alice@example.com", password: "password")
        await api.expireAccessTokens()
        await api.revokeRefreshTokens()

        await session.refreshUser()
        #expect(session.state == .signedOut)
        #expect(session.notice == "Your session has expired. Please log in again.")

        await session.signIn(email: "alice@example.com", password: "password")
        #expect(session.notice == nil)
    }
}
