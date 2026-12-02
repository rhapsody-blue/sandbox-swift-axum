//! Shared helpers for integration tests.
//!
//! Each `TestApp` gets its own freshly created database on the `postgres-test`
//! server with every migration applied, so tests run in parallel without
//! sharing rows. The databases live on tmpfs and disappear with the container.
//!
//! Requests are sent as `TestApp::user` (alice@example.com, password
//! `password`) with a bearer access token; `as_user` switches the caller and
//! `request_with_token` sends any (or no) `Authorization` header.

#![allow(dead_code)]

use std::sync::Arc;

use api::{
    app,
    auth::TokenKeys,
    db,
    state::AppState,
    users::{self, UserRole},
};
use axum::{
    Router,
    body::Body,
    http::{HeaderMap, Method, Request, StatusCode, header},
};
use http_body_util::BodyExt;
use serde_json::Value;
use toasty::stmt::Uuid;
use tower::ServiceExt;

pub const TEST_SECRET: &[u8] = b"test-only-jwt-secret-0123456789abcdef";
pub const PASSWORD: &str = "password";

#[derive(Clone)]
pub struct TestApp {
    pub router: Router,
    pub db: toasty::Db,
    pub keys: Arc<TokenKeys>,
    /// The caller of `get` / `post` / `put` / `delete`.
    pub user: TestUser,
}

#[derive(Debug, Clone)]
pub struct TestUser {
    pub id: Uuid,
    pub email: String,
    pub access_token: String,
}

#[derive(Debug)]
pub struct TestResponse {
    pub status: StatusCode,
    pub headers: HeaderMap,
    pub body: Value,
}

impl TestApp {
    pub async fn new() -> Self {
        let base_url = std::env::var("TEST_DATABASE_URL").expect(
            "TEST_DATABASE_URL must be set (use `docker compose --profile test run --rm test`)",
        );
        let name = format!("test_{}", uuid::Uuid::new_v4().simple());

        // Create the database through the server's default test database.
        let mut admin = db::connect(&base_url)
            .await
            .expect("connect to the test server");
        toasty::sql::statement(format!("CREATE DATABASE \"{name}\""))
            .exec(&mut admin)
            .await
            .expect("create test database");

        let url = match base_url.rsplit_once('/') {
            Some((server, _)) => format!("{server}/{name}"),
            None => panic!("TEST_DATABASE_URL must end with a database name"),
        };
        let db = db::connect(&url)
            .await
            .expect("connect to the test database");
        db::migrate(&db).await.expect("migrate the test database");

        let keys = Arc::new(TokenKeys::from_secret(TEST_SECRET).unwrap());
        let router = app::router(AppState {
            db: db.clone(),
            tokens: keys.clone(),
        });
        let mut app = Self {
            router,
            db,
            keys,
            user: TestUser {
                id: Uuid::nil(),
                email: String::new(),
                access_token: String::new(),
            },
        };
        app.user = app.create_user("alice@example.com", UserRole::User).await;
        app
    }

    /// Creates a user with the password `PASSWORD` and a valid access token.
    pub async fn create_user(&self, email: &str, role: UserRole) -> TestUser {
        let mut db = self.db.clone();
        let name = email.split('@').next().unwrap();
        let user = users::create_password_user(&mut db, email, PASSWORD, name, role)
            .await
            .expect("create user");
        TestUser {
            id: user.id,
            email: email.to_owned(),
            access_token: self.access_token_for(user.id),
        }
    }

    pub fn access_token_for(&self, user_id: Uuid) -> String {
        self.keys
            .sign_access_token(user_id, jiff::Timestamp::now())
            .unwrap()
    }

    /// The same app, calling as `user`.
    pub fn as_user(&self, user: &TestUser) -> Self {
        Self {
            user: user.clone(),
            ..self.clone()
        }
    }

    pub async fn request(&self, method: Method, path: &str, body: Option<&str>) -> TestResponse {
        let token = self.user.access_token.clone();
        self.request_with_token(method, path, body, Some(&token))
            .await
    }

    pub async fn request_with_token(
        &self,
        method: Method,
        path: &str,
        body: Option<&str>,
        token: Option<&str>,
    ) -> TestResponse {
        let mut builder = Request::builder().method(method).uri(path);
        if let Some(token) = token {
            builder = builder.header(header::AUTHORIZATION, format!("Bearer {token}"));
        }
        let request = match body {
            Some(body) => builder
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(body.to_owned())),
            None => builder.body(Body::empty()),
        }
        .unwrap();

        let response = self.router.clone().oneshot(request).await.unwrap();
        let status = response.status();
        let headers = response.headers().clone();
        let bytes = response.into_body().collect().await.unwrap().to_bytes();
        let body = if bytes.is_empty() {
            Value::Null
        } else {
            serde_json::from_slice(&bytes).expect("JSON response body")
        };
        TestResponse {
            status,
            headers,
            body,
        }
    }

    pub async fn get(&self, path: &str) -> TestResponse {
        self.request(Method::GET, path, None).await
    }

    pub async fn post(&self, path: &str, body: Value) -> TestResponse {
        self.request(Method::POST, path, Some(&body.to_string()))
            .await
    }

    pub async fn put(&self, path: &str, body: Value) -> TestResponse {
        self.request(Method::PUT, path, Some(&body.to_string()))
            .await
    }

    pub async fn delete(&self, path: &str) -> TestResponse {
        self.request(Method::DELETE, path, None).await
    }

    /// Creates a task through the API and returns its JSON.
    pub async fn create_task(&self, title: &str) -> Value {
        let response = self
            .post("/api/tasks", serde_json::json!({ "title": title }))
            .await;
        assert_eq!(response.status, StatusCode::CREATED, "{:?}", response.body);
        response.body
    }
}
