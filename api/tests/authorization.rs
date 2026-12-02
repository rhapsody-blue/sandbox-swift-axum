//! `visible_to`: users see only their own tasks; admins see every task.

mod common;

use api::users::{self, UserRole};
use axum::http::StatusCode;
use common::TestApp;
use serde_json::{Value, json};

fn titles(body: &Value) -> Vec<&str> {
    body.as_array()
        .unwrap()
        .iter()
        .map(|task| task["title"].as_str().unwrap())
        .collect()
}

#[tokio::test]
async fn users_see_and_change_only_their_own_tasks() {
    let alice = TestApp::new().await;
    let bob_user = alice.create_user("bob@example.com", UserRole::User).await;
    let bob = alice.as_user(&bob_user);

    let alices = alice.create_task("Alice's").await;
    bob.create_task("Bob's").await;

    assert_eq!(titles(&alice.get("/api/tasks").await.body), ["Alice's"]);
    assert_eq!(titles(&bob.get("/api/tasks").await.body), ["Bob's"]);

    // Another user's task looks exactly like a missing one.
    let path = format!("/api/tasks/{}", alices["id"].as_str().unwrap());
    let not_found = json!({ "error": "Task not found" });
    let response = bob.get(&path).await;
    assert_eq!(
        (response.status, response.body),
        (StatusCode::NOT_FOUND, not_found.clone())
    );
    let response = bob.put(&path, json!({ "title": "Hijacked" })).await;
    assert_eq!(
        (response.status, response.body),
        (StatusCode::NOT_FOUND, not_found.clone())
    );
    let response = bob.delete(&path).await;
    assert_eq!(
        (response.status, response.body),
        (StatusCode::NOT_FOUND, not_found)
    );

    assert_eq!(alice.get(&path).await.body, alices);
}

#[tokio::test]
async fn the_owner_comes_from_the_token_not_the_body() {
    let alice = TestApp::new().await;
    let bob_user = alice.create_user("bob@example.com", UserRole::User).await;
    let bob = alice.as_user(&bob_user);

    let response = bob
        .post(
            "/api/tasks",
            json!({ "title": "Mine", "ownerId": alice.user.id.to_string() }),
        )
        .await;
    assert_eq!(response.status, StatusCode::CREATED);
    assert!(response.body.get("ownerId").is_none());
    assert_eq!(
        titles(&alice.get("/api/tasks").await.body),
        Vec::<&str>::new()
    );
    assert_eq!(titles(&bob.get("/api/tasks").await.body), ["Mine"]);
}

#[tokio::test]
async fn admins_see_and_change_every_task() {
    let alice = TestApp::new().await;
    let admin_user = alice
        .create_user("admin@example.com", UserRole::Admin)
        .await;
    let admin = alice.as_user(&admin_user);

    let alices = alice.create_task("Alice's").await;
    admin.create_task("Admin's").await;

    assert_eq!(
        titles(&admin.get("/api/tasks").await.body),
        ["Admin's", "Alice's"]
    );
    assert_eq!(titles(&alice.get("/api/tasks").await.body), ["Alice's"]);

    let path = format!("/api/tasks/{}", alices["id"].as_str().unwrap());
    let response = admin.put(&path, json!({ "status": "DONE" })).await;
    assert_eq!(response.status, StatusCode::OK);
    assert_eq!(alice.get(&path).await.body["status"], "DONE");
    assert_eq!(admin.delete(&path).await.status, StatusCode::NO_CONTENT);
    assert_eq!(alice.get(&path).await.status, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn role_changes_apply_without_signing_in_again() {
    let alice = TestApp::new().await;
    let bob_user = alice.create_user("bob@example.com", UserRole::User).await;
    let bob = alice.as_user(&bob_user);
    alice.create_task("Alice's").await;

    assert!(titles(&bob.get("/api/tasks").await.body).is_empty());

    let mut db = alice.db.clone();
    assert!(
        users::set_role(&mut db, "bob@example.com", UserRole::Admin)
            .await
            .unwrap()
    );
    assert_eq!(titles(&bob.get("/api/tasks").await.body), ["Alice's"]);
    assert_eq!(bob.get("/api/auth/me").await.body["role"], "ADMIN");

    assert!(
        users::set_role(&mut db, "BOB@example.com", UserRole::User)
            .await
            .unwrap()
    );
    assert!(titles(&bob.get("/api/tasks").await.body).is_empty());
    assert!(
        !users::set_role(&mut db, "nobody@example.com", UserRole::Admin)
            .await
            .unwrap()
    );
}

#[tokio::test]
async fn duplicate_email_addresses_are_rejected() {
    let app = TestApp::new().await;
    let mut db = app.db.clone();
    let error = users::create_password_user(
        &mut db,
        "ALICE@example.com",
        "password",
        "A",
        UserRole::User,
    )
    .await
    .unwrap_err();
    assert!(error.to_string().contains("already exists"), "{error}");
    let error =
        users::create_password_user(&mut db, "carol@example.com", "short", "C", UserRole::User)
            .await
            .unwrap_err();
    assert!(error.to_string().contains("at least 8"), "{error}");
}
