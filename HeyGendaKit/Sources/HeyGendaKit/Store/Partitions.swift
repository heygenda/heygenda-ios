import Foundation

/// Account and space isolation: one database per partition (AL1-SPEC-0004/0005 "separate local databases per account
/// and space"). The local-only partition is used without an account; once Cloud Sync binds it to an account and space, a
/// different account never sees it. Each further space of an account (Family, Organization) gets its own partition,
/// bound to that space when it is made, so one space's data never enters another space's database or cloud copy.
/// Signing out offers to keep or remove the account's partitions.
public final class Partitions: @unchecked Sendable {
    public let root: URL
    private let registryURL: URL

    public struct Entry: Codable, Sendable, Equatable {
        public var name: String
        public var userId: String?
        /// The space this partition syncs with. Nil for a partition not bound yet: local data that joins the account's
        /// Personal space only, after the merge preview (AL1-SPEC-0011 MIG-10).
        public var tenantId: String?
        /// The space's type (`family`, `organization`) for a partition made for a shared space; nil or `personal` for the
        /// account's Personal partition (every partition made before spaces could be chosen).
        public var spaceType: String? = nil
        /// Cloud Sync was on for this space when the account last left it (restored when it comes back).
        public var syncOn: Bool? = nil

        /// The account's Personal partition (or one destined for it): never one made for a shared space.
        public var isPersonal: Bool { spaceType == nil || spaceType == "personal" }
    }

    struct Registry: Codable { var active: String; var entries: [Entry] }

    public init(root: URL) {
        self.root = root
        registryURL = root.appendingPathComponent("partitions.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func load() -> Registry {
        (try? JSONDecoder().decode(Registry.self, from: Data(contentsOf: registryURL))) ?? Registry(active: "local", entries: [Entry(name: "local")])
    }

    private func save(_ r: Registry) { try? JSONEncoder().encode(r).write(to: registryURL, options: .atomic) }

    public var active: Entry { let r = load(); return r.entries.first { $0.name == r.active } ?? Entry(name: r.active) }

    /// Every partition of one account on this device.
    public func entries(forUser userId: String) -> [Entry] { load().entries.filter { $0.userId == userId } }

    public func directory(_ name: String) -> URL { root.appendingPathComponent("accounts").appendingPathComponent(name) }

    /// The Personal partition to use after `userId` signed in: theirs if it exists; the current one if it is still
    /// unbound (local data joins the account after the merge preview); otherwise a new empty one. A partition made for
    /// a shared space is never chosen here.
    @discardableResult
    public func select(forUser userId: String) -> Entry {
        var r = load()
        if let mine = r.entries.first(where: { $0.userId == userId && $0.isPersonal }) {
            r.active = mine.name
        } else if let current = r.entries.first(where: { $0.name == r.active }), current.userId == nil {
            r.entries = r.entries.map { $0.name == current.name ? Entry(name: $0.name, userId: userId, tenantId: nil) : $0 }
        } else {
            let entry = Entry(name: "u-" + String(userId.prefix(36)).replacingOccurrences(of: "/", with: ""), userId: userId)
            r.entries.append(entry)
            r.active = entry.name
        }
        save(r)
        return active
    }

    /// Makes the partition of one space of `userId` the active one and returns it with whether it was just made. The
    /// Personal space uses the account's Personal partition (``select(forUser:)``); a shared space uses the partition
    /// made for it, or a new empty one bound to it at once (nothing local ever joins a shared space).
    @discardableResult
    public func select(forUser userId: String, space tenantId: String, type: String) -> (entry: Entry, created: Bool) {
        if type == "personal" { return (select(forUser: userId), false) }
        var r = load()
        if let mine = r.entries.first(where: { $0.userId == userId && $0.tenantId == tenantId && !$0.isPersonal }) {
            r.active = mine.name
            save(r)
            return (mine, false)
        }
        var name = Partitions.safeName("u-" + String(userId.prefix(36)) + "-s-" + String(tenantId.prefix(36)))
        while r.entries.contains(where: { $0.name == name }) { name += "-" + Ids.newId().prefix(4) }
        let entry = Entry(name: name, userId: userId, tenantId: tenantId, spaceType: type)
        r.entries.append(entry)
        r.active = entry.name
        save(r)
        return (entry, true)
    }

    static func safeName(_ s: String) -> String {
        String(s.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" })
    }

    /// Makes an existing partition the active one again (a space switch that could not open the other database).
    public func activate(_ name: String) {
        var r = load()
        guard r.entries.contains(where: { $0.name == name }) else { return }
        r.active = name
        save(r)
    }

    /// Binds the active partition to the space Cloud Sync merged it into.
    public func bind(tenantId: String) {
        var r = load()
        r.entries = r.entries.map { e in
            guard e.name == r.active else { return e }
            var b = e
            b.tenantId = tenantId
            return b
        }
        save(r)
    }

    /// Remembers whether Cloud Sync is on for the active partition's space.
    public func setSyncOn(_ on: Bool) {
        var r = load()
        r.entries = r.entries.map { e in
            guard e.name == r.active else { return e }
            var b = e
            b.syncOn = on
            return b
        }
        save(r)
    }

    /// After sign-out: removes the account's local copies (every space's) when asked, and switches to a fresh
    /// local-only partition. Kept data stays bound to its account and comes back only when that account signs in again.
    public func signedOut(removeData: Bool) {
        var r = load()
        let current = r.active
        if removeData {
            let user = r.entries.first { $0.name == current }?.userId
            let gone = r.entries.filter { $0.name == current || (user != nil && $0.userId == user) }.map(\.name)
            for name in gone { try? FileManager.default.removeItem(at: directory(name)) }
            r.entries.removeAll { gone.contains($0.name) }
        }
        if let free = r.entries.first(where: { $0.userId == nil }) {
            r.active = free.name
        } else {
            let name = "local-" + Ids.newId().prefix(8)
            r.entries.append(Entry(name: name))
            r.active = name
        }
        save(r)
    }

    /// Deletes one partition's files (Settings → Delete local data) and starts it empty.
    public func wipe(_ name: String) {
        try? FileManager.default.removeItem(at: directory(name))
    }
}
