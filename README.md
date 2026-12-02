# sandbox-swift-axum

Task management app with the same CRUD features and a similar UI as
`sandbox-nextjs`, `sandbox-bun-hono-react-router`, `sandbox-rails-hotwire`, and
`sandbox-rails-vuejs-inertia`, built as an iOS app (Swift, SwiftUI) backed by a
Rust API (axum, Toasty, PostgreSQL) in one repository.

| Directory | What |
| --- | --- |
| `api/` | Rust API (axum + Toasty + PostgreSQL) |
| `ios/` | iOS app (SwiftUI). Added in Phase 2 |
| `openapi/openapi.yaml` | API contract, served by Swagger UI |

## Requirements

- Docker Desktop (or another Docker Compose-compatible engine). The host needs no Rust toolchain.
- Xcode (for the iOS app, from Phase 2).

## Getting started

Start the API (with PostgreSQL) and Swagger UI:

```sh
docker compose up
```

| URL | What |
| --- | --- |
| <http://localhost:3004/api/health> | API health check |
| <http://localhost:8082/> | Swagger UI for `openapi/openapi.yaml` (proxies `/api/` to the API) |

Host ports are chosen so this sandbox can run next to the others: API 3004,
PostgreSQL 5436, Swagger UI 8082. The API restarts on source changes (`cargo watch`).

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

After editing `api/Dockerfile.dev`, rebuild the image:

```sh
docker compose build api
```
