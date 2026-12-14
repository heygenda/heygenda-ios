import Foundation
import Testing
@testable import HeyGendaKit

/// A scripted shared-lists server: answers by method and path, records every request, can go offline or refuse.
final class FakeSharedServer: HTTPTransport, @unchecked Sendable {
    typealias Handler = (URLRequest, JSONObject) -> (Int, JSONObject)
    var routes: [String: Handler] = [:] // "METHOD path" (path without the query)
    var requests: [(method: String, path: String, query: String?, body: JSONObject, tenant: String?)] = []
    var offline = false
    let lock = NSLock()

    func on(_ method: String, _ path: String, _ handler: @escaping Handler) { routes[method + " " + path] = handler }
    func on(_ method: String, _ path: String, status: Int = 200, _ body: JSONObject) { on(method, path) { _, _ in (status, body) } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try lock.withLock {
            if offline { throw URLError(.notConnectedToInternet) }
            let comps = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            let body = request.httpBody.flatMap { try? JSONValue.parse($0).object } ?? [:]
            requests.append((request.httpMethod!, comps.path, comps.query, body, request.value(forHTTPHeaderField: "X-Tenant-ID")))
            if comps.path == "/v1/auth/refresh" {
                return reply(request, 200, ["access_token": "at", "access_token_expires_at": "2099-01-01T00:00:00Z", "refresh_token": "a1r_new"])
            }
            guard let h = routes[request.httpMethod! + " " + comps.path] else {
                return reply(request, 404, ["error": ["code": "NOT_FOUND", "message": "No such shared list or item.", "request_id": "r"]])
            }
            let (status, json) = h(request, body)
            return reply(request, status, json)
        }
    }

    func reply(_ req: URLRequest, _ status: Int, _ body: JSONObject) -> (Data, HTTPURLResponse) {
        (status == 204 ? Data() : JSONValue.object(body).data(), HTTPURLResponse(url: req.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func count(_ method: String, _ path: String) -> Int { lock.withLock { requests.filter { $0.method == method && $0.path == path }.count } }

    static func error(_ code: String, _ message: String = "refused") -> JSONObject { ["error": ["code": .string(code), "message": .string(message), "request_id": "r"]] }
}

@Suite("Shared lists: client, offline copy, errors and links")
struct SharedListsTests {
    static let listId = "6f0c1a52-1111-4222-8333-944455556666"
    static let me = "11111111-1111-4111-8111-111111111111"
    static let other = "22222222-2222-4222-8222-222222222222"

    static func listJSON(role: String = "owner", mode: String = "collaborative", name: String = "Groceries") -> JSONObject {
        ["id": .string(listId), "name": .string(name), "mode": .string(mode), "role": .string(role), "member_count": 2, "seq": 3, "muted": false,
         "owned": .bool(role == "owner"), "can_view_progress": .bool(role == "owner")]
    }

    static func detailJSON(role: String = "owner", mode: String = "collaborative") -> JSONObject {
        var d = listJSON(role: role, mode: mode)
        d["members"] = [["user_id": .string(me), "label": "you", "role": .string(role)],
                        ["user_id": .string(other), "label": "b***@example.invalid", "role": "participant"]]
        return d
    }

    static func task(_ id: String, _ title: String, seq: Int64, state: String = "not_started", version: Int64 = 1) -> JSONObject {
        ["id": .string(id), "version": .int(version), "seq": .int(seq), "deleted": false, "task": ["title": .string(title)], "state": .string(state), "comment_count": 0]
    }

    /// A signed-in client against the fake server, and a repository over an in-memory partition store.
    static func make(_ server: FakeSharedServer, account: String = me) throws -> (SharedListsRepository, Store, APIClient) {
        let secrets = MemorySecrets()
        secrets.set("a1r_test", for: APIClient.refreshKey)
        let api = APIClient(baseURLs: [URL(string: "http://127.0.0.1:9")!], secrets: secrets, transport: server, platform: "macos")
        api.session = SessionInfo(userId: account, email: "a@example.invalid", tenantId: nil, tenantName: nil, syncEnabled: false, deviceId: nil)
        let store = try Store(directory: nil)
        store.postsChanges = false
        return (SharedListsRepository(api: api, store: store, account: account), store, api)
    }

    static func serveList(_ s: FakeSharedServer, role: String = "owner", mode: String = "collaborative", tasks: [JSONObject]) {
        s.on("GET", "/v1/shared-lists", ["lists": [.object(listJSON(role: role, mode: mode))]])
        s.on("GET", "/v1/shared-lists/\(listId)", detailJSON(role: role, mode: mode))
        s.on("GET", "/v1/shared-lists/\(listId)/tasks", ["tasks": .array(tasks.map(JSONValue.object)), "seq": .int(tasks.map { $0.int("seq") ?? 0 }.max() ?? 0), "has_more": false])
        s.on("GET", "/v1/shared-lists/\(listId)/progress", ["completed": 0, "total": .int(Int64(tasks.count)), "participants": []])
        s.on("GET", "/v1/shared-lists/\(listId)/invites", ["invites": [["id": "inv1", "email": "c@example.invalid", "role": "viewer", "expires_at": "2026-12-16T10:00:00Z"]]])
    }

    // MARK: API client

    @Test func listsAndDetailAreReadWithoutASpaceHeader() async throws {
        let s = FakeSharedServer()
        Self.serveList(s, tasks: [Self.task("t1", "Milk", seq: 1), Self.task("t2", "Bread", seq: 2)])
        let (repo, _, _) = try Self.make(s)
        let lists = try await repo.refreshLists()
        #expect(lists.map(\.name) == ["Groceries"])
        #expect(lists.first?.mode == .collaborative && lists.first?.role == .owner)
        let copy = try #require(try await repo.refresh(Self.listId))
        #expect(copy.tasks.map(\.title) == ["Milk", "Bread"])
        #expect(copy.detail.members.count == 2 && copy.detail.me?.userId == Self.me)
        #expect(copy.invites.map(\.email) == ["c@example.invalid"]) // the owner reads invitations
        #expect(copy.progress?.summary == "0 of 2 done")
        #expect(s.requests.allSatisfy { $0.tenant == nil })
    }

    @Test func taskFeedFollowsTheCursorAndTombstones() async throws {
        let s = FakeSharedServer()
        Self.serveList(s, tasks: [Self.task("t1", "Milk", seq: 1), Self.task("t2", "Bread", seq: 2)])
        let (repo, _, _) = try Self.make(s)
        _ = try await repo.refresh(Self.listId)
        s.on("GET", "/v1/shared-lists/\(Self.listId)/tasks") { req, _ in
            #expect(req.url!.query == "after=2")
            return (200, ["tasks": [["id": "t1", "version": 2, "seq": 3, "deleted": true]], "seq": 3, "has_more": false])
        }
        let copy = try #require(try await repo.refresh(Self.listId))
        #expect(copy.tasks.map(\.title) == ["Bread"])
    }

    @Test func requestsCarryTheContractBodies() async throws {
        let s = FakeSharedServer()
        Self.serveList(s, mode: "assigned", tasks: [])
        s.on("POST", "/v1/shared-lists/\(Self.listId)/tasks", status: 201, Self.task("x", "Vacuum", seq: 4))
        s.on("POST", "/v1/shared-lists/\(Self.listId)/invites", status: 201, ["id": "inv2"])
        s.on("PUT", "/v1/shared-lists/\(Self.listId)/mute", status: 204, [:])
        s.on("PUT", "/v1/shared-lists/notifications") { _, body in (200, body) }
        let (repo, _, _) = try Self.make(s)
        _ = try await repo.refresh(Self.listId)
        let list = SharedList(json: Self.listJSON(mode: "assigned"))
        try await repo.invite(list.id, email: " c@example.invalid ", role: .editor)
        await repo.addTask(to: list, title: " Vacuum ", dueDate: CalendarDate("2026-12-14"), repeats: .weekly, assignee: Self.other)
        try await repo.setMuted(list.id, true)
        var prefs = SharedNotificationPrefs()
        prefs.digest = .weekly
        prefs.timeZone = "Europe/Madrid"
        let saved = try await repo.saveNotificationPrefs(prefs)

        let invite = try #require(s.requests.last { $0.path.hasSuffix("/invites") && $0.method == "POST" })
        #expect(invite.body == ["email": "c@example.invalid", "role": "editor"])
        let add = try #require(s.requests.last { $0.path.hasSuffix("/tasks") && $0.method == "POST" })
        #expect(add.body.object("task")?.string("title") == "Vacuum")
        #expect(add.body.object("task")?.string("dueDate") == "2026-12-14")
        #expect(add.body.object("task")?.object("recurrence")?.string("frequency") == "Weekly")
        #expect(add.body.string("assignee_user_id") == Self.other)
        #expect(add.body["publish_to"] == nil)
        #expect(s.requests.last { $0.path.hasSuffix("/mute") }?.body == ["muted": true])
        #expect(saved.digest == .weekly && saved.timeZone == "Europe/Madrid")
        #expect(await repo.cachedLists().first?.muted == true)
    }

    @Test func invitationTokensTravelOnlyInTheBody() async throws {
        let s = FakeSharedServer()
        let token = "a1l_" + String(repeating: "x", count: 20) // synthetic, never a real invitation
        s.on("POST", "/v1/shared-list-invites/preview", ["list_name": "Book club", "mode": "individual", "role": "participant", "invited_by": "o***@example.invalid"])
        s.on("POST", "/v1/shared-list-invites/accept", Self.listJSON(role: "participant", mode: "individual", name: "Book club"))
        s.on("POST", "/v1/shared-list-invites/decline", status: 204, [:])
        s.on("GET", "/v1/shared-lists", ["lists": [.object(Self.listJSON(role: "participant", mode: "individual", name: "Book club"))]])
        let (repo, _, _) = try Self.make(s)
        let preview = try await repo.preview(token: token)
        #expect(preview.listName == "Book club" && preview.mode == .individual && preview.role == .participant)
        #expect(s.count("POST", "/v1/shared-list-invites/accept") == 0) // previewing never joins
        let joined = try await repo.accept(token: token)
        #expect(joined.name == "Book club")
        #expect(await repo.cachedLists().map(\.name) == ["Book club"])
        try await repo.decline(token: token)
        #expect(s.requests.allSatisfy { !($0.path + ($0.query ?? "")).contains(token) })
        #expect(s.requests.filter { $0.path.hasPrefix("/v1/shared-list-invites/") }.allSatisfy { $0.body == ["token": .string(token)] })
    }

    @Test func leavingRemovesTheListFromThisDevice() async throws {
        let s = FakeSharedServer()
        Self.serveList(s, role: "editor", tasks: [Self.task("t1", "Milk", seq: 1)])
        s.on("DELETE", "/v1/shared-lists/\(Self.listId)/members/\(Self.me)", status: 204, [:])
        let (repo, _, _) = try Self.make(s)
        _ = try await repo.refreshLists()
        _ = try await repo.refresh(Self.listId)
        try await repo.leave(Self.listId, myUserId: Self.me)
        #expect(await repo.cachedLists().isEmpty)
        #expect(await repo.cached(Self.listId) == nil)
    }

    @Test func aConflictingEditOverwritesNothingAndShowsTheCurrentTask() async throws {
        let s = FakeSharedServer()
        Self.serveList(s, tasks: [Self.task("t1", "Milk", seq: 1)])
        s.on("PATCH", "/v1/shared-lists/\(Self.listId)/tasks/t1", status: 409, ["error": ["code": "VERSION_CONFLICT", "message": "changed", "request_id": "r",
                                                                                     "current": .object(Self.task("t1", "Oat milk", seq: 5, version: 2))]])
        let (repo, _, _) = try Self.make(s)
        let copy = try #require(try await repo.refresh(Self.listId))
        let t = try #require(copy.tasks.first)
        await #expect(throws: APIError.self) { try await repo.updateTask(Self.listId, task: t, content: ["title": "Whole milk"], assignee: nil) }
        let patch = try #require(s.requests.last { $0.method == "PATCH" })
        #expect(patch.body.int("base_version") == 1)
        let after = try #require(await repo.cached(Self.listId))
        #expect(after.tasks.first?.title == "Oat milk" && after.tasks.first?.version == 2)
    }

    // MARK: Rename (owner) and activity

    @Test func renamingShowsTheServersNameEverywhere() async throws {
        let s = FakeSharedServer()
        Self.serveList(s, tasks: [Self.task("t1", "Milk", seq: 1)])
        s.on("PATCH", "/v1/shared-lists/\(Self.listId)") { _, b in (200, Self.listJSON(name: b.string("name") ?? "")) }
        let (repo, _, _) = try Self.make(s)
        _ = try await repo.refreshLists()
        _ = try await repo.refresh(Self.listId)
        let renamed = try await repo.rename(Self.listId, from: "Groceries", to: "  Market  ")
        #expect(renamed.name == "Market")
        let patch = try #require(s.requests.last { $0.method == "PATCH" })
        #expect(patch.path == "/v1/shared-lists/\(Self.listId)" && patch.body == ["name": "Market"] && patch.tenant == nil)
        #expect(await repo.cachedLists().map(\.name) == ["Market"]) // the navigation
        let copy = try #require(await repo.cached(Self.listId))
        #expect(copy.list.name == "Market" && copy.detail.members.count == 2 && copy.tasks.map(\.title) == ["Milk"]) // the list screen
    }

    @Test func renameIsCheckedLikeTheServerBeforeAnythingIsSent() async throws {
        #expect(SharedListRules.nameProblem("") == "Enter a name.")
        #expect(SharedListRules.nameProblem("   ") == "Enter a name.")
        #expect(SharedListRules.nameProblem("Two\nlines") == "Keep the name on one line.")
        #expect(SharedListRules.nameProblem(String(repeating: "a", count: 100)) == nil)
        #expect(SharedListRules.nameProblem(" " + String(repeating: "a", count: 100) + " ") == nil) // trimmed first
        #expect(SharedListRules.nameProblem(String(repeating: "a", count: 101)) == "Use at most 100 characters (this one has 101).")
        #expect(SharedListRules.nameProblem(String(repeating: "👩‍👩‍👧", count: 30)) != nil) // the server counts code points
        let s = FakeSharedServer()
        Self.serveList(s, tasks: [])
        let (repo, _, _) = try Self.make(s)
        do { try await repo.rename(Self.listId, from: "Groceries", to: " "); Issue.record("an empty name was sent") }
        catch { #expect(SharedListRules.message(for: error) == "Enter a name.") }
        #expect(s.requests.isEmpty)
        // A refusal the server still makes (its own rule) is said with its message.
        s.on("PATCH", "/v1/shared-lists/\(Self.listId)", status: 422, FakeSharedServer.error("VALIDATION_FAILED", "name must be 1 to 100 characters on one line"))
        do { try await repo.rename(Self.listId, from: "Groceries", to: "Market"); Issue.record("accepted") }
        catch { #expect(SharedListRules.message(for: error) == "name must be 1 to 100 characters on one line") }
    }

    @Test func onlyTheOwnerRenamesAndARefusalChangesNothing() async throws {
        #expect(SharedListRules.canRename(SharedList(json: Self.listJSON(role: "owner"))))
        for role in ["editor", "participant", "viewer"] { #expect(!SharedListRules.canRename(SharedList(json: Self.listJSON(role: role)))) }
        let s = FakeSharedServer()
        Self.serveList(s, role: "owner", tasks: [])
        let (repo, _, _) = try Self.make(s)
        _ = try await repo.refreshLists()
        _ = try await repo.refresh(Self.listId)
        // The role changed on the server since this device last looked: 403, said plainly, nothing renamed.
        s.on("PATCH", "/v1/shared-lists/\(Self.listId)", status: 403, FakeSharedServer.error("FORBIDDEN"))
        do { try await repo.rename(Self.listId, from: "Groceries", to: "Market"); Issue.record("renamed") }
        catch { #expect(SharedListRules.message(for: error) == "Your role in this list does not allow this.") }
        #expect(await repo.cachedLists().map(\.name) == ["Groceries"])
        // The list is gone: 404.
        s.on("GET", "/v1/shared-lists/\(Self.listId)", status: 404, FakeSharedServer.error("NOT_FOUND"))
        do { try await repo.rename(Self.listId, from: "Groceries", to: "Market"); Issue.record("renamed") }
        catch { #expect(SharedListRules.message(for: error) == "This list or task is no longer available to you.") }
        // Offline: renaming needs a connection.
        s.offline = true
        do { try await repo.rename(Self.listId, from: "Groceries", to: "Market"); Issue.record("renamed") }
        catch { #expect(SharedListRules.message(for: error) == "This needs a connection. Try again when you're online.") }
    }

    @Test func aRenameSomeoneElseMadeIsNeverOverwritten() async throws {
        let s = FakeSharedServer()
        Self.serveList(s, tasks: [])
        let (repo, _, _) = try Self.make(s)
        _ = try await repo.refreshLists()
        _ = try await repo.refresh(Self.listId)
        var current = Self.detailJSON()
        current["name"] = "Weekly shop" // renamed on another device meanwhile
        s.on("GET", "/v1/shared-lists/\(Self.listId)", current)
        s.on("PATCH", "/v1/shared-lists/\(Self.listId)") { _, b in (200, Self.listJSON(name: b.string("name") ?? "")) }
        do {
            try await repo.rename(Self.listId, from: "Groceries", to: "Market")
            Issue.record("overwrote a newer name")
        } catch {
            #expect((error as? SharedRenameConflict)?.current == "Weekly shop")
            #expect(SharedListRules.message(for: error).hasPrefix("Someone renamed this list to “Weekly shop” meanwhile."))
        }
        #expect(s.count("PATCH", "/v1/shared-lists/\(Self.listId)") == 0)
        #expect(await repo.cachedLists().map(\.name) == ["Weekly shop"]) // their name shows here now
        #expect(await repo.cached(Self.listId)?.list.name == "Weekly shop")
        // Starting again from the current name works; choosing the same name as theirs is not a conflict either.
        #expect(try await repo.rename(Self.listId, from: "Weekly shop", to: "Market").name == "Market")
        s.on("GET", "/v1/shared-lists/\(Self.listId)", current)
        #expect(try await repo.rename(Self.listId, from: "Groceries", to: "Weekly shop").name == "Weekly shop")
        // A conflict answer from the server is said in plain language too.
        s.on("PATCH", "/v1/shared-lists/\(Self.listId)", status: 409, FakeSharedServer.error("VERSION_CONFLICT"))
        await #expect(throws: APIError.self) { try await repo.rename(Self.listId, from: "Weekly shop", to: "Market") }
    }

    @Test func activityIsReadInPlainLanguage() async throws {
        let s = FakeSharedServer()
        let former = "33333333-3333-4333-8333-333333333333"
        s.on("GET", "/v1/shared-lists/\(Self.listId)/activity", ["activity": [
            ["kind": "task.state_completed", "at": "2026-12-14T09:30:00Z", "actor_user_id": .string(Self.other), "task_id": "t1"],
            ["kind": "list.renamed", "at": "2026-12-14T09:00:00Z", "actor_user_id": .string(Self.me)],
            ["kind": "member.role_changed", "at": "2026-12-13T18:00:00Z", "actor_user_id": .string(Self.me), "target_user_id": .string(Self.other)],
            ["kind": "member.removed", "at": "2026-12-13T17:00:00Z", "actor_user_id": .string(Self.me), "target_user_id": .string(former)],
            ["kind": "task.assigned", "at": "2026-12-13T16:00:00Z", "actor_user_id": .string(Self.me), "task_id": "t1", "target_user_id": .string(Self.me)],
            ["kind": "task.deleted", "at": "2026-12-13T15:00:00Z", "actor_user_id": .string(former), "task_id": "gone"],
            ["kind": "task.recurred", "at": "2026-12-13T14:00:00Z", "actor_user_id": "", "task_id": "t1"],
            ["kind": "assignment.reopened", "at": "2026-12-13T13:00:00Z", "actor_user_id": .string(Self.me), "task_id": "t1", "target_user_id": .string(Self.other)],
            ["kind": "comment.submission", "at": "2026-12-13T12:00:00Z", "actor_user_id": .string(Self.other), "task_id": "t1"],
            ["kind": "poll.voted", "at": "2026-12-13T11:00:00Z", "actor_user_id": .string(Self.other), "task_id": "t1"], // a kind this app doesn't know
            ["kind": "space.moved", "at": "bad date", "actor_user_id": .string(Self.other)],
        ]])
        let (repo, _, _) = try Self.make(s)
        let events = try await repo.activity(Self.listId)
        let req = try #require(s.requests.last)
        #expect(req.method == "GET" && req.path == "/v1/shared-lists/\(Self.listId)/activity" && req.query == nil && req.tenant == nil)
        let people = [Self.me: "you", Self.other: "b***@example.invalid"]
        let tasks = ["t1": "Milk"]
        #expect(events.map { $0.sentence(people: people, tasks: tasks) } == [
            "b***@example.invalid completed “Milk”",
            "You renamed the list",
            "You changed b***@example.invalid's role",
            "You removed a former member from the list",
            "You assigned “Milk” to you",
            "A former member deleted a task",
            "“Milk” repeats: the next one was added",
            "You asked b***@example.invalid for corrections on “Milk”",
            "b***@example.invalid added a submission note to “Milk”",
            "b***@example.invalid changed “Milk”",
            "b***@example.invalid changed the list",
        ])
        #expect(events.first?.at == Instant.parse("2026-12-14T09:30:00Z"))
        #expect(events.last?.at == nil)
        #expect(Set(events.map(\.id)).count == events.count)
        #expect(SharedActivity(json: ["kind": "member.role_changed", "actor_user_id": .string(Self.other), "target_user_id": .string(Self.me)])
            .sentence(people: people, tasks: tasks) == "b***@example.invalid changed your role")
        #expect(SharedActivity(json: ["kind": "task.assigned", "actor_user_id": .string(Self.me), "task_id": "t1"])
            .sentence(people: people, tasks: tasks) == "You unassigned “Milk”")
    }

    @Test func activityIsOnePageNewestFirstAndItsErrorsAreSaidPlainly() async throws {
        // The contract has no cursor for the activity: one answer with the newest events (the server sends at most 200).
        let s = FakeSharedServer()
        let page: [JSONValue] = (0..<200).map { i in .object(["kind": "task.created", "at": .string(Instant.format(Date(timeIntervalSince1970: 1_800_000_000 - Double(i) * 60))),
                                                                "actor_user_id": .string(Self.me), "task_id": .string("t\(i)")]) }
        s.on("GET", "/v1/shared-lists/\(Self.listId)/activity", ["activity": .array(page)])
        let (repo, _, _) = try Self.make(s)
        let events = try await repo.activity(Self.listId)
        #expect(events.count == 200 && events.map(\.taskId).prefix(2) == ["t0", "t1"])
        #expect(zip(events, events.dropFirst()).allSatisfy { ($0.at ?? .distantPast) >= ($1.at ?? .distantPast) })
        #expect(s.count("GET", "/v1/shared-lists/\(Self.listId)/activity") == 1) // one request, no cursor
        // Empty list.
        s.on("GET", "/v1/shared-lists/\(Self.listId)/activity", ["activity": []])
        #expect(try await repo.activity(Self.listId).isEmpty)
        // Participants, viewers and editors without progress access are refused by the server.
        #expect(!SharedListRules.canSeeActivity(SharedList(json: Self.listJSON(role: "participant"))))
        var editor = SharedList(json: Self.listJSON(role: "editor"))
        #expect(!SharedListRules.canSeeActivity(editor))
        editor.canViewProgress = true
        #expect(SharedListRules.canSeeActivity(editor) && SharedListRules.canSeeActivity(SharedList(json: Self.listJSON(role: "owner"))))
        s.on("GET", "/v1/shared-lists/\(Self.listId)/activity", status: 403, FakeSharedServer.error("FORBIDDEN"))
        do { _ = try await repo.activity(Self.listId); Issue.record("read") }
        catch { #expect(SharedListRules.message(for: error) == "Your role in this list does not allow this.") }
        s.on("GET", "/v1/shared-lists/\(Self.listId)/activity", ["unexpected": true]) // not the server's answer
        do { _ = try await repo.activity(Self.listId); Issue.record("read") }
        catch { #expect(SharedListRules.message(for: error) == "This needs a connection. Try again when you're online.") }
        s.offline = true
        do { _ = try await repo.activity(Self.listId); Issue.record("read") }
        catch { #expect(SharedListRules.message(for: error) == "This needs a connection. Try again when you're online.") }
    }

    // MARK: Offline copy

    @Test func theCopyOpensOfflineAndQueuedChangesReplayInOrder() async throws {
        let s = FakeSharedServer()
        Self.serveList(s, tasks: [Self.task("t1", "Milk", seq: 1)])
        var order: [String] = []
        s.on("PUT", "/v1/shared-lists/\(Self.listId)/tasks/t1/state") { _, b in order.append("state:" + (b.string("state") ?? "")); return (200, Self.task("t1", "Milk", seq: 9, state: b.string("state") ?? "")) }
        s.on("POST", "/v1/shared-lists/\(Self.listId)/tasks") { _, b in order.append("task:" + (b.object("task")?.string("title") ?? "")); return (201, [:]) }
        s.on("GET", "/v1/shared-lists/\(Self.listId)/tasks/t1/comments", ["comments": []])
        s.on("POST", "/v1/shared-lists/\(Self.listId)/tasks/t1/comments") { _, b in
            order.append("comment:" + (b.string("body") ?? ""))
            return (201, ["id": b["id"]!, "task_id": "t1", "kind": "comment", "body": b["body"]!, "author": "you", "mine": true, "created_at": "2026-12-09T10:00:00Z"])
        }
        let (repo, store, _) = try Self.make(s)
        _ = try await repo.refreshLists()
        _ = try await repo.refresh(Self.listId)
        _ = try await repo.refreshThread(Self.listId, taskId: "t1", thread: nil)

        s.offline = true
        let offlineLists = try await repo.refreshLists()
        #expect(offlineLists.map(\.name) == ["Groceries"]) // the copy is kept, not emptied
        #expect(await repo.offline)
        let list = SharedList(json: Self.listJSON())
        await repo.setState(Self.listId, taskId: "t1", state: .inProgress)
        await repo.setState(Self.listId, taskId: "t1", state: .completed) // replaces the unsent tick
        await repo.addTask(to: list, title: "Eggs")
        await repo.addComment(Self.listId, taskId: "t1", text: "Get two")
        #expect(await repo.pendingCount() == 3)
        let copy = try #require(await repo.cached(Self.listId))
        #expect(copy.tasks.map(\.title) == ["Milk", "Eggs"])
        #expect(copy.tasks.first?.state == .completed && copy.pendingTaskIds.count == 2)
        #expect(copy.progress?.summary == "1 of 2 done")
        #expect(await repo.cachedThread(Self.listId, taskId: "t1", thread: nil)?.last?.pending == true)

        // A second repository over the same partition (the app restarted) still has the copy and the queue.
        let reopened = SharedListsRepository(api: repo.api, store: store, account: Self.me)
        #expect(await reopened.pendingCount() == 3)

        s.offline = false
        await reopened.replayQueue()
        #expect(order == ["state:completed", "task:Eggs", "comment:Get two"])
        #expect(await reopened.pendingCount() == 0)
        #expect(await reopened.cachedThread(Self.listId, taskId: "t1", thread: nil)?.map(\.body) == ["Get two"])
    }

    @Test func refusedQueuedChangesAreDroppedWithANotice() async throws {
        let s = FakeSharedServer()
        Self.serveList(s, role: "participant", tasks: [Self.task("t1", "Milk", seq: 1)])
        s.on("PUT", "/v1/shared-lists/\(Self.listId)/tasks/t1/state", status: 403, FakeSharedServer.error("FORBIDDEN"))
        let (repo, _, _) = try Self.make(s)
        _ = try await repo.refresh(Self.listId)
        await repo.setState(Self.listId, taskId: "t1", state: .completed)
        #expect(await repo.pendingCount() == 0)
        let notices = await repo.notices()
        #expect(notices == ["Your tick on “Milk” was not applied: Your role in this list does not allow this."])
        // Busy or rate limited: kept for later.
        s.on("PUT", "/v1/shared-lists/\(Self.listId)/tasks/t1/state", status: 429, FakeSharedServer.error("RATE_LIMITED"))
        await repo.setState(Self.listId, taskId: "t1", state: .completed)
        #expect(await repo.pendingCount() == 1)
    }

    @Test func listsTheAccountLostLeaveTheCopyButPartialAnswersNever() async throws {
        let s = FakeSharedServer()
        Self.serveList(s, tasks: [Self.task("t1", "Milk", seq: 1)])
        let (repo, _, _) = try Self.make(s)
        _ = try await repo.refreshLists()
        _ = try await repo.refresh(Self.listId)
        s.on("GET", "/v1/shared-lists", ["lists": [], "partial": true])
        #expect(try await repo.refreshLists().count == 1)
        s.on("GET", "/v1/shared-lists", ["unexpected": true]) // not the server's answer (a captive portal)
        #expect(try await repo.refreshLists().count == 1)
        s.offline = true
        await repo.addTask(to: SharedList(json: Self.listJSON()), title: "Eggs")
        s.offline = false
        s.on("POST", "/v1/shared-lists/\(Self.listId)/tasks", status: 404, FakeSharedServer.error("NOT_FOUND"))
        s.on("GET", "/v1/shared-lists", ["lists": []])
        s.on("GET", "/v1/shared-lists/\(Self.listId)", status: 404, FakeSharedServer.error("NOT_FOUND"))
        #expect(try await repo.refreshLists().isEmpty)
        #expect(await repo.cached(Self.listId) == nil)
        #expect(await repo.notices().first?.contains("no longer available") == true)
    }

    @Test func eachAccountHasItsOwnCopyAndSigningOutDeletesIt() async throws {
        let s = FakeSharedServer()
        Self.serveList(s, tasks: [Self.task("t1", "Milk", seq: 1)])
        let (repo, store, api) = try Self.make(s)
        _ = try await repo.refreshLists()
        let otherAccount = SharedListsRepository(api: api, store: store, account: Self.other)
        #expect(await otherAccount.cachedLists().isEmpty)
        await repo.forgetThisDevice()
        #expect(store.value("shared.v1." + Self.me) == nil)
        #expect(await repo.cachedLists().isEmpty)
    }

    // MARK: Permissions, errors and links

    @Test func rulesFollowTheRoleTable() {
        let mine = SharedTask(json: ["id": "a", "version": 1, "seq": 1, "deleted": false, "task": ["title": "x"], "assignee_user_id": .string(Self.me)])
        let theirs = SharedTask(json: ["id": "b", "version": 1, "seq": 1, "deleted": false, "task": ["title": "y"], "assignee_user_id": .string(Self.other)])
        let assignedParticipant = SharedList(json: Self.listJSON(role: "participant", mode: "assigned"))
        #expect(SharedListRules.canTick(assignedParticipant, me: Self.me, task: mine))
        #expect(!SharedListRules.canTick(assignedParticipant, me: Self.me, task: theirs))
        #expect(SharedListRules.canTick(SharedList(json: Self.listJSON(role: "editor", mode: "assigned")), me: Self.me, task: theirs))
        let viewer = SharedList(json: Self.listJSON(role: "viewer"))
        #expect(!SharedListRules.canTick(viewer, me: Self.me, task: mine) && !SharedListRules.canComment(viewer) && !SharedListRules.canEdit(viewer.role))
        let individualOwner = SharedList(json: Self.listJSON(role: "owner", mode: "individual"))
        #expect(!SharedListRules.canTick(individualOwner, me: Self.me, task: mine)) // nobody completes another's assignment
        let given = SharedTask(json: ["id": "c", "version": 1, "seq": 1, "deleted": false, "task": ["title": "z"], "mine": ["state": "in_progress"]])
        #expect(SharedListRules.canTick(SharedList(json: Self.listJSON(role: "participant", mode: "individual")), me: Self.me, task: given))
        #expect(SharedListRules.state(of: given, in: .individual) == .inProgress)
        var editor = SharedList(json: Self.listJSON(role: "editor", mode: "individual"))
        editor.canViewProgress = false
        #expect(!SharedListRules.seesAll(editor) && !SharedListRules.canComment(editor))
        #expect(SharedProgress(completed: 0, total: 0).summary == "No tasks yet")
    }

    @Test func errorsAreSaidInPlainLanguage() {
        func msg(_ status: Int, _ code: String?, _ message: String = "server text") -> String {
            SharedListRules.message(for: APIError(status: status, code: code, message: message, body: nil))
        }
        #expect(msg(403, "ENTITLEMENT_REQUIRED").contains("plan doesn't include this"))
        #expect(msg(422, "LIMIT_REACHED", "At most 100 owned lists.") == "You've reached a limit for shared lists: At most 100 owned lists.")
        #expect(msg(429, "RATE_LIMITED") == "Too many invitations were sent. Try again in an hour.")
        #expect(msg(404, "INVITE_INVALID").contains("expired"))
        #expect(msg(403, "INVITE_EMAIL_MISMATCH").contains("another email address"))
        #expect(msg(409, "OWNERSHIP_TRANSFER_REQUIRED").contains("another member the owner"))
        #expect(msg(403, "FORBIDDEN") == "Your role in this list does not allow this.")
        #expect(msg(503, "SHARED_LISTS_UNAVAILABLE").contains("not available"))
        #expect(msg(500, "INTERNAL") == "The Todelora cloud is busy. Try again in a moment.")
        #expect(SharedListRules.message(for: APIError.network()) == "This needs a connection. Try again when you're online.")
        #expect(SharedListRules.message(for: CocoaError(.fileNoSuchFile)) == "Something went wrong. Try again.")
    }

    @Test func invitationLinksAreReadOnlyFromKnownLinks() {
        let token = "a1l_" + String(repeating: "x", count: 20) // synthetic, never a real invitation
        for link in ["todelora://shared/join#\(token)", "https://app.todelora.dev/shared/join#\(token)", "heygenda://shared/join#\(token)", "alondra1://shared/join#\(token)", "alondra1-dev://shared/join#\(token)",
                     "heygenda://shared/join?token=\(token)", "heygenda://shared/join/#\(token)", "https://app.heygenda.dev/shared/join#\(token)"] {
            #expect(SharedListRules.inviteToken(from: URL(string: link)!) == token, "\(link)")
        }
        for link in ["https://elsewhere.example/shared/join#\(token)", "http://app.heygenda.dev/shared/join#\(token)",
                     "https://app.heygenda.dev/shared/join?token=\(token)", "https://app.heygenda.dev/shared/other#\(token)",
                     "heygenda://task/\(token)", "heygenda://shared/join#a1l_short", "heygenda://shared/join#not-a-code-at-all-xxxx",
                     "otherapp://shared/join#\(token)"] {
            #expect(SharedListRules.inviteToken(from: URL(string: link)!) == nil, "\(link)")
        }
        #expect(SharedListRules.token(fromPasted: "  \(token)\n") == token)
        #expect(SharedListRules.token(fromPasted: "https://app.heygenda.dev/shared/join#\(token)") == token)
        #expect(SharedListRules.token(fromPasted: "hello") == nil)
    }
}
