import Foundation
import Testing
import HeyGendaKit
@testable import HeyGendaUI

/// CLOUD-SPACE-01 end to end: an account with its Personal space and a Family space it creates on the real backend
/// (heygenda-backend `cmd/devserver -grant-paid`, which gives each new space its paid plan). Guest data merges into the
/// Personal space only (MIG-10); each space syncs from its own database; a restart reopens the last space. Runs only
/// when HEYGENDA_DEVSERVER_URL and HEYGENDA_DEVSERVER_DIR are set (docs/TESTING.md); skipped otherwise.
@MainActor
@Suite("Integration: several spaces on the real backend", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["HEYGENDA_DEVSERVER_URL"] != nil))
struct DevServerSpacesTests {
    let base = URL(string: ProcessInfo.processInfo.environment["HEYGENDA_DEVSERVER_URL"] ?? "http://127.0.0.1:18080")!
    let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HEYGENDA_DEVSERVER_DIR"] ?? ".dev")

    func code(for email: String) throws -> String {
        let codes = try JSONValue.parse(Data(contentsOf: dir.appendingPathComponent("codes.json"))).object!
        return try #require(codes.object(email)?.string("code"))
    }

    func model(root: URL, prefs: UserDefaults, secrets: MemorySecrets) -> AppModel {
        AppModel(root: root, environment: BuildEnvironment(name: "dev", fixedAPI: base, feedbackURL: nil, platform: "macos"),
                 secrets: secrets, prefs: prefs, features: .todoOnly(.session))
    }

    /// Task titles the cloud has in one space (a fresh bootstrap read).
    func cloudTitles(_ api: APIClient, _ tenant: String) async throws -> Set<String> {
        let page = try await api.call("GET", "/v1/sync/bootstrap?limit=500", tenant: tenant)
        return Set((page.array("items") ?? []).compactMap(\.object).filter { $0.string("resource_type") == "task" }
            .compactMap { $0.object("record")?.object("task")?.string("title") })
    }

    @Test func aPersonalAndAFamilySpaceKeepTheirOwnData() async throws {
        let tag = UUID().uuidString.prefix(8).lowercased()
        let email = "apple-spaces-\(tag)@example.test"
        let root = AppModelHarness.folder(), prefs = AppModelHarness.prefs(), secrets = MemorySecrets()
        let mac = model(root: root, prefs: prefs, secrets: secrets)
        let guest = try mac.workspace.addTask(title: "Guest task \(tag)")

        let challenge = try await mac.startSignIn(email: email)
        try await mac.verify(email: email, code: try code(for: email), challenge: challenge)
        let personal = try #require(mac.session?.tenantId)
        #expect(!mac.showsSpaceSwitcher, "one space: no switcher")

        // The account creates a Family space (any account may; the devserver grants it the paid plan).
        let created = try await mac.api.call("POST", "/v1/tenants", body: ["type": "family", "name": .string("Family \(tag)")])
        let familyId = try #require(created.string("id"))
        try await Task.sleep(nanoseconds: 2_500_000_000) // the devserver grants paid plans once a second
        await mac.refreshAccount()
        #expect(mac.spaces.map(\.type) == ["personal", "family"])
        #expect(mac.showsSpaceSwitcher)

        // MIG-10: the guest data merges into the Personal space.
        await mac.enableSync()
        #expect(mac.syncStatus.state == .synced, "\(mac.syncStatus.message ?? "")")
        #expect(try await cloudTitles(mac.api, personal).contains(guest.title))

        // The Family space: its own empty database, synced with the Family space only.
        let family = try #require(mac.spaces.first { $0.id == familyId })
        #expect(await mac.switchSpace(to: family) == .switched)
        #expect(mac.syncStatus.state == .synced, "\(mac.syncStatus.message ?? "")")
        #expect(mac.workspace.task(guest.id) == nil)
        _ = try mac.workspace.addTask(title: "Family task \(tag)")
        await mac.syncNow()
        #expect(mac.syncStatus.state == .synced, "\(mac.syncStatus.message ?? "")")
        let familyTitles = try await cloudTitles(mac.api, familyId)
        #expect(familyTitles.contains("Family task \(tag)") && !familyTitles.contains(guest.title))
        #expect(!(try await cloudTitles(mac.api, personal)).contains("Family task \(tag)"))

        // A restart reopens the Family space.
        mac.close()
        let again = model(root: root, prefs: prefs, secrets: secrets)
        #expect(again.session?.tenantId == familyId)
        #expect(again.workspace.tasks().contains { $0.title == "Family task \(tag)" })
        #expect(again.workspace.task(guest.id) == nil)
        await again.refreshAccount()

        // Back to Personal: the guest task, nothing of the Family space.
        let back = try #require(again.spaces.first { $0.id == personal })
        #expect(await again.switchSpace(to: back) == .switched)
        #expect(again.workspace.task(guest.id) != nil)
        #expect(!again.workspace.tasks().contains { $0.title == "Family task \(tag)" })
        _ = try again.workspace.addTask(title: "Personal task \(tag)")
        await again.syncNow()
        #expect(again.syncStatus.state == .synced, "\(again.syncStatus.message ?? "")")
        #expect(!(try await cloudTitles(again.api, familyId)).contains("Personal task \(tag)"))
        #expect(try await cloudTitles(again.api, personal).contains("Personal task \(tag)"))

        // Clean up: the Family space and the account.
        _ = try? await again.api.call("DELETE", "/v1/tenants/\(familyId)")
        await again.signOut(removeData: true)
    }
}
