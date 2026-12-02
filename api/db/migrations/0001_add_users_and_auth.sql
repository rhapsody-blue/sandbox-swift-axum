-- Hand-written: tasks created before authentication have no owner, and the
-- NOT NULL owner_id below cannot be added while they exist. This sandbox has
-- only development data, so they are deleted (seed again with
-- `cargo run --bin users -- seed`).
DELETE FROM "tasks";
-- #[toasty::breakpoint]
ALTER TABLE "tasks" ADD COLUMN "owner_id" UUID NOT NULL;
CREATE INDEX "index_tasks_by_owner_id" ON "tasks" ("owner_id");
CREATE TABLE "users" (
    "id" UUID NOT NULL,
    "display_name" TEXT NOT NULL,
    "role" VARCHAR(20) NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL,
    PRIMARY KEY ("id")
);
CREATE TABLE "password_credentials" (
    "user_id" UUID NOT NULL,
    "password_hash" TEXT NOT NULL,
    "updated_at" TIMESTAMPTZ(6) NOT NULL,
    PRIMARY KEY ("user_id")
);
CREATE TABLE "user_identities" (
    "provider" TEXT NOT NULL,
    "subject" TEXT NOT NULL,
    "user_id" UUID NOT NULL,
    "email" TEXT,
    "created_at" TIMESTAMPTZ(6) NOT NULL,
    PRIMARY KEY ("provider", "subject")
);
CREATE INDEX "index_user_identities_by_user_id" ON "user_identities" ("user_id");
CREATE TABLE "refresh_tokens" (
    "id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "family_id" UUID NOT NULL,
    "token_hash" TEXT NOT NULL,
    "expires_at" TIMESTAMPTZ(6) NOT NULL,
    "used_at" TIMESTAMPTZ(6),
    "revoked_at" TIMESTAMPTZ(6),
    "created_at" TIMESTAMPTZ(6) NOT NULL,
    PRIMARY KEY ("id")
);
CREATE INDEX "index_refresh_tokens_by_user_id" ON "refresh_tokens" ("user_id");
CREATE INDEX "index_refresh_tokens_by_family_id" ON "refresh_tokens" ("family_id");
CREATE UNIQUE INDEX "index_refresh_tokens_by_token_hash" ON "refresh_tokens" ("token_hash");
-- #[toasty::breakpoint]
-- Hand-written below (Toasty does not generate CHECK constraints or foreign
-- keys). Keep in sync with src/users/model.rs and src/users/password.rs.
ALTER TABLE "users"
    ADD CONSTRAINT "users_role" CHECK ("role" IN ('USER', 'ADMIN'));
-- #[toasty::breakpoint]
ALTER TABLE "user_identities"
    ADD CONSTRAINT "user_identities_provider" CHECK ("provider" IN ('password', 'apple')),
    ADD CONSTRAINT "user_identities_user_id_fkey"
        FOREIGN KEY ("user_id") REFERENCES "users" ("id") ON DELETE CASCADE;
-- #[toasty::breakpoint]
ALTER TABLE "password_credentials"
    ADD CONSTRAINT "password_credentials_user_id_fkey"
        FOREIGN KEY ("user_id") REFERENCES "users" ("id") ON DELETE CASCADE;
-- #[toasty::breakpoint]
ALTER TABLE "refresh_tokens"
    ADD CONSTRAINT "refresh_tokens_user_id_fkey"
        FOREIGN KEY ("user_id") REFERENCES "users" ("id") ON DELETE CASCADE;
-- #[toasty::breakpoint]
-- Deleting a user deletes their tasks.
ALTER TABLE "tasks"
    ADD CONSTRAINT "tasks_owner_id_fkey"
        FOREIGN KEY ("owner_id") REFERENCES "users" ("id") ON DELETE CASCADE;
