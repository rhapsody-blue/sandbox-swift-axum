import SwiftUI
import TaskKit

@main
struct TaskManagerApp: App {
    @State private var store = TaskStore(api: AppEnvironment.makeAPI())

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
        }
    }
}

/// Chooses the `TaskAPI` at launch.
enum AppEnvironment {
    /// UI tests launch the app with this argument to use an in-memory API
    /// instead of the server.
    static let inMemoryAPIArgument = "-ui-testing-in-memory-api"

    static func makeAPI() -> any TaskAPI {
        if ProcessInfo.processInfo.arguments.contains(inMemoryAPIArgument) {
            return InMemoryTaskAPI()
        }
        return HTTPTaskAPI(baseURL: apiBaseURL)
    }

    /// `APIBaseURL` from Info.plist, set per configuration in `Config/*.xcconfig`.
    static var apiBaseURL: URL {
        guard
            let value = Bundle.main.object(forInfoDictionaryKey: "APIBaseURL") as? String,
            let url = URL(string: value)
        else {
            fatalError("APIBaseURL is missing from Info.plist")
        }
        return url
    }
}
