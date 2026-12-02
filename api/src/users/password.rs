//! Password hashing (argon2id) and email normalization.
//!
//! Hashing and verifying are CPU-heavy, so the async wrappers run them on the
//! blocking thread pool.

use std::sync::OnceLock;

use argon2::{
    Argon2,
    password_hash::{PasswordHasher, PasswordVerifier, phc::PasswordHash},
};

/// Passwords longer than this are rejected without hashing (bounds the work an
/// attacker can make the server do).
pub const PASSWORD_MAX_LENGTH: usize = 1024;
/// The minimum for new passwords (as in the Rails sandboxes).
pub const PASSWORD_MIN_LENGTH: usize = 8;

/// The identity provider name for email + password sign-in.
pub const PASSWORD_PROVIDER: &str = "password";

/// Lower-cases and trims an email address, so lookups ignore case and spaces.
pub fn normalize_email(email: &str) -> String {
    email.trim().to_lowercase()
}

pub fn hash_password(password: &str) -> anyhow::Result<String> {
    let hash = Argon2::default()
        .hash_password(password.as_bytes())
        .map_err(|error| anyhow::anyhow!("failed to hash the password: {error}"))?;
    Ok(hash.to_string())
}

/// True when `password` matches the PHC string `hash`. A malformed hash never matches.
pub fn verify_password(password: &str, hash: &str) -> bool {
    if password.len() > PASSWORD_MAX_LENGTH {
        return false;
    }
    match PasswordHash::new(hash) {
        Ok(parsed) => Argon2::default()
            .verify_password(password.as_bytes(), &parsed)
            .is_ok(),
        Err(_) => false,
    }
}

/// Verifies on the blocking pool. With `hash: None` (unknown user) it verifies
/// against a fixed dummy hash, so both cases take about as long and response
/// times do not reveal which email addresses exist.
pub async fn verify_password_async(password: String, hash: Option<String>) -> bool {
    tokio::task::spawn_blocking(move || match hash {
        Some(hash) => verify_password(&password, &hash),
        None => {
            verify_password(&password, dummy_hash());
            false
        }
    })
    .await
    .unwrap_or(false)
}

pub async fn hash_password_async(password: String) -> anyhow::Result<String> {
    tokio::task::spawn_blocking(move || hash_password(&password)).await?
}

fn dummy_hash() -> &'static str {
    static HASH: OnceLock<String> = OnceLock::new();
    HASH.get_or_init(|| {
        hash_password("not a real password: used to equalize timing").expect("hash dummy password")
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hashes_verify_only_the_same_password() {
        let hash = hash_password("correct horse").unwrap();
        assert!(hash.starts_with("$argon2id$"), "{hash}");
        assert!(verify_password("correct horse", &hash));
        assert!(!verify_password("wrong horse", &hash));
        assert!(!verify_password("correct horse", "not a phc string"));
    }

    #[test]
    fn normalizes_emails() {
        assert_eq!(normalize_email("  Alice@Example.COM "), "alice@example.com");
    }
}
