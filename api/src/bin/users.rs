//! User administration. There is no sign-up endpoint: create users here.
//!
//! ```sh
//! cargo run --bin users -- seed                 # development users and tasks
//! cargo run --bin users -- create EMAIL PASSWORD [NAME]
//! cargo run --bin users -- grant-admin EMAIL
//! cargo run --bin users -- revoke-admin EMAIL
//! ```
//!
//! The role is read from the database on every request, so role changes apply
//! to the next request without signing in again.

use anyhow::{Context, bail};
use api::{
    db,
    tasks::{Task, TaskStatus},
    users::{self, UserRole},
};
use toasty::Db;

const USAGE: &str =
    "usage: users <seed | create EMAIL PASSWORD [NAME] | grant-admin EMAIL | revoke-admin EMAIL>";

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let url = std::env::var("DATABASE_URL").context("DATABASE_URL must be set")?;
    let mut db = db::connect(&url).await?;
    db::migrate(&db).await?;

    let args: Vec<String> = std::env::args().skip(1).collect();
    match args
        .iter()
        .map(String::as_str)
        .collect::<Vec<_>>()
        .as_slice()
    {
        ["seed"] => seed(&mut db).await,
        ["create", email, password] => create(&mut db, email, password, None).await,
        ["create", email, password, name] => create(&mut db, email, password, Some(name)).await,
        ["grant-admin", email] => set_role(&mut db, email, UserRole::Admin).await,
        ["revoke-admin", email] => set_role(&mut db, email, UserRole::User).await,
        _ => bail!(USAGE),
    }
}

async fn create(
    db: &mut Db,
    email: &str,
    password: &str,
    name: Option<&str>,
) -> anyhow::Result<()> {
    let name = name.unwrap_or_else(|| email.split('@').next().unwrap_or(email));
    let user = users::create_password_user(db, email, password, name, UserRole::User).await?;
    println!("Created {email} ({})", user.id);
    Ok(())
}

async fn set_role(db: &mut Db, email: &str, role: UserRole) -> anyhow::Result<()> {
    if !users::set_role(db, email, role).await? {
        bail!("no user with the email address {email}");
    }
    println!("{email} is now {}", role.as_str());
    Ok(())
}

/// Development data (idempotent). The passwords are for local development only.
async fn seed(db: &mut Db) -> anyhow::Result<()> {
    let people = [("alice@example.com", "Alice"), ("bob@example.com", "Bob")];
    for (email, name) in people {
        if users::find_password_identity(db, email).await?.is_none() {
            users::create_password_user(db, email, "password", name, UserRole::User).await?;
            println!("Created {email} (password: password)");
        }
    }

    let tasks = [
        (
            "alice@example.com",
            "Prepare project proposal",
            Some("Outline goals, scope, and timeline."),
            TaskStatus::InProgress,
        ),
        (
            "alice@example.com",
            "Review pull requests",
            Some("Check the open PRs before the weekly sync."),
            TaskStatus::Todo,
        ),
        (
            "bob@example.com",
            "Set up CI pipeline",
            None,
            TaskStatus::Done,
        ),
    ];
    for (email, title, description, status) in tasks {
        let owner = users::find_password_identity(db, email)
            .await?
            .context("seed user missing")?;
        let existing = Task::filter_by_owner_id(owner.user_id).exec(db).await?;
        if existing.iter().any(|task| task.title == title) {
            continue;
        }
        toasty::create!(Task {
            owner_id: owner.user_id,
            title,
            description: description.map(str::to_owned),
            status,
        })
        .exec(db)
        .await?;
        println!("Created task {title:?} for {email}");
    }
    Ok(())
}
