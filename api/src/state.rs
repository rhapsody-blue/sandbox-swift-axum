use toasty::Db;

/// Shared application state. `Db` is a cheap handle to the connection pool.
#[derive(Clone)]
pub struct AppState {
    pub db: Db,
}
