//! Users, their sign-in identities, and password credentials.
//!
//! Sign-in methods are kept apart from `User`: a user has one `UserIdentity`
//! per method (`password` now; `apple` and passkeys later), and every method
//! ends in the same token issuing (`auth::tokens::issue_tokens`).

pub mod model;
pub mod password;

pub use model::{PasswordCredential, User, UserIdentity, UserRole};

use anyhow::{Context, bail};
use toasty::{Db, stmt::Uuid};

use password::{PASSWORD_MIN_LENGTH, PASSWORD_PROVIDER, hash_password_async, normalize_email};

/// Creates a user who signs in with `email` and `password`, in one transaction.
/// Fails if the email address is already taken.
pub async fn create_password_user(
    db: &mut Db,
    email: &str,
    password: &str,
    display_name: &str,
    role: UserRole,
) -> anyhow::Result<User> {
    let email = normalize_email(email);
    if email.is_empty() || !email.contains('@') {
        bail!("invalid email address: {email:?}");
    }
    if password.chars().count() < PASSWORD_MIN_LENGTH {
        bail!("the password must be at least {PASSWORD_MIN_LENGTH} characters");
    }
    if find_password_identity(db, &email).await?.is_some() {
        bail!("a user with the email address {email} already exists");
    }
    let password_hash = hash_password_async(password.to_owned()).await?;

    let mut tx = db.transaction().await?;
    let user = toasty::create!(User {
        display_name: display_name.to_owned(),
        role,
    })
    .exec(&mut tx)
    .await?;
    toasty::create!(UserIdentity {
        provider: PASSWORD_PROVIDER,
        subject: email.clone(),
        user_id: user.id,
        email: email.clone(),
    })
    .exec(&mut tx)
    .await?;
    toasty::create!(PasswordCredential {
        user_id: user.id,
        password_hash,
    })
    .exec(&mut tx)
    .await?;
    tx.commit().await?;
    Ok(user)
}

/// The `password` identity for an email address (normalized here).
pub async fn find_password_identity(
    db: &mut Db,
    email: &str,
) -> anyhow::Result<Option<UserIdentity>> {
    let email = normalize_email(email);
    match UserIdentity::get_by_provider_and_subject(db, PASSWORD_PROVIDER, &email).await {
        Ok(identity) => Ok(Some(identity)),
        Err(error) if error.is_record_not_found() => Ok(None),
        Err(error) => Err(error).context("failed to look up the identity"),
    }
}

/// The user's email address from their identities (the `password` one first).
pub async fn email_of(db: &mut Db, user_id: Uuid) -> toasty::Result<Option<String>> {
    let mut identities = UserIdentity::filter_by_user_id(user_id).exec(db).await?;
    identities.sort_by_key(|identity| identity.provider != PASSWORD_PROVIDER);
    Ok(identities.into_iter().find_map(|identity| identity.email))
}

/// Sets a user's role by email address. Returns false if no such user exists.
pub async fn set_role(db: &mut Db, email: &str, role: UserRole) -> anyhow::Result<bool> {
    let Some(identity) = find_password_identity(db, email).await? else {
        return Ok(false);
    };
    let mut user = User::get_by_id(&mut *db, &identity.user_id).await?;
    user.update().role(role).exec(db).await?;
    Ok(true)
}
