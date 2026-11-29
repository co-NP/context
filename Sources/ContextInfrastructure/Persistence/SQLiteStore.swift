import Foundation
import ContextDomain
import ContextApplication

/// Local SQLite persistence for workspaces, resources, and activation history.
public actor SQLiteStore: WorkspaceRepository, ActivationHistoryRepository, SnapshotRepository, TemplateRepository {
    /// Activation records kept per workspace.
    public static let activationHistoryLimit = 50

    private let db: SQLiteConnection
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// Opens (creating if needed) and migrates the database at `path`.
    public init(path: String) throws {
        let connection = try SQLiteConnection(path: path)
        try Migrations.migrate(connection)
        db = connection
    }

    public static func inMemory() throws -> SQLiteStore {
        try SQLiteStore(path: ":memory:")
    }

    public func schemaVersion() throws -> Int {
        try Migrations.currentVersion(db)
    }

    // MARK: Workspaces

    private static let workspaceColumns = """
        id, name, description, icon, accent_color, category, is_pinned, is_archived,
        sort_order, created_at, updated_at, last_activated_at
        """

    public func fetchWorkspaces() throws -> [Workspace] {
        try db.query("SELECT \(Self.workspaceColumns) FROM workspaces ORDER BY sort_order, created_at", [], Self.workspace)
    }

    public func fetchWorkspace(id: UUID) throws -> Workspace? {
        try db.query("SELECT \(Self.workspaceColumns) FROM workspaces WHERE id = ?", [.uuid(id)], Self.workspace).first
    }

    public func insertWorkspace(_ workspace: Workspace, groups: [ResourceGroup], resources: [WorkspaceResource]) throws {
        guard resources.allSatisfy({ $0.workspaceID == workspace.id }),
              groups.allSatisfy({ $0.workspaceID == workspace.id })
        else { throw RepositoryError.mismatchedWorkspace }
        try db.transaction {
            try db.run("""
                INSERT INTO workspaces (\(Self.workspaceColumns))
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, Self.values(for: workspace))
            for group in groups {
                try upsertGroup(group)
            }
            for resource in resources {
                try upsertResource(resource)
            }
        }
    }

    public func updateWorkspace(_ workspace: Workspace) throws {
        try db.run("""
            UPDATE workspaces SET name = ?, description = ?, icon = ?, accent_color = ?, category = ?,
                is_pinned = ?, is_archived = ?, sort_order = ?, updated_at = ?, last_activated_at = ?
            WHERE id = ?
            """, [
                .text(workspace.name), .text(workspace.description), .text(workspace.icon),
                .text(workspace.accentColor), .text(workspace.category),
                .bool(workspace.isPinned), .bool(workspace.isArchived), .integer(Int64(workspace.sortOrder)),
                .date(workspace.updatedAt), .date(workspace.lastActivatedAt), .uuid(workspace.id),
            ])
    }

    public func deleteWorkspace(id: UUID) throws {
        // Resources, groups, snapshots, and records cascade.
        try db.transaction {
            try db.run("DELETE FROM workspaces WHERE id = ?", [.uuid(id)])
        }
    }

    public func reorderWorkspaces(_ orderedIDs: [UUID]) throws {
        try db.transaction {
            for (index, id) in orderedIDs.enumerated() {
                try db.run("UPDATE workspaces SET sort_order = ? WHERE id = ?", [.integer(Int64(index)), .uuid(id)])
            }
        }
    }

    public func nextWorkspaceSortOrder() throws -> Int {
        try db.query("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM workspaces") { $0.int(0) }.first ?? 0
    }

    // MARK: Resources

    public func fetchResources(workspaceID: UUID) throws -> [WorkspaceResource] {
        try db.query("""
            SELECT id, workspace_id, group_id, display_name, target, preferred_app, mode, note,
                   sort_order, created_at, updated_at
            FROM resources WHERE workspace_id = ? ORDER BY sort_order, created_at
            """, [.uuid(workspaceID)]) { row in
            let modeValue = row.text(6)
            guard let mode = ActivationMode(rawValue: modeValue) else {
                throw RepositoryError.corruptRecord("unknown activation mode “\(modeValue)”")
            }
            let target: ResourceTarget
            do {
                target = try decoder.decode(ResourceTarget.self, from: row.blob(4))
            } catch {
                throw RepositoryError.corruptRecord("resource target: \(error.localizedDescription)")
            }
            return WorkspaceResource(
                id: try row.uuid(0),
                workspaceID: try row.uuid(1),
                groupID: try row.optionalUUID(2),
                displayName: row.text(3),
                target: target,
                preferredApplicationBundleID: row.optionalText(5),
                mode: mode,
                note: row.optionalText(7),
                sortOrder: row.int(8),
                createdAt: row.date(9),
                updatedAt: row.date(10)
            )
        }
    }

    public func replaceResources(_ resources: [WorkspaceResource], workspaceID: UUID) throws {
        guard resources.allSatisfy({ $0.workspaceID == workspaceID }) else {
            throw RepositoryError.mismatchedWorkspace
        }
        try db.transaction {
            let keep = Set(resources.map(\.id.uuidString))
            let existing = try db.query("SELECT id FROM resources WHERE workspace_id = ?", [.uuid(workspaceID)]) { $0.text(0) }
            for id in existing where !keep.contains(id) {
                try db.run("DELETE FROM resources WHERE id = ?", [.text(id)])
            }
            for resource in resources {
                try upsertResource(resource)
            }
        }
    }

    public func resourceCounts() throws -> [UUID: Int] {
        let rows = try db.query("SELECT workspace_id, COUNT(*) FROM resources GROUP BY workspace_id") {
            (try $0.uuid(0), $0.int(1))
        }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Groups

    public func fetchGroups(workspaceID: UUID) throws -> [ResourceGroup] {
        try db.query(
            "SELECT id, workspace_id, title, sort_order FROM resource_groups WHERE workspace_id = ? ORDER BY sort_order",
            [.uuid(workspaceID)]
        ) { row in
            ResourceGroup(id: try row.uuid(0), workspaceID: try row.uuid(1), title: row.text(2), sortOrder: row.int(3))
        }
    }

    public func replaceGroups(_ groups: [ResourceGroup], workspaceID: UUID) throws {
        guard groups.allSatisfy({ $0.workspaceID == workspaceID }) else {
            throw RepositoryError.mismatchedWorkspace
        }
        try db.transaction {
            let keep = Set(groups.map(\.id.uuidString))
            let existing = try db.query("SELECT id FROM resource_groups WHERE workspace_id = ?", [.uuid(workspaceID)]) { $0.text(0) }
            for id in existing where !keep.contains(id) {
                // Resources in a removed group become ungrouped (ON DELETE SET NULL).
                try db.run("DELETE FROM resource_groups WHERE id = ?", [.text(id)])
            }
            for group in groups {
                try upsertGroup(group)
            }
        }
    }

    private func upsertGroup(_ group: ResourceGroup) throws {
        try db.run("""
            INSERT INTO resource_groups (id, workspace_id, title, sort_order) VALUES (?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET title = excluded.title, sort_order = excluded.sort_order
            """, [.uuid(group.id), .uuid(group.workspaceID), .text(group.title), .integer(Int64(group.sortOrder))])
    }

    // MARK: Templates

    public func fetchTemplates() throws -> [WorkspaceTemplate] {
        try db.query("SELECT id, name, created_at, definition FROM templates ORDER BY name COLLATE NOCASE") { row in
            WorkspaceTemplate(id: try row.uuid(0), name: row.text(1), createdAt: row.date(2), definition: row.blob(3))
        }
    }

    public func saveTemplate(_ template: WorkspaceTemplate) throws {
        try db.run("""
            INSERT INTO templates (id, name, created_at, definition) VALUES (?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET name = excluded.name, definition = excluded.definition
            """, [.uuid(template.id), .text(template.name), .date(template.createdAt), .blob(template.definition)])
    }

    public func deleteTemplate(id: UUID) throws {
        try db.run("DELETE FROM templates WHERE id = ?", [.uuid(id)])
    }

    private func upsertResource(_ resource: WorkspaceResource) throws {
        try db.run("""
            INSERT INTO resources (id, workspace_id, group_id, display_name, target, preferred_app, mode, note,
                                   sort_order, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                group_id = excluded.group_id, display_name = excluded.display_name, target = excluded.target,
                preferred_app = excluded.preferred_app, mode = excluded.mode, note = excluded.note,
                sort_order = excluded.sort_order, updated_at = excluded.updated_at
            """, [
                .uuid(resource.id), .uuid(resource.workspaceID), .uuid(resource.groupID),
                .text(resource.displayName), .blob(try encoder.encode(resource.target)),
                .text(resource.preferredApplicationBundleID), .text(resource.mode.rawValue), .text(resource.note),
                .integer(Int64(resource.sortOrder)), .date(resource.createdAt), .date(resource.updatedAt),
            ])
    }

    // MARK: Activation history

    public func saveActivation(_ record: ActivationRecord) throws {
        try db.transaction {
            try db.run("""
                INSERT INTO activation_records (id, workspace_id, started_at, completed_at, status, results)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    completed_at = excluded.completed_at, status = excluded.status, results = excluded.results
                """, [
                    .uuid(record.id), .uuid(record.workspaceID), .date(record.startedAt),
                    .date(record.completedAt), .text(record.status.rawValue), .blob(try encoder.encode(record.results)),
                ])
            try db.run("UPDATE workspaces SET last_activated_at = ? WHERE id = ?", [.date(record.startedAt), .uuid(record.workspaceID)])
            try db.run("""
                DELETE FROM activation_records WHERE workspace_id = ? AND id NOT IN (
                    SELECT id FROM activation_records WHERE workspace_id = ? ORDER BY started_at DESC LIMIT ?
                )
                """, [.uuid(record.workspaceID), .uuid(record.workspaceID), .integer(Int64(Self.activationHistoryLimit))])
        }
    }

    public func latestActivation(workspaceID: UUID) throws -> ActivationRecord? {
        try activations(workspaceID: workspaceID, limit: 1).first
    }

    public func activations(workspaceID: UUID, limit: Int) throws -> [ActivationRecord] {
        try db.query("""
            SELECT id, workspace_id, started_at, completed_at, status, results
            FROM activation_records WHERE workspace_id = ? ORDER BY started_at DESC LIMIT ?
            """, [.uuid(workspaceID), .integer(Int64(limit))]) { row in
            let statusValue = row.text(4)
            guard let status = ActivationStatus(rawValue: statusValue) else {
                throw RepositoryError.corruptRecord("unknown activation status “\(statusValue)”")
            }
            return ActivationRecord(
                id: try row.uuid(0),
                workspaceID: try row.uuid(1),
                startedAt: row.date(2),
                completedAt: row.optionalDate(3),
                status: status,
                results: try decoder.decode([ResourceActivationResult].self, from: row.blob(5))
            )
        }
    }

    // MARK: Snapshots

    public func fetchSnapshots(workspaceID: UUID) throws -> [WorkspaceSnapshot] {
        try db.query("""
            SELECT id, workspace_id, name, created_at, schema_version, resource_states
            FROM snapshots WHERE workspace_id = ? ORDER BY created_at DESC
            """, [.uuid(workspaceID)]) { try snapshot($0) }
    }

    public func fetchSnapshot(id: UUID) throws -> WorkspaceSnapshot? {
        try db.query("""
            SELECT id, workspace_id, name, created_at, schema_version, resource_states
            FROM snapshots WHERE id = ?
            """, [.uuid(id)]) { try snapshot($0) }.first
    }

    public func saveSnapshot(_ snapshot: WorkspaceSnapshot) throws {
        try db.run("""
            INSERT INTO snapshots (id, workspace_id, name, created_at, schema_version, resource_states)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                name = excluded.name, created_at = excluded.created_at,
                schema_version = excluded.schema_version, resource_states = excluded.resource_states
            """, [
                .uuid(snapshot.id), .uuid(snapshot.workspaceID), .text(snapshot.name), .date(snapshot.createdAt),
                .integer(Int64(snapshot.schemaVersion)), .blob(try encoder.encode(snapshot.resourceStates)),
            ])
    }

    public func deleteSnapshot(id: UUID) throws {
        try db.run("DELETE FROM snapshots WHERE id = ?", [.uuid(id)])
    }

    private func snapshot(_ row: Row) throws -> WorkspaceSnapshot {
        let version = row.int(4)
        guard version <= WorkspaceSnapshot.currentSchemaVersion else {
            throw RepositoryError.corruptRecord("snapshot uses a newer format (\(version))")
        }
        let states: [SnapshotResourceState]
        do {
            states = try decoder.decode([SnapshotResourceState].self, from: row.blob(5))
        } catch {
            throw RepositoryError.corruptRecord("snapshot contents: \(error.localizedDescription)")
        }
        return WorkspaceSnapshot(
            id: try row.uuid(0),
            workspaceID: try row.uuid(1),
            name: row.text(2),
            createdAt: row.date(3),
            resourceStates: states,
            schemaVersion: version
        )
    }

    // MARK: Row mapping

    private static func workspace(_ row: Row) throws -> Workspace {
        Workspace(
            id: try row.uuid(0),
            name: row.text(1),
            description: row.text(2),
            icon: row.text(3),
            accentColor: row.optionalText(4),
            category: row.optionalText(5),
            isPinned: row.bool(6),
            isArchived: row.bool(7),
            sortOrder: row.int(8),
            createdAt: row.date(9),
            updatedAt: row.date(10),
            lastActivatedAt: row.optionalDate(11)
        )
    }

    private static func values(for workspace: Workspace) -> [SQLValue] {
        [
            .uuid(workspace.id), .text(workspace.name), .text(workspace.description), .text(workspace.icon),
            .text(workspace.accentColor), .text(workspace.category), .bool(workspace.isPinned),
            .bool(workspace.isArchived), .integer(Int64(workspace.sortOrder)), .date(workspace.createdAt),
            .date(workspace.updatedAt), .date(workspace.lastActivatedAt),
        ]
    }
}
