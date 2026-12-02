import Foundation
import Observation

/// The app's single source of task data. Screens read `tasks` / `task(id:)`
/// and mutate through the store, so the list and the detail screen stay in
/// sync after an edit or delete without refetching.
@MainActor
@Observable
public final class TaskStore {
    public enum ListState: Equatable, Sendable {
        case idle
        case loading
        case loaded
        /// The last load failed. `tasks` may still hold the previous (stale) list.
        case failed(APIError)
    }

    public private(set) var tasks: [TaskItem] = []
    public private(set) var listState: ListState = .idle

    private let api: any TaskAPI

    public init(api: any TaskAPI) {
        self.api = api
    }

    /// Loads the list (newest first, as the API returns it). A refresh keeps
    /// showing the current tasks while it runs.
    public func loadTasks() async {
        if listState != .loaded { listState = .loading }
        do {
            tasks = try await api.listTasks()
            listState = .loaded
        } catch {
            listState = .failed(error)
        }
    }

    public func task(id: UUID) -> TaskItem? {
        tasks.first { $0.id == id }
    }

    /// Fetches one task and stores it. A 404 removes it from the list.
    @discardableResult
    public func fetchTask(id: UUID) async throws(APIError) -> TaskItem {
        do {
            let task = try await api.getTask(id: id)
            upsert(task)
            return task
        } catch .notFound {
            remove(id: id)
            throw .notFound
        }
    }

    @discardableResult
    public func createTask(_ request: CreateTaskRequest) async throws(APIError) -> TaskItem {
        let task = try await api.createTask(request)
        tasks.insert(task, at: 0)
        return task
    }

    @discardableResult
    public func updateTask(id: UUID, _ request: UpdateTaskRequest) async throws(APIError) -> TaskItem {
        do {
            let task = try await api.updateTask(id: id, request)
            upsert(task)
            return task
        } catch .notFound {
            remove(id: id)
            throw .notFound
        }
    }

    /// Deletes a task. A task that is already gone counts as deleted.
    public func deleteTask(id: UUID) async throws(APIError) {
        do {
            try await api.deleteTask(id: id)
        } catch .notFound {
            // Already deleted elsewhere: the outcome the user asked for.
        }
        remove(id: id)
    }

    private func upsert(_ task: TaskItem) {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = task
        } else {
            tasks.append(task)
            tasks.sort { $0.createdAt > $1.createdAt }
        }
    }

    private func remove(id: UUID) {
        tasks.removeAll { $0.id == id }
    }
}
