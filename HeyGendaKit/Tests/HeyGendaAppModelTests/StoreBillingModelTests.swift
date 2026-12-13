import Foundation
import Testing
import HeyGendaKit
@testable import HeyGendaUI

/// App Store subscriptions on the app model (AL1-SPEC-0002, D-036): off unless the build asks for the sandbox, never in
/// demo runs or outside DEV, and nothing offered while the server cannot verify App Store transactions.
@MainActor
@Suite("App Store subscriptions on the app model", .serialized)
struct StoreBillingModelTests {
    @Test func aNormalBuildOffersNothingAndKeepsThePlansScreenReadOnly() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("heygenda-store-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = AppModel(root: root, environment: .current(platform: "macos"), secrets: MemorySecrets(),
                             prefs: UserDefaults(suiteName: "heygenda.store.tests.\(UUID().uuidString)")!)
        #expect(model.environment.storeBilling == false)
        #expect(model.storeBilling.offered == false)
        #expect(model.storeBilling.eligibility() == .notOffered)
    }

    @Test func theSandboxSwitchIsIgnoredInDemoRunsAndOutsideDev() {
        let on = BuildEnvironment(name: "dev", fixedAPI: nil, feedbackURL: nil, platform: "ios", storeBilling: true)
        #expect(on.storeBilling)
        #expect(!BuildEnvironment(name: "dev", fixedAPI: nil, feedbackURL: nil, platform: "ios", demo: true, storeBilling: true).storeBilling)
        #expect(!BuildEnvironment(name: "prod", fixedAPI: nil, feedbackURL: nil, platform: "ios", storeBilling: true).storeBilling)
    }

    @Test func anEnabledBuildStillOffersNothingUntilTheServerCanVerify() async {
        let store = AppStoreBilling(enabled: true, verifier: ServerStoreVerifier())
        await store.load()
        #expect(store.serverReady == false)
        #expect(store.offered == false)
        #expect(store.offers.isEmpty)
        #expect(store.eligibility() == .notOffered)
    }
}
