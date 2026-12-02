//! Handlers for `/api/tasks` (operation IDs as in openapi.yaml).

use axum::{
    Json,
    extract::{Path, State},
    http::StatusCode,
};
use toasty::stmt::Uuid;

use super::{
    Task,
    response::TaskResponse,
    validation::{parse_create, parse_update},
};
use crate::{error::AppError, json::JsonBody, state::AppState};

const TASK_NOT_FOUND: AppError = AppError::NotFound("Task not found");

/// listTasks: every task, newest first.
pub async fn list_tasks(
    State(state): State<AppState>,
) -> Result<Json<Vec<TaskResponse>>, AppError> {
    let mut db = state.db.clone();
    let tasks = Task::all()
        .order_by(Task::fields().created_at().desc())
        .exec(&mut db)
        .await?;
    Ok(Json(tasks.iter().map(TaskResponse::from).collect()))
}

/// getTask
pub async fn get_task(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<TaskResponse>, AppError> {
    let mut db = state.db.clone();
    let task = load_task(&mut db, &id).await?;
    Ok(Json(TaskResponse::from(&task)))
}

/// createTask
pub async fn create_task(
    State(state): State<AppState>,
    JsonBody(body): JsonBody,
) -> Result<(StatusCode, Json<TaskResponse>), AppError> {
    let input = parse_create(&body)?;
    let mut db = state.db.clone();
    let task = toasty::create!(Task {
        title: input.title,
        description: input.description,
    })
    .exec(&mut db)
    .await?;
    tracing::info!(message = "task.created", task_id = %task.id);
    Ok((StatusCode::CREATED, Json(TaskResponse::from(&task))))
}

/// updateTask: a partial update; absent fields stay unchanged.
pub async fn update_task(
    State(state): State<AppState>,
    Path(id): Path<String>,
    JsonBody(body): JsonBody,
) -> Result<Json<TaskResponse>, AppError> {
    // Validate before loading, so an invalid body is a 400 even for unknown IDs
    // (the order of the Hono handler chain).
    let input = parse_update(&body)?;
    let mut db = state.db.clone();
    let mut task = load_task(&mut db, &id).await?;

    if !input.is_empty() {
        let mut update = task.update();
        if let Some(title) = input.title {
            update = update.title(title);
        }
        if let Some(description) = input.description {
            update = update.description(description);
        }
        if let Some(status) = input.status {
            update = update.status(status);
        }
        update.exec(&mut db).await.map_err(not_found_or_internal)?;
        tracing::info!(message = "task.updated", task_id = %task.id);
    }
    Ok(Json(TaskResponse::from(&task)))
}

/// deleteTask
pub async fn delete_task(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<StatusCode, AppError> {
    let mut db = state.db.clone();
    let task = load_task(&mut db, &id).await?;
    let task_id = task.id;
    task.delete()
        .exec(&mut db)
        .await
        .map_err(not_found_or_internal)?;
    tracing::info!(message = "task.deleted", task_id = %task_id);
    Ok(StatusCode::NO_CONTENT)
}

/// Loads a task by its path ID. IDs that are not UUIDs are treated like
/// missing tasks (404), not as validation errors.
async fn load_task(db: &mut toasty::Db, id: &str) -> Result<Task, AppError> {
    let id: Uuid = id.parse().map_err(|_| TASK_NOT_FOUND)?;
    Task::get_by_id(db, &id)
        .await
        .map_err(not_found_or_internal)
}

fn not_found_or_internal(error: toasty::Error) -> AppError {
    if error.is_record_not_found() {
        TASK_NOT_FOUND
    } else {
        error.into()
    }
}
