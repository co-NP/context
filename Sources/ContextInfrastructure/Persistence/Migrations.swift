import Foundation

/// Explicit, ordered schema migrations (§9.7). The schema version is kept
/// in SQLite's `user_version`. Never edit a shipped migration; add a new one.
enum Migrations {
    static let all: [(version: Int, sql: String)] = [
        (1, """
        CREATE TABLE workspaces (
            id                TEXT PRIMARY KEY NOT NULL,
            name              TEXT NOT NULL,
            description       TEXT NOT NULL DEFAULT '',
            icon              TEXT NOT NULL,
            accent_color      TEXT,
            category          TEXT,
            is_pinned         INTEGER NOT NULL DEFAULT 0,
            is_archived       INTEGER NOT NULL DEFAULT 0,
            sort_order        INTEGER NOT NULL DEFAULT 0,
            created_at        REAL NOT NULL,
            updated_at        REAL NOT NULL,
            last_activated_at REAL
        );

        CREATE TABLE resource_groups (
            id           TEXT PRIMARY KEY NOT NULL,
            workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
            title        TEXT NOT NULL,
            sort_order   INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE resources (
            id            TEXT PRIMARY KEY NOT NULL,
            workspace_id  TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
            group_id      TEXT REFERENCES resource_groups(id) ON DELETE SET NULL,
            display_name  TEXT NOT NULL,
            target        BLOB NOT NULL,
            preferred_app TEXT,
            mode          TEXT NOT NULL,
            note          TEXT,
            sort_order    INTEGER NOT NULL DEFAULT 0,
            created_at    REAL NOT NULL,
            updated_at    REAL NOT NULL
        );
        CREATE INDEX resources_by_workspace ON resources(workspace_id, sort_order);

        CREATE TABLE snapshots (
            id              TEXT PRIMARY KEY NOT NULL,
            workspace_id    TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
            name            TEXT NOT NULL,
            created_at      REAL NOT NULL,
            schema_version  INTEGER NOT NULL,
            resource_states BLOB NOT NULL
        );
        CREATE INDEX snapshots_by_workspace ON snapshots(workspace_id, created_at);

        CREATE TABLE activation_records (
            id           TEXT PRIMARY KEY NOT NULL,
            workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
            started_at   REAL NOT NULL,
            completed_at REAL,
            status       TEXT NOT NULL,
            results      BLOB NOT NULL
        );
        CREATE INDEX activation_records_by_workspace ON activation_records(workspace_id, started_at);
        """),
        (2, """
        CREATE TABLE templates (
            id         TEXT PRIMARY KEY NOT NULL,
            name       TEXT NOT NULL,
            created_at REAL NOT NULL,
            definition BLOB NOT NULL
        );
        """),
    ]

    static var latestVersion: Int { all.last?.version ?? 0 }

    static func currentVersion(_ db: SQLiteConnection) throws -> Int {
        try db.query("PRAGMA user_version") { $0.int(0) }.first ?? 0
    }

    static func migrate(_ db: SQLiteConnection) throws {
        // Per-connection settings; foreign_keys cannot change inside a transaction.
        try db.execute("PRAGMA foreign_keys = ON")
        try db.execute("PRAGMA journal_mode = WAL")

        let current = try currentVersion(db)
        guard current <= latestVersion else {
            throw SQLiteError(
                code: 0,
                message: "The database was created by a newer version of Context (schema \(current))."
            )
        }
        for migration in all where migration.version > current {
            try db.transaction {
                try db.execute(migration.sql)
                try db.execute("PRAGMA user_version = \(migration.version)")
            }
        }
    }
}
