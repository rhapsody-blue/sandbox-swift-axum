//! JSON request bodies with the contract's error shapes.

use axum::{
    body::Bytes,
    extract::{FromRequest, Request},
};
use serde_json::{Map, Value};

use crate::error::{AppError, ValidationIssue};

/// A request body parsed as untyped JSON. Invalid JSON becomes
/// `400 { "error": "Malformed JSON in request body" }`; the handler validates
/// the value itself so it can report every field issue at once.
pub struct JsonBody(pub Value);

impl<S: Send + Sync> FromRequest<S> for JsonBody {
    type Rejection = AppError;

    async fn from_request(request: Request, state: &S) -> Result<Self, Self::Rejection> {
        let bytes = Bytes::from_request(request, state)
            .await
            .map_err(|_| AppError::MalformedJson)?;
        serde_json::from_slice(&bytes)
            .map(JsonBody)
            .map_err(|_| AppError::MalformedJson)
    }
}

/// The body as a JSON object, or a validation error for the whole body.
pub fn as_object(body: &Value) -> Result<&Map<String, Value>, AppError> {
    body.as_object()
        .ok_or_else(|| AppError::Validation(vec![ValidationIssue::new("", "Expected an object")]))
}
