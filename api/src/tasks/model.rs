use jiff::Timestamp;
use toasty::stmt::Uuid;

/// Task status. Stored as its upper-case label in a `VARCHAR(20)` column
/// (not a PostgreSQL enum type); a CHECK constraint lists the allowed values.
#[derive(Debug, Clone, Copy, PartialEq, Eq, toasty::Embed)]
#[column(rename_all = "SCREAMING_SNAKE_CASE", type = varchar(20))]
pub enum TaskStatus {
    Todo,
    InProgress,
    Done,
}

impl TaskStatus {
    pub const ALL: [Self; 3] = [Self::Todo, Self::InProgress, Self::Done];

    /// The label used in the database and in the JSON contract.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Todo => "TODO",
            Self::InProgress => "IN_PROGRESS",
            Self::Done => "DONE",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        Self::ALL
            .into_iter()
            .find(|status| status.as_str() == value)
    }
}

/// Task priority. Kept in the schema and the response for parity with the
/// other sandboxes, but not editable through the API or the UI.
#[derive(Debug, Clone, Copy, PartialEq, Eq, toasty::Embed)]
#[column(rename_all = "SCREAMING_SNAKE_CASE", type = varchar(20))]
pub enum TaskPriority {
    Low,
    Medium,
    High,
}

impl TaskPriority {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Low => "LOW",
            Self::Medium => "MEDIUM",
            Self::High => "HIGH",
        }
    }
}

#[derive(Debug, toasty::Model)]
pub struct Task {
    #[key]
    #[auto]
    pub id: Uuid,

    pub title: String,

    pub description: Option<String>,

    #[default(TaskStatus::Todo)]
    pub status: TaskStatus,

    #[default(TaskPriority::Medium)]
    pub priority: TaskPriority,

    pub due_date: Option<Timestamp>,

    #[auto]
    pub created_at: Timestamp,

    #[auto]
    pub updated_at: Timestamp,
}
