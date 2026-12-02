import Foundation
import Testing

@testable import TaskKit

/// Serves canned responses to the HTTP clients and records their requests.
/// `queued` responses are served first, in order; then `stub` for every request.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Stub: Sendable {
        var status: Int
        var body: String
    }

    nonisolated(unsafe) static var stub = Stub(status: 200, body: "[]")
    nonisolated(unsafe) static var queued: [Stub] = []
    nonisolated(unsafe) static var failWith: URLError.Code?
    nonisolated(unsafe) static var requests: [(request: URLRequest, body: String?)] = []

    static func reset(status: Int = 200, body: String = "[]") {
        stub = Stub(status: status, body: body)
        queued = []
        failWith = nil
        requests = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // URLSession moves httpBody into a stream before it reaches the protocol.
        var body: String?
        if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
            body = String(decoding: data, as: UTF8.self)
        }
        Self.requests.append((request, body))

        if let code = Self.failWith {
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        let stub = Self.queued.isEmpty ? Self.stub : Self.queued.removeFirst()
        let response = HTTPURLResponse(
            url: request.url!, statusCode: stub.status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(stub.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Records how `HTTPTaskAPI` asks for tokens. `replacing` hands out "fresh".
actor FakeTokens: AccessTokenProvider {
    private(set) var replaced: [String] = []
    private(set) var ended = false

    func accessToken() async throws(APIError) -> String { "token" }

    func accessToken(replacing rejected: String) async throws(APIError) -> String {
        replaced.append(rejected)
        return "fresh"
    }

    func endSession() async { ended = true }
}

// Serialized, and the only suite using the stub: it is global state.
@Suite(.serialized) struct HTTPTaskAPITests {
    static let client: HTTPClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return HTTPClient(
            baseURL: URL(string: "http://localhost:3004/api")!,
            session: URLSession(configuration: configuration))
    }()

    let tokens = FakeTokens()
    var api: HTTPTaskAPI { HTTPTaskAPI(client: Self.client, tokens: tokens) }

    let id = UUID(uuidString: "01A236B1-364C-7336-9476-A23CA9FDD071")!
    let taskBody = """
        {"id":"01a236b1-364c-7336-9476-a23ca9fdd071","title":"T","description":null,"status":"TODO",\
        "priority":"MEDIUM","dueDate":null,"createdAt":"2026-12-02T12:00:00.000Z",\
        "updatedAt":"2026-12-02T12:00:00.000Z"}
        """

    @Test func listsTasks() async throws {
        StubURLProtocol.reset(body: "[\(taskBody)]")
        let tasks = try await api.listTasks()

        #expect(tasks.map(\.title) == ["T"])
        let request = try #require(StubURLProtocol.requests.first?.request)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "http://localhost:3004/api/tasks")
    }

    @Test func sendsMethodsPathsAndBodies() async throws {
        StubURLProtocol.reset(status: 201, body: taskBody)
        _ = try await api.createTask(CreateTaskRequest(title: "T"))
        StubURLProtocol.stub.status = 200
        _ = try await api.updateTask(id: id, UpdateTaskRequest(description: .set(nil)))
        _ = try await api.getTask(id: id)
        StubURLProtocol.stub = .init(status: 204, body: "")
        try await api.deleteTask(id: id)

        let sent = StubURLProtocol.requests.map {
            "\($0.request.httpMethod!) \($0.request.url!.path()) \($0.body ?? "-")"
        }
        let path = "/api/tasks/01a236b1-364c-7336-9476-a23ca9fdd071"
        #expect(
            sent == [
                #"POST /api/tasks {"title":"T"}"#,
                #"PUT \#(path) {"description":null}"#,
                "GET \(path) -",
                "DELETE \(path) -",
            ])
        #expect(
            StubURLProtocol.requests[0].request.value(forHTTPHeaderField: "Content-Type")
                == "application/json")
    }

    @Test func mapsValidationErrors() async {
        StubURLProtocol.reset(
            status: 400,
            body: #"{"error":"Request validation failed","issues":[{"path":"title","message":"Title is required"}]}"#)
        await #expect(throws: APIError.validation([.init(path: "title", message: "Title is required")])) {
            try await api.createTask(CreateTaskRequest(title: ""))
        }
    }

    @Test func mapsOtherStatuses() async {
        StubURLProtocol.reset(status: 404, body: #"{"error":"Task not found"}"#)
        await #expect(throws: APIError.notFound) { try await api.getTask(id: id) }

        StubURLProtocol.reset(status: 400, body: #"{"error":"Malformed JSON in request body"}"#)
        await #expect(throws: APIError.http(status: 400, message: "Malformed JSON in request body")) {
            try await api.createTask(CreateTaskRequest(title: "T"))
        }

        StubURLProtocol.reset(status: 500, body: "<html>oops</html>")
        await #expect(throws: APIError.http(status: 500, message: nil)) { try await api.listTasks() }
    }

    @Test func mapsTransportAndDecodingFailures() async {
        StubURLProtocol.reset()
        StubURLProtocol.failWith = .cannotConnectToHost
        await #expect(throws: APIError.transport("URLError \(URLError.cannotConnectToHost.rawValue)")) {
            try await api.listTasks()
        }

        StubURLProtocol.reset(body: #"{"not":"a list"}"#)
        await #expect(throws: APIError.decoding) { try await api.listTasks() }
    }

    @Test func onlyServerAndTransportErrorsAreRetryable() {
        #expect(APIError.transport("x").isRetryable)
        #expect(APIError.http(status: 503, message: nil).isRetryable)
        #expect(!APIError.http(status: 403, message: nil).isRetryable)
        #expect(!APIError.notFound.isRetryable)
        #expect(!APIError.validation([]).isRetryable)
    }

    // MARK: - Authentication

    @Test func sendsTheAccessToken() async throws {
        StubURLProtocol.reset()
        _ = try await api.listTasks()
        let request = try #require(StubURLProtocol.requests.first?.request)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
    }

    @Test func refreshesOnceAfterA401AndRetries() async throws {
        StubURLProtocol.reset(body: "[]")
        StubURLProtocol.queued = [.init(status: 401, body: #"{"error":"Invalid or expired access token"}"#)]
        let tasks = try await api.listTasks()

        #expect(tasks.isEmpty)
        #expect(await tokens.replaced == ["token"])
        #expect(await !tokens.ended)
        let headers = StubURLProtocol.requests.map { $0.request.value(forHTTPHeaderField: "Authorization") }
        #expect(headers == ["Bearer token", "Bearer fresh"])
    }

    @Test func aSecond401EndsTheSession() async {
        StubURLProtocol.reset(status: 401, body: #"{"error":"Invalid or expired access token"}"#)
        await #expect(throws: APIError.unauthorized("Invalid or expired access token")) {
            try await api.listTasks()
        }
        #expect(await tokens.ended)
        #expect(StubURLProtocol.requests.count == 2)
    }

    @Test func authAPISendsCredentialsAndDecodesTokens() async throws {
        let auth = HTTPAuthAPI(client: Self.client)
        StubURLProtocol.reset(
            body: """
                {"accessToken":"a","refreshToken":"r","tokenType":"Bearer","expiresIn":900,\
                "user":{"id":"01a236b1-364c-7336-9476-a23ca9fdd071","email":"alice@example.com",\
                "displayName":"Alice","role":"ADMIN"}}
                """)
        let response = try await auth.signIn(email: "alice@example.com", password: "pw")
        #expect(response.accessToken == "a")
        #expect(response.user.isAdmin)
        #expect(response.user.id == id)

        _ = try await auth.refresh(refreshToken: "r")
        StubURLProtocol.stub = .init(status: 204, body: "")
        try await auth.signOut(refreshToken: "r2")

        let sent = StubURLProtocol.requests.map {
            "\($0.request.httpMethod!) \($0.request.url!.path()) \($0.body ?? "-")"
        }
        #expect(
            sent == [
                #"POST /api/auth/password {"email":"alice@example.com","password":"pw"}"#,
                #"POST /api/auth/refresh {"refreshToken":"r"}"#,
                #"POST /api/auth/logout {"refreshToken":"r2"}"#,
            ])
        #expect(StubURLProtocol.requests[0].request.value(forHTTPHeaderField: "Authorization") == nil)

        StubURLProtocol.reset(status: 401, body: #"{"error":"Try another email address or password."}"#)
        await #expect(throws: APIError.unauthorized("Try another email address or password.")) {
            try await auth.signIn(email: "alice@example.com", password: "wrong")
        }
    }
}
