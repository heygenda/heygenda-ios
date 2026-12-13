import Foundation
import GRDB

/// The `alondra1-todo` document (todo-v1): export and import, compatible with the Windows app and the cloud export.
public enum TodoTransfer {
    public static func export(_ ws: Workspace, exportedAt: Date? = nil) -> JSONObject {
        var doc: JSONObject = ["format": "alondra1-todo", "version": 1]
        doc["exportedUtc"] = Instant.json(exportedAt ?? ws.now())
        doc["groups"] = .array(ws.groups().map { .object($0.json) })
        doc["lists"] = .array(ws.lists().map { .object($0.json) })
        doc["tasks"] = .array(ws.tasks().sorted { $0.position < $1.position }.map { .object($0.json) })
        doc["history"] = .array(ws.store.completions().map { .object($0.json) })
        return doc
    }

    /// Imports a document as it is (ids kept), into an empty or existing local database.
    /// Objects already present with the same id are replaced by the document's copy.
    public static func `import`(_ doc: JSONObject, into ws: Workspace) throws {
        guard doc.string("format") == "alondra1-todo", doc.int("version") == 1 else {
            throw WorkspaceError("This file is not a Todelora to-do export.")
        }
        try ws.store.write { db in
            for g in (doc.array("groups") ?? []).compactMap(\.object) { try Store.put(.group, g, in: db) }
            for l in (doc.array("lists") ?? []).compactMap(\.object) { try Store.put(.list, l, in: db) }
            for t in (doc.array("tasks") ?? []).compactMap(\.object) { try Store.put(.task, t, in: db) }
            let sent = try Store.value(Store.recordsChangesKey, in: db) != "1"
            for h in (doc.array("history") ?? []).compactMap(\.object) { try Store.addCompletion(CompletionRecord(json: h), sent: sent, in: db) }
        }
    }
}
