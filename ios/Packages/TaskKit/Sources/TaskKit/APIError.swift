import Foundation

/// A field-level validation problem (`ValidationError.issues` in openapi.yaml).
/// The form validator produces the same shape, so client-side and API errors
/// are shown in the same place.
public struct ValidationIssue: Codable, Equatable, Hashable, Sendable {
    public var path: String
    public var message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }
}

public enum APIError: Error, Equatable, Sendable {
    /// 400 with per-field issues.
    case validation([ValidationIssue])
    /// 404.
    case notFound
    /// Any other HTTP error status, with the API's `error` message if present.
    case http(status: Int, message: String?)
    /// The request did not complete (offline, timeout, server down, ...).
    case transport(String)
    /// The response body did not match the contract.
    case decoding

    /// Whether retrying the same request can succeed. Client errors (4xx) cannot.
    public var isRetryable: Bool {
        switch self {
        case .transport: true
        case .http(let status, _): status >= 500
        case .validation, .notFound, .decoding: false
        }
    }

    /// A short message for the UI. Never includes response bodies verbatim
    /// except the API's own `error` text for non-5xx errors.
    public var userMessage: String {
        switch self {
        case .validation: "Please fix the errors below."
        case .notFound: "Task not found."
        case .http(let status, let message) where status < 500:
            message ?? "The request failed (HTTP \(status))."
        case .http: "The server ran into a problem. Please try again."
        case .transport: "Could not reach the server. Check your connection and try again."
        case .decoding: "The server sent an unexpected response."
        }
    }
}
