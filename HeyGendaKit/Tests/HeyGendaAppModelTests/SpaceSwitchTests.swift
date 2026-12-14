import Foundation
import Testing
import HeyGendaKit
@testable import HeyGendaUI

/// Choosing among several spaces (CLOUD-SPACE-01; AL1-SPEC-0004/0005 "separate local databases per account and space",
/// AL1-SPEC-0010 Family spaces, AL1-SPEC-0011 MIG-10) on the real app model against `AccountsCloud` (membership
/// checks like the backend): each space has its own partition, a switch syncs first, nothing of one space ever reaches
/// another, across restarts and interrupted switches.
@MainActor
@Suite("Several spaces: switching and isolation", .serialized)
struct SpaceSwitchTests {
    typealias G = GuestMigrationTests
    static let family = "t-family"

    /// An account with its Personal space and a Family space (listed after it).
    static func familyAccount(_ cloud: AccountsCloud, _ email: String) -> (user: String, personal: String) {
        let a = cloud.account(email)
        cloud.join(a.user, family, type: "family", name: "Family")
        return a
    }

    static func familySpace(_ m: AppModel) throws -> APIClient.Space { try #require(m.spaces.first { $0.id == family }) }

    static func titles(_ m: AppModel) -> Set<String> { Set(m.workspace.tasks().map(\.title)) }

    static func cloudTitles(_ cloud: AccountsCloud, _ tenant: String) -> Set<String> {
        Set(cloud.live(tenant, "task").compactMap { $0.string("title") })
    }

    /// Signed in, Cloud Sync on in the Personal space, one task there.
    static func signedInWithPersonalTask(_ cloud: AccountsCloud, _ email: String) async throws -> (G.Device, String, String) {
        let (user, personal) = familyAccount(cloud, email)
        let d = G.device(cloud)
        try await G.signIn(d.model, email)
        await d.model.enableSync()
        _ = try d.model.workspace.addTask(title: "Personal task")
        await d.model.syncNow()
        #expect(cloudTitles(cloud, personal) == ["Personal task"])
        return (d, user, personal)
    }

    @Test func theSpacesAreListedPersonalFirstAndTheSignInOpensThePersonalSpace() async throws {
        let cloud = AccountsCloud()
        let (_, personal) = cloud.account("lia@example.invalid", familyFirst: Self.family) // the server lists Family first
        let d = G.device(cloud)
        try await G.signIn(d.model, "lia@example.invalid")
        #expect(d.model.session?.tenantId == personal)
        #expect(d.model.spaces.map(\.id) == [personal, Self.family])
        #expect(d.model.spaces.map(\.typeName) == ["Personal", "Family"])
        #expect(d.model.showsSpaceSwitcher)
    }

    @Test func aSingleSpaceAccountSeesNoSwitcherAndCannotSwitch() async throws {
        let cloud = AccountsCloud()
        let (_, personal) = cloud.account("one@example.invalid")
        let d = G.device(cloud)
        try await G.signIn(d.model, "one@example.invalid")
        await d.model.refreshAccount()
        #expect(d.model.spaces.map(\.id) == [personal])
        #expect(!d.model.showsSpaceSwitcher)
        let other = APIClient.Space(id: "t-someone-else", type: "family", name: "Not mine", role: "member")
        #expect(await d.model.switchSpace(to: other) == .failed("This space is not available to your account."))
        #expect(d.model.session?.tenantId == personal)
        #expect(cloud.calls { _, t, _ in t == "t-someone-else" } == 0)
        #expect(d.model.partitions.entries(forUser: "u-one").count == 1)
    }

    @Test func eachSpaceHasItsOwnDataAndNothingCrossesOver() async throws {
        let cloud = AccountsCloud()
        let (d, user, personal) = try await Self.signedInWithPersonalTask(cloud, "kai@example.invalid")
        let m = d.model
        let personalPartition = m.partitions.active.name

        #expect(await m.switchSpace(to: try Self.familySpace(m)) == .switched)
        #expect(m.session?.tenantId == Self.family && m.session?.tenantType == "family")
        #expect(m.partitions.active.name != personalPartition && m.partitions.active.tenantId == Self.family)
        #expect(m.workspace.store.directory?.lastPathComponent == m.partitions.active.name)
        #expect(!Self.titles(m).contains("Personal task"), "the Family space shows none of the Personal space's tasks")
        #expect(m.syncStatus.state == .synced, "Cloud Sync carries over to a new space's empty database: \(m.syncStatus.message ?? "")")

        _ = try m.workspace.addTask(title: "Family task")
        await m.syncNow()
        #expect(Self.cloudTitles(cloud, Self.family) == ["Family task"])
        #expect(Self.cloudTitles(cloud, personal) == ["Personal task"])

        // Back to Personal: its own data, nothing of the Family space.
        #expect(await m.switchSpace(to: try #require(m.spaces.first { $0.id == personal })) == .switched)
        #expect(m.partitions.active.name == personalPartition)
        #expect(Self.titles(m).contains("Personal task") && !Self.titles(m).contains("Family task"))
        #expect(m.session?.syncEnabled == true)
        _ = try m.workspace.addTask(title: "Personal task 2")
        await m.syncNow()
        #expect(Self.cloudTitles(cloud, personal) == ["Personal task", "Personal task 2"])
        #expect(Self.cloudTitles(cloud, Self.family) == ["Family task"])
        #expect(m.partitions.entries(forUser: user).count == 2)
        // Every push went to the space whose database it came from.
        let familyPushes = cloud.pushes.filter { $0.tenant == Self.family }.flatMap(\.mutations).compactMap { $0.object("resource")?.string("title") }
        #expect(!familyPushes.contains { $0.hasPrefix("Personal") })
    }

    @Test func theLastSpaceIsRememberedAcrossARestart() async throws {
        let cloud = AccountsCloud()
        let (d, _, personal) = try await Self.signedInWithPersonalTask(cloud, "ren@example.invalid")
        #expect(await d.model.switchSpace(to: try Self.familySpace(d.model)) == .switched)
        _ = try d.model.workspace.addTask(title: "Family task")
        await d.model.syncNow()

        let reopened = G.reopen(d, cloud)
        #expect(reopened.session?.tenantId == Self.family)
        #expect(Self.titles(reopened).contains("Family task") && !Self.titles(reopened).contains("Personal task"))
        _ = try reopened.workspace.addTask(title: "After the restart")
        await reopened.syncNow()
        #expect(reopened.syncStatus.state == .synced)
        #expect(Self.cloudTitles(cloud, Self.family) == ["Family task", "After the restart"])
        #expect(Self.cloudTitles(cloud, personal) == ["Personal task"])
    }

    /// A switch writes the partition registry first and the session second. Stopped in between, the app reopens the
    /// space the session names, and neither space's data reaches the other.
    @Test func anInterruptedSwitchNeverMixesSpaces() async throws {
        let cloud = AccountsCloud()
        let (d, user, personal) = try await Self.signedInWithPersonalTask(cloud, "ivy@example.invalid")
        #expect(await d.model.switchSpace(to: try Self.familySpace(d.model)) == .switched)
        _ = try d.model.workspace.addTask(title: "Family task")
        await d.model.syncNow()
        #expect(await d.model.switchSpace(to: try #require(d.model.spaces.first { $0.id == personal })) == .switched)

        // Stopped after the registry moved to Family, before the session did: the Personal space opens.
        d.model.partitions.select(forUser: user, space: Self.family, type: "family")
        let first = G.reopen(d, cloud)
        #expect(first.session?.tenantId == personal)
        #expect(first.workspace.store.directory?.lastPathComponent == first.partitions.active.name)
        #expect(Self.titles(first).contains("Personal task") && !Self.titles(first).contains("Family task"))
        _ = try first.workspace.addTask(title: "Personal after the interruption")
        await first.syncNow()
        #expect(Self.cloudTitles(cloud, personal) == ["Personal task", "Personal after the interruption"])
        #expect(Self.cloudTitles(cloud, Self.family) == ["Family task"])

        // The reverse: the session already names Family while the registry still shows Personal.
        var s = try #require(first.api.session)
        s.tenantId = Self.family; s.tenantType = "family"; s.tenantName = "Family"
        first.api.session = s
        let second = G.reopen(G.Device(root: d.root, prefs: d.prefs, secrets: d.secrets, model: first), cloud)
        #expect(second.partitions.active.tenantId == Self.family)
        #expect(Self.titles(second).contains("Family task") && !Self.titles(second).contains { $0.hasPrefix("Personal") })
        await second.syncNow()
        #expect(Self.cloudTitles(cloud, Self.family) == ["Family task"], "nothing of the Personal space reached Family")
        #expect(Self.cloudTitles(cloud, personal) == ["Personal task", "Personal after the interruption"])
    }

    @Test func unsyncedChangesAreSyncedFirstOrTheSwitchIsRefused() async throws {
        let cloud = AccountsCloud()
        let (d, _, personal) = try await Self.signedInWithPersonalTask(cloud, "max@example.invalid")
        let m = d.model

        // Offline: the change cannot be sent, so the switch is refused and nothing changes.
        cloud.offline = true
        _ = try m.workspace.addTask(title: "Written offline")
        #expect(await m.switchSpace(to: try Self.familySpace(m)) == .unsyncedChanges(1))
        #expect(m.session?.tenantId == personal && Self.titles(m).contains("Written offline"))

        // Online again: synced first, then switched.
        cloud.offline = false
        #expect(await m.switchSpace(to: try Self.familySpace(m)) == .switched)
        #expect(Self.cloudTitles(cloud, personal).contains("Written offline"))

        // Confirmed by the user: the change stays in its own space's database and is sent from there later.
        #expect(await m.switchSpace(to: try #require(m.spaces.first { $0.id == personal })) == .switched)
        cloud.offline = true
        _ = try m.workspace.addTask(title: "Kept for later")
        #expect(await m.switchSpace(to: try Self.familySpace(m)) == .unsyncedChanges(1))
        #expect(await m.switchSpace(to: try Self.familySpace(m), keepingUnsynced: true) == .switched)
        #expect(!Self.titles(m).contains("Kept for later"))
        cloud.offline = false
        await m.syncNow()
        #expect(!Self.cloudTitles(cloud, Self.family).contains("Kept for later"), "never sent to the Family space")
        #expect(await m.switchSpace(to: try #require(m.spaces.first { $0.id == personal })) == .switched)
        #expect(Self.titles(m).contains("Kept for later"))
        await m.syncNow()
        #expect(Self.cloudTitles(cloud, personal).contains("Kept for later"))
        #expect(m.unsyncedChanges() == 0)
    }

    @Test func losingTheActiveSpaceStopsSyncAndKeepsTheData() async throws {
        let cloud = AccountsCloud()
        let (d, user, personal) = try await Self.signedInWithPersonalTask(cloud, "noe@example.invalid")
        let m = d.model
        #expect(await m.switchSpace(to: try Self.familySpace(m)) == .switched)
        _ = try m.workspace.addTask(title: "Family task")
        await m.syncNow()

        cloud.leave(user, Self.family)
        _ = try m.workspace.addTask(title: "Written after removal")
        await m.syncNow() // the server answers TENANT_NOT_FOUND
        #expect(m.syncStatus.message?.contains("no longer have access") == true)
        #expect(m.session?.syncEnabled == false)
        await m.refreshAccount()
        #expect(m.lostActiveSpace)
        #expect(m.spaces.map(\.id) == [personal])
        #expect(m.spaceChoices.map(\.id) == [personal, Self.family], "the switcher still names the space being shown")
        #expect(Self.titles(m) == ["Family task", "Written after removal"], "the copy on this device is kept")

        // Leaving it: the unsent change is named, then kept in that space's database on confirmation.
        let back = try #require(m.spaces.first { $0.id == personal })
        #expect(await m.switchSpace(to: back) == .unsyncedChanges(1))
        #expect(await m.switchSpace(to: back, keepingUnsynced: true) == .switched)
        #expect(!m.lostActiveSpace)
        #expect(!Self.titles(m).contains("Family task") && !Self.titles(m).contains("Written after removal"))
        await m.syncNow()
        #expect(!Self.cloudTitles(cloud, personal).contains("Written after removal"))
        let familyPartition = try #require(m.partitions.entries(forUser: user).first { $0.tenantId == Self.family })
        #expect(FileManager.default.fileExists(atPath: m.partitions.directory(familyPartition.name).path), "not deleted")
    }

    @Test func signingOutClosesTheSpaceAndRemovingDataRemovesEverySpace() async throws {
        let cloud = AccountsCloud()
        let (d, user, personal) = try await Self.signedInWithPersonalTask(cloud, "oli@example.invalid")
        let m = d.model
        #expect(await m.switchSpace(to: try Self.familySpace(m)) == .switched)
        _ = try m.workspace.addTask(title: "Family task")
        await m.syncNow()

        await m.signOut(removeData: false)
        #expect(m.session == nil && m.spaces.isEmpty && !m.showsSpaceSwitcher)
        #expect(Self.titles(m).isEmpty, "signed out: no space's data is shown")
        let before = cloud.calls { _, _, _ in true }
        await m.syncNow()
        #expect(cloud.calls { _, _, _ in true } == before, "nothing synced after signing out")

        // Signing in again opens the Personal space (MIG-10); the Family space's copy is still here.
        try await G.signIn(m, "oli@example.invalid")
        #expect(m.session?.tenantId == personal && Self.titles(m).contains("Personal task"))
        #expect(await m.switchSpace(to: try Self.familySpace(m)) == .switched)
        #expect(Self.titles(m).contains("Family task"))

        let dirs = m.partitions.entries(forUser: user).map { m.partitions.directory($0.name) }
        #expect(dirs.count == 2)
        await m.signOut(removeData: true)
        #expect(m.partitions.entries(forUser: user).isEmpty)
        for dir in dirs { #expect(!FileManager.default.fileExists(atPath: dir.path), "\(dir.lastPathComponent) removed") }
    }

    /// MIG-10 with a space switcher: guest data joins the Personal space only. Opening the Family space before the
    /// merge shows an empty Family database, and turning Cloud Sync on there sends nothing of the guest data.
    @Test func guestDataNeverReachesAFamilySpace() async throws {
        let cloud = AccountsCloud()
        let (_, personal) = Self.familyAccount(cloud, "gus@example.invalid")
        let d = G.device(cloud)
        let guest = try d.model.workspace.addTask(title: "Guest task")
        try await G.signIn(d.model, "gus@example.invalid")
        #expect(d.model.session?.tenantId == personal)
        #expect(await d.model.switchSpace(to: try Self.familySpace(d.model)) == .switched)
        #expect(d.model.session?.syncEnabled == false, "Cloud Sync was off: it stays off in the new space")
        #expect(d.model.workspace.task(guest.id) == nil)
        await d.model.enableSync()
        #expect(d.model.syncStatus.state == .synced, "\(d.model.syncStatus.message ?? "")")
        #expect(cloud.space(Self.family).records["task/\(guest.id)"] == nil)

        #expect(await d.model.switchSpace(to: try #require(d.model.spaces.first { $0.id == personal })) == .switched)
        #expect(d.model.workspace.task(guest.id)?.title == "Guest task")
        #expect(d.model.session?.syncEnabled == false)
        await d.model.enableSync()
        #expect(cloud.space(personal).records["task/\(guest.id)"] != nil)
        #expect(cloud.creates(in: Self.family).allSatisfy { !$0.hasSuffix(guest.id) })
    }

    /// The sync engine of one partition never runs for a session that names another space.
    @Test func anEngineNeverSyncsAnotherSpacesSession() async throws {
        let cloud = AccountsCloud()
        let (user, personal) = Self.familyAccount(cloud, "eng@example.invalid")
        let api = APIClient(baseURLs: [URL(string: "http://127.0.0.1:9")!], secrets: MemorySecrets(), transport: cloud, platform: "macos")
        let challenge = try await api.startSignIn(email: "eng@example.invalid")
        try await api.verify(email: "eng@example.invalid", code: "123456", challengeId: challenge.id, deviceName: "test")
        let store = try Store(directory: nil)
        store.postsChanges = false
        let ws = Workspace(store: store)
        let engine = SyncEngine(workspace: ws, api: api, space: personal)
        var s = try #require(api.session)
        s.tenantId = Self.family; s.tenantType = "family"; s.syncEnabled = true
        api.session = s
        _ = try ws.addTask(title: "Personal")
        await engine.syncNow()
        await engine.enable(tenantId: Self.family)
        #expect(cloud.calls { u, t, _ in u == user && t != nil } == 0)
        #expect(await engine.downloadTaskFile(sha: "abc") == false)

        // Closed engines never run again.
        s.tenantId = personal; s.tenantType = "personal"
        api.session = s
        await engine.close()
        await engine.syncNow()
        #expect(cloud.calls { _, t, _ in t != nil } == 0)
    }
}
