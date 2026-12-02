//! The authenticated user of a request.

use axum::{extract::FromRequestParts, http::header, http::request::Parts};
use toasty::stmt::Uuid;

use crate::{
    error::AppError,
    state::AppState,
    users::{User, UserRole},
};

pub const TOKEN_REQUIRED: AppError = AppError::Unauthorized("Bearer access token required");
pub const TOKEN_INVALID: AppError = AppError::Unauthorized("Invalid or expired access token");

/// Who is calling. Task code and authorization see only this, never how the
/// user signed in, so new sign-in methods do not touch them.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CurrentUser {
    pub id: Uuid,
    pub role: UserRole,
}

impl CurrentUser {
    pub fn is_admin(&self) -> bool {
        self.role == UserRole::Admin
    }
}

impl FromRequestParts<AppState> for CurrentUser {
    type Rejection = AppError;

    /// Verifies the `Authorization: Bearer` access token, then loads the user
    /// so the role is current and deleted users are rejected.
    async fn from_request_parts(parts: &mut Parts, state: &AppState) -> Result<Self, AppError> {
        let token = parts
            .headers
            .get(header::AUTHORIZATION)
            .and_then(|value| value.to_str().ok())
            .and_then(bearer_token)
            .ok_or(TOKEN_REQUIRED)?;
        let user_id = state
            .tokens
            .verify_access_token(token)
            .ok_or(TOKEN_INVALID)?;

        let mut db = state.db.clone();
        match User::get_by_id(&mut db, &user_id).await {
            Ok(user) => Ok(Self {
                id: user.id,
                role: user.role,
            }),
            Err(error) if error.is_record_not_found() => Err(TOKEN_INVALID),
            Err(error) => Err(error.into()),
        }
    }
}

/// The token of an `Authorization` header value (`Bearer <token>`, any case).
fn bearer_token(value: &str) -> Option<&str> {
    let (scheme, token) = value.split_once(' ')?;
    let token = token.trim();
    (scheme.eq_ignore_ascii_case("bearer") && !token.is_empty() && !token.contains(' '))
        .then_some(token)
}

#[cfg(test)]
mod tests {
    use super::bearer_token;

    #[test]
    fn parses_bearer_headers() {
        assert_eq!(bearer_token("Bearer abc"), Some("abc"));
        assert_eq!(bearer_token("bearer  abc "), Some("abc"));
        assert_eq!(bearer_token("Basic abc"), None);
        assert_eq!(bearer_token("Bearer "), None);
        assert_eq!(bearer_token("Bearer a b"), None);
        assert_eq!(bearer_token("Bearer"), None);
    }
}
