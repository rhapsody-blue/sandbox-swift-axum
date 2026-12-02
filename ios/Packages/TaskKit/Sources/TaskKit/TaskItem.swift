import Foundation

/// A task as returned by the API (`Task` in openapi.yaml). Named `TaskItem`
/// to avoid clashing with Swift concurrency's `Task`.
public struct TaskItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var description: String?
    public var status: TaskStatus
    public var priority: String
    public var dueDate: Date?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        description: String? = nil,
        status: TaskStatus = .todo,
        priority: String = "MEDIUM",
        dueDate: Date? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.status = status
        self.priority = priority
        self.dueDate = dueDate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum TaskStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case todo = "TODO"
    case inProgress = "IN_PROGRESS"
    case done = "DONE"

    public var id: String { rawValue }

    /// Display label, the same as the web sandboxes.
    public var label: String {
        switch self {
        case .todo: "To do"
        case .inProgress: "In progress"
        case .done: "Done"
        }
    }
}

/// Request body of `POST /tasks`.
public struct CreateTaskRequest: Encodable, Equatable, Sendable {
    public var title: String
    public var description: String?

    public init(title: String, description: String? = nil) {
        self.title = title
        self.description = description
    }

    // `description` is omitted when nil (the API rejects `null` on create).
    private enum CodingKeys: String, CodingKey { case title, description }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(description, forKey: .description)
    }
}

/// Request body of `PUT /tasks/{id}`. Fields left as `.unchanged` are omitted;
/// `description: .set(nil)` sends `null`, which clears the description.
public struct UpdateTaskRequest: Encodable, Equatable, Sendable {
    public enum Field<Value: Equatable & Sendable>: Equatable, Sendable {
        case unchanged
        case set(Value)
    }

    public var title: Field<String>
    public var description: Field<String?>
    public var status: Field<TaskStatus>

    public init(
        title: Field<String> = .unchanged,
        description: Field<String?> = .unchanged,
        status: Field<TaskStatus> = .unchanged
    ) {
        self.title = title
        self.description = description
        self.status = status
    }

    private enum CodingKeys: String, CodingKey { case title, description, status }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if case .set(let title) = title {
            try container.encode(title, forKey: .title)
        }
        if case .set(let description) = description {
            if let description {
                try container.encode(description, forKey: .description)
            } else {
                try container.encodeNil(forKey: .description)
            }
        }
        if case .set(let status) = status {
            try container.encode(status, forKey: .status)
        }
    }
}
