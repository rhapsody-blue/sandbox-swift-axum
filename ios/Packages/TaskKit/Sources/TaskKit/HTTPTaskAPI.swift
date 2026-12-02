import Foundation

/// `TaskAPI` over HTTP. Every request carries the access token from `tokens`;
/// a 401 refreshes the token once and retries, and a second 401 ends the session.
public struct HTTPTaskAPI: TaskAPI {
    private let client: HTTPClient
    private let tokens: any AccessTokenProvider

    public init(client: HTTPClient, tokens: any AccessTokenProvider) {
        self.client = client
        self.tokens = tokens
    }

    public func listTasks() async throws(APIError) -> [TaskItem] {
        try client.decode(await send("GET", path: "tasks"))
    }

    public func getTask(id: UUID) async throws(APIError) -> TaskItem {
        try client.decode(await send("GET", path: taskPath(id)))
    }

    public func createTask(_ request: CreateTaskRequest) async throws(APIError) -> TaskItem {
        try client.decode(await send("POST", path: "tasks", body: client.encode(request)))
    }

    public func updateTask(id: UUID, _ request: UpdateTaskRequest) async throws(APIError) -> TaskItem {
        try client.decode(await send("PUT", path: taskPath(id), body: client.encode(request)))
    }

    public func deleteTask(id: UUID) async throws(APIError) {
        _ = try await send("DELETE", path: taskPath(id))
    }

    private func taskPath(_ id: UUID) -> String {
        "tasks/\(id.uuidString.lowercased())"
    }

    private func send(_ method: String, path: String, body: Data? = nil) async throws(APIError) -> Data {
        let token = try await tokens.accessToken()
        do {
            return try await client.perform(method, path: path, body: body, bearerToken: token)
        } catch .unauthorized {
            // The token expired early or was revoked: refresh once and retry.
            let fresh = try await tokens.accessToken(replacing: token)
            do {
                return try await client.perform(method, path: path, body: body, bearerToken: fresh)
            } catch .unauthorized(let message) {
                await tokens.endSession()
                throw .unauthorized(message)
            }
        }
    }
}
