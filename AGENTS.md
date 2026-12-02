# Agent guidance

## Documentation maintenance

- Keep `README.md` (how to run things) and this file (how the code is organized and why) in sync with the code. Update them in the same change that makes them stale.
- All comments and strings in source code are in English.

## Project overview

A task management demo with the same CRUD features and a similar (simple) UI as `sandbox-nextjs`, `sandbox-bun-hono-react-router`, `sandbox-rails-hotwire`, and `sandbox-rails-vuejs-inertia`, built as a monorepo:

- `api/`: Rust API with axum, Toasty (ORM), and PostgreSQL.
- `ios/`: SwiftUI iOS app (from Phase 2).
- `openapi/openapi.yaml`: the hand-written API contract.

### Roadmap

| Phase | Scope | Status |
| --- | --- | --- |
| 0 | Monorepo scaffold, Compose, API skeleton (`/api/health`), OpenAPI contract, Toasty capability checks | Done |
| 1 | Task CRUD API with Toasty (no authentication) | |
| 2 | SwiftUI CRUD app against the Phase 1 API | |
| 3 | Self-issued authentication (email + password) on both sides, task ownership, admin role | |
| 4 | CI, Git hooks, accessibility, docs | |
| 5 (optional) | Sign in with Apple, passkeys | |

Specs shared with the other sandboxes:

- Task fields `id`, `title`, `description`, `status`, `priority`, `dueDate`, `createdAt`, `updatedAt`. The UI edits only title, description, and status.
- `status` is `TODO` / `IN_PROGRESS` / `DONE`, labeled "To do" / "In progress" / "Done".
- The title is trimmed, then required with 1–200 characters. The description is optional, with at most 2000 characters (as in the Rails sandboxes). Status is set only when editing.
- Users see only their own tasks; admins see every task. Other users' tasks return 404 like missing ones.
- Visible texts follow `sandbox-rails-hotwire` ("Create and manage your tasks.", "No tasks yet", "Delete “X”? This action cannot be undone.", "Task not found.", ...).

### Planned authentication (Phase 3)

The API issues its own tokens, so Sign in with Apple and passkeys can be added later as extra sign-in methods:

- Tables: `users` (id, display_name, role), `user_identities` (provider, subject, user_id, email; key `(provider, subject)`), `password_credentials` (user_id, argon2id hash), `refresh_tokens` (hashed, rotated, family-revoked on reuse), later `passkey_credentials`.
- One endpoint per method (`POST /api/auth/password`, later `/api/auth/apple`, `/api/auth/passkey/*`). Each ends in the same `issue_tokens(user_id)`.
- Task code and authorization (`visible_to`) see only `CurrentUser { id, role }` from the access token, so adding a sign-in method does not touch them.

## Runtime and dependencies

- Everything for the API runs in Docker Compose; the host needs no Rust toolchain. `api/Dockerfile.dev` (pinned `rust:1.100-bookworm`, plus rustfmt, clippy, and `cargo-watch`) is the development and test image.
- Compose services:
  - `api`: `cargo watch` rebuilds and restarts the API on changes. Port 3004 on the host, 3000 in the container.
  - `postgres`: PostgreSQL 17, host port 5436, database `sandbox_swift_axum_development`.
  - `postgres-test` (profile `test`): throwaway database on tmpfs, no host port.
  - `openapi`: Swagger UI on host port 8082. Its nginx template (`docker/openapi.conf.template`, copied from `sandbox-bun-hono-react-router`) proxies `/api/` to `api:3000`, so the contract's relative `servers.url: /api` works without CORS.
  - `test` (profile `test`): runs `cargo test` with the given arguments against `postgres-test`.
- The cargo registry, git checkouts, and `api/target` live in named volumes (`cargo_registry`, `cargo_git`, `api_target`), so Linux build artifacts never land in the bind mount.
- Environment: `PORT`, `LOG_LEVEL` (an `EnvFilter` directive, default `debug` in Compose and `info` otherwise), `DATABASE_URL`, `TEST_DATABASE_URL`.

## API structure (`api/`)

- `src/main.rs`: reads `Config`, installs logging, binds the port, serves `app::router()` with graceful shutdown (Ctrl-C / SIGTERM).
- `src/lib.rs`: the library crate, so integration tests import `api::app` instead of starting a server.
- `src/app.rs`: `router()` builds the axum `Router`. Routes are nested under `/api`. Unknown routes return JSON `{ "error": "Not found" }` with 404. Middleware: `SetRequestIdLayer` (UUID `X-Request-ID` unless the client sent one), `PropagateRequestIdLayer` (echoes it in the response), and `TraceLayer`.
- `src/config.rs`: `Config::from_env()`.
- `src/logging.rs`: JSON lines to stdout (`tracing-subscriber`). `TraceLayer` writes one INFO line per response with `status` and `latency`, plus the request span (`method`, `path` without the query string, `request_id`). Do not log raw error messages, request bodies, or query strings: they can contain secrets.
- `tests/`: integration tests. They call `api::app::router()` with `tower::ServiceExt::oneshot`.
- `Cargo.toml` sets `unsafe_code = "forbid"` and clippy `all = warn`. CI-style checks run clippy with `-D warnings`.
- Until Phase 1, cargo warns that `toasty`, `jiff`, `serde`, and `uuid` are unused by the library (only the capability tests use them). The warning goes away when the models land.

## OpenAPI contract

- `openapi/openapi.yaml` is ported from `sandbox-bun-hono-react-router` and edited by hand. Keep it aligned with the handlers. No code generation.
- Differences from the Hono contract: no authentication yet (bearer auth and 401/403/503 responses come back with the self-issued tokens in Phase 3), `id` is `format: uuid` (a non-UUID id returns 404), and `description` has `maxLength: 2000`.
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

Migrations (from Phase 1):

- Toasty's migration CLI is a library (`toasty-cli`). Phase 1 adds a small `src/bin/toasty.rs` that registers the models and runs `ToastyCli`; `migration generate` diffs the models against the last snapshot and writes `toasty/history.toml`, `toasty/migrations/*.sql`, and `toasty/snapshots/*.toml`.
- Checksums are off by default, so generated SQL can be edited. Append the foreign keys and CHECK constraints Toasty does not generate to each generated migration, and keep them in sync with the model validation.
- The API embeds the migrations with `toasty::embed_migrations!()` and applies pending ones on startup with `MigrationSet::apply`.
- Gotcha: table order in generated SQL is not stable between runs. It does not matter for a migration generated once, but do not diff regenerated output.
- Gotcha: `push_schema` fails when the tables exist. The capability tests drop their own prefixed tables first, because the `postgres-test` container outlives a test run while it is up.

## Not implemented yet

- Everything after Phase 0 in the roadmap above.
