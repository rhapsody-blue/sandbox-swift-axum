# sandbox-swift-axum

Task management app with the same CRUD features and a similar UI as
`sandbox-nextjs`, `sandbox-bun-hono-react-router`, `sandbox-rails-hotwire`, and
`sandbox-rails-vuejs-inertia`, built as an iOS app (Swift, SwiftUI) backed by a
Rust API (axum, Toasty, PostgreSQL) in one repository.

| Directory | What |
| --- | --- |
| `api/` | Rust API (axum + Toasty + PostgreSQL) |
| `ios/` | iOS app (SwiftUI, XcodeGen, local `TaskKit` package) |
| `openapi/openapi.yaml` | API contract, served by Swagger UI |

## Requirements

- Docker Desktop (or another Docker Compose-compatible engine). The host needs no Rust toolchain.
- Xcode 27 or later with an iOS simulator, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), for the iOS app.

## Getting started

Start the API (with PostgreSQL) and Swagger UI:

```sh
docker compose up
```

| URL | What |
| --- | --- |
| <http://localhost:3004/api/health> | API health check |
| <http://localhost:3004/api/auth/password> | Sign in (`POST`; also `/api/auth/refresh`, `/api/auth/logout`, `GET /api/auth/me`) |
| <http://localhost:3004/api/tasks> | Task API (`GET`/`POST` `/api/tasks`, `GET`/`PUT`/`DELETE` `/api/tasks/{id}`), with `Authorization: Bearer <accessToken>` |
| <http://localhost:8082/> | Swagger UI for `openapi/openapi.yaml` (proxies `/api/` to the API) |

Host ports are chosen so this sandbox can run next to the others: API 3004,
PostgreSQL 5436, Swagger UI 8082. The API restarts on source changes (`cargo watch`).

## Users

There is no sign-up. Create the development users (alice@example.com and
bob@example.com, both with the password `password`, local development only)
and sample tasks:

```sh
docker compose run --rm api cargo run --bin users -- seed
```

Create a user, or grant and revoke the admin role (admins see every task):

```sh
docker compose run --rm api cargo run --bin users -- create carol@example.com 'a long password' Carol
```

```sh
docker compose run --rm api cargo run --bin users -- grant-admin alice@example.com
```

```sh
docker compose run --rm api cargo run --bin users -- revoke-admin alice@example.com
```

Sign in with curl:

```sh
curl -s -X POST localhost:3004/api/auth/password -H 'content-type: application/json' -d '{"email":"alice@example.com","password":"password"}'
```

Access tokens are signed with `JWT_SECRET`. Compose sets a development-only
value; set your own in the environment for anything else.

## API commands

Run cargo inside the `api` container:

```sh
docker compose run --rm --no-deps api cargo fmt
```

```sh
docker compose run --rm --no-deps api cargo clippy --all-targets -- -D warnings
```

Run the tests (starts the throwaway `postgres-test` database):

```sh
docker compose --profile test run --rm test
```

Pass cargo test arguments after `test`, for example only the Toasty capability checks with their output:

```sh
docker compose --profile test run --rm test --test toasty_capabilities -- --nocapture
```

## iOS app

Generate the Xcode project (it is not committed), then open it:

```sh
cd ios && xcodegen generate
```

```sh
open ios/TaskManager.xcodeproj
```

Run the `TaskManager` scheme on an iOS simulator. The app calls
`http://localhost:3004/api` (set in `ios/Config/*.xcconfig`), so start the API
with `docker compose up` first, seed the users (see Users), and sign in as
alice@example.com / `password`. The session is kept in the Keychain.

Run all iOS tests (TaskKit unit tests and UI tests) from the command line. Pick
a simulator from `xcrun simctl list devices available`:

```sh
cd ios && xcodebuild test -project TaskManager.xcodeproj -scheme TaskManager -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -derivedDataPath build/DerivedData
```

Run only the TaskKit unit tests (fast, on macOS, no simulator):

```sh
cd ios/Packages/TaskKit && swift test
```

The UI tests launch the app with `-ui-testing-in-memory-api`, so they need no API server (the in-memory sign-in knows the development users).

## Code checks

CI (`.github/workflows/ci.yml`) runs only when started from the Actions tab
("Run workflow"); its automatic triggers are commented out. It checks Rust formatting, Clippy, and tests; OpenAPI validation; Swift formatting, the
TaskKit tests, and the app's unit, UI, and accessibility tests on a simulator.

Enable the pre-commit hook once per clone. It checks the formatting of staged
Rust files (in the `api` container, so Docker must be running) and Swift files:

```sh
git config core.hooksPath .githooks
```

Fix Rust formatting:

```sh
docker compose run --rm --no-deps api cargo fmt
```

Fix Swift formatting (config: `ios/.swift-format`):

```sh
cd ios && xcrun swift format format -i -r TaskManager TaskManagerUITests Packages/TaskKit/Sources Packages/TaskKit/Tests Packages/TaskKit/Package.swift
```

## Database

The API applies pending migrations from `api/db/` on startup. After changing a
Toasty model, generate the next migration (then add constraints by hand, see
`AGENTS.md`):

```sh
docker compose run --rm api cargo run --bin toasty -- migration generate --name <name>
```

Open `psql` on the development database:

```sh
docker compose exec postgres psql -U postgres -d sandbox_swift_axum_development
```

Delete the development data (the `postgres_data` volume) and start over:

```sh
docker compose down
docker volume rm sandbox-swift-axum_postgres_data
```

After editing `api/Dockerfile.dev`, rebuild the image:

```sh
docker compose build api
```
