import SwiftUI
import TaskKit

/// The sign-in screen, or the task screens of the signed-in user.
struct RootView: View {
    @Environment(AuthSession.self) private var session
    let taskAPI: any TaskAPI

    var body: some View {
        switch session.state {
        case .signedOut:
            SignInView()
        case .signedIn(let user):
            // A new user gets a fresh store, so no tasks carry over between accounts.
            SignedInView(taskAPI: taskAPI)
                .id(user.id)
        }
    }
}

/// Navigation root after signing in: the task list, with task details pushed by ID.
private struct SignedInView: View {
    @State private var store: TaskStore
    @State private var path: [UUID] = []

    init(taskAPI: any TaskAPI) {
        _store = State(initialValue: TaskStore(api: taskAPI))
    }

    var body: some View {
        NavigationStack(path: $path) {
            TaskListView(path: $path)
                .navigationDestination(for: UUID.self) { id in
                    TaskDetailView(model: TaskDetailModel(id: id, store: store))
                }
        }
        .environment(store)
    }
}
