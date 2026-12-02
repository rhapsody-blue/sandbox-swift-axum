import SwiftUI
import TaskKit

/// Navigation root: the task list, with task details pushed by ID.
struct RootView: View {
    @Environment(TaskStore.self) private var store
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            TaskListView(path: $path)
                .navigationDestination(for: UUID.self) { id in
                    TaskDetailView(model: TaskDetailModel(id: id, store: store))
                }
        }
    }
}
