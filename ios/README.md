# iOS app

SwiftUI task manager that talks to the API in `../api`. See the root
`README.md` for commands and `AGENTS.md` for how the code is organized.

- `project.yml`: XcodeGen spec. The generated `TaskManager.xcodeproj` is not committed; run `xcodegen generate` after cloning or after editing `project.yml`.
- `Config/`: build settings (`API_BASE_URL`).
- `Packages/TaskKit/`: models, API client, validation, and view models (Swift package with unit tests).
- `TaskManager/`: the app target (SwiftUI views).
- `TaskManagerUITests/`: XCUITest flows against the in-memory API.
