use std::sync::Arc;

use toasty::Db;

use crate::auth::TokenKeys;

/// Shared application state. `Db` is a cheap handle to the connection pool.
#[derive(Clone)]
pub struct AppState {
    pub db: Db,
    pub tokens: Arc<TokenKeys>,
}
