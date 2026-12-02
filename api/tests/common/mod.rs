//! Shared helpers for integration tests.
//!
//! Each `TestApp` gets its own freshly created database on the `postgres-test`
//! server with every migration applied, so tests run in parallel without
//! sharing rows. The databases live on tmpfs and disappear with the container.

#![allow(dead_code)]

use api::{app, db, state::AppState};
use axum::{
    Router,
    body::Body,
    http::{HeaderMap, Method, Request, StatusCode, header},
};
use http_body_util::BodyExt;
use serde_json::Value;
use tower::ServiceExt;

pub struct TestApp {
    pub router: Router,
    pub db: toasty::Db,
}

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

        Self {
            router: app::router(AppState { db: db.clone() }),
            db,
        }
    }

    pub async fn request(&self, method: Method, path: &str, body: Option<&str>) -> TestResponse {
        let builder = Request::builder().method(method).uri(path);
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
