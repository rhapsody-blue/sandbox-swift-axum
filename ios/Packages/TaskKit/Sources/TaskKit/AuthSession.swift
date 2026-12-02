import Foundation
import Observation

/// The app's sign-in state for SwiftUI.
@MainActor
@Observable
public final class AuthSession {
    public enum State: Equatable, Sendable {
        case signedOut
        case signedIn(AuthUser)
    }

    public private(set) var state: State
    /// Shown on the sign-in screen, e.g. after the session expired.
    public private(set) var notice: String?
    /// A failed sign-in: the API's message ("Try another email address or password.").
    public private(set) var errorMessage: String?
    public private(set) var fieldErrors: [String: String] = [:]
    public private(set) var isSigningIn = false

    public let vault: TokenVault

    /// `restoredUser` is the user of the stored session (from `TokenVault.user`),
    /// read before creating the session so the first frame is already right.
    public init(vault: TokenVault, restoredUser: AuthUser?) {
        self.vault = vault
        self.state = restoredUser.map(State.signedIn) ?? .signedOut
    }

    /// Connects the vault's session-ended callback. Call once after creating.
    public func start() async {
        await vault.setSessionEndedHandler { [weak self] in
            await self?.sessionEnded()
        }
    }

    public var user: AuthUser? {
        if case .signedIn(let user) = state { user } else { nil }
    }

    @discardableResult
    public func signIn(email: String, password: String) async -> Bool {
        guard !isSigningIn else { return false }
        isSigningIn = true
        errorMessage = nil
        fieldErrors = [:]
        defer { isSigningIn = false }

        do throws(APIError) {
            let user = try await vault.signIn(email: email, password: password)
            notice = nil
            state = .signedIn(user)
            return true
        } catch .validation(let issues) {
            for issue in issues where fieldErrors[issue.path] == nil {
                fieldErrors[issue.path] = issue.message
            }
        } catch {
            errorMessage = error.userMessage
        }
        return false
    }

    public func signOut() async {
        await vault.signOut()
        notice = nil
        errorMessage = nil
        state = .signedOut
    }

    /// Updates the user (e.g. a role change) from the API. Errors are ignored:
    /// an ended session is reported through `sessionEnded`, and being offline
    /// keeps the stored user.
    public func refreshUser() async {
        guard case .signedIn = state else { return }
        if let user = try? await vault.fetchCurrentUser(), case .signedIn = state {
            state = .signedIn(user)
        }
    }

    private func sessionEnded() {
        guard case .signedIn = state else { return }
        state = .signedOut
        notice = APIError.sessionExpiredMessage
    }
}
