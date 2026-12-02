//! Request validation for the task endpoints (`CreateTask` / `UpdateTask` in
//! openapi.yaml). Messages follow sandbox-bun-hono-react-router. The CHECK
//! constraints in `db/migrations/0000_create_tasks.sql` mirror these limits.

use serde_json::{Map, Value};

use super::TaskStatus;
use crate::error::{AppError, ValidationIssue};

pub const TITLE_MAX_LENGTH: usize = 200;
pub const DESCRIPTION_MAX_LENGTH: usize = 2000;

#[derive(Debug, PartialEq, Eq)]
pub struct CreateTask {
    pub title: String,
    pub description: Option<String>,
}

/// Fields that are `None` are left unchanged. `description: Some(None)` clears it.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct UpdateTask {
    pub title: Option<String>,
    pub description: Option<Option<String>>,
    pub status: Option<TaskStatus>,
}

impl UpdateTask {
    pub fn is_empty(&self) -> bool {
        self.title.is_none() && self.description.is_none() && self.status.is_none()
    }
}

/// Unknown keys are ignored (like zod's default object parsing).
pub fn parse_create(body: &Value) -> Result<CreateTask, AppError> {
    let object = as_object(body)?;
    let mut issues = Vec::new();

    let title = match object.get("title") {
        None => {
            issues.push(ValidationIssue::new("title", "Title is required"));
            None
        }
        Some(value) => title(value, &mut issues),
    };
    let description = match object.get("description") {
        None => None,
        Some(value) => description(value, false, &mut issues).flatten(),
    };

    match title {
        Some(title) if issues.is_empty() => Ok(CreateTask { title, description }),
        _ => Err(AppError::Validation(issues)),
    }
}

pub fn parse_update(body: &Value) -> Result<UpdateTask, AppError> {
    let object = as_object(body)?;
    let mut issues = Vec::new();

    let title = object
        .get("title")
        .and_then(|value| title(value, &mut issues));
    let description = object
        .get("description")
        .and_then(|value| description(value, true, &mut issues));
    let status = object
        .get("status")
        .and_then(|value| status(value, &mut issues));

    if issues.is_empty() {
        Ok(UpdateTask {
            title,
            description,
            status,
        })
    } else {
        Err(AppError::Validation(issues))
    }
}

fn as_object(body: &Value) -> Result<&Map<String, Value>, AppError> {
    body.as_object()
        .ok_or_else(|| AppError::Validation(vec![ValidationIssue::new("", "Expected an object")]))
}

/// Trims surrounding whitespace, then checks 1–200 characters.
fn title(value: &Value, issues: &mut Vec<ValidationIssue>) -> Option<String> {
    let Some(raw) = value.as_str() else {
        issues.push(ValidationIssue::new("title", "Title must be a string"));
        return None;
    };
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        issues.push(ValidationIssue::new("title", "Title is required"));
        return None;
    }
    // Characters, like PostgreSQL's char_length in the CHECK constraint.
    if trimmed.chars().count() > TITLE_MAX_LENGTH {
        issues.push(ValidationIssue::new(
            "title",
            format!("Title must be {TITLE_MAX_LENGTH} characters or fewer"),
        ));
        return None;
    }
    Some(trimmed.to_owned())
}

/// Not trimmed (as in the Hono contract). `null` is accepted only on update,
/// where it clears the description: the outer `Option` is "present".
fn description(
    value: &Value,
    nullable: bool,
    issues: &mut Vec<ValidationIssue>,
) -> Option<Option<String>> {
    match value {
        Value::Null if nullable => Some(None),
        Value::String(text) if text.chars().count() > DESCRIPTION_MAX_LENGTH => {
            issues.push(ValidationIssue::new(
                "description",
                format!("Description must be {DESCRIPTION_MAX_LENGTH} characters or fewer"),
            ));
            None
        }
        Value::String(text) => Some(Some(text.clone())),
        _ => {
            issues.push(ValidationIssue::new(
                "description",
                "Description must be a string",
            ));
            None
        }
    }
}

fn status(value: &Value, issues: &mut Vec<ValidationIssue>) -> Option<TaskStatus> {
    let parsed = value.as_str().and_then(TaskStatus::parse);
    if parsed.is_none() {
        issues.push(ValidationIssue::new(
            "status",
            "Status must be one of TODO, IN_PROGRESS, DONE",
        ));
    }
    parsed
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn issues(result: Result<impl std::fmt::Debug, AppError>) -> Vec<(String, String)> {
        match result {
            Err(AppError::Validation(issues)) => issues
                .into_iter()
                .map(|issue| (issue.path, issue.message))
                .collect(),
            other => panic!("expected validation issues, got {other:?}"),
        }
    }

    fn issue(path: &str, message: &str) -> (String, String) {
        (path.to_owned(), message.to_owned())
    }

    #[test]
    fn create_trims_the_title_and_keeps_the_description() {
        let task =
            parse_create(&json!({ "title": "  Write docs ", "description": " as is " })).unwrap();
        assert_eq!(
            task,
            CreateTask {
                title: "Write docs".to_owned(),
                description: Some(" as is ".to_owned()),
            }
        );
    }

    #[test]
    fn create_ignores_unknown_keys_and_status() {
        let task =
            parse_create(&json!({ "title": "A", "status": "DONE", "ownerId": "x" })).unwrap();
        assert_eq!(task.title, "A");
        assert_eq!(task.description, None);
    }

    #[test]
    fn create_requires_a_non_blank_title() {
        assert_eq!(
            issues(parse_create(&json!({}))),
            [issue("title", "Title is required")]
        );
        assert_eq!(
            issues(parse_create(&json!({ "title": "   " }))),
            [issue("title", "Title is required")]
        );
        assert_eq!(
            issues(parse_create(&json!({ "title": 1 }))),
            [issue("title", "Title must be a string")]
        );
    }

    #[test]
    fn title_length_is_counted_in_characters_after_trimming() {
        assert!(parse_create(&json!({ "title": format!(" {} ", "あ".repeat(200)) })).is_ok());
        assert_eq!(
            issues(parse_create(&json!({ "title": "a".repeat(201) }))),
            [issue("title", "Title must be 200 characters or fewer")]
        );
    }

    #[test]
    fn create_rejects_null_and_long_descriptions_and_reports_every_issue() {
        assert_eq!(
            issues(parse_create(&json!({ "description": null }))),
            [
                issue("title", "Title is required"),
                issue("description", "Description must be a string"),
            ]
        );
        assert_eq!(
            issues(parse_create(
                &json!({ "title": "A", "description": "a".repeat(2001) })
            )),
            [issue(
                "description",
                "Description must be 2000 characters or fewer"
            )]
        );
    }

    #[test]
    fn bodies_must_be_objects() {
        assert_eq!(
            issues(parse_create(&json!([]))),
            [issue("", "Expected an object")]
        );
        assert_eq!(
            issues(parse_update(&json!("x"))),
            [issue("", "Expected an object")]
        );
    }

    #[test]
    fn update_distinguishes_absent_null_and_present_fields() {
        assert!(parse_update(&json!({})).unwrap().is_empty());
        assert_eq!(
            parse_update(&json!({ "description": null })).unwrap(),
            UpdateTask {
                description: Some(None),
                ..Default::default()
            }
        );
        assert_eq!(
            parse_update(&json!({ "title": " B ", "description": "d", "status": "IN_PROGRESS" }))
                .unwrap(),
            UpdateTask {
                title: Some("B".to_owned()),
                description: Some(Some("d".to_owned())),
                status: Some(TaskStatus::InProgress),
            }
        );
    }

    #[test]
    fn update_validates_present_fields() {
        assert_eq!(
            issues(parse_update(&json!({ "title": null, "status": "todo" }))),
            [
                issue("title", "Title must be a string"),
                issue("status", "Status must be one of TODO, IN_PROGRESS, DONE"),
            ]
        );
    }
}
