import SwiftUI
import TaskKit

struct TaskDetailView: View {
    @State private var model: TaskDetailModel
    @Environment(TaskStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var isEditing = false
    @State private var pendingDeletion: TaskItem?

    init(model: TaskDetailModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        content
            .navigationTitle(model.task?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .task { await model.load() }
            .sheet(isPresented: $isEditing) {
                if let task = model.task {
                    TaskFormView(model: TaskFormModel(mode: .edit(task), store: store))
                }
            }
            .deleteConfirmation(task: $pendingDeletion) { _ in
                if await model.delete() { dismiss() }
            }
            .alert(
                "Could not delete the task",
                isPresented: Binding(
                    get: { model.deleteError != nil }, set: { if !$0 { model.deleteError = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.deleteError ?? "")
            }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            ProgressView()
        case .notFound:
            ContentUnavailableView("Task not found.", systemImage: "questionmark.folder")
        case .failed(let error):
            ErrorStateView(error: error) { await model.load() }
        case .loaded:
            if let task = model.task {
                details(task)
            } else {
                ContentUnavailableView("Task not found.", systemImage: "questionmark.folder")
            }
        }
    }

    private func details(_ task: TaskItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StatusBadge(status: task.status)
                Text(task.title)
                    .font(.title.bold())
                    .accessibilityIdentifier("task_detail_title")
                Text(task.description ?? "No description has been added.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("task_detail_description")
                Divider()
                HStack {
                    Spacer()
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        pendingDeletion = task
                    }
                    // Prominent: red text on a light button fails the contrast audit.
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .accessibilityLabel("Delete \(task.title)")
                    .disabled(model.isDeleting)
                    Button("Edit task") { isEditing = true }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding()
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await model.load() }
    }
}

#Preview {
    @Previewable @State var store = TaskStore(
        api: InMemoryTaskAPI(tasks: [
            TaskItem(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                title: "Prepare project proposal",
                description: "Outline, budget, and timeline.",
                status: .inProgress)
        ]))
    NavigationStack {
        TaskDetailView(
            model: TaskDetailModel(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, store: store))
    }
    .environment(store)
}
