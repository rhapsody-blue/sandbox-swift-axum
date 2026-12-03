# Agent guidance

## Documentation maintenance

- Keep `README.md` (how to run things) and this file (how the code is organized and why) in sync with the code. Update them in the same change that makes them stale.
- All comments and strings in source code are in English.

## Project overview

A task management demo with the same CRUD features and a similar (simple) UI as `sandbox-nextjs`, `sandbox-bun-hono-react-router`, `sandbox-rails-hotwire`, and `sandbox-rails-vuejs-inertia`, built as a monorepo:

- `api/`: Rust API with axum, Toasty (ORM), and PostgreSQL.
- `ios/`: SwiftUI iOS app (XcodeGen project, local `TaskKit` Swift package).
- `openapi/openapi.yaml`: the hand-written API contract.

### Roadmap

| Phase | Scope | Status |
| --- | --- | --- |
| 0 | Monorepo scaffold, Compose, API skeleton (`/api/health`), OpenAPI contract, Toasty capability checks | Done |
| 1 | Task CRUD API with Toasty (no authentication) | Done |
| 2 | SwiftUI CRUD app against the Phase 1 API | Done |
| 3 | Self-issued authentication (email + password) on both sides, task ownership, admin role | Done |
| 4 | CI, Git hooks, accessibility, docs | Done |
| 5 (optional) | Sign in with Apple, passkeys | |

Specs shared with the other sandboxes:

- Task fields `id`, `title`, `description`, `status`, `priority`, `dueDate`, `createdAt`, `updatedAt`. The UI edits only title, description, and status.
- `status` is `TODO` / `IN_PROGRESS` / `DONE`, labeled "To do" / "In progress" / "Done".
- The title is trimmed, then required with 1–200 characters. The description is optional, with at most 2000 characters (as in the Rails sandboxes). Status is set only when editing.
- Users see only their own tasks; admins see every task. Other users' tasks return 404 like missing ones.
- Visible texts follow `sandbox-rails-hotwire` ("Create and manage your tasks.", "No tasks yet", "Delete “X”? This action cannot be undone.", "Task not found.", ...).

### Authentication and authorization

The API issues its own tokens, so Sign in with Apple and passkeys can be added later as extra sign-in methods:

- Tables: `users` (id, display_name, role `USER` / `ADMIN`), `user_identities` (key `(provider, subject)`, user_id, email; `provider` is `password` now, `apple` later), `password_credentials` (user_id, argon2id PHC string), `refresh_tokens` (SHA-256 of the token, `family_id`, `expires_at`, `used_at`, `revoked_at`). Later `passkey_credentials`.
- One endpoint per sign-in method (`POST /api/auth/password`; later `/api/auth/apple`, `/api/auth/passkey/*`). Each ends in the same `auth::tokens::issue_tokens(db, keys, user, family)`.
- Access token: HS256 JWT, 15 minutes, `sub` = user ID, fixed `iss` / `aud`, signed with `JWT_SECRET`. It carries no role.
- Refresh token: 32 random bytes (base64url), 30 days, single use. `POST /api/auth/refresh` claims it with a conditional `UPDATE ... WHERE used_at IS NULL` (only one concurrent refresh wins) and issues a new pair in the same family. Presenting a used token again revokes the whole family (reuse detection), so the user signs in again. `POST /api/auth/logout` revokes the family and always returns 204.
- `auth::CurrentUser { id, role }` is an axum extractor: it verifies the bearer token, then loads the user, so role changes apply to the next request and deleted users are rejected at once. Task code and authorization see only `CurrentUser`, never how the user signed in.
- `Task::visible_to(db, user)` / `Task::is_visible_to(user)` are the single authorization rule: admins see and change every task; users only their own. Other users' tasks are 404 "Task not found", like missing ones. The owner is set from the token on create; `ownerId` is neither accepted nor returned.
- 401 bodies follow the Hono backend ("Bearer access token required", "Invalid or expired access token") plus `WWW-Authenticate: Bearer`. A failed sign-in is 401 "Try another email address or password." (the Rails wording) for unknown emails and wrong passwords alike; unknown emails are verified against a dummy hash so timing does not reveal accounts.
- No sign-up, password reset, or rate limiting (as in the Rails sandboxes, which have no sign-up either). Create users with the `users` binary (README).

## Runtime and dependencies

- Everything for the API runs in Docker Compose; the host needs no Rust toolchain. `api/Dockerfile.dev` (pinned `rust:1.100-bookworm`, plus rustfmt, clippy, and `cargo-watch`) is the development and test image.
- Compose services:
  - `api`: `cargo watch` rebuilds and restarts the API on changes. Port 3004 on the host, 3000 in the container.
  - `postgres`: PostgreSQL 17, host port 5436, database `sandbox_swift_axum_development`.
  - `postgres-test` (profile `test`): throwaway database on tmpfs, no host port.
  - `openapi`: Swagger UI on host port 8082. Its nginx template (`docker/openapi.conf.template`, copied from `sandbox-bun-hono-react-router`) proxies `/api/` to `api:3000`, so the contract's relative `servers.url: /api` works without CORS.
  - `test` (profile `test`): runs `cargo test` with the given arguments against `postgres-test`.
- The cargo registry, git checkouts, and `api/target` live in named volumes (`cargo_registry`, `cargo_git`, `api_target`), so Linux build artifacts never land in the bind mount.
- Environment: `PORT`, `LOG_LEVEL` (an `EnvFilter` directive, default `debug` in Compose and `info` otherwise), `DATABASE_URL`, `TEST_DATABASE_URL`, `JWT_SECRET` (at least 32 bytes; Compose sets a development-only default).

## API structure (`api/`)

- `src/main.rs`: reads `Config`, installs logging, connects to the database, applies pending migrations, and serves `app::router(state)` with graceful shutdown (Ctrl-C / SIGTERM).
- `src/lib.rs`: the library crate, so integration tests import `api::app` instead of starting a server.
- `src/app.rs`: `router(AppState)` builds the axum `Router`. Routes are nested under `/api` (`/api/health`, `/api/auth` from `auth::routes()`, `/api/tasks` from `tasks::routes()`). Unknown routes return JSON `{ "error": "Not Found" }` with 404 (the Hono wording). Middleware: `SetRequestIdLayer` (UUID `X-Request-ID` unless the client sent one), `PropagateRequestIdLayer` (echoes it in the response), and `TraceLayer`.
- `src/config.rs`: `Config::from_env()` (`PORT`, `LOG_LEVEL`, `DATABASE_URL`, `JWT_SECRET`).
- `src/users/`: `model.rs` (`User`, `UserRole`, `UserIdentity`, `PasswordCredential`), `password.rs` (argon2id on the blocking pool, `normalize_email`, length limits), and `mod.rs` (`create_password_user` in one transaction, `find_password_identity`, `email_of`, `set_role`).
- `src/auth/`: `model.rs` (`RefreshToken`), `tokens.rs` (`TokenKeys`, `issue_tokens`, `TokenResponse` / `UserResponse`), `current_user.rs` (`CurrentUser` extractor), `handlers.rs` (`signInWithPassword`, `refreshTokens`, `signOut`, `getCurrentUser`).
- `src/bin/users.rs`: `seed` (alice@example.com / bob@example.com with the password `password`, plus the Rails sandboxes' sample tasks; idempotent), `create`, `grant-admin`, `revoke-admin`.
- `src/state.rs`: `AppState { db, tokens }` (`tokens` is the `Arc<TokenKeys>`). `toasty::Db` is a cheap clone of the pool handle; handlers clone it because Toasty's `exec` takes `&mut`.
- `src/db.rs`: `models()` (the model set; add new models here), `connect(url)`, the embedded `MIGRATIONS`, and `migrate(&db)`.
- `src/bin/toasty.rs`: Toasty's migration CLI (`toasty-cli`) configured for `db/`. See Migrations.
- `src/error.rs`: `AppError` and the JSON error bodies:
  - `NotFound(message)` → 404 `{ error }` (tasks use "Task not found").
  - `MalformedJson` → 400 `{ "error": "Malformed JSON in request body" }`.
  - `Validation(issues)` → 400 `{ "error": "Request validation failed", "issues": [{ path, message }] }`.
  - `Internal { kind }` → 500 `{ "error": "Internal Server Error" }`. `From<toasty::Error>` maps to it; only a classification (`db.connection_pool`, `db.driver_operation_failed`, ...) is logged as `error_kind`, never the message.
- `src/json.rs`: `JsonBody` extractor. It parses the body as `serde_json::Value` (any content type) and rejects invalid JSON with `MalformedJson`. Handlers validate the `Value` themselves so every field issue is reported at once and the body is never echoed.
- `src/tasks/`:
  - `model.rs`: the Toasty `Task` model plus `TaskStatus` / `TaskPriority` (string-label `Embed` enums in `VARCHAR(20)` columns). `priority` defaults to `MEDIUM` and `due_date` to `NULL`; neither is editable through the API.
  - `validation.rs`: `parse_create` / `parse_update` turn the JSON `Value` into `CreateTask` / `UpdateTask` or `AppError::Validation`. Unknown keys are ignored (`status` on create too), the title is trimmed and counted in characters (like `char_length`), the description is not trimmed, `description: null` clears it on update only. Messages follow the Hono sandbox ("Title is required", "Title must be 200 characters or fewer", ...). Unit tests live in the module.
  - `response.rs`: `TaskResponse`, the only serialization of a task (camelCase, explicit fields, so new columns are never exposed implicitly). Timestamps are UTC RFC 3339 with milliseconds (`2026-12-02T12:00:00.123Z`), like `toISOString()` in the JavaScript sandboxes.
  - `handlers.rs`: `list_tasks` (newest first), `get_task`, `create_task` (201), `update_task` (partial; validates the body before looking up the task, as the Hono handler chain does), `delete_task` (204). Path IDs that are not UUIDs are 404 "Task not found", not validation errors.
  - `mod.rs`: `routes()`.
- `src/logging.rs`: JSON lines to stdout (`tracing-subscriber`). `TraceLayer` writes one INFO line per response with `status` and `latency`, plus the request span (`method`, `path` without the query string, `request_id`). Do not log raw error messages, request bodies, or query strings: they can contain secrets.
- `tests/`: integration tests. `tests/common/mod.rs` provides `TestApp::new()`, which creates a fresh database (`test_<uuid>`) on the `postgres-test` server, applies the migrations, and creates `TestApp::user` (alice@example.com), and wraps `app::router` for `tower::ServiceExt::oneshot` requests (`get`, `post`, `put`, `delete`, `create_task`) sent with that user's access token. `create_user(email, role)` adds users, `as_user(&user)` switches the caller, and `request_with_token` sends any or no token. `tests/auth.rs` covers the sign-in endpoints and token handling, `tests/authorization.rs` the task scoping. Tests therefore run in parallel without cleanup; the databases disappear with the tmpfs container (`docker compose --profile test down`). `TestApp::db` gives direct database access for constraint and error tests.
- `Cargo.toml` sets `unsafe_code = "forbid"` and clippy `all = warn`. `argon2` and `blake2` are optimized in dev builds, or each password hash takes seconds in tests. `jsonwebtoken` uses its pure-Rust backend (`rust_crypto`) without default features. CI-style checks run clippy with `-D warnings`.

## CI and Git hooks

- `.github/workflows/ci.yml` runs only when started by hand (`workflow_dispatch`, "Run workflow" in the Actions tab). The `pull_request` / `push` triggers are commented out in the file; restore them to run CI automatically. Jobs:
  - `api` (Ubuntu): builds `api/Dockerfile.dev`, then the same Compose commands as in development: `cargo fmt --check`, `cargo clippy --locked --all-targets -- -D warnings`, and the tests against `postgres-test` with `--locked`.
  - `openapi`: `openapi-spec-validator openapi/openapi.yaml`.
  - `ios` (macOS, the runner's default Xcode): `swift format lint --strict`, `swift test` for TaskKit, `xcodegen generate`, then `xcodebuild test` (unit, UI, and accessibility tests) on the first iPhone simulator of the newest iOS runtime. The result bundle is uploaded when it fails.
- `.github/dependabot.yml`: Cargo (`/api`, except Toasty, which is pinned and upgraded deliberately), the dev Dockerfile, and GitHub Actions, weekly. Version update PRs are off (`open-pull-requests-limit: 0`); raise the limits to turn them on. Security updates follow the repository's Dependabot settings on GitHub.
- `.githooks/pre-commit` (enable with `git config core.hooksPath .githooks`): checks the formatting of staged files only: Rust with `cargo fmt --check` in the `api` container (or directly inside a container), Swift with `xcrun swift format lint --strict`. It does not fix files; the README lists the fix commands. Clippy and the tests are left to CI because they are slow.
- Swift formatting: `ios/.swift-format` (swift-format's defaults with 4-space indentation, 120 columns, and `ReplaceForEachWithForLoop` off). swift-format finds it from any file under `ios/`. Pass paths explicitly (zsh does not split a `$VAR` into several paths).

## OpenAPI contract

- `openapi/openapi.yaml` is ported from `sandbox-bun-hono-react-router` and edited by hand. Keep it aligned with the handlers. No code generation.
- Differences from the Hono contract: the `/auth/*` endpoints (Hono uses Keycloak), no 403 / 503 responses (no policy engine or external identity provider), `id` is `format: uuid` (a non-UUID id returns 404), and `description` has `maxLength: 2000`.
- Messages and status codes of the task endpoints follow the Hono backend.
- Validate it with `openapi-spec-validator` (for example in a `python` container) after edits.

## Toasty

Toasty (`=0.11.0`, features `postgresql`, `migration`, `jiff`) is the ORM. It is pre-1.0 and its minor releases break APIs, so the version is pinned exactly. Upgrade it in a dedicated change and run `tests/toasty_capabilities.rs` first.

`tests/toasty_capabilities.rs` pins down what the API relies on (Phase 0 spike, all verified on PostgreSQL 17):

| Capability | Result | How we use it |
| --- | --- | --- |
| UUID primary keys | `#[key] #[auto] id: toasty::stmt::Uuid` generates UUID v7 in the app (`UUID` column) | All tables |
| Timestamps | `#[auto] created_at` / `updated_at: jiff::Timestamp` become `TIMESTAMPTZ(6)`; `updated_at` is refreshed on every update; jiff serializes RFC 3339 with `Z` | Task / user timestamps |
| String enums | `#[derive(toasty::Embed)]` with `#[column(rename_all = "SCREAMING_SNAKE_CASE", type = varchar(20))]` on the enum stores `TODO` / `IN_PROGRESS` / `DONE` in a `VARCHAR(20)` column, not a PostgreSQL enum type | `Task.status` (and later `User.role`) |
| Composite uniqueness | No struct-level `#[unique(a, b)]` for models; a composite key `#[key(provider, subject)]` gives the same guarantee and a `get_by_provider_and_subject` lookup | `user_identities` |
| Relations | `#[belongs_to(key = owner_id, references = id)]` + `#[has_many(pair = owner)]` when the relation is not named after the model | `Task.owner` |
| Scoped, ordered queries | `Task::filter_by_owner_id(id).order_by(Task::fields().created_at().desc())`, `Task::all()` | `visible_to` |
| Not found | `get_by_*` returns an error with `is_record_not_found()` | 404 mapping |
| Transactions | `db.transaction()`; rolled back on drop, `commit()` to keep | Refresh-token rotation |
| Raw SQL | `toasty::sql::statement(..).bind(..)` returns affected rows; `toasty::sql::query` returns dynamic rows; PostgreSQL placeholders `$1` | Conditional updates, constraints |
| CHECK constraints | Not modeled by Toasty. Added with SQL, they are enforced | Hand-edited migrations |
| Foreign keys, column defaults | **Not generated.** Toasty emits neither `REFERENCES` nor `DEFAULT` | Hand-edited migrations |
| Constraint violations | Unique / CHECK violations surface as a generic driver error (`db error: ERROR: duplicate key ...`); there is no typed "unique violation" | Check for conflicts before inserting, treat the error as a fallback 500 / 409 |

### Migrations

- `api/db/` holds `history.toml`, `migrations/NNNN_<name>.sql`, and `snapshots/NNNN_snapshot.toml`. Commit all three.
- Workflow after changing a model (or adding one to `db::models()`):
  1. `docker compose run --rm api cargo run --bin toasty -- migration generate --name <name>`. It diffs `db::models()` against the latest snapshot (no database changes) and writes the next migration, snapshot, and history entry. It asks interactively when a drop + add could be a rename.
  2. Append what Toasty does not generate (CHECK constraints, foreign keys, extra indexes) to the new SQL file, each statement after a `-- #[toasty::breakpoint]` line. Keep CHECK constraints in sync with `src/tasks/validation.rs`.
  3. Restart the API (`cargo watch` does it): `db::migrate` applies pending migrations on startup.
- Checksums are off (Toasty's default), so editing the generated SQL is allowed. Never edit a migration that has already been applied anywhere; generate a new one.
- `db::MIGRATIONS` embeds the directory at compile time (`toasty::embed_migrations!("db")`). `MigrationSet::apply` records IDs in `__toasty_migrations` and runs each migration in its own transaction.
- `0001_add_users_and_auth.sql` first deletes existing tasks (they have no owner, and the NOT NULL `owner_id` cannot be added otherwise; this sandbox has only development data), then adds `users_role` and `user_identities_provider` CHECK constraints and `ON DELETE CASCADE` foreign keys from `tasks`, `user_identities`, `password_credentials`, and `refresh_tokens` to `users`.
- `0000_create_tasks.sql` adds `tasks_title_length` (1–200 characters), `tasks_description_length` (≤ 2000), `tasks_status`, `tasks_priority`, and `index_tasks_by_created_at` (list order) by hand.
- Reset the development database by removing the `postgres_data` volume (README). Avoid `docker compose down -v`: it also deletes the cargo caches.
- Gotcha: table order in generated SQL is not stable between runs. It does not matter for a migration generated once, but do not diff regenerated output.
- Gotcha: `push_schema` fails when the tables exist. The capability tests drop their own prefixed tables first, because the `postgres-test` container outlives a test run while it is up.

## iOS structure (`ios/`)

- Toolchain: Xcode 27, Swift 6 language mode with complete strict concurrency, iOS 18 deployment target. `project.yml` (XcodeGen) is the source of truth; `TaskManager.xcodeproj` and `build/` are gitignored. Run `xcodegen generate` after editing `project.yml` or adding files.
- `Config/{Debug,Release}.xcconfig`: `API_BASE_URL` (written `http:/$()/...` because `//` starts an xcconfig comment). It reaches the app as the Info.plist key `APIBaseURL`. `NSAllowsLocalNetworking` permits plain HTTP to local hosts only (localhost, `.local`, IP addresses).
- `Packages/TaskKit/` (iOS 18 / macOS 15, so `swift test` runs on the Mac): everything except views.
  - `TaskItem.swift`: `TaskItem` (the API's task JSON), `TaskStatus` with the shared labels, `CreateTaskRequest`, and `UpdateTaskRequest`, whose `Field<Value>` tells "unchanged" (key omitted) apart from "set to nil" (`description: null` clears it).
  - `JSONCoding.swift`: ISO 8601 dates with milliseconds, as the API sends them.
  - `APIError.swift`: `validation([ValidationIssue])`, `unauthorized(message)`, `notFound`, `http(status:message:)`, `transport`, `decoding`, with `userMessage` for the UI.
  - `HTTPClient.swift`: URLSession JSON requests and the error mapping (400 with issues, 401, 404, others), shared by the API clients.
  - `TaskAPI.swift`: the protocol (`throws(APIError)`, typed throws). `HTTPTaskAPI` sends the access token from an `AccessTokenProvider`; on 401 it asks for a newer token once and retries, and a second 401 ends the session. `InMemoryTaskAPI` (actor) mirrors the server's rules for previews and UI tests (without ownership).
  - Authentication: `AuthModels.swift` (`AuthUser`, `TokenResponse`, `StoredSession`), `AuthAPI.swift` (`HTTPAuthAPI`, and `InMemoryAuthAPI` with the development users), `TokenStorage.swift` (`KeychainTokenStorage`: one generic-password item, `AfterFirstUnlockThisDeviceOnly`; `InMemoryTokenStorage`), `TokenVault.swift` (actor: stores the tokens, refreshes 30 s before expiry, one refresh at a time for all callers, ends the session when a refresh gets 401 but keeps it when offline), and `AuthSession.swift` (`@MainActor @Observable` state for the UI: signed in / out, field errors, the "Your session has expired. Please log in again." notice).
  - `TaskValidator.swift`: the same title / description rules and messages as the API, checked before sending. The API stays authoritative: its 400 `issues` are shown per field.
  - View models (`@MainActor @Observable`): `TaskStore` (the shared list, kept in sync after create / update / delete; a 404 on delete counts as deleted), `TaskDetailModel`, `TaskFormModel` (create / edit modes, texts, trimming, field errors).
  - `Tests/TaskKitTests/`: Swift Testing. `HTTPTaskAPITests` stubs `URLProtocol` (serialized, and the only suite using the stub, because it is global; HTTP auth tests live there too). `AuthTests` drives `TokenVault` with a hand-moved clock and `AuthSession` with the in-memory APIs.
- `TaskManager/`: `TaskManagerApp` builds the services (`-ui-testing-in-memory-api` → in-memory auth, task API, and token storage; otherwise HTTP and the Keychain) and refreshes the user (role) at launch. `Views/` holds `RootView` (the sign-in screen, or a `NavigationStack` over task IDs with a fresh `TaskStore` per user), `SignInView`, `TaskListView`, `TaskDetailView`, `TaskFormView` (sheet), `StatusBadge`, and shared error / delete-confirmation views.
- UI texts and flows follow `sandbox-rails-hotwire`: the login page ("Welcome to Task Manager", "Sign in to create and manage your tasks.", "Log in" / "Logging in…"), the account menu ("Signed in as EMAIL (admin)", "Log out"), list subtitle, empty state, create sheet ("Create a task"), detail with Delete / "Edit task", edit sheet with the status picker, and the "Delete task?" confirmation (also on swipe-to-delete).
- Accessibility identifiers used by the UI tests: `sign_in_email`, `sign_in_password`, `sign_in_submit`, `sign_in_error`, `sign_in_notice`, `account_menu`, `task_title`, `task_description`, `task_status`, `task_<field>_error`, `form_error`, `task_detail_title`, `task_detail_description`. The status badge reads "Status: <label>"; row delete buttons are labeled "Delete <title>".

### Accessibility

- `TaskManagerUITests/AccessibilityAuditUITests.swift` runs Xcode's accessibility audit (`performAccessibilityAudit`: contrast, Dynamic Type, clipping, labels, hit areas) on the sign-in, empty list, list, create, details, and edit screens. A new screen gets an audit there.
- `isKnownSystemIssue` skips only findings on system UI: "Contrast nearly passed" (the system's secondary label color and default tint), navigation bar titles and toolbar buttons, clipped placeholders of single-line text fields, and the form picker's label. Every other finding fails the test: fix the view instead of extending the list.
- Fixes the audit drove: no `.secondary` inside section headers (they are already secondary), no small colored text such as a red asterisk, the "* Required field" note in a non-empty section's footer (an empty section's footer fails Dynamic Type), prominent buttons for the empty-state action and Delete (tinted text on a light button fails contrast), and two-line task titles in the list.
- VoiceOver: text fields carry their own labels ("Email address", "Task name" with the hint "Required"); the visible field labels on the sign-in screen are hidden from VoiceOver to avoid reading them twice. Errors that appear away from the focused control (sign-in errors, form errors) are announced with `AccessibilityNotification.Announcement`. The status badge reads "Status: <label>" and list rows are one combined element.

### iOS gotchas

- A multi-line `TextField(axis: .vertical)` hands its last edits to the binding asynchronously. `TaskFormView.submit()` resigns the first responder and yields before reading the model, or a quick tap on Save drops the last typed characters.
- UI tests launch with `-AppleLanguages (en) -AppleLocale en_US -AppleKeyboards (en_US@sw=QWERTY;hw=Automatic)`: other software keyboards (e.g. Japanese kana) drop or convert typed text. A fresh simulator also shows a "slide to type" tip that swallows keystrokes until dismissed (`dismissKeyboardTip()`).
- Tapping the center of an empty area in the multi-line field does not focus it. The tests tap near the end of the first line, which also puts the cursor after the existing text before deleting it.
- The status badge's accessibility label overrides its text, so query `staticTexts["Status: To do"]`, not `"To do"`.

## Not implemented yet

- Everything after Phase 4 in the roadmap above (Phase 5: Sign in with Apple, passkeys).
- Sign-up, password reset and change, sign-in rate limiting, and cleanup of expired refresh tokens.
- Task ownership in `InMemoryTaskAPI` (UI tests share one task list across users; the API's scoping is tested in Rust).
