mod common;

use api::users::UserRole;
use axum::http::{Method, StatusCode, header};
use common::{PASSWORD, TestApp, TestResponse};
use serde_json::{Value, json};

async fn sign_in(app: &TestApp, email: &str, password: &str) -> TestResponse {
    let body = json!({ "email": email, "password": password }).to_string();
    app.request_with_token(Method::POST, "/api/auth/password", Some(&body), None)
        .await
}

async fn refresh(app: &TestApp, refresh_token: &Value) -> TestResponse {
    let body = json!({ "refreshToken": refresh_token }).to_string();
    app.request_with_token(Method::POST, "/api/auth/refresh", Some(&body), None)
        .await
}

async fn me(app: &TestApp, access_token: &Value) -> TestResponse {
    app.request_with_token(Method::GET, "/api/auth/me", None, access_token.as_str())
        .await
}

fn assert_unauthorized(response: &TestResponse, message: &str) {
    assert_eq!(
        response.status,
        StatusCode::UNAUTHORIZED,
        "{:?}",
        response.body
    );
    assert_eq!(response.body, json!({ "error": message }));
    assert_eq!(response.headers[header::WWW_AUTHENTICATE], "Bearer");
}

#[tokio::test]
async fn password_sign_in_issues_tokens_for_the_user() {
    let app = TestApp::new().await;
    // Email addresses are matched without case and surrounding spaces.
    let response = sign_in(&app, "  Alice@Example.com ", PASSWORD).await;

    assert_eq!(response.status, StatusCode::OK, "{:?}", response.body);
    let body = &response.body;
    assert_eq!(body["tokenType"], "Bearer");
    assert_eq!(body["expiresIn"], 900);
    assert!(body["accessToken"].as_str().unwrap().split('.').count() == 3);
    assert_eq!(body["refreshToken"].as_str().unwrap().len(), 43);
    let expected_user = json!({
        "id": app.user.id.to_string(),
        "email": "alice@example.com",
        "displayName": "alice",
        "role": "USER",
    });
    assert_eq!(body["user"], expected_user);

    // The access token authenticates API calls.
    let current = me(&app, &body["accessToken"]).await;
    assert_eq!(current.status, StatusCode::OK);
    assert_eq!(current.body, expected_user);
}

#[tokio::test]
async fn wrong_passwords_and_unknown_emails_get_the_same_401() {
    let app = TestApp::new().await;
    let message = "Try another email address or password.";
    assert_unauthorized(
        &sign_in(&app, "alice@example.com", "wrong password").await,
        message,
    );
    assert_unauthorized(
        &sign_in(&app, "nobody@example.com", PASSWORD).await,
        message,
    );
    let too_long = "x".repeat(2000);
    assert_unauthorized(
        &sign_in(&app, "alice@example.com", &too_long).await,
        message,
    );
}

#[tokio::test]
async fn sign_in_validates_the_body() {
    let app = TestApp::new().await;
    let response = app
        .request_with_token(Method::POST, "/api/auth/password", Some("{}"), None)
        .await;
    assert_eq!(response.status, StatusCode::BAD_REQUEST);
    assert_eq!(
        response.body["issues"],
        json!([
            { "path": "email", "message": "Email address is required" },
            { "path": "password", "message": "Password is required" },
        ])
    );

    let response = sign_in(&app, " ", PASSWORD).await;
    assert_eq!(response.status, StatusCode::BAD_REQUEST);

    let response = app
        .request_with_token(
            Method::POST,
            "/api/auth/password",
            Some("{\"email\":"),
            None,
        )
        .await;
    assert_eq!(response.status, StatusCode::BAD_REQUEST);
    assert_eq!(
        response.body,
        json!({ "error": "Malformed JSON in request body" })
    );
}

#[tokio::test]
async fn refresh_rotates_tokens_and_detects_reuse() {
    let app = TestApp::new().await;
    let signed_in = sign_in(&app, "alice@example.com", PASSWORD).await.body;
    let first = &signed_in["refreshToken"];

    let rotated = refresh(&app, first).await;
    assert_eq!(rotated.status, StatusCode::OK, "{:?}", rotated.body);
    let second = &rotated.body["refreshToken"];
    assert_ne!(second, first);
    assert_eq!(
        me(&app, &rotated.body["accessToken"]).await.status,
        StatusCode::OK
    );

    // Replaying the used token revokes the whole family, including the new one.
    let message = "Invalid or expired refresh token";
    assert_unauthorized(&refresh(&app, first).await, message);
    assert_unauthorized(&refresh(&app, second).await, message);

    // Signing in again starts a new family.
    let again = sign_in(&app, "alice@example.com", PASSWORD).await.body;
    assert_eq!(
        refresh(&app, &again["refreshToken"]).await.status,
        StatusCode::OK
    );
}

#[tokio::test]
async fn refresh_rejects_unknown_expired_and_missing_tokens() {
    let app = TestApp::new().await;
    let message = "Invalid or expired refresh token";
    assert_unauthorized(&refresh(&app, &json!("not-a-token")).await, message);

    let signed_in = sign_in(&app, "alice@example.com", PASSWORD).await.body;
    let mut db = app.db.clone();
    toasty::sql::statement("UPDATE refresh_tokens SET expires_at = now() - interval '1 second'")
        .exec(&mut db)
        .await
        .unwrap();
    assert_unauthorized(&refresh(&app, &signed_in["refreshToken"]).await, message);

    let response = app
        .request_with_token(Method::POST, "/api/auth/refresh", Some("{}"), None)
        .await;
    assert_eq!(response.status, StatusCode::BAD_REQUEST);
    assert_eq!(
        response.body["issues"],
        json!([{ "path": "refreshToken", "message": "Refresh token is required" }])
    );
}

#[tokio::test]
async fn logout_revokes_the_refresh_token() {
    let app = TestApp::new().await;
    let signed_in = sign_in(&app, "alice@example.com", PASSWORD).await.body;
    let body = json!({ "refreshToken": signed_in["refreshToken"] }).to_string();

    let response = app
        .request_with_token(Method::POST, "/api/auth/logout", Some(&body), None)
        .await;
    assert_eq!(response.status, StatusCode::NO_CONTENT);
    assert_unauthorized(
        &refresh(&app, &signed_in["refreshToken"]).await,
        "Invalid or expired refresh token",
    );

    // Unknown tokens are accepted too, so the response reveals nothing.
    let unknown = json!({ "refreshToken": "unknown" }).to_string();
    let response = app
        .request_with_token(Method::POST, "/api/auth/logout", Some(&unknown), None)
        .await;
    assert_eq!(response.status, StatusCode::NO_CONTENT);
}

#[tokio::test]
async fn protected_endpoints_require_a_valid_access_token() {
    let app = TestApp::new().await;
    for path in ["/api/tasks", "/api/auth/me"] {
        let missing = app.request_with_token(Method::GET, path, None, None).await;
        assert_unauthorized(&missing, "Bearer access token required");

        let invalid = app
            .request_with_token(Method::GET, path, None, Some("not.a.jwt"))
            .await;
        assert_unauthorized(&invalid, "Invalid or expired access token");
    }

    let expired = app
        .keys
        .sign_access_token(
            app.user.id,
            jiff::Timestamp::now() - jiff::SignedDuration::from_hours(1),
        )
        .unwrap();
    let response = app
        .request_with_token(Method::GET, "/api/tasks", None, Some(&expired))
        .await;
    assert_unauthorized(&response, "Invalid or expired access token");

    // A token for a deleted user stops working at once.
    let bob = app.create_user("bob@example.com", UserRole::User).await;
    let mut db = app.db.clone();
    toasty::sql::statement("DELETE FROM users WHERE id = $1")
        .bind(bob.id)
        .exec(&mut db)
        .await
        .unwrap();
    let response = app.as_user(&bob).get("/api/tasks").await;
    assert_unauthorized(&response, "Invalid or expired access token");
}

#[tokio::test]
async fn database_foreign_keys_cascade_user_deletion() {
    let app = TestApp::new().await;
    app.create_task("Mine").await;
    sign_in(&app, "alice@example.com", PASSWORD).await;

    let mut db = app.db.clone();
    toasty::sql::statement("DELETE FROM users WHERE id = $1")
        .bind(app.user.id)
        .exec(&mut db)
        .await
        .unwrap();
    for table in [
        "tasks",
        "user_identities",
        "password_credentials",
        "refresh_tokens",
    ] {
        let rows = toasty::sql::query(format!("SELECT count(*) AS n FROM {table}"))
            .exec(&mut db)
            .await
            .unwrap();
        assert!(
            format!("{rows:?}").contains("[I64(0)]"),
            "{table}: {rows:?}"
        );
    }
}
