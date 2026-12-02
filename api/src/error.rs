//! API errors and their JSON bodies (`Error` / `ValidationError` in openapi.yaml).

use axum::{
    Json,
    http::{StatusCode, header},
    response::{IntoResponse, Response},
};
use serde::Serialize;
use serde_json::json;

/// A field-level validation problem. `path` is dot-separated, empty for the whole body.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ValidationIssue {
    pub path: String,
    pub message: String,
}

impl ValidationIssue {
    pub fn new(path: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            path: path.into(),
            message: message.into(),
        }
    }
}

#[derive(Debug)]
pub enum AppError {
    /// 401 with `WWW-Authenticate: Bearer` and the given message.
    Unauthorized(&'static str),
    /// 404 with the given message (e.g. "Task not found").
    NotFound(&'static str),
    /// 400 for a body that is not valid JSON.
    MalformedJson,
    /// 400 with per-field issues.
    Validation(Vec<ValidationIssue>),
    /// 500. Only the error kind is logged, never the message.
    Internal { kind: &'static str },
}

impl From<toasty::Error> for AppError {
    fn from(error: toasty::Error) -> Self {
        Self::Internal {
            kind: toasty_error_kind(&error),
        }
    }
}

/// A loggable classification of a Toasty error. Messages are not logged: they
/// can contain SQL fragments or submitted values.
fn toasty_error_kind(error: &toasty::Error) -> &'static str {
    if error.is_connection_pool() {
        "db.connection_pool"
    } else if error.is_connection_lost() {
        "db.connection_lost"
    } else if error.is_driver_operation_failed() {
        "db.driver_operation_failed"
    } else if error.is_record_not_found() {
        "db.record_not_found"
    } else if error.is_invalid_record_count() {
        "db.invalid_record_count"
    } else if error.is_type_conversion() {
        "db.type_conversion"
    } else {
        "db.other"
    }
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        match self {
            Self::Unauthorized(message) => (
                StatusCode::UNAUTHORIZED,
                [(header::WWW_AUTHENTICATE, "Bearer")],
                Json(json!({ "error": message })),
            )
                .into_response(),
            Self::NotFound(message) => {
                (StatusCode::NOT_FOUND, Json(json!({ "error": message }))).into_response()
            }
            Self::MalformedJson => (
                StatusCode::BAD_REQUEST,
                Json(json!({ "error": "Malformed JSON in request body" })),
            )
                .into_response(),
            Self::Validation(issues) => (
                StatusCode::BAD_REQUEST,
                Json(json!({ "error": "Request validation failed", "issues": issues })),
            )
                .into_response(),
            Self::Internal { kind } => {
                tracing::error!(message = "request.failed", error_kind = kind);
                (
                    StatusCode::INTERNAL_SERVER_ERROR,
                    Json(json!({ "error": "Internal Server Error" })),
                )
                    .into_response()
            }
        }
    }
}
