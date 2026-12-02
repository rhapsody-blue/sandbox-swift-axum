use jiff::Timestamp;
use toasty::stmt::Uuid;

/// A user's role. Admins see and change every task; users only their own.
/// Stored as its upper-case label in a `VARCHAR(20)` column with a CHECK constraint.
#[derive(Debug, Clone, Copy, PartialEq, Eq, toasty::Embed)]
#[column(rename_all = "SCREAMING_SNAKE_CASE", type = varchar(20))]
pub enum UserRole {
    User,
    Admin,
}

impl UserRole {
    /// The label used in the database and in the JSON contract.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::User => "USER",
            Self::Admin => "ADMIN",
        }
    }
}

/// A person, independent of how they sign in (see `UserIdentity`).
#[derive(Debug, toasty::Model)]
pub struct User {
    #[key]
    #[auto]
    pub id: Uuid,

    pub display_name: String,

    #[default(UserRole::User)]
    pub role: UserRole,

    #[auto]
    pub created_at: Timestamp,
}

/// One sign-in method of a user. The composite key makes `(provider, subject)`
/// unique: for `password` the subject is the normalized email address; for
/// Sign in with Apple (later) it is Apple's stable user identifier.
#[derive(Debug, toasty::Model)]
#[key(provider, subject)]
pub struct UserIdentity {
    pub provider: String,

    pub subject: String,

    #[index]
    pub user_id: Uuid,

    pub email: Option<String>,

    #[auto]
    pub created_at: Timestamp,
}

/// The password of a user with a `password` identity (argon2id PHC string).
#[derive(Debug, toasty::Model)]
pub struct PasswordCredential {
    #[key]
    pub user_id: Uuid,

    pub password_hash: String,

    #[auto]
    pub updated_at: Timestamp,
}
