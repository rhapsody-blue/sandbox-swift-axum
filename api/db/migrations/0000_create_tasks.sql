CREATE TABLE "tasks" (
    "id" UUID NOT NULL,
    "title" TEXT NOT NULL,
    "description" TEXT,
    "status" VARCHAR(20) NOT NULL,
    "priority" VARCHAR(20) NOT NULL,
    "due_date" TIMESTAMPTZ(6),
    "created_at" TIMESTAMPTZ(6) NOT NULL,
    "updated_at" TIMESTAMPTZ(6) NOT NULL,
    PRIMARY KEY ("id")
);
-- #[toasty::breakpoint]
-- Hand-written below (Toasty does not generate CHECK constraints or extra
-- indexes). Keep in sync with src/tasks/validation.rs and src/tasks/model.rs.
ALTER TABLE "tasks"
    ADD CONSTRAINT "tasks_title_length" CHECK (char_length("title") BETWEEN 1 AND 200),
    ADD CONSTRAINT "tasks_description_length" CHECK (char_length("description") <= 2000),
    ADD CONSTRAINT "tasks_status" CHECK ("status" IN ('TODO', 'IN_PROGRESS', 'DONE')),
    ADD CONSTRAINT "tasks_priority" CHECK ("priority" IN ('LOW', 'MEDIUM', 'HIGH'));
-- #[toasty::breakpoint]
-- The list endpoint returns the newest tasks first.
CREATE INDEX "index_tasks_by_created_at" ON "tasks" ("created_at" DESC);
