//! Handlers for `/api/auth` (operation IDs as in openapi.yaml).

use axum::{Json, extract::State, http::StatusCode};
use jiff::Timestamp;
use serde_json::Value;
use toasty::{Db, stmt::Uuid};

use super::{
    CurrentUser, RefreshToken,
    tokens::{TokenResponse, UserResponse, hash_refresh_token, issue_tokens},
};
use crate::{
    error::{AppError, ValidationIssue},
    json::{JsonBody, as_object},
    state::AppState,
    users::{self, PasswordCredential, User, password::verify_password_async},
};

/// The same message for an unknown email and a wrong password, so responses do
/// not reveal which email addresses have accounts (the Rails sandboxes' wording).
const INVALID_CREDENTIALS: AppError =
    AppError::Unauthorized("Try another email address or password.");
const INVALID_REFRESH_TOKEN: AppError = AppError::Unauthorized("Invalid or expired refresh token");

/// signInWithPassword
pub async fn sign_in_with_password(
    State(state): State<AppState>,
    JsonBody(body): JsonBody,
) -> Result<Json<TokenResponse>, AppError> {
    let (email, password) = parse_password_sign_in(&body)?;
    let mut db = state.db.clone();

    let identity = users::find_password_identity(&mut db, &email)
        .await
        .map_err(|_| AppError::Internal {
            kind: "auth.find_identity",
        })?;
    let credential = match &identity {
        Some(identity) => find_credential(&mut db, identity.user_id).await?,
        None => None,
    };
    let verified = verify_password_async(
        password,
        credential.map(|credential| credential.password_hash),
    )
    .await;
    let Some(identity) = identity.filter(|_| verified) else {
        tracing::info!(message = "auth.sign_in_failed", provider = "password");
        return Err(INVALID_CREDENTIALS);
    };

    let user = User::get_by_id(&mut db, &identity.user_id).await?;
    let tokens = issue_tokens(&mut db, &state.tokens, &user, None).await?;
    tracing::info!(message = "auth.signed_in", provider = "password", user_id = %user.id);
    Ok(Json(tokens))
}

/// refreshTokens: rotates a refresh token. A token that was already used
/// revokes its whole family, so a stolen and replayed token stops working for
/// both the thief and the user (who signs in again).
pub async fn refresh_tokens(
    State(state): State<AppState>,
    JsonBody(body): JsonBody,
) -> Result<Json<TokenResponse>, AppError> {
    let token = parse_refresh_token(&body)?;
    let mut db = state.db.clone();
    let Some(stored) = find_refresh_token(&mut db, &token).await? else {
        return Err(INVALID_REFRESH_TOKEN);
    };
    if stored.revoked_at.is_some() || stored.expires_at <= Timestamp::now() {
        return Err(INVALID_REFRESH_TOKEN);
    }

    // Claim the token atomically: of two concurrent refreshes only one wins.
    let claimed = toasty::sql::statement(
        "UPDATE refresh_tokens SET used_at = now() \
         WHERE id = $1 AND used_at IS NULL AND revoked_at IS NULL",
    )
    .bind(stored.id)
    .exec(&mut db)
    .await?;
    if claimed == 0 {
        revoke_family(&mut db, stored.family_id).await?;
        tracing::warn!(message = "auth.refresh_token_reused", user_id = %stored.user_id);
        return Err(INVALID_REFRESH_TOKEN);
    }

    let user = match User::get_by_id(&mut db, &stored.user_id).await {
        Ok(user) => user,
        Err(error) if error.is_record_not_found() => return Err(INVALID_REFRESH_TOKEN),
        Err(error) => return Err(error.into()),
    };
    let tokens = issue_tokens(&mut db, &state.tokens, &user, Some(stored.family_id)).await?;
    Ok(Json(tokens))
}

/// signOut: revokes the refresh token's family. Always 204, so the response
/// does not reveal whether the token was valid.
pub async fn sign_out(
    State(state): State<AppState>,
    JsonBody(body): JsonBody,
) -> Result<StatusCode, AppError> {
    let token = parse_refresh_token(&body)?;
    let mut db = state.db.clone();
    if let Some(stored) = find_refresh_token(&mut db, &token).await? {
        revoke_family(&mut db, stored.family_id).await?;
        tracing::info!(message = "auth.signed_out", user_id = %stored.user_id);
    }
    Ok(StatusCode::NO_CONTENT)
}

/// getCurrentUser
pub async fn current_user(
    State(state): State<AppState>,
    current: CurrentUser,
) -> Result<Json<UserResponse>, AppError> {
    let mut db = state.db.clone();
    let user = User::get_by_id(&mut db, &current.id).await?;
    Ok(Json(UserResponse::load(&mut db, &user).await?))
}

async fn find_credential(
    db: &mut Db,
    user_id: Uuid,
) -> Result<Option<PasswordCredential>, AppError> {
    match PasswordCredential::get_by_user_id(db, &user_id).await {
        Ok(credential) => Ok(Some(credential)),
        Err(error) if error.is_record_not_found() => Ok(None),
        Err(error) => Err(error.into()),
    }
}

async fn find_refresh_token(db: &mut Db, token: &str) -> Result<Option<RefreshToken>, AppError> {
    match RefreshToken::get_by_token_hash(db, hash_refresh_token(token)).await {
        Ok(stored) => Ok(Some(stored)),
        Err(error) if error.is_record_not_found() => Ok(None),
        Err(error) => Err(error.into()),
    }
}

async fn revoke_family(db: &mut Db, family_id: Uuid) -> Result<(), AppError> {
    toasty::sql::statement(
        "UPDATE refresh_tokens SET revoked_at = now() \
         WHERE family_id = $1 AND revoked_at IS NULL",
    )
    .bind(family_id)
    .exec(db)
    .await?;
    Ok(())
}

fn parse_password_sign_in(body: &Value) -> Result<(String, String), AppError> {
    let object = as_object(body)?;
    let mut issues = Vec::new();
    let email = required_string(
        object.get("email"),
        "email",
        "Email address is required",
        &mut issues,
    );
    let password = required_string(
        object.get("password"),
        "password",
        "Password is required",
        &mut issues,
    );
    match (email, password) {
        (Some(email), Some(password)) if issues.is_empty() => Ok((email, password)),
        _ => Err(AppError::Validation(issues)),
    }
}

fn parse_refresh_token(body: &Value) -> Result<String, AppError> {
    let object = as_object(body)?;
    let mut issues = Vec::new();
    required_string(
        object.get("refreshToken"),
        "refreshToken",
        "Refresh token is required",
        &mut issues,
    )
    .ok_or(AppError::Validation(issues))
}

/// A non-blank string, or an issue at `path`.
fn required_string(
    value: Option<&Value>,
    path: &str,
    message: &str,
    issues: &mut Vec<ValidationIssue>,
) -> Option<String> {
    match value.and_then(Value::as_str) {
        Some(text) if !text.trim().is_empty() => Some(text.to_owned()),
        _ => {
            issues.push(ValidationIssue::new(path, message));
            None
        }
    }
}
