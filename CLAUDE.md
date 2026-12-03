# CLAUDE.md

@AGENTS.md

## Claude Code specific notes

- Run Rust commands through Docker Compose (`docker compose run --rm --no-deps api cargo ...`), never with a host toolchain. Run tests with `docker compose --profile test run --rm test [cargo test args]`.
- After API changes, run `cargo fmt`, `cargo clippy --all-targets -- -D warnings`, and the tests.
- After iOS changes, run `xcrun swift format format -i` on the changed files (list the paths explicitly), `swift test` in `ios/Packages/TaskKit`, and the scheme's tests (README). Add screens to the accessibility audit test.
