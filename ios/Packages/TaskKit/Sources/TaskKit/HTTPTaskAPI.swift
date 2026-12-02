import Foundation

/// `TaskAPI` over HTTP. `baseURL` is the API root including `/api`,
/// e.g. `http://localhost:3004/api`.
public struct HTTPTaskAPI: TaskAPI {
    public let baseURL: URL
    private let session: URLSession

    public init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    public func listTasks() async throws(APIError) -> [TaskItem] {
        try decode(await perform("GET", path: "tasks"))
    }

    public func getTask(id: UUID) async throws(APIError) -> TaskItem {
        try decode(await perform("GET", path: taskPath(id)))
    }

    public func createTask(_ request: CreateTaskRequest) async throws(APIError) -> TaskItem {
        try decode(await perform("POST", path: "tasks", body: encode(request)))
    }

    public func updateTask(id: UUID, _ request: UpdateTaskRequest) async throws(APIError) -> TaskItem {
        try decode(await perform("PUT", path: taskPath(id), body: encode(request)))
    }

    public func deleteTask(id: UUID) async throws(APIError) {
        _ = try await perform("DELETE", path: taskPath(id))
    }

    // MARK: - Transport

    private struct ErrorBody: Decodable {
        var error: String?
        var issues: [ValidationIssue]?
    }

    private func taskPath(_ id: UUID) -> String {
        "tasks/\(id.uuidString.lowercased())"
    }

    private func encode(_ body: some Encodable) -> Data {
        do {
            return try JSONCoding.encoder().encode(body)
        } catch {
            preconditionFailure("Request bodies are always encodable: \(error)")
        }
    }

    private func decode<Value: Decodable>(_ data: Data) throws(APIError) -> Value {
        do {
            return try JSONCoding.decoder().decode(Value.self, from: data)
        } catch {
            throw .decoding
        }
    }

    /// Sends the request and returns the body of a 2xx response. Other
    /// statuses become `APIError`s.
    private func perform(_ method: String, path: String, body: Data? = nil) async throws(APIError) -> Data {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw .transport("URLError \(error.code.rawValue)")
        } catch {
            throw .transport("request failed")
        }
        guard let http = response as? HTTPURLResponse else {
            throw .transport("not an HTTP response")
        }
        if (200..<300).contains(http.statusCode) {
            return data
        }

        let errorBody = try? JSONCoding.decoder().decode(ErrorBody.self, from: data)
        switch http.statusCode {
        case 400 where errorBody?.issues != nil:
            throw .validation(errorBody?.issues ?? [])
        case 404:
            throw .notFound
        case let status:
            throw .http(status: status, message: errorBody?.error)
        }
    }
}
