import SwiftUI
import TaskKit

@main
struct TaskManagerApp: App {
    @State private var services = AppEnvironment.makeServices()

    var body: some Scene {
        WindowGroup {
            RootView(taskAPI: services.taskAPI)
                .environment(services.session)
                .task {
                    await services.session.start()
                    // Pick up role changes made since the last launch.
                    await services.session.refreshUser()
                }
        }
    }
}

/// The objects the app runs on, created once at launch.
struct AppServices {
    let session: AuthSession
    let taskAPI: any TaskAPI
}

/// Chooses the APIs at launch.
@MainActor
enum AppEnvironment {
    /// UI tests launch the app with this argument to use in-memory APIs (with
    /// the development users alice@example.com / bob@example.com, password
    /// `password`) and a session that is not kept between launches.
    static let inMemoryAPIArgument = "-ui-testing-in-memory-api"

    static func makeServices() -> AppServices {
        if ProcessInfo.processInfo.arguments.contains(inMemoryAPIArgument) {
            let storage = InMemoryTokenStorage()
            let vault = TokenVault(authAPI: InMemoryAuthAPI(), storage: storage)
            return AppServices(
                session: AuthSession(vault: vault, restoredUser: storage.load()?.user),
                taskAPI: InMemoryTaskAPI())
        }

        let client = HTTPClient(baseURL: apiBaseURL)
        let storage = KeychainTokenStorage(service: Bundle.main.bundleIdentifier ?? "TaskManager")
        let vault = TokenVault(authAPI: HTTPAuthAPI(client: client), storage: storage)
        return AppServices(
            session: AuthSession(vault: vault, restoredUser: storage.load()?.user),
            taskAPI: HTTPTaskAPI(client: client, tokens: vault))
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
