use jiff::Timestamp;
use toasty::stmt::Uuid;

/// A refresh token. Only its SHA-256 hash is stored. Each refresh uses the
/// token once (`used_at`) and issues a new one in the same `family_id`;
/// presenting a used token again revokes the whole family (reuse detection).
#[derive(Debug, toasty::Model)]
pub struct RefreshToken {
    #[key]
    #[auto]
    pub id: Uuid,

    #[index]
    pub user_id: Uuid,

    /// Shared by every token rotated from the same sign-in.
    #[index]
    pub family_id: Uuid,

    #[unique]
    pub token_hash: String,

    pub expires_at: Timestamp,

    pub used_at: Option<Timestamp>,

    pub revoked_at: Option<Timestamp>,

    #[auto]
    pub created_at: Timestamp,
}
