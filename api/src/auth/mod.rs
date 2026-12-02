//! Authentication: sign-in endpoints, self-issued tokens, and `CurrentUser`.
//!
//! Each sign-in method has its own endpoint (`POST /api/auth/password` now;
//! `/api/auth/apple` and passkeys later) and ends in `tokens::issue_tokens`.

pub mod current_user;
pub mod handlers;
pub mod model;
pub mod tokens;

pub use current_user::CurrentUser;
pub use model::RefreshToken;
pub use tokens::TokenKeys;

use axum::{
    Router,
    routing::{get, post},
};

use crate::state::AppState;

/// Routes mounted at `/api/auth`.
pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/password", post(handlers::sign_in_with_password))
        .route("/refresh", post(handlers::refresh_tokens))
        .route("/logout", post(handlers::sign_out))
        .route("/me", get(handlers::current_user))
}
