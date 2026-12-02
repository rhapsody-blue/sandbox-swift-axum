//! The `Task` response body. Only the fields listed here are serialized, so
//! columns added later (such as `owner_id`) are never exposed implicitly.

use jiff::Timestamp;
use serde::Serialize;

use super::Task;

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TaskResponse {
    pub id: String,
    pub title: String,
    pub description: Option<String>,
    pub status: &'static str,
    pub priority: &'static str,
    pub due_date: Option<String>,
    pub created_at: String,
    pub updated_at: String,
}

impl From<&Task> for TaskResponse {
    fn from(task: &Task) -> Self {
        Self {
            id: task.id.to_string(),
            title: task.title.clone(),
            description: task.description.clone(),
            status: task.status.as_str(),
            priority: task.priority.as_str(),
            due_date: task.due_date.map(format_timestamp),
            created_at: format_timestamp(task.created_at),
            updated_at: format_timestamp(task.updated_at),
        }
    }
}

/// RFC 3339 in UTC with millisecond precision (`2026-12-02T12:00:00.123Z`),
/// the same format as JavaScript's `toISOString()` in the other sandboxes.
pub fn format_timestamp(timestamp: Timestamp) -> String {
    timestamp.strftime("%Y-%m-%dT%H:%M:%S%.3fZ").to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn timestamps_have_millisecond_precision_in_utc() {
        let timestamp: Timestamp = "2026-12-02T12:34:56.789123Z".parse().unwrap();
        assert_eq!(format_timestamp(timestamp), "2026-12-02T12:34:56.789Z");
        let whole: Timestamp = "2026-12-02T12:34:56Z".parse().unwrap();
        assert_eq!(format_timestamp(whole), "2026-12-02T12:34:56.000Z");
    }
}
