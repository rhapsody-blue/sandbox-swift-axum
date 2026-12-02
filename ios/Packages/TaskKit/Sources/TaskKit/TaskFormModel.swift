import Foundation
import Observation

/// State of the create / edit form. Texts follow sandbox-rails-hotwire.
@MainActor
@Observable
public final class TaskFormModel {
    public enum Mode: Equatable, Sendable {
        case create
        case edit(TaskItem)
    }

    public let mode: Mode
    public var title: String
    public var description: String
    public var status: TaskStatus

    /// The first message per field (`title`, `description`, `status`).
    public private(set) var fieldErrors: [String: String] = [:]
    /// An error that is not about a single field (network, server, not found).
    public var formError: String?
    public private(set) var isSaving = false

    private let store: TaskStore

    public init(mode: Mode, store: TaskStore) {
        self.mode = mode
        self.store = store
        switch mode {
        case .create:
            title = ""
            description = ""
            status = .todo
        case .edit(let task):
            title = task.title
            description = task.description ?? ""
            status = task.status
        }
    }

    public var isEditing: Bool { mode != .create }
    public var navigationTitle: String { isEditing ? "Edit task" : "Create a task" }
    public var subtitle: String {
        isEditing ? "Make changes to keep things up to date." : "Write it down, then make it happen."
    }
    public var submitLabel: String { isEditing ? "Save changes" : "Create task" }

    /// Validates, sends, and returns the saved task, or `nil` when the form
    /// shows errors. Title and description are trimmed; an empty description
    /// is omitted on create and cleared (`null`) on edit.
    public func submit() async -> TaskItem? {
        guard !isSaving else { return nil }
        formError = nil

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let descriptionValue = trimmedDescription.isEmpty ? nil : trimmedDescription

        let issues = TaskValidator.issues(title: trimmedTitle, description: descriptionValue)
        guard issues.isEmpty else {
            show(issues)
            return nil
        }
        fieldErrors = [:]

        isSaving = true
        defer { isSaving = false }
        do {
            switch mode {
            case .create:
                return try await store.createTask(
                    CreateTaskRequest(title: trimmedTitle, description: descriptionValue))
            case .edit(let task):
                return try await store.updateTask(
                    id: task.id,
                    UpdateTaskRequest(
                        title: .set(trimmedTitle),
                        description: .set(descriptionValue),
                        status: .set(status)))
            }
        } catch .validation(let issues) {
            show(issues)
            return nil
        } catch {
            formError = error.userMessage
            return nil
        }
    }

    private func show(_ issues: [ValidationIssue]) {
        var errors: [String: String] = [:]
        for issue in issues where errors[issue.path] == nil {
            errors[issue.path] = issue.message
        }
        fieldErrors = errors.filter { $0.key == "title" || $0.key == "description" || $0.key == "status" }
        let other = issues.filter { fieldErrors[$0.path] == nil }.map(\.message)
        formError = other.isEmpty ? nil : other.joined(separator: " ")
    }
}
