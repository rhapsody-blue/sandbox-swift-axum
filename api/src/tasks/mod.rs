//! Task resource: model, request validation, response shape, and handlers.

pub mod handlers;
pub mod model;
pub mod response;
pub mod validation;

pub use model::{Task, TaskPriority, TaskStatus};

use axum::{Router, routing::get};

use crate::state::AppState;

/// Routes mounted at `/api/tasks`.
pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/", get(handlers::list_tasks).post(handlers::create_task))
        .route(
            "/{id}",
            get(handlers::get_task)
                .put(handlers::update_task)
                .delete(handlers::delete_task),
        )
}
