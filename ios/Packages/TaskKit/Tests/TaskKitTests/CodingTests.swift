import Foundation
import Testing

@testable import TaskKit

@Suite struct CodingTests {
    // A response body from the Phase 1 API.
    let taskJSON = """
        {"id":"01a236b1-364c-7336-9476-a23ca9fdd071","title":"Try the API","description":null,\
        "status":"IN_PROGRESS","priority":"MEDIUM","dueDate":null,\
        "createdAt":"2026-12-02T12:18:33.163Z","updatedAt":"2026-12-02T12:18:33.223Z"}
        """

    @Test func decodesTheAPITaskShape() throws {
        let task = try JSONCoding.decoder().decode(TaskItem.self, from: Data(taskJSON.utf8))

        #expect(task.id == UUID(uuidString: "01a236b1-364c-7336-9476-a23ca9fdd071"))
        #expect(task.title == "Try the API")
        #expect(task.description == nil)
        #expect(task.status == .inProgress)
        #expect(task.dueDate == nil)
        // `Date` is a Double, so compare milliseconds with a tolerance.
        let expected = Date(timeIntervalSince1970: 1_796_213_913.163)
        #expect(abs(task.createdAt.timeIntervalSince(expected)) < 0.0005)
        #expect(abs(task.updatedAt.timeIntervalSince(task.createdAt) - 0.06) < 0.0005)
    }

    @Test func parsesDatesWithAndWithoutFractionalSeconds() {
        #expect(JSONCoding.parseDate("2026-12-02T12:00:00.5Z") != nil)
        #expect(JSONCoding.parseDate("2026-12-02T12:00:00Z") != nil)
        #expect(JSONCoding.parseDate("yesterday") == nil)
    }

    @Test func rejectsUnknownStatuses() {
        let json = taskJSON.replacingOccurrences(of: "IN_PROGRESS", with: "ARCHIVED")
        #expect(throws: DecodingError.self) {
            try JSONCoding.decoder().decode(TaskItem.self, from: Data(json.utf8))
        }
    }

    @Test func createRequestOmitsAMissingDescription() throws {
        #expect(try encoded(CreateTaskRequest(title: "A")) == #"{"title":"A"}"#)
        #expect(
            try encoded(CreateTaskRequest(title: "A", description: "d"))
                == #"{"description":"d","title":"A"}"#)
    }

    @Test func updateRequestSendsOnlySetFieldsAndNullToClear() throws {
        #expect(try encoded(UpdateTaskRequest()) == "{}")
        #expect(try encoded(UpdateTaskRequest(description: .set(nil))) == #"{"description":null}"#)
        #expect(
            try encoded(UpdateTaskRequest(title: .set("B"), status: .set(.done)))
                == #"{"status":"DONE","title":"B"}"#)
    }

    @Test func statusLabelsMatchTheWebApps() {
        #expect(TaskStatus.allCases.map(\.label) == ["To do", "In progress", "Done"])
    }

    private func encoded(_ value: some Encodable) throws -> String {
        String(decoding: try JSONCoding.encoder().encode(value), as: UTF8.self)
    }
}
