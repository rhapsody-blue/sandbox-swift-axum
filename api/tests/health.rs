mod common;

use axum::http::StatusCode;
use common::TestApp;
use serde_json::json;

#[tokio::test]
async fn health_returns_ok_with_a_request_id() {
    let app = TestApp::new().await;
    let response = app.get("/api/health").await;

    assert_eq!(response.status, StatusCode::OK);
    assert_eq!(response.body, json!({ "status": "ok" }));
    assert!(response.headers.contains_key("x-request-id"));
}

#[tokio::test]
async fn unknown_routes_return_json_404() {
    let app = TestApp::new().await;
    let response = app.get("/api/nope").await;

    assert_eq!(response.status, StatusCode::NOT_FOUND);
    assert_eq!(response.body, json!({ "error": "Not Found" }));
}
