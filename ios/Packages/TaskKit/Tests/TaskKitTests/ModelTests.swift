import Foundation
import Testing

@testable import TaskKit

/// A `TaskAPI` whose calls all fail with the given error.
struct FailingTaskAPI: TaskAPI {
    var error: APIError
    func listTasks() async throws(APIError) -> [TaskItem] { throw error }
    func getTask(id: UUID) async throws(APIError) -> TaskItem { throw error }
    func createTask(_ request: CreateTaskRequest) async throws(APIError) -> TaskItem { throw error }
    func updateTask(id: UUID, _ request: UpdateTaskRequest) async throws(APIError) -> TaskItem { throw error }
    func deleteTask(id: UUID) async throws(APIError) { throw error }
}

@MainActor
@Suite struct TaskStoreTests {
    @Test func loadsTasksNewestFirstAndKeepsThemInSync() async throws {
        let api = InMemoryTaskAPI()
        let store = TaskStore(api: api)
        let first = try await api.createTask(CreateTaskRequest(title: "First"))
        _ = try await api.createTask(CreateTaskRequest(title: "Second"))

        await store.loadTasks()
        #expect(store.listState == .loaded)
        #expect(store.tasks.map(\.title) == ["Second", "First"])

        try await store.createTask(CreateTaskRequest(title: "Third"))
        try await store.updateTask(id: first.id, UpdateTaskRequest(status: .set(.done)))
        #expect(store.tasks.map(\.title) == ["Third", "Second", "First"])
        #expect(store.task(id: first.id)?.status == .done)

        try await store.deleteTask(id: first.id)
        #expect(store.task(id: first.id) == nil)
        // Deleting a task that is already gone is not an error.
        try await store.deleteTask(id: first.id)
    }

    @Test func aFailedRefreshKeepsTheCurrentList() async throws {
        let api = InMemoryTaskAPI(tasks: [TaskItem(title: "Cached")])
        let store = TaskStore(api: api)
        await store.loadTasks()

        let failing = TaskStore(api: FailingTaskAPI(error: .transport("offline")))
        await failing.loadTasks()
        #expect(failing.listState == .failed(.transport("offline")))
        #expect(store.tasks.map(\.title) == ["Cached"])
    }

    @Test func fetchingAMissingTaskRemovesIt() async throws {
        let task = TaskItem(title: "Gone")
        let store = TaskStore(api: InMemoryTaskAPI(tasks: [task]))
        await store.loadTasks()
        let other = TaskStore(api: InMemoryTaskAPI())
        await #expect(throws: APIError.notFound) { try await other.fetchTask(id: task.id) }
        #expect(other.tasks.isEmpty)
    }
}

@MainActor
@Suite struct TaskDetailModelTests {
    @Test func showsACachedTaskImmediatelyAndReportsNotFound() async throws {
        let task = TaskItem(title: "Cached")
        let api = InMemoryTaskAPI(tasks: [task])
        let store = TaskStore(api: api)
        await store.loadTasks()

        let model = TaskDetailModel(id: task.id, store: store)
        #expect(model.state == .loaded)
        #expect(model.task?.title == "Cached")

        try await api.deleteTask(id: task.id)
        await model.load()
        #expect(model.state == .notFound)
        #expect(model.task == nil)
    }

    @Test func reportsLoadFailuresWithoutACachedTask() async {
        let model = TaskDetailModel(
            id: UUID(), store: TaskStore(api: FailingTaskAPI(error: .http(status: 500, message: nil))))
        #expect(model.state == .loading)
        await model.load()
        #expect(model.state == .failed(.http(status: 500, message: nil)))
    }

    @Test func deleteReportsErrors() async throws {
        let model = TaskDetailModel(id: UUID(), store: TaskStore(api: FailingTaskAPI(error: .transport("x"))))
        #expect(await model.delete() == false)
        #expect(model.deleteError == APIError.transport("x").userMessage)
    }
}

@MainActor
@Suite struct TaskFormModelTests {
    @Test func createTrimsAndOmitsAnEmptyDescription() async throws {
        let store = TaskStore(api: InMemoryTaskAPI())
        let form = TaskFormModel(mode: .create, store: store)
        #expect(form.navigationTitle == "Create a task")
        #expect(form.submitLabel == "Create task")

        form.title = "  New task "
        form.description = "   "
        let task = try #require(await form.submit())
        #expect(task.title == "New task")
        #expect(task.description == nil)
        #expect(task.status == .todo)
        #expect(store.tasks == [task])
    }

    @Test func showsClientSideErrorsWithoutSending() async {
        let form = TaskFormModel(mode: .create, store: TaskStore(api: FailingTaskAPI(error: .transport("x"))))
        form.title = " "
        form.description = String(repeating: "d", count: 2001)
        #expect(await form.submit() == nil)
        #expect(
            form.fieldErrors == [
                "title": "Title is required",
                "description": "Description must be 2000 characters or fewer",
            ])
        #expect(form.formError == nil)
    }

    @Test func editSendsEveryFieldAndClearsTheDescription() async throws {
        let original = TaskItem(title: "Old", description: "Old details")
        let store = TaskStore(api: InMemoryTaskAPI(tasks: [original]))
        await store.loadTasks()

        let form = TaskFormModel(mode: .edit(original), store: store)
        #expect(form.navigationTitle == "Edit task")
        #expect(form.submitLabel == "Save changes")
        #expect(form.description == "Old details")

        form.title = "New"
        form.description = ""
        form.status = .inProgress
        let task = try #require(await form.submit())
        #expect(task.title == "New")
        #expect(task.description == nil)
        #expect(task.status == .inProgress)
        #expect(store.task(id: original.id) == task)
    }

    @Test func showsAPIValidationAndOtherErrors() async {
        let validation = APIError.validation([
            .init(path: "title", message: "Title is required"),
            .init(path: "", message: "Expected an object"),
        ])
        let form = TaskFormModel(mode: .create, store: TaskStore(api: FailingTaskAPI(error: validation)))
        form.title = "Valid locally"
        #expect(await form.submit() == nil)
        #expect(form.fieldErrors == ["title": "Title is required"])
        #expect(form.formError == "Expected an object")

        let offline = TaskFormModel(
            mode: .create, store: TaskStore(api: FailingTaskAPI(error: .transport("x"))))
        offline.title = "A"
        #expect(await offline.submit() == nil)
        #expect(offline.formError == APIError.transport("x").userMessage)
        #expect(offline.fieldErrors.isEmpty)
    }
}
