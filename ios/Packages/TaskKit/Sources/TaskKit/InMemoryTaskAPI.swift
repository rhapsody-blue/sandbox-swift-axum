import Foundation

/// An in-memory `TaskAPI` with the server's rules (trimming, validation,
/// newest-first order). Used by SwiftUI previews and UI tests, so they run
/// without the server.
public actor InMemoryTaskAPI: TaskAPI {
    private var tasks: [TaskItem]
    private var clock: Date

    public init(tasks: [TaskItem] = []) {
        self.tasks = tasks
        self.clock = tasks.map(\.updatedAt).max() ?? .now
    }

    public func listTasks() async throws(APIError) -> [TaskItem] {
        tasks.sorted { $0.createdAt > $1.createdAt }
    }

    public func getTask(id: UUID) async throws(APIError) -> TaskItem {
        guard let task = tasks.first(where: { $0.id == id }) else { throw .notFound }
        return task
    }

    public func createTask(_ request: CreateTaskRequest) async throws(APIError) -> TaskItem {
        let issues = TaskValidator.issues(title: request.title, description: request.description)
        guard issues.isEmpty else { throw .validation(issues) }
        let now = tick()
        let task = TaskItem(
            title: request.title.trimmingCharacters(in: .whitespacesAndNewlines),
            description: request.description,
            createdAt: now,
            updatedAt: now
        )
        tasks.append(task)
        return task
    }

    public func updateTask(id: UUID, _ request: UpdateTaskRequest) async throws(APIError) -> TaskItem {
        var titleToCheck: String?
        if case .set(let title) = request.title { titleToCheck = title }
        var descriptionToCheck: String?
        if case .set(let description) = request.description { descriptionToCheck = description }
        let issues = TaskValidator.issues(
            title: titleToCheck, description: descriptionToCheck, titleRequired: false)
        guard issues.isEmpty else { throw .validation(issues) }

        guard let index = tasks.firstIndex(where: { $0.id == id }) else { throw .notFound }
        if case .set(let title) = request.title {
            tasks[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if case .set(let description) = request.description {
            tasks[index].description = description
        }
        if case .set(let status) = request.status {
            tasks[index].status = status
        }
        tasks[index].updatedAt = tick()
        return tasks[index]
    }

    public func deleteTask(id: UUID) async throws(APIError) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { throw .notFound }
        tasks.remove(at: index)
    }

    /// Strictly increasing timestamps, so ordering is deterministic in tests.
    private func tick() -> Date {
        clock = max(clock.addingTimeInterval(0.001), .now)
        return clock
    }
}
