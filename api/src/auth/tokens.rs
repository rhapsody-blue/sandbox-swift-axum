//! Self-issued tokens.
//!
//! - Access token: a short-lived HS256 JWT (`sub` = user ID). The role is not
//!   in the token; `CurrentUser` reads it from the database on every request,
//!   so role changes and deleted users take effect immediately.
//! - Refresh token: 32 random bytes (base64url), stored only as a SHA-256
//!   hash, single use, rotated on every refresh.

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use jiff::{SignedDuration, Timestamp};
use jsonwebtoken::{Algorithm, DecodingKey, EncodingKey, Header, Validation};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use toasty::{Db, stmt::Uuid};

use super::RefreshToken;
use crate::{
    error::AppError,
    users::{self, User},
};

pub const ACCESS_TOKEN_TTL: SignedDuration = SignedDuration::from_mins(15);
pub const REFRESH_TOKEN_TTL: SignedDuration = SignedDuration::from_hours(24 * 30);
/// The minimum `JWT_SECRET` length in bytes (256 bits for HS256).
pub const SECRET_MIN_LENGTH: usize = 32;

const ISSUER: &str = "sandbox-swift-axum";
const AUDIENCE: &str = "sandbox-swift-axum-api";

/// Keys for signing and verifying access tokens.
pub struct TokenKeys {
    encoding: EncodingKey,
    decoding: DecodingKey,
    validation: Validation,
}

impl TokenKeys {
    pub fn from_secret(secret: &[u8]) -> anyhow::Result<Self> {
        anyhow::ensure!(
            secret.len() >= SECRET_MIN_LENGTH,
            "JWT_SECRET must be at least {SECRET_MIN_LENGTH} bytes"
        );
        let mut validation = Validation::new(Algorithm::HS256);
        validation.set_issuer(&[ISSUER]);
        validation.set_audience(&[AUDIENCE]);
        validation.set_required_spec_claims(&["exp", "iat", "iss", "aud", "sub"]);
        validation.leeway = 0;
        Ok(Self {
            encoding: EncodingKey::from_secret(secret)?,
            decoding: DecodingKey::from_secret(secret)?,
            validation,
        })
    }

    pub fn sign_access_token(&self, user_id: Uuid, now: Timestamp) -> anyhow::Result<String> {
        let claims = Claims {
            sub: user_id.to_string(),
            iat: now.as_second(),
            exp: (now + ACCESS_TOKEN_TTL).as_second(),
            iss: ISSUER.to_owned(),
            aud: AUDIENCE.to_owned(),
        };
        Ok(jsonwebtoken::encode(
            &Header::new(Algorithm::HS256),
            &claims,
            &self.encoding,
        )?)
    }

    /// The user ID of a valid, unexpired access token.
    pub fn verify_access_token(&self, token: &str) -> Option<Uuid> {
        let data = jsonwebtoken::decode::<Claims>(token, &self.decoding, &self.validation).ok()?;
        data.claims.sub.parse().ok()
    }
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Claims {
    pub sub: String,
    pub iat: i64,
    pub exp: i64,
    pub iss: String,
    pub aud: String,
}

/// The body of every successful sign-in and refresh (`TokenResponse` in openapi.yaml).
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TokenResponse {
    pub access_token: String,
    pub refresh_token: String,
    pub token_type: &'static str,
    /// Access token lifetime in seconds.
    pub expires_in: i64,
    pub user: UserResponse,
}

/// `User` in openapi.yaml.
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct UserResponse {
    pub id: String,
    pub email: Option<String>,
    pub display_name: String,
    pub role: &'static str,
}

impl UserResponse {
    pub async fn load(db: &mut Db, user: &User) -> Result<Self, AppError> {
        Ok(Self {
            id: user.id.to_string(),
            email: users::email_of(db, user.id).await?,
            display_name: user.display_name.clone(),
            role: user.role.as_str(),
        })
    }
}

/// Issues an access token and a new refresh token for `user`. Every sign-in
/// method ends here. `family_id` continues a rotation chain; `None` starts one.
pub async fn issue_tokens(
    db: &mut Db,
    keys: &TokenKeys,
    user: &User,
    family_id: Option<Uuid>,
) -> Result<TokenResponse, AppError> {
    let now = Timestamp::now();
    let access_token = keys
        .sign_access_token(user.id, now)
        .map_err(|_| AppError::Internal {
            kind: "auth.sign_access_token",
        })?;
    let refresh_token = generate_refresh_token();
    toasty::create!(RefreshToken {
        user_id: user.id,
        family_id: family_id.unwrap_or_else(Uuid::now_v7),
        token_hash: hash_refresh_token(&refresh_token),
        expires_at: now + REFRESH_TOKEN_TTL,
    })
    .exec(&mut *db)
    .await?;

    Ok(TokenResponse {
        access_token,
        refresh_token,
        token_type: "Bearer",
        expires_in: ACCESS_TOKEN_TTL.as_secs(),
        user: UserResponse::load(db, user).await?,
    })
}

pub fn generate_refresh_token() -> String {
    let mut bytes = [0u8; 32];
    rand::fill(&mut bytes);
    URL_SAFE_NO_PAD.encode(bytes)
}

/// Hex SHA-256. Refresh tokens are random, so a fast hash is enough (no salt needed).
pub fn hash_refresh_token(token: &str) -> String {
    Sha256::digest(token.as_bytes())
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const SECRET: &[u8] = b"test-secret-test-secret-test-secret!";

    #[test]
    fn access_tokens_round_trip_and_expire() {
        let keys = TokenKeys::from_secret(SECRET).unwrap();
        let user_id = Uuid::now_v7();

        let token = keys.sign_access_token(user_id, Timestamp::now()).unwrap();
        assert_eq!(keys.verify_access_token(&token), Some(user_id));

        let expired = keys
            .sign_access_token(user_id, Timestamp::now() - ACCESS_TOKEN_TTL * 2)
            .unwrap();
        assert_eq!(keys.verify_access_token(&expired), None);

        let other = TokenKeys::from_secret(b"another-secret-another-secret-12345").unwrap();
        assert_eq!(other.verify_access_token(&token), None);
        assert_eq!(keys.verify_access_token("not.a.jwt"), None);
    }

    #[test]
    fn rejects_short_secrets() {
        assert!(TokenKeys::from_secret(b"short").is_err());
    }

    #[test]
    fn refresh_tokens_are_random_and_hashed() {
        let first = generate_refresh_token();
        assert_eq!(first.len(), 43);
        assert_ne!(first, generate_refresh_token());
        let hash = hash_refresh_token(&first);
        assert_eq!(hash.len(), 64);
        assert_eq!(hash, hash_refresh_token(&first));
    }
}
