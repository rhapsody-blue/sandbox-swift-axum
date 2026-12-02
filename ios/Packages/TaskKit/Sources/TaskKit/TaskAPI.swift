import Foundation

/// The task operations of the API. `HTTPTaskAPI` talks to the server;
/// `InMemoryTaskAPI` backs previews and UI tests.
public protocol TaskAPI: Sendable {
    func listTasks() async throws(APIError) -> [TaskItem]
    func getTask(id: UUID) async throws(APIError) -> TaskItem
    func createTask(_ request: CreateTaskRequest) async throws(APIError) -> TaskItem
    func updateTask(id: UUID, _ request: UpdateTaskRequest) async throws(APIError) -> TaskItem
    func deleteTask(id: UUID) async throws(APIError)
}
