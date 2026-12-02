import Foundation
import Testing

@testable import TaskKit

/// Serves canned responses to an `HTTPTaskAPI` and records its requests.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Stub: Sendable {
        var status: Int
        var body: String
    }

    nonisolated(unsafe) static var stub = Stub(status: 200, body: "[]")
    nonisolated(unsafe) static var failWith: URLError.Code?
    nonisolated(unsafe) static var requests: [(request: URLRequest, body: String?)] = []

    static func reset(status: Int = 200, body: String = "[]") {
        stub = Stub(status: status, body: body)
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
        let response = HTTPURLResponse(
            url: request.url!, statusCode: Self.stub.status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.stub.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// Serialized: the stub is global state.
@Suite(.serialized) struct HTTPTaskAPITests {
    let api: HTTPTaskAPI = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return HTTPTaskAPI(
            baseURL: URL(string: "http://localhost:3004/api")!,
            session: URLSession(configuration: configuration))
    }()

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
}
