mod common;

use api::tasks::Task;
use axum::http::{Method, StatusCode};
use common::TestApp;
use serde_json::{Value, json};

const MISSING_ID: &str = "0196f0b4-8a4e-7c1a-9b2f-2d1e0c9a7b11";

fn issue(path: &str, message: &str) -> Value {
    json!({ "path": path, "message": message })
}

fn is_iso_millis(value: &Value) -> bool {
    // e.g. 2026-12-02T12:00:00.123Z
    value.as_str().is_some_and(|text| {
        text.len() == 24 && text.ends_with('Z') && text.parse::<jiff::Timestamp>().is_ok()
    })
}

#[tokio::test]
async fn create_returns_201_with_the_full_task_shape() {
    let app = TestApp::new().await;
    let response = app
        .post(
            "/api/tasks",
            json!({ "title": "  Write docs  ", "description": "First draft" }),
        )
        .await;

    assert_eq!(response.status, StatusCode::CREATED);
    let task = &response.body;
    let keys: Vec<_> = task
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect();
    assert_eq!(
        keys,
        [
            "createdAt",
            "description",
            "dueDate",
            "id",
            "priority",
            "status",
            "title",
            "updatedAt"
        ]
    );
    assert!(task["id"].as_str().unwrap().parse::<uuid::Uuid>().is_ok());
    assert_eq!(task["title"], "Write docs");
    assert_eq!(task["description"], "First draft");
    assert_eq!(task["status"], "TODO");
    assert_eq!(task["priority"], "MEDIUM");
    assert_eq!(task["dueDate"], Value::Null);
    assert!(is_iso_millis(&task["createdAt"]), "{task}");
    assert!(is_iso_millis(&task["updatedAt"]), "{task}");
}

#[tokio::test]
async fn create_without_description_stores_null_and_ignores_status() {
    let app = TestApp::new().await;
    let response = app
        .post("/api/tasks", json!({ "title": "A", "status": "DONE" }))
        .await;

    assert_eq!(response.status, StatusCode::CREATED);
    assert_eq!(response.body["description"], Value::Null);
    assert_eq!(response.body["status"], "TODO");
}

#[tokio::test]
async fn create_rejects_invalid_bodies_with_every_issue() {
    let app = TestApp::new().await;
    let response = app
        .post(
            "/api/tasks",
            json!({ "title": " ", "description": "x".repeat(2001) }),
        )
        .await;

    assert_eq!(response.status, StatusCode::BAD_REQUEST);
    assert_eq!(
        response.body,
        json!({
            "error": "Request validation failed",
            "issues": [
                issue("title", "Title is required"),
                issue("description", "Description must be 2000 characters or fewer"),
            ],
        })
    );
    assert_eq!(app.get("/api/tasks").await.body, json!([]));
}

#[tokio::test]
async fn malformed_json_returns_400() {
    let app = TestApp::new().await;
    let created = app.create_task("A").await;

    for (method, path) in [
        (Method::POST, "/api/tasks".to_owned()),
        (
            Method::PUT,
            format!("/api/tasks/{}", created["id"].as_str().unwrap()),
        ),
    ] {
        let response = app.request(method, &path, Some("{\"title\":")).await;
        assert_eq!(response.status, StatusCode::BAD_REQUEST);
        assert_eq!(
            response.body,
            json!({ "error": "Malformed JSON in request body" })
        );
    }
}

#[tokio::test]
async fn list_returns_tasks_newest_first() {
    let app = TestApp::new().await;
    assert_eq!(app.get("/api/tasks").await.body, json!([]));

    app.create_task("First").await;
    app.create_task("Second").await;
    app.create_task("Third").await;

    let response = app.get("/api/tasks").await;
    assert_eq!(response.status, StatusCode::OK);
    let titles: Vec<_> = response
        .body
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["title"].clone())
        .collect();
    assert_eq!(titles, [json!("Third"), json!("Second"), json!("First")]);
}

#[tokio::test]
async fn get_returns_the_task_or_404() {
    let app = TestApp::new().await;
    let created = app.create_task("Find me").await;
    let id = created["id"].as_str().unwrap();

    let response = app.get(&format!("/api/tasks/{id}")).await;
    assert_eq!(response.status, StatusCode::OK);
    assert_eq!(response.body, created);

    for missing in [MISSING_ID, "not-a-uuid"] {
        let response = app.get(&format!("/api/tasks/{missing}")).await;
        assert_eq!(response.status, StatusCode::NOT_FOUND, "{missing}");
        assert_eq!(response.body, json!({ "error": "Task not found" }));
    }
}

#[tokio::test]
async fn update_changes_only_the_given_fields() {
    let app = TestApp::new().await;
    let created = app
        .post(
            "/api/tasks",
            json!({ "title": "Original", "description": "Keep me" }),
        )
        .await
        .body;
    let path = format!("/api/tasks/{}", created["id"].as_str().unwrap());

    let response = app.put(&path, json!({ "status": "IN_PROGRESS" })).await;
    assert_eq!(response.status, StatusCode::OK);
    assert_eq!(response.body["title"], "Original");
    assert_eq!(response.body["description"], "Keep me");
    assert_eq!(response.body["status"], "IN_PROGRESS");
    assert_eq!(response.body["createdAt"], created["createdAt"]);
    assert_ne!(response.body["updatedAt"], created["updatedAt"]);

    let response = app
        .put(&path, json!({ "title": "  Renamed ", "description": null }))
        .await;
    assert_eq!(response.status, StatusCode::OK);
    assert_eq!(response.body["title"], "Renamed");
    assert_eq!(response.body["description"], Value::Null);
    assert_eq!(response.body["status"], "IN_PROGRESS");

    // The response matches what was stored.
    assert_eq!(app.get(&path).await.body, response.body);

    // An empty body changes nothing.
    let unchanged = app.put(&path, json!({})).await;
    assert_eq!(unchanged.status, StatusCode::OK);
    assert_eq!(unchanged.body, response.body);
}

#[tokio::test]
async fn update_validates_before_looking_up_the_task() {
    let app = TestApp::new().await;
    let created = app.create_task("A").await;
    let path = format!("/api/tasks/{}", created["id"].as_str().unwrap());

    let response = app
        .put(&path, json!({ "title": "", "status": "ARCHIVED" }))
        .await;
    assert_eq!(response.status, StatusCode::BAD_REQUEST);
    assert_eq!(
        response.body["issues"],
        json!([
            issue("title", "Title is required"),
            issue("status", "Status must be one of TODO, IN_PROGRESS, DONE"),
        ])
    );
    assert_eq!(app.get(&path).await.body, created);

    let response = app
        .put(&format!("/api/tasks/{MISSING_ID}"), json!({ "title": 1 }))
        .await;
    assert_eq!(response.status, StatusCode::BAD_REQUEST);

    let response = app
        .put(&format!("/api/tasks/{MISSING_ID}"), json!({ "title": "B" }))
        .await;
    assert_eq!(response.status, StatusCode::NOT_FOUND);
    assert_eq!(response.body, json!({ "error": "Task not found" }));
}

#[tokio::test]
async fn delete_returns_204_then_404() {
    let app = TestApp::new().await;
    let created = app.create_task("Remove me").await;
    let path = format!("/api/tasks/{}", created["id"].as_str().unwrap());

    let response = app.delete(&path).await;
    assert_eq!(response.status, StatusCode::NO_CONTENT);
    assert_eq!(response.body, Value::Null);

    assert_eq!(app.get(&path).await.status, StatusCode::NOT_FOUND);
    let again = app.delete(&path).await;
    assert_eq!(again.status, StatusCode::NOT_FOUND);
    assert_eq!(again.body, json!({ "error": "Task not found" }));
    assert_eq!(
        app.delete("/api/tasks/not-a-uuid").await.status,
        StatusCode::NOT_FOUND
    );
}

#[tokio::test]
async fn database_check_constraints_back_up_the_validation() {
    let app = TestApp::new().await;
    let mut db = app.db.clone();

    // Bypass the API's validation: the CHECK constraint still rejects it.
    let result = toasty::create!(Task {
        owner_id: app.user.id,
        title: "x".repeat(201)
    })
    .exec(&mut db)
    .await;
    assert!(result.is_err());

    let result = toasty::sql::statement("UPDATE tasks SET status = 'ARCHIVED'")
        .exec(&mut db)
        .await;
    assert!(result.is_ok(), "no rows yet, nothing to violate");
    app.create_task("A").await;
    let result = toasty::sql::statement("UPDATE tasks SET status = 'ARCHIVED'")
        .exec(&mut db)
        .await;
    assert!(result.is_err());
}

#[tokio::test]
async fn database_errors_return_a_generic_500() {
    let app = TestApp::new().await;
    let mut db = app.db.clone();
    toasty::sql::statement("DROP TABLE tasks")
        .exec(&mut db)
        .await
        .unwrap();

    let response = app.get("/api/tasks").await;
    assert_eq!(response.status, StatusCode::INTERNAL_SERVER_ERROR);
    assert_eq!(response.body, json!({ "error": "Internal Server Error" }));
}
